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
import '../../features/orders/common.dart';
import '../../ui/ui.dart';
import '../../features/chat/chat_availability.dart';
import 'chat.dart' show TicketChatCard;
import 'orders/order_format.dart';
import 'support/tickets.dart';

/// A support conversation (expoPrintbotApp app/(private)/(support)/ticket/[id].tsx), for the person who asked (a
/// customer or a shop) and for the shop helping with a customer's question about its order: a cobalt hero with the
/// status, the order it's about, the messages (yours on the right, status changes as a small line) and a reply box
/// that rises with the keyboard. A customer can open a resolved or closed conversation again. Checks for new messages
/// every 15 s while open.
class SupportTicketScreen extends ConsumerStatefulWidget {
  const SupportTicketScreen({super.key, required this.ticketId});
  final String ticketId;

  @override
  ConsumerState<SupportTicketScreen> createState() => _SupportTicketScreenState();
}

class _SupportTicketScreenState extends ConsumerState<SupportTicketScreen> with ReloadOnResume {
  final _scroll = ScrollController();
  final _message = TextEditingController();
  Timer? _poll;
  String? _error;
  bool _sending = false, _changing = false;
  int _lastCount = 0, _shake = 0;

  @override
  void initState() {
    super.initState();
    // Office hours as they are now, for the chat an unsolved request offers.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && canChat(ref.read(sessionProvider).role)) unawaited(ref.read(chatAvailabilityProvider.notifier).check(maxAge: const Duration(minutes: 1)));
    });
    _poll = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted && screenIsLive(context)) _reload();
    });
  }

  @override
  void reloadOnResume() => _reload();

  void _reload() {
    ref.invalidate(supportTicketProvider(widget.ticketId));
    ref.invalidate(ticketChatProvider(widget.ticketId));
  }

  @override
  void dispose() {
    _poll?.cancel();
    _scroll.dispose();
    _message.dispose();
    super.dispose();
  }

  /// Follow new messages, also your own. Opening the conversation starts at the top, with what it's about.
  void _followNewMessages(int count) {
    if (_lastCount > 0 && count > _lastCount) {
      Future.delayed(const Duration(milliseconds: 100), () {
        if (!mounted || !_scroll.hasClients) return;
        _scroll.animateTo(_scroll.position.maxScrollExtent, duration: Motion.of(context, const Duration(milliseconds: 300)), curve: Motion.ease);
      });
    }
    _lastCount = count;
  }

  Future<void> _send() async {
    final text = _message.text.trim();
    if (text.isEmpty) return;
    setState(() {
      _error = null;
      _sending = true;
    });
    try {
      await replySupportTicket(ref.read(apiClientProvider), widget.ticketId, text);
      Haptics.success();
      _message.clear();
      ref.invalidate(supportTicketsProvider);
      ref.invalidate(supportTicketProvider(widget.ticketId));
    } on ApiError catch (error) {
      if (mounted) {
        setState(() {
          _error = error.message;
          _shake++;
        });
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _changeStatus(String next, String done) async {
    setState(() => _changing = true);
    try {
      await updateSupportTicketStatus(ref.read(apiClientProvider), widget.ticketId, next);
      Toasts.success(done);
      ref.invalidate(supportTicketsProvider);
      // A solved request's chat ends with it.
      ref.invalidate(chatOverviewProvider);
      ref.invalidate(supportTicketProvider(widget.ticketId));
    } on ApiError catch (error) {
      Toasts.error("Couldn't change this conversation", description: error.message);
    } finally {
      if (mounted) setState(() => _changing = false);
    }
  }

  void _openOrder(String orderId, Role? role) {
    if (role == Role.vendor) {
      context.push('/vendor-order/$orderId');
    } else {
      // From above the tabs: back to the Orders tab, with the order opened over its list.
      context.go('/orders/$orderId');
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider);
    final role = session.role;
    final TicketViewer viewer = (userId: session.userId, role: role);
    final query = ref.watch(supportTicketProvider(widget.ticketId));
    final ticket = query.value;
    final own = ticket != null ? isOwnTicket(ticket, viewer) : true;
    final status = ticket != null ? ticketStatusFor(ticket['status'], own) : null;
    final messages = asJsonList(ticket?['messages']);
    final finished = ticket?['status'] == 'resolved' || ticket?['status'] == 'closed';
    // The API lets customers open a finished conversation again; a shop starts a new one.
    final canReopen = finished && role != Role.vendor;
    final customer = asString(ticket?['customer_name'])?.trim();
    final subject = asString(ticket?['subject']);
    _followNewMessages(messages.length);

    final Widget body;
    if (ticket == null && query.isLoading) {
      body = const SkeletonRows(key: ValueKey('loading'), count: 4, withLeading: true);
    } else if (ticket == null) {
      body = EmptyState(
        key: const ValueKey('error'),
        card: true,
        tone: TileTone.danger,
        icon: LucideIcons.life_buoy,
        title: "Couldn't load this conversation.",
        message: query.error != null ? asApiError(query.error!).message : 'Check your connection and try again.',
        actionLabel: 'Try again',
        onAction: () => ref.invalidate(supportTicketProvider(widget.ticketId)),
      );
    } else {
      final orderId = asString(ticket['order_id']);
      body = Column(key: const ValueKey('ticket'), crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
        if (orderId != null)
          ListSection(children: [
            ListRow(icon: LucideIcons.receipt_text, iconTone: TileTone.brand, title: 'Order', value: orderRef(orderId), monoValue: true, onPressed: () => _openOrder(orderId, role)),
          ]),
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
          for (final entry in messages) _MessageView(key: ValueKey(entry['id']), entry: entry, ticket: ticket, viewer: viewer),
        ], 10)),
        // Raised an hour ago and still not solved: the chat (or from when, before that).
        if (own && !finished && canChat(role)) TicketChatCard(ticketId: widget.ticketId),
        if (!own && !finished)
          Padding(
            padding: context.gutter,
            child: PbButton(label: 'Mark as resolved', variant: ButtonVariant.secondary, loading: _changing, onPressed: () => _changeStatus('resolved', 'Marked as resolved')),
          ),
      ], 24));
    }

    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    Widget? footer;
    if (ticket != null && finished && own) {
      footer = BottomBar(
        hint: ticket['status'] == 'closed' ? 'This conversation is closed.' : 'This was marked as resolved.',
        children: [
          canReopen
              ? PbButton(size: ButtonSize.lg, label: 'I still need help', loading: _changing, onPressed: () => _changeStatus('reopened', 'Conversation open again'), fullWidth: true)
              : PbButton(size: ButtonSize.lg, label: 'Ask something else', onPressed: () => context.push('/support/create'), fullWidth: true),
        ],
      );
    } else if (ticket != null && !finished) {
      footer = Padding(
        // The reply box rises with the keyboard.
        padding: EdgeInsets.only(bottom: keyboard),
        child: BottomBar(
          insetBottom: keyboard == 0,
          children: [
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
              if (_error != null) ...[PbBanner(tone: BannerTone.danger, text: _error!), const SizedBox(height: 8)],
              Shake(
                trigger: _shake == 0 ? null : _shake,
                child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Expanded(child: GrowingTextField(controller: _message, placeholder: own ? 'Write a message' : 'Reply to the customer', semanticLabel: own ? 'Message' : 'Reply to the customer')),
                  const SizedBox(width: 8),
                  ListenableBuilder(
                    listenable: _message,
                    builder: (context, _) => PbButton(label: 'Send', loading: _sending, onPressed: _message.text.trim().isEmpty ? null : _send),
                  ),
                ]),
              ),
            ]),
          ],
        ),
      );
    }

    return PbScreen(
      navBar: NavBarStyle.brand,
      title: subject ?? 'Conversation',
      controller: _scroll,
      footer: footer,
      brandHeader: BrandHero(
        icon: LucideIcons.life_buoy,
        eyebrow: ticket != null && !own ? 'Question from ${customer == null || customer.isEmpty ? 'a customer' : customer}' : 'PrintBot support',
        title: ticket != null ? (subject ?? 'Support request') : 'Conversation',
        children: [
          if (status != null)
            AnimatedSwitcher(
              duration: Motion.of(context, const Duration(milliseconds: 200)),
              layoutBuilder: (current, previous) => Stack(alignment: Alignment.topLeft, children: [...previous, ?current]),
              child: BrandChipRow(key: ValueKey(status.label), children: [BrandChip(label: status.label, semanticLabel: 'Status: ${status.label}')]),
            ),
        ],
      ),
      children: [SmoothSwitcher(child: body)],
    );
  }
}

