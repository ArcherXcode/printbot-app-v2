import 'dart:async';

import 'package:flutter/material.dart';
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
import 'data/paged_query.dart';
import 'widgets/admin_rows.dart';
import '../../features/orders/notifications_bell.dart';

/// Status filter → the API's status list.
const orderStatusFilters = {
  'all': null,
  'active': 'PAID,ACCEPTED,PRINTING,READY',
  'collected': 'COMPLETED',
  // Ready but not picked up within the pickup window: closed, the shop is paid.
  'uncollected': 'UNCOLLECTED',
  'cancelled': 'REFUND_PENDING,REFUNDED,EXPIRED',
};
const _statusLabels = {'all': 'All', 'active': 'Active', 'collected': 'Collected', 'uncollected': 'Not collected', 'cancelled': 'Cancelled'};

/// The segmented control holds the common four; "Not collected" lives in the filter sheet.
const _statusSegments = ['all', 'active', 'collected', 'cancelled'];
const _periods = [('any', 'Any time'), ('today', 'Today'), ('7d', 'Last 7 days'), ('30d', 'Last 30 days')];

/// Start of the period ("today" = local midnight, "7d" = six days before it) as the API's ISO date, or null.
String? periodStart(String period, [DateTime? now]) {
  if (period == 'any') return null;
  final today = now ?? DateTime.now();
  var start = DateTime(today.year, today.month, today.day);
  if (period == '7d') start = DateTime(start.year, start.month, start.day - 6);
  if (period == '30d') start = DateTime(start.year, start.month, start.day - 29);
  return start.toUtc().toIso8601String();
}

/// The filters the screen and its filter sheet share.
class _OrderFilters extends ChangeNotifier {
  String status = 'all';
  String period = 'any';
  String? vendorId, vendorName, userId, userName;
  bool overdue = false, held = false;

  void update(VoidCallback change) {
    change();
    notifyListeners();
  }

  /// What's on beyond the four status segments ("Last 7 days · Sharma Xerox").
  List<String> get active => [
        if (status == 'uncollected') _statusLabels['uncollected']!,
        if (period != 'any') _periods.firstWhere((option) => option.$1 == period).$2,
        if (overdue) 'Past deadline',
        if (held) 'Kept out of payouts',
        if (vendorId != null) vendorName ?? 'One shop',
        if (userId != null) userName ?? 'One customer',
      ];
}

/// Admin Orders (expoPrintbotApp app/(private)/(tabs)/(all-orders)/all-orders.tsx, §6), laid out like Overview: a
/// brand header (orders today, how many are past their deadline, search by ref, filters) → status segments on a card
/// overlapping it → the orders. Period, shop, customer, past-deadline and kept-out-of-payouts filters.
class AdminOrdersScreen extends ConsumerStatefulWidget {
  const AdminOrdersScreen({super.key});

  @override
  ConsumerState<AdminOrdersScreen> createState() => _AdminOrdersScreenState();
}

class _AdminOrdersScreenState extends ConsumerState<AdminOrdersScreen> with AdminLinkTarget {
  final _search = TextEditingController();
  final _scroll = ScrollController();
  final _query = PagedQuery(pageSize: AdminApi.pageSize);
  final _filters = _OrderFilters();
  String _q = '';
  Timer? _debounce;

  @override
  String get linkPath => '/all-orders';

  /// A link to late or held orders, or to one shop's or customer's, starts clean: a filter left on would hide some.
  @override
  void applyLink(Map<String, String> params) {
    String? param(String key) => params[key] != null && params[key]!.isNotEmpty ? params[key] : null;
    _filters
      ..status = orderStatusFilters.containsKey(params['filter']) ? params['filter']! : 'all'
      ..period = 'any'
      ..vendorId = param('vendor_id')
      ..vendorName = param('vendor_name')
      ..userId = param('user_id')
      ..userName = param('user_name')
      ..overdue = params['overdue'] == 'true'
      ..held = params['held'] == 'true';
    _search.clear();
    _q = '';
    _reload();
  }

  @override
  void initState() {
    super.initState();
    listenForLinks();
    _reload();
    _filters.addListener(_reload);
    attachLoadMore(_scroll, _query.loadMore);
    _query.addListener(() => loadMoreIfShort(_scroll, _query.loadMore));
    ref.listenManual(adminRevisionProvider, (_, _) => _query.refresh());
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    _scroll.dispose();
    _query.dispose();
    _filters.dispose();
    super.dispose();
  }

