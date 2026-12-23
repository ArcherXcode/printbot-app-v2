import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_error.dart';
import '../../core/api/json.dart';
import '../../core/auth/jwt.dart';
import '../../core/auth/session.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/tokens.dart';
import '../../features/orders/orders_data.dart';
import '../../ui/ui.dart';
import 'orders/order_format.dart';
import 'support/tickets.dart';

/// "Get help" (expoPrintbotApp app/(private)/(support)/create.tsx, a modal): pick a topic, describe it in a sentence,
/// send. About one order when opened from it (`/support/create?orderId=…`), or about a payment when opened from the
/// Pay screen (`?paymentId=…`). Print, pickup and delay problems always belong to an order, so those ask which one.
/// Sending plays a short check before the screen closes.
class SupportCreateScreen extends ConsumerStatefulWidget {
  const SupportCreateScreen({super.key});

  @override
  ConsumerState<SupportCreateScreen> createState() => _SupportCreateScreenState();
}

class _SupportCreateScreenState extends ConsumerState<SupportCreateScreen> {
  final _message = TextEditingController();
  SupportTopic? _topic;
  String? _problem, _chosenOrderId, _error;
  bool _sending = false, _sent = false;
  int _shake = 0;

  @override
  void dispose() {
    _message.dispose();
    super.dispose();
  }

  Map<String, String> get _params => GoRouterState.of(context).uri.queryParameters;
  String? get _givenOrderId => _params['orderId'];
  String? get _paymentId => _givenOrderId == null ? _params['paymentId'] : null;
  bool get _isShop => ref.read(sessionProvider).role == Role.vendor;
  List<SupportTopic> get _topics => _isShop ? shopTopics : customerTopics;

  SupportTopic get _currentTopic {
    if (_topic != null) return _topic!;
    final topics = _topics;
    final initial = _paymentId != null
        ? topics.where((item) => item.category == 'payment_failed').firstOrNull
        : (_givenOrderId != null ? topics.first : null);
    return initial ?? topics.last;
  }

  bool get _asksOrder => !_isShop && _givenOrderId == null && orderLinkedCategories.contains(_currentTopic.category);

  void _fail(String message) => setState(() {
        _error = message;
        _shake++;
      });