/// A message bubble (yours on the right in the brand tint, theirs on the left on a raised card), or a status change
/// as a small centred line. New ones fade in.
class _MessageView extends StatelessWidget {
  const _MessageView({super.key, required this.entry, required this.ticket, required this.viewer});
  final Json entry, ticket;
  final TicketViewer viewer;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final sender = senderOf(entry, ticket, viewer);
    final time = formatDateTimeOf(entry['created_at']);
    final text = asString(entry['message']) ?? '';
    final change = statusChangeOf(text);
    if (change != null) {
      return FadeSlideIn(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: PbText(
            '${statusChangeSentence(sender.name, change.status)}${change.note.isNotEmpty ? ': ${change.note}' : ''}${time != null ? ' · $time' : ''}',
            variant: TextVariant.footnote,
            tone: TextTone.textTertiary,
            align: TextAlign.center,
          ),
        ),
      );
    }
    final mine = sender.mine;
    return FadeSlideIn(
      child: Semantics(
        container: true,
        label: '${sender.name}: $text. ${time ?? ''}',
        child: Container(
          margin: EdgeInsets.only(left: mine ? 48 : 16, right: mine ? 16 : 48),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: mine ? p.accentSubtle : p.surface,
            borderRadius: BorderRadius.only(
              topLeft: Radius.circular(context.radii.card),
              topRight: Radius.circular(context.radii.card),
              bottomLeft: Radius.circular(mine ? context.radii.card : 6),
              bottomRight: Radius.circular(mine ? 6 : context.radii.card),
            ),
            boxShadow: mine ? null : Depth.raisedShadow(context),
            border: mine ? null : Depth.raisedBorder(context),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            ExcludeSemantics(
              // The time moves under the name when large text leaves no room beside it.
              child: Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, spacing: 8, children: [
                PbText(sender.name, variant: TextVariant.footnoteStrong, tone: mine ? TextTone.accentText : TextTone.textSecondary),
                PbText(time ?? '', variant: TextVariant.caption, tone: TextTone.textTertiary, tabular: true),
              ]),
            ),
            const SizedBox(height: 4),
            ExcludeSemantics(child: SelectionArea(child: PbText(text))),
          ]),
        ),
      ),
    );
  }
}
