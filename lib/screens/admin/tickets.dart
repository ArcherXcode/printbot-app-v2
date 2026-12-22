import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_error.dart';
import '../../core/api/json.dart';
import '../../ui/ui.dart';
import 'data/admin_api.dart';
import 'data/admin_format.dart';
import 'data/admin_links.dart';
import 'data/paged_query.dart';
import 'widgets/admin_rows.dart';

/// Status filter → the ticket statuses it shows (all of them for "all").
const ticketFilterStatuses = {
  'open': ['open', 'reopened', 'in_progress'],
  'waiting_user': ['waiting_user'],
  'resolved': ['resolved'],
  'all': <String>[],
};

const _categoryIcons = {
  'billing': LucideIcons.receipt_text,
  'payment_failed': LucideIcons.credit_card,
  'refund': LucideIcons.rotate_ccw,
  'print_quality': LucideIcons.printer,
  'delay': LucideIcons.clock,
  'wrong_item': LucideIcons.package,
  'otp_issue': LucideIcons.key_round,
  'account': LucideIcons.user_round,
  'vendor_behavior': LucideIcons.store,
};

/// Tile tint by priority (the pill carries the status).
TileTone priorityTone(Object? priority) => switch (priority) {
      'critical' => TileTone.danger,
      'high' => TileTone.warning,
      _ => TileTone.brand,
    };

String categoryLabel(Object? category) => sentenceCase(category);

/// Newest activity first: the last message, else the last update, else when it was opened.
List<Json> sortTickets(List<Json> tickets) {
  DateTime when(Json ticket) => parseDate(ticket['last_message_at'] ?? ticket['updated_at'] ?? ticket['created_at']) ?? DateTime.fromMillisecondsSinceEpoch(0);
  return [...tickets]..sort((a, b) => when(b).compareTo(when(a)));
}

/// Support tickets (expoPrintbotApp app/(private)/(tabs)/(admin-more)/tickets.tsx, §6): newest activity first; tap
/// opens the thread with reply and status.
class AdminTicketsScreen extends ConsumerStatefulWidget {
  const AdminTicketsScreen({super.key});

  @override
  ConsumerState<AdminTicketsScreen> createState() => _AdminTicketsScreenState();
}

class _AdminTicketsScreenState extends ConsumerState<AdminTicketsScreen> with AdminLinkTarget {
  final _scroll = ScrollController();
  // Several statuses are asked for at once, so a page can hold more rows than the page size.
  final _query = PagedQuery(pageSize: AdminApi.pageSize, hasNext: (last, _) => last.limit > 0);
  String _filter = 'open';

  @override
  String get linkPath => '/more/tickets';

  /// Overview links here with `status=open`.
  @override
  void applyLink(Map<String, String> params) {
    if (params['status'] == 'open') _filter = 'open';
    _reload();
  }

  @override
  void initState() {
    super.initState();
    listenForLinks();
    _reload();
    attachLoadMore(_scroll, _query.loadMore);
    _query.addListener(() => loadMoreIfShort(_scroll, _query.loadMore));
    ref.listenManual(adminRevisionProvider, (_, _) => _query.refresh());
  }

  @override
  void dispose() {
    _scroll.dispose();
    _query.dispose();
    super.dispose();
  }

  void _reload() {
    final api = ref.read(adminApiProvider);
    final statuses = ticketFilterStatuses[_filter]!;
    _query.setQuery(_filter, (page, limit) => api.ticketsIn(statuses, page, limit));
  }

  @override
  Widget build(BuildContext context) {
    // The list is filtered by status, so the count comes from the dashboard.
    final dashboard = ref.watch(adminDashboardProvider).value;
    final openCount = toFiniteNumber(asJson(dashboard?['attention'])['open_tickets']);
    final hero = BrandHero(
      icon: LucideIcons.life_buoy,
      eyebrow: 'People',
      title: 'Support tickets',
      subtitle: openCount == null ? null : (openCount > 0 ? '${pluralize(openCount, 'open ticket')} to answer.' : 'No open tickets.'),
    );
    return ListenableBuilder(
      listenable: _query,
      builder: (context, _) {
        final tickets = sortTickets(_query.items);
        return PbScreen(
          // The filter tabs sit under the header, not across its edge.
          brandOverlap: false,
          navBar: NavBarStyle.brand,
          title: 'Support tickets',
          brandHeader: hero,
          controller: _scroll,
          gap: 12,
          onRefresh: _query.refresh,
          children: [
            SegmentBar<String>(
              semanticLabel: 'Ticket status',
              segments: const [Segment('open', 'Open'), Segment('waiting_user', 'Waiting'), Segment('resolved', 'Resolved'), Segment('all', 'All')],
              value: _filter,
              onChanged: (next) => setState(() {
                _filter = next;
                _reload();
              }),
            ),
            SmoothSwitcher(child: _body(tickets)),
            ListFooter(loading: _query.isFetchingNextPage),
          ],
        );
      },
    );
  }

  Widget _body(List<Json> tickets) {
    if (_query.isLoading) return const SkeletonRows(key: ValueKey('loading'), count: 6, withLeading: true);
    if (tickets.isEmpty) {
      if (_query.isError) {
        return EmptyState(
          key: const ValueKey('error'),
          tone: TileTone.danger,
          title: "Couldn't load tickets.",
          message: asApiError(_query.error!).message,
          actionLabel: 'Try again',
          onAction: _query.refresh,
        );
      }
      final open = _filter == 'open';
      return EmptyState(
        key: ValueKey('empty-$_filter'),
        icon: open ? LucideIcons.life_buoy : LucideIcons.inbox,
        tone: open ? TileTone.success : TileTone.brand,
        title: open ? 'No open tickets.' : 'No tickets here.',
      );
    }
    return ListSection(key: const ValueKey('list'), children: [
      for (var index = 0; index < tickets.length; index++)
        StaggeredIn(key: ValueKey(tickets[index]['id']), index: index, child: _TicketRow(ticket: tickets[index], separator: index < tickets.length - 1)),
    ]);
  }
}

class _TicketRow extends StatelessWidget {
  const _TicketRow({required this.ticket, required this.separator});
  final Json ticket;
  final bool separator;

  @override
  Widget build(BuildContext context) {
    final badge = ticketBadge(ticket['status']);
    final priority = asString(ticket['priority']);
    final orderId = asString(ticket['order_id']);
    final subject = asString(ticket['subject']);
    return ListRow(
      icon: _categoryIcons['${ticket['category']}'] ?? LucideIcons.message_square,
      iconTone: priorityTone(priority),
      title: subject ?? categoryLabel(ticket['category']),
      subtitle: [
        categoryLabel(ticket['category']),
        if (orderId != null) orderRef(orderId),
        if (priority == 'high' || priority == 'critical') '$priority priority',
      ].where((part) => part.isNotEmpty).join(' · '),
      detail: formatAdminShort(ticket['last_message_at'] ?? ticket['updated_at'] ?? ticket['created_at']),
      trailing: Pill(label: badge.label, tone: badge.tone),
      chevron: true,
      separator: separator,
      onPressed: () => AdminNav.openTicket(context, '${ticket['id']}'),
    );
  }
}
