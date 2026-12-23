import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_error.dart';
import '../../core/api/json.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/tokens.dart';
import '../../ui/ui.dart';
import 'data/admin_api.dart';
import 'data/admin_format.dart';
import 'data/admin_links.dart';
import 'widgets/admin_rows.dart';

const ticketStatusActions = {
  'in_progress': 'Mark in progress',
  'waiting_user': 'Waiting for customer',
  'resolved': 'Mark resolved',
  'closed': 'Close ticket',
  'reopened': 'Reopen ticket',
};

/// What each status can change to; the API refuses anything else (STATUS_TRANSITIONS in its support.constants.ts).
const nextTicketStatuses = {
  'open': ['in_progress', 'waiting_user', 'resolved', 'closed'],
  'in_progress': ['waiting_user', 'resolved', 'closed'],
  'waiting_user': ['in_progress', 'resolved', 'closed'],
  'resolved': ['reopened', 'closed'],
  'closed': ['reopened'],
  'reopened': ['in_progress', 'waiting_user', 'resolved', 'closed'],
};

/// A status change is stored as a message, "[status:resolved] note".
({String label, String note})? ticketStatusChange(String message) {
  final match = RegExp(r'^\[status:([a-z_]+)\]\s*([\s\S]*)$').firstMatch(message);
  return match == null ? null : (label: ticketBadge(match[1]).label, note: match[2]!.trim());
}

String ticketSenderLabel(Object? type) => switch (type) {
      'admin' => 'PrintBot support',
      'vendor' => 'Shop',
      'system' => 'System',
      _ => 'Customer',
    };

/// Support ticket thread (expoPrintbotApp app/(private)/admin-ticket/[id].tsx, §6): facts, the order, the
/// conversation, a reply box above the keyboard and the status (chip on the hero → the allowed next statuses).
class AdminTicketScreen extends ConsumerStatefulWidget {
  const AdminTicketScreen({super.key, required this.ticketId});
  final String ticketId;

  @override
  ConsumerState<AdminTicketScreen> createState() => _AdminTicketScreenState();
}

class _AdminTicketScreenState extends ConsumerState<AdminTicketScreen> {
  final _message = TextEditingController();
  final _scroll = ScrollController();
  final _heroKey = GlobalKey();
  bool _titleAway = false;
  bool _sending = false;
  String? _error;
  int _shake = 0;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    _message.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    final box = _heroKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final away = _scroll.offset > box.size.height * 0.6;
    if (away != _titleAway) setState(() => _titleAway = away);
  }

  Future<void> _send() async {
    final text = _message.text.trim();
    if (text.isEmpty) return;
    setState(() {
      _error = null;
      _sending = true;
    });
    try {
      await adminMutation(ref, (api) => api.replyTicket(widget.ticketId, text));
      if (!mounted) return;
      Haptics.success();
      _message.clear();
      // Bring the new message into view once it has loaded.
      Future<void>.delayed(const Duration(milliseconds: 600), () {
        if (mounted && _scroll.hasClients) {
          _scroll.animateTo(_scroll.position.maxScrollExtent, duration: Motion.of(context, const Duration(milliseconds: 300)), curve: Motion.ease);
        }
      });
    } catch (cause) {
      if (mounted) {
        setState(() {
          _error = asApiError(cause).message;
          _shake++;
        });
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _changeStatus(Json ticket) {
    final current = '${ticket['status']}';
    showActionSheet(
      context,
      title: 'Ticket status',
      options: [
        for (final next in nextTicketStatuses[current] ?? const <String>[])
          SheetOption(ticketStatusActions[next]!, destructive: next == 'closed', () async {
            try {
              await adminMutation(ref, (api) => api.setTicketStatus(widget.ticketId, next));
              Toasts.success('Ticket ${ticketBadge(next).label.toLowerCase()}');
            } catch (cause) {
              Toasts.error("Couldn't change the status", description: asApiError(cause).message);
            }
          }),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final query = ref.watch(adminTicketProvider(widget.ticketId));
    final ticket = query.value;
    final badge = ticketBadge(ticket?['status']);
    final subject = asString(ticket?['subject']);
    final customer = asString(ticket?['customer_name']);
    final priority = asString(ticket?['priority']);
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;

    final hero = BrandHero(
      leading: const IconTile(LucideIcons.life_buoy, tone: TileTone.onBrand, size: 52, iconSize: 26),
      eyebrow: customer != null ? 'Support · $customer' : 'Support',
      title: ticket != null ? (subject ?? 'Support request') : 'Ticket',
      children: [
        if (ticket != null)
          BrandChipRow(children: [
            AnimatedSwitcher(
              duration: Motion.of(context, const Duration(milliseconds: 200)),
              child: BrandChip(
                key: ValueKey(badge.label),
                label: badge.label,
                trailingIcon: LucideIcons.chevron_down,
                semanticLabel: 'Status: ${badge.label}. Change',
                onPressed: () => _changeStatus(ticket),
              ),
            ),
            if (priority == 'high' || priority == 'critical') BrandChip(icon: LucideIcons.triangle_exclamation_point, label: '${sentenceCase(priority)} priority'),
          ]),
      ],
    );

    final Widget body;
    if (query.firstLoad) {
      body = const SkeletonRows(key: ValueKey('loading'), count: 4, withLeading: true);
    } else if (query.failed || ticket == null) {
      body = EmptyState(
        key: const ValueKey('error'),
        card: true,
        tone: TileTone.danger,
        icon: LucideIcons.life_buoy,
        title: "Couldn't load this ticket.",
        message: query.error != null ? asApiError(query.error!).message : null,
        actionLabel: 'Try again',
        onAction: () => ref.invalidate(adminTicketProvider(widget.ticketId)),
      );
    } else {
      body = KeyedSubtree(key: const ValueKey('content'), child: _TicketContent(ticket: ticket));
    }

    final scroll = SingleChildScrollView(
      controller: _scroll,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        KeyedSubtree(key: _heroKey, child: hero),
        // The first card overlaps the hero (the space it leaves at the end is the 24 pt bottom padding).
        Transform.translate(
          offset: const Offset(0, -brandOverlap),
          child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 720), child: SmoothSwitcher(child: body))),
        ),
      ]),
    );

    final open = ticket != null && ticket['status'] != 'closed';
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: brandStatusBar(context),
      child: Scaffold(
        backgroundColor: p.canvas,
        resizeToAvoidBottomInset: true,
        appBar: PbNavBar(title: _titleAway ? (subject ?? 'Ticket') : '', brand: true),
        body: Column(children: [
          Expanded(child: scroll),
          AnimatedSize(
            duration: Motion.of(context, const Duration(milliseconds: 200)),
            curve: Motion.ease,
            alignment: Alignment.bottomCenter,
            child: open
                ? BottomBar(
                    insetBottom: !keyboardOpen,
                    children: [
                      Shake(
                        trigger: _shake,
                        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
                          if (_error != null) ...[PbBanner(tone: BannerTone.danger, text: _error!), const SizedBox(height: 8)],
                          Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                            Expanded(child: GrowingTextField(controller: _message, placeholder: 'Reply to the customer', semanticLabel: 'Reply', onChanged: (_) => setState(() {}))),
                            const SizedBox(width: 8),
                            PbButton(label: 'Send', loading: _sending, onPressed: _message.text.trim().isEmpty ? null : _send),
                          ]),
                        ]),
                      ),
                    ],
                  )
                : const SizedBox(width: double.infinity),
          ),
        ]),
      ),
    );
  }
}