  Future<void> _submit() async {
    final topic = _currentTopic;
    final orderId = _givenOrderId ?? (_asksOrder ? _chosenOrderId : null);
    if (_asksOrder && orderId == null) return _fail('Choose the order this is about.');
    if (_message.text.trim().length < 15) return _fail('Tell us a little more (at least 15 characters) so we can help quickly.');
    setState(() {
      _error = null;
      _sending = true;
    });
    try {
      await createSupportTicket(
        ref.read(apiClientProvider),
        ticketPayload(topic: topic, problem: _problem ?? topic.problems.first.$1, message: _message.text, orderId: orderId, paymentId: _paymentId),
      );
      ref.invalidate(supportTicketsProvider);
      if (!mounted) return;
      FocusScope.of(context).unfocus();
      setState(() => _sent = true);
      await Future<void>.delayed(Duration(milliseconds: Motion.reduced(context) ? 500 : 1100));
      if (!mounted) return;
      Toasts.success('We got your message', description: 'We will reply as soon as we can.');
      context.pop();
    } on ApiError catch (error) {
      if (mounted) _fail(error.message);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final topic = _currentTopic;
    final problem = _problem ?? topic.problems.first.$1;
    final givenOrderId = _givenOrderId;
    final paymentId = _paymentId;
    final asksOrder = _asksOrder;
    final recentOrders = asksOrder ? ref.watch(orderHistoryProvider((status: null, q: null, sort: null, page: 1, limit: 5))) : null;
    final recent = recentOrders?.value?.items ?? const <Json>[];

    if (_sent) {
      return PbScreen(title: 'Get help', children: [
        SizedBox(height: MediaQuery.sizeOf(context).height * 0.6, child: Center(child: _SentMoment())),
      ]);
    }

    return PbScreen(
      title: 'Get help',
      footer: BottomBar(children: [PbButton(size: ButtonSize.lg, label: 'Send', icon: LucideIcons.send, loading: _sending, onPressed: _submit, fullWidth: true)]),
      children: [
        if (givenOrderId != null || paymentId != null)
          PbCard(
            flat: true,
            child: Row(children: [
              IconTile(givenOrderId != null ? LucideIcons.package : LucideIcons.credit_card, tone: TileTone.brand, size: 40),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  PbText(givenOrderId != null ? 'About order' : 'About', variant: TextVariant.footnote, tone: TextTone.textSecondary),
                  givenOrderId != null
                      ? PbText(orderRef(givenOrderId), variant: TextVariant.monoStrong)
                      : const PbText('Your last payment', variant: TextVariant.bodyStrong),
                ]),
              ),
            ]),
          ),
        _FormSection(
          title: "What's it about?",
          child: PbCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
              ChipGroup(children: [
                for (final item in _topics)
                  PbChip(
                    label: item.label,
                    selected: topic.category == item.category,
                    onPressed: () => setState(() {
                      _topic = item;
                      _problem = item.problems.first.$1;
                    }),
                  ),
              ]),
              AnimatedSize(
                duration: Motion.of(context, const Duration(milliseconds: 200)),
                curve: Motion.ease,
                alignment: Alignment.topCenter,
                child: topic.category == 'vendor_behavior'
                    ? const FadeSlideIn(child: PbText('Only PrintBot sees this, not the shop.', variant: TextVariant.footnote, tone: TextTone.textSecondary))
                    : const SizedBox(width: double.infinity),
              ),
            ], 12)),
          ),
        ),
        if (asksOrder)
          FadeSlideIn(
            child: ListSection(
              header: 'Which order?',
              footer: recent.isNotEmpty ? 'Not here? Open the order from Orders and choose “Get help with this order”.' : null,
              children: [
                for (final order in recent)
                  ListRow(
                    title: asString(order['vendor_name']) ?? 'Print shop',
                    subtitle: [orderRef(order['id']), formatDateTimeOf(order['created_at'])].whereType<String>().join(' · '),
                    selected: _chosenOrderId == asString(order['id']),
                    onPressed: () => setState(() => _chosenOrderId = asString(order['id'])),
                  ),
                if (recentOrders != null && recentOrders.isLoading && !recentOrders.hasValue) const ListRow(title: 'Loading your orders…'),
                if (recentOrders != null && recentOrders.hasError && !recentOrders.hasValue)
                  ListRow(
                    title: "Couldn't load your orders",
                    subtitle: 'Tap to try again.',
                    onPressed: () => ref.invalidate(orderHistoryProvider((status: null, q: null, sort: null, page: 1, limit: 5))),
                  ),
                if (recentOrders?.value != null && recent.isEmpty) const ListRow(title: 'You have no orders yet', subtitle: 'Choose another topic above.'),
              ],
            ),
          ),
        if (topic.problems.length > 1)
          ListSection(header: 'What happened?', children: [
            for (final (value, label) in topic.problems) ListRow(title: label, selected: problem == value, onPressed: () => setState(() => _problem = value)),
          ]),
        _FormSection(
          title: 'Tell us more',
          child: Shake(
            trigger: _shake == 0 ? null : _shake,
            child: PbCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
                ListenableBuilder(
                  listenable: _message,
                  builder: (context, _) => PbTextField(
                    label: 'Tell us more',
                    hideLabel: true,
                    controller: _message,
                    maxLines: null,
                    maxLength: 2000,
                    placeholder: 'What went wrong and what would help?',
                    textCapitalization: TextCapitalization.sentences,
                    hint: '${_message.text.trim().length} of at least 15 characters',
                  ),
                ),
                if (_error != null) PbBanner(tone: BannerTone.danger, text: _error!),
              ], 12)),
            ),
          ),
        ),
      ],
    );
  }
}

/// Section title above a card, aligned with ListSection headers.
class _FormSection extends StatelessWidget {
  const _FormSection({required this.title, required this.child});
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: Semantics(header: true, child: PbText(title, variant: TextVariant.calloutStrong))),
        const SizedBox(height: 10),
        child,
      ]);
}

/// The success moment after sending: the check draws itself, then the screen closes and the toast says it again.
class _SentMoment extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    return Semantics(
      liveRegion: true,
      label: 'We got your message. We will reply as soon as we can.',
      excludeSemantics: true,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        SuccessCheck(size: 88, discColor: p.successSubtle, checkColor: p.success, haptic: false),
        const SizedBox(height: 8),
        const FadeSlideIn(delay: Duration(milliseconds: 250), child: PbText('We got your message', variant: TextVariant.title3, align: TextAlign.center)),
        const SizedBox(height: 4),
        const FadeSlideIn(
          delay: Duration(milliseconds: 320),
          child: PbText('We will reply as soon as we can.', variant: TextVariant.subhead, tone: TextTone.textSecondary, align: TextAlign.center),
        ),
      ]),
    );
  }
}
