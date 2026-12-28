import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/json.dart';
import '../../core/auth/jwt.dart';
import '../../core/auth/session.dart';
import '../../core/format.dart';
import '../../core/theme/tokens.dart';
import '../../features/chat/chat_availability.dart';
import '../../features/chat/chat_labels.dart';
import '../../features/offline/offline.dart';
import '../../features/orders/common.dart';
import '../../features/device/contact.dart';
import '../../ui/ui.dart';
import 'chat.dart' show ActiveChatCard;
import 'orders/order_format.dart';
import 'support/tickets.dart';

/// Help and support (expoPrintbotApp app/(private)/(support)/support.tsx): a cobalt hero (with how many conversations
/// wait for you) → "Get help" overlapping it → your conversations with PrintBot → how to write to us. Shops also see,
/// first, what their customers asked about an order.
class SupportScreen extends ConsumerStatefulWidget {
  const SupportScreen({super.key});

  @override
  ConsumerState<SupportScreen> createState() => _SupportScreenState();
}

class _SupportScreenState extends ConsumerState<SupportScreen> with ReloadOnResume {
  @override
  void initState() {
    super.initState();
    // "Chat with us" shows only when the server has a chat; its status line is at most a minute old.
    ref.read(chatAvailabilityProvider.notifier).check(maxAge: const Duration(minutes: 1)).ignore();
  }

  @override
  void reloadOnResume() {
    ref.invalidate(supportTicketsProvider);
    ref.invalidate(chatOverviewProvider);
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider);
    final isShop = session.role == Role.vendor;
    // The hours support keeps in the cPanel, when the chat is on; the usual ones otherwise.
    final hours = summarizeHours(ref.watch(chatAvailabilityProvider.select((state) => state.config?.hours)) ?? const []);
    final chatOn = ref.watch(chatAvailabilityProvider.select((state) => state.available)) && canChat(session.role);
    final TicketViewer viewer = (userId: session.userId, role: session.role);
    final query = ref.watch(supportTicketsProvider);
    final tickets = query.value?.items ?? const <Json>[];
    final own = tickets.where((ticket) => isOwnTicket(ticket, viewer)).toList();
    final fromCustomers = tickets.where((ticket) => !isOwnTicket(ticket, viewer)).toList();
    final waiting = tickets.where((ticket) => needsMyReply(ticket, viewer)).length;
    void open(Json ticket) => context.push('/support/ticket/${ticket['id']}');
    Future<void> email() async {
      if (!await sendEmail(supportEmail) && context.mounted) notify(context, 'No email app found', 'Write to $supportEmail.');
    }

    Future<void> video() async {
      if (!await openHowToVideo(forShops: isShop) && context.mounted) notify(context, "Can't open the video", 'Watch it at www.printbot.cloud/videos.');
    }

    final Widget list;
    if (query.isLoading && !query.hasValue) {
      list = const SkeletonRows(key: ValueKey('loading'), count: 3, withLeading: true);
    } else if (query.hasError && !query.hasValue) {
      list = isAccessLimited(query.error)
          ? const PbBanner(key: ValueKey('limited'), inset: true, text: "Support conversations aren't available for this account in the app yet.")
          : EmptyState(
              key: const ValueKey('error'),
              tone: TileTone.danger,
              title: "Couldn't load your conversations.",
              message: 'Check your connection and try again.',
              actionLabel: 'Try again',
              onAction: () => ref.invalidate(supportTicketsProvider),
            );
    } else {
      list = Column(key: const ValueKey('list'), crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
        if (fromCustomers.isNotEmpty)
          _TicketList(title: 'From your customers', tickets: fromCustomers, viewer: viewer, onOpen: open, footer: 'Questions about orders at your shop. Open one to answer it.'),
        if (own.isNotEmpty)
          _TicketList(title: 'Your conversations', tickets: own, viewer: viewer, onOpen: open, footer: 'We reply as soon as we can. You get a notification.${chatOn ? ' If a request isn’t solved in an hour, open it to chat with us.' : ''}')
        else
          EmptyState(
            icon: LucideIcons.messages_square,
            title: 'No conversations yet.',
            message: isShop ? 'Questions you send to PrintBot show up here.' : 'Your conversations with PrintBot support show up here.',
          ),
      ], 24));
    }

    return PbScreen(
      navBar: NavBarStyle.brand,
      title: 'Help and support',
      onRefresh: () {
        ref.invalidate(chatOverviewProvider);
        return ref.refresh(supportTicketsProvider.future).then((_) {}, onError: (_) {});
      },
      brandHeader: BrandHero(
        icon: LucideIcons.life_buoy,
        eyebrow: 'PrintBot support',
        title: 'Help and support',
        subtitle: isShop ? "Customers' questions and PrintBot's help." : 'Start a conversation, or check on one.',
        children: [
          if (waiting > 0) BrandChipRow(children: [BrandChip(icon: LucideIcons.message_circle, label: '${pluralize(waiting, 'conversation')} waiting for you')]),
        ],
      ),
      children: [
        _GetHelpCard(isShop: isShop, onPressed: () => context.push('/support/create')),
        offlineNotice(ref, const [supportTicketsSlot], note: 'New requests and replies need the internet.'),
        // The chat that is open, if any (a new one starts from a support request).
        if (chatOn) const ActiveChatCard(),
        SmoothSwitcher(child: list),
        ListSection(children: [
          ListRow(
            icon: LucideIcons.circle_play,
            iconTone: TileTone.brand,
            title: isShop ? 'Watch how to run your shop' : 'Watch how to print',
            subtitle: 'A short video with every step',
            onPressed: video,
          ),
        ]),
        ListSection(header: 'Email us', footer: hours == null ? supportHours : '$hours IST, except national holidays', children: [
          ListRow(icon: LucideIcons.mail, iconTone: TileTone.brand, title: supportEmail, onPressed: email, chevron: false, tint: true, semanticLabel: 'Email $supportEmail'),
        ]),
      ],
    );
  }
}