  void _reload() {
    final api = ref.read(adminApiProvider);
    final f = _filters;
    final q = _q;
    final status = orderStatusFilters[f.status];
    final key = (q, status, f.period, f.vendorId, f.userId, f.overdue, f.held);
    // Worked out again whenever the list starts over: kept from when it was chosen, "Today" would go on showing
    // yesterday's orders after midnight. The pages after the first keep that first page's start.
    var from = periodStart(f.period);
    _query.setQuery(key, (page, limit) {
      if (page == 1) from = periodStart(f.period);
      return api.orders(page, limit, q: q.isEmpty ? null : q, status: status, vendorId: f.vendorId, userId: f.userId, from: from, overdue: f.overdue, held: f.held);
    });
  }

  void _onSearch(String text) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () {
      if (!mounted) return;
      setState(() => _q = text.trim());
      _reload();
    });
  }

  void _clearFilters() {
    Haptics.select();
    _filters.update(() {
      _filters.period = 'any';
      if (_filters.status == 'uncollected') _filters.status = 'all';
      _filters
        ..vendorId = null
        ..vendorName = null
        ..userId = null
        ..userName = null
        ..overdue = false
        ..held = false;
    });
  }

  /// "Past deadline" chip: only late orders, everything else reset (RN `setParams({ overdue, at })`).
  void _showPastDeadline() {
    _search.clear();
    setState(() => _q = '');
    _filters.update(() {
      _filters
        ..overdue = true
        ..status = 'all'
        ..period = 'any';
    });
  }

  void _openFilters() {
    showPbSheet<void>(
      context,
      title: 'Filters',
      cancelLabel: 'Close',
      action: (sheetContext) => SheetAction(label: 'Done', onPressed: () => Navigator.of(sheetContext).pop()),
      builder: (sheetContext) => _FiltersSheet(filters: _filters),
    );
  }

  @override
  Widget build(BuildContext context) {
    final dashboard = ref.watch(adminDashboardProvider).value;
    final ordersToday = toFiniteNumber(asJson(dashboard?['summary'])['today_orders']);
    final pastDeadline = toFiniteNumber(asJson(dashboard?['attention'])['overdue_orders']);
    final hasPastDeadline = pastDeadline != null && pastDeadline != 0;

    return ListenableBuilder(
      listenable: Listenable.merge([_query, _filters]),
      builder: (context, _) {
        final f = _filters;
        final active = f.active;
        final orders = _query.items;
        final total = _query.total;
        final header = BrandHeader(
          leading: const Wordmark(onBrand: true),
          actions: const [NotificationsBell()],
          pageTitle: 'Orders',
          headlineTone: StatusTone.accent,
          title: ordersToday != null ? '${pluralize(ordersToday, 'order')} today' : 'Orders',
          subtitle: hasPastDeadline ? '${pluralize(pastDeadline, 'order')} past the deadline.' : (dashboard != null ? 'None past the deadline.' : null),
          children: [
            Row(children: [
              Expanded(child: SearchField(controller: _search, placeholder: 'Ref, name or phone', onChanged: _onSearch)),
              const SizedBox(width: 8),
              ToolbarButton(
                icon: LucideIcons.sliders_horizontal,
                active: active.isNotEmpty,
                label: active.isNotEmpty ? 'Filters, ${active.length} on' : 'Filters',
                onPressed: _openFilters,
              ),
            ]),
            if (hasPastDeadline && !f.overdue) BrandChipRow(children: [
              BrandChip(icon: LucideIcons.clock, label: 'Past deadline', value: jsNumber(pastDeadline), semanticHint: 'Shows only these orders', onPressed: _showPastDeadline),
            ]),
          ],
        );
        return PbScreen(
          // The filter tabs sit under the header, not across its edge.
          brandOverlap: false,
          navBar: NavBarStyle.none,
          title: 'Orders',
          brandHeader: header,
          controller: _scroll,
          gap: 12,
          onRefresh: _query.refresh,
          children: [
            SegmentBar<String>(
              semanticLabel: 'Order status',
              segments: [for (final value in _statusSegments) Segment(value, _statusLabels[value]!)],
              value: f.status,
              onChanged: (next) => f.update(() => f.status = next),
            ),
            // The filter bar and the count share one slot, so an empty filter bar adds no gap (Expo's layout).
            if (active.isNotEmpty || (!_query.isLoading && orders.isNotEmpty))
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                AnimatedSize(
                  duration: Motion.of(context, const Duration(milliseconds: 200)),
                  curve: Motion.ease,
                  alignment: Alignment.topCenter,
                  child: active.isNotEmpty
                      ? Padding(
                          padding: EdgeInsets.only(bottom: !_query.isLoading && orders.isNotEmpty ? 12 : 0),
                          child: _FilterBar(labels: active, onClear: _clearFilters),
                        )
                      : const SizedBox(width: double.infinity),
                ),
                if (!_query.isLoading && orders.isNotEmpty) ListCount('$total ${total == 1 ? 'order' : 'orders'}'),
              ]),
            SmoothSwitcher(child: _body(orders)),
            ListFooter(loading: _query.isFetchingNextPage),
          ],
        );
      },
    );
  }

  Widget _body(List<Json> orders) {
    final f = _filters;
    if (_query.isLoading) return const SkeletonRows(key: ValueKey('loading'), count: 7, withLeading: true);
    if (orders.isEmpty) {
      if (_query.isError) {
        return EmptyState(
          key: const ValueKey('error'),
          tone: TileTone.danger,
          title: "Couldn't load orders.",
          message: asApiError(_query.error!).message,
          actionLabel: 'Try again',
          onAction: _query.refresh,
        );
      }
      final calm = _q.isEmpty && (f.overdue || f.held);
      return EmptyState(
        key: ValueKey('empty-$_q-${f.overdue}-${f.held}'),
        icon: _q.isNotEmpty ? LucideIcons.search_x : (f.overdue || f.held ? LucideIcons.circle_check : LucideIcons.receipt_text),
        tone: calm ? TileTone.success : TileTone.brand,
        title: _q.isNotEmpty
            ? 'No orders match “$_q”.'
            : (f.overdue ? 'No orders are past their deadline.' : (f.held ? 'No orders are kept out of payouts.' : 'No orders for these filters.')),
      );
    }
    return ListSection(key: const ValueKey('list'), children: [
      for (var index = 0; index < orders.length; index++)
        StaggeredIn(
          key: ValueKey(orders[index]['id']),
          index: index,
          child: AdminOrderRow(
            order: orders[index],
            showShop: f.vendorId == null,
            separator: index < orders.length - 1,
            onPressed: () => AdminNav.openOrder(context, '${orders[index]['id']}'),
          ),
        ),
    ]);
  }
}