class _TicketContent extends StatelessWidget {
  const _TicketContent({required this.ticket});
  final Json ticket;

  @override
  Widget build(BuildContext context) {
    final orderId = asString(ticket['order_id']);
    final thread = ticket['messages'] is List
        ? asJsonList(ticket['messages'])
        : [
            for (final reply in asJsonList(ticket['replies'])) {'id': reply['id'], 'sender_type': 'admin', 'message_type': 'text', 'message': reply['message'], 'created_at': reply['created_at']},
          ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
      AdminFactsCard(facts: [
        HeaderFact('Category', sentenceCase(ticket['category'])),
        HeaderFact('Priority', sentenceCase(ticket['priority'])),
        HeaderFact('Opened', formatAdminDateTime(ticket['created_at']) ?? ''),
      ]),
      if (orderId != null)
        ListSection(children: [
          ListRow(icon: LucideIcons.receipt_text, iconTone: TileTone.brand, title: 'Order', value: orderRef(orderId), monoValue: true, onPressed: () => AdminNav.openOrder(context, orderId)),
        ]),
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const SectionTitle('Conversation'),
        ...spaced([
          for (var i = 0; i < thread.length; i++) StaggeredIn(key: ValueKey(thread[i]['id'] ?? i), index: i, child: _Message(entry: thread[i])),
        ], 10),
      ]),
    ], 24));
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.entry});
  final Json entry;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    // Staff replies sit on the right on brand-subtle; the customer's (and shop / system) messages are white cards on the left.
    final staff = entry['sender_type'] == 'admin';
    final message = '${entry['message'] ?? ''}';
    final change = entry['message_type'] == 'status_change' ? ticketStatusChange(message) : null;
    final time = formatAdminDateTime(entry['created_at']) ?? '';
    if (change != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: PbText(
          '${ticketSenderLabel(entry['sender_type'])} set this to ${change.label}${change.note.isNotEmpty ? ': ${change.note}' : ''} · $time',
          variant: TextVariant.footnote,
          tone: TextTone.textTertiary,
          align: TextAlign.center,
        ),
      );
    }
    final radius = Radius.circular(context.radii.card);
    return Container(
      margin: staff ? const EdgeInsets.only(left: 48, right: 16) : const EdgeInsets.only(left: 16, right: 48),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: staff ? p.accentSubtle : p.surface,
        borderRadius: BorderRadius.only(
          topLeft: radius,
          topRight: radius,
          bottomLeft: staff ? radius : const Radius.circular(6),
          bottomRight: staff ? const Radius.circular(6) : radius,
        ),
        boxShadow: staff ? null : Depth.raisedShadow(context),
        border: staff ? null : Depth.raisedBorder(context),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
          Expanded(child: PbText(ticketSenderLabel(entry['sender_type']), variant: TextVariant.footnoteStrong, tone: staff ? TextTone.accentText : TextTone.textSecondary)),
          const SizedBox(width: 8),
          PbText(time, variant: TextVariant.caption, tone: TextTone.textTertiary, tabular: true),
        ]),
        const SizedBox(height: 4),
        SelectableText(message, style: PbText.styleOf(context, TextVariant.body), textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.8)),
      ]),
    );
  }
}