class _TicketList extends StatelessWidget {
  const _TicketList({required this.title, required this.footer, required this.tickets, required this.viewer, required this.onOpen});
  final String title, footer;
  final List<Json> tickets;
  final TicketViewer viewer;
  final ValueChanged<Json> onOpen;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
        Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: Semantics(header: true, child: PbText(title, variant: TextVariant.calloutStrong))),
        for (var i = 0; i < tickets.length; i++)
          StaggeredIn(key: ValueKey(tickets[i]['id']), index: i, child: _TicketCard(ticket: tickets[i], viewer: viewer, onPressed: () => onOpen(tickets[i]))),
        Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: PbText(footer, variant: TextVariant.footnote, tone: TextTone.textTertiary)),
      ], 12));
}

/// The way to start a conversation: a raised card with a brand tile.
class _GetHelpCard extends StatelessWidget {
  const _GetHelpCard({required this.isShop, required this.onPressed});
  final bool isShop;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        PbCard(
          onPressed: onPressed,
          semanticLabel: 'Get help',
          child: Row(children: [
            const IconTile(LucideIcons.message_circle_plus, tone: TileTone.brand, size: 44, iconSize: 22),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const PbText('Get help', variant: TextVariant.headline),
                PbText(
                  isShop ? "Payouts, fees, your shop's details or anything else." : 'Payments, refunds, pickup codes, your account or anything else.',
                  variant: TextVariant.subhead,
                  tone: TextTone.textSecondary,
                ),
              ]),
            ),
            const SizedBox(width: 12),
            const RowChevron(),
          ]),
        ),
        if (!isShop) ...[
          const SizedBox(height: 8),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16),
            child: PbText('For a problem with an order, open the order and choose “Get help with this order”.', variant: TextVariant.footnote, tone: TextTone.textTertiary),
          ),
        ],
      ]);
}

/// A conversation: topic tile · subject + status pill · latest message · who asked, the order and time. Opens it.
class _TicketCard extends StatelessWidget {
  const _TicketCard({required this.ticket, required this.viewer, required this.onPressed});
  final Json ticket;
  final TicketViewer viewer;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final own = isOwnTicket(ticket, viewer);
    final status = ticketStatusFor(ticket['status'], own);
    final subject = asString(ticket['subject']) ?? 'Support request';
    final lastMessage = lastMessageLine(ticket);
    final time = relativeTime(ticket['last_message_at'] ?? ticket['updated_at'] ?? ticket['created_at']);
    final customer = asString(ticket['customer_name'])?.trim();
    final orderId = asString(ticket['order_id']);
    final meta = [
      if (!own && customer != null && customer.isNotEmpty) customer,
      if (orderId != null) 'Order ${orderRef(orderId)}',
      if (time.isNotEmpty) time,
    ].join(' · ');
    return PbCard(
      onPressed: onPressed,
      semanticLabel: [subject, status.label, lastMessage, if (meta.isNotEmpty) meta].whereType<String>().join('. '),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        IconTile(ticketCategoryIcon(ticket['category']), tone: TileTone.brand, size: 40),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: spaced([
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: PbText(subject, variant: TextVariant.bodyStrong, maxLines: 2)),
              const SizedBox(width: 10),
              Pill(label: status.label, tone: status.tone),
            ]),
            if (lastMessage != null) PbText(lastMessage, variant: TextVariant.subhead, tone: TextTone.textSecondary, maxLines: 3),
            if (meta.isNotEmpty) PbText(meta, variant: TextVariant.footnote, tone: TextTone.textTertiary, tabular: true),
          ], 4)),
        ),
      ]),
    );
  }
}