/// The filters that are on, with Clear (brand-subtle pill under the segments).
class _FilterBar extends StatelessWidget {
  const _FilterBar({required this.labels, required this.onClear});
  final List<String> labels;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    return FadeSlideIn(
      child: Container(
        margin: context.gutter,
        constraints: const BoxConstraints(minHeight: 40),
        padding: const EdgeInsets.fromLTRB(14, 4, 4, 4),
        decoration: BoxDecoration(color: p.accentSubtle, borderRadius: BorderRadius.circular(999)),
        child: Row(children: [
          Icon(LucideIcons.sliders_horizontal, size: 16, color: p.accentText),
          const SizedBox(width: 8),
          Expanded(child: PbText(labels.join(' · '), variant: TextVariant.footnoteStrong, tone: TextTone.accentText, maxLines: 1)),
          const SizedBox(width: 8),
          Pressable(
            semanticLabel: 'Clear filters',
            excludeChildSemantics: true,
            onPressed: onClear,
            builder: (context, pressed) => Opacity(
              opacity: pressed ? 0.6 : 1,
              child: Container(
                constraints: const BoxConstraints(minHeight: 32),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(999)),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(LucideIcons.x, size: 14, color: p.accentText),
                  const SizedBox(width: 4),
                  const PbText('Clear', variant: TextVariant.footnoteStrong, tone: TextTone.accentText),
                ]),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

class _FiltersSheet extends StatelessWidget {
  const _FiltersSheet({required this.filters});
  final _OrderFilters filters;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: filters,
        builder: (context, _) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
          ListSection(
            header: 'Status',
            footer: 'Not collected: ready, but nobody picked it up within the pickup window. The order is closed and the shop is paid.',
            children: [
              for (final entry in _statusLabels.entries) ListRow(title: entry.value, selected: filters.status == entry.key, onPressed: () => filters.update(() => filters.status = entry.key)),
            ],
          ),
          ListSection(header: 'Placed', children: [
            for (final option in _periods) ListRow(title: option.$2, selected: filters.period == option.$1, onPressed: () => filters.update(() => filters.period = option.$1)),
          ]),
          if (filters.vendorId != null)
            ListSection(header: 'Shop', footer: 'Open a shop and choose “All orders from this shop” to filter by another shop.', children: [
              ListRow(title: filters.vendorName ?? 'Selected shop', selected: true),
              ListRow(
                title: 'All shops',
                tint: true,
                onPressed: () => filters.update(() {
                  filters.vendorId = null;
                  filters.vendorName = null;
                }),
              ),
            ]),
        ], 24)),
      );
}
