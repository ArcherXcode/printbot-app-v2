import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/json.dart';
import '../../core/theme/app_theme.dart';
import '../../features/orders/common.dart';
import '../../features/orders/notifications_bell.dart';
import '../../features/offline/offline.dart';
import '../../features/orders/orders_data.dart';
import '../../ui/ui.dart';
import 'order_detail.dart';
import 'orders/order_format.dart';

const _sorts = [
  ('newest', 'Newest first'),
  ('oldest', 'Oldest first'),
  ('price_high', 'Price: high to low'),
  ('price_low', 'Price: low to high'),
];

const _pageSize = 20;

/// Customer Orders (expoPrintbotApp app/(private)/(tabs)/(orders)/orders.tsx, §6 v4), laid out like Shops: a brand
/// header (what's ready or in progress, search, sort) → a card overlapping it to show all, in-progress,
/// cancelled (rejected ones too) or past orders → order rows as cards (paged as you scroll); "All" is "In progress" then
/// "Earlier". Search and sort run on the server, so they cover every page.
class OrdersScreen extends ConsumerStatefulWidget {
  const OrdersScreen({super.key});

  @override
  ConsumerState<OrdersScreen> createState() => _OrdersScreenState();
}

class _OrdersScreenState extends ConsumerState<OrdersScreen> with ReloadOnResume {
  final _searchText = TextEditingController();
  final _scroll = ScrollController();
  Timer? _debounce;
  String _search = '';
  String _sort = 'newest';
  String _show = 'all';
  int _pages = 1;
  bool _hasMore = false, _fetchingMore = false;

  /// The order open beside the list on wide windows and foldables (ListDetail); phones push the order instead.
  String? _open;

  void _openOrder(String id) {
    if (ListDetail.showsBoth(context)) {
      setState(() => _open = id);
    } else {
      context.push('/orders/$id');
    }
  }

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  @override
  void reloadOnResume() => ref.invalidate(orderHistoryProvider);

  @override
  void dispose() {
    _debounce?.cancel();
    _searchText.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onSearch(String text) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () {
      final next = text.trim();
      if (mounted && next != _search) {
        setState(() {
          _search = next;
          _pages = 1;
        });
      }
    });
  }

  /// RN's `onEndReached` (threshold 0.4 of the screen): the next page of the list shown.
  void _onScroll() {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    if (position.extentAfter > position.viewportDimension * 0.4) return;
    if (_show != 'active' && _hasMore && !_fetchingMore) setState(() => _pages++);
  }

  /// The finished orders under the chosen tab.
  String get _listStatus => switch (_show) { 'cancelled' => cancelledStatusList, 'past' => pastStatusList, _ => finishedStatusList };

  HistoryQuery _query(String status, int page, {bool filtered = true}) => (
        status: status,
        // Defaults are left out, so with no search or sort these share their cache with the other order screens.
        q: filtered && _search.isNotEmpty ? _search : null,
        sort: filtered && _sort != 'newest' ? _sort : null,
        page: page,
        limit: _pageSize,
      );

  Future<void> _refresh() async {
    for (var page = 2; page <= _pages; page++) {
      ref.invalidate(orderHistoryProvider(_query(_listStatus, page)));
    }
    await Future.wait([
      ref.refresh(orderHistoryProvider(_query(activeStatusList, 1)).future),
      for (final status in {_listStatus, cancelledStatusList, pastStatusList}) ref.refresh(orderHistoryProvider(_query(status, 1)).future),
      ref.refresh(orderHistoryProvider(_query(activeStatusList, 1, filtered: false)).future),
    ].map((future) => future.catchError((_) => PageOf<Json>(items: const [], page: 1, limit: _pageSize, total: 0))));
  }

  void _openSort() {
    showPbSheet<void>(
      context,
      title: 'Sort orders',
      cancelLabel: 'Close',
      builder: (sheetContext) => ListSection(children: [
        for (final (value, label) in _sorts)
          ListRow(
            title: label,
            selected: _sort == value,
            onPressed: () {
              if (_sort != value) {
                setState(() {
                  _sort = value;
                  _pages = 1;
                });
              }
              Navigator.of(sheetContext).pop();
            },
          ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final activeQuery = ref.watch(orderHistoryProvider(_query(activeStatusList, 1)));
    final listQueries = [for (var page = 1; page <= _pages; page++) ref.watch(orderHistoryProvider(_query(_listStatus, page)))];
    // The tabs' counts; their first page is then ready when one is chosen.
    final cancelledTotal = ref.watch(orderHistoryProvider(_query(cancelledStatusList, 1))).value?.total;
    final pastTotal = ref.watch(orderHistoryProvider(_query(pastStatusList, 1))).value?.total;
    // The headline counts every order in progress, whatever is being searched for.
    final summaryQuery = ref.watch(orderHistoryProvider(_query(activeStatusList, 1, filtered: false)));

    final activeItems = activeQuery.value?.items ?? const <Json>[];
    final active = sortActiveOrders(activeItems, _sort);
    final listPages = <PageOf<Json>>[];
    for (final query in listQueries) {
      final value = query.value;
      if (value == null) break;
      listPages.add(value);
    }
    final finished = [for (final page in listPages) ...page.items];
    _hasMore = hasMorePages(listPages, _pageSize);
    _fetchingMore = listQueries.length > 1 && listQueries.last.value == null && listQueries.last.isLoading;

    final showsActive = _show == 'all' || _show == 'active', showsFinished = _show != 'active';
    final loading = (showsActive && activeQuery.isLoading && !activeQuery.hasValue) || (showsFinished && listQueries.first.isLoading && !listQueries.first.hasValue);
    final failed = (showsActive && activeQuery.hasError && active.isEmpty) || (showsFinished && listQueries.first.hasError && finished.isEmpty);
    final activeTotal = activeQuery.value != null ? math.max(activeQuery.value!.total, active.length) : null;

    final summary = summaryQuery.value;
    final head = ordersHeadline(
      loaded: summary != null,
      inProgress: summary != null ? math.max(summary.total, summary.items.length) : 0,
      ready: summary?.items.where(isReadyOrder).length ?? 0,
    );
    final (_, sortLabel) = _sorts.firstWhere((s) => s.$1 == _sort, orElse: () => _sorts.first);
    final offline = offlineNotice(ref, [
      if (showsActive) ?orderHistorySlot(_query(activeStatusList, 1)),
      if (showsFinished) ?orderHistorySlot(_query(_listStatus, 1)),
    ]);

    final sections = <({String title, List<Json> items})>[
      if (!loading && showsActive && active.isNotEmpty) (title: 'In progress', items: active),
      if (!loading && showsFinished && finished.isNotEmpty)
        (title: switch (_show) { 'cancelled' => 'Cancelled', 'past' => 'Past', _ => 'Earlier' }, items: finished),
    ];

    Widget content;
    if (loading) {
      content = const SizedBox(key: ValueKey('loading'));
    } else if (sections.isEmpty) {
      content = Padding(key: ValueKey('empty-$_show-$_search'), padding: const EdgeInsets.only(top: 4), child: _empty(failed, () {
        ref.invalidate(orderHistoryProvider(_query(activeStatusList, 1)));
        ref.invalidate(orderHistoryProvider(_query(_listStatus, 1)));
      }));
    } else {
      var index = 0;
      content = Column(
        key: ValueKey('list-$_show-$_search-$_sort'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final section in sections) ...[
            ListHeader(title: section.title),
            for (var i = 0; i < section.items.length; i++) ...[
              if (i > 0) SizedBox(height: context.spacing.stackGap),
              StaggeredIn(
                key: ValueKey(section.items[i]['id']),
                index: index++,
                child: _OrderCard(
                  order: section.items[i],
                  // With the order open beside the list, its card stays marked.
                  selected: _open == '${section.items[i]['id']}' && ListDetail.showsBoth(context),
                  onPressed: () => _openOrder('${section.items[i]['id']}'),
                ),
              ),
            ],
          ],
        ],
      );
    }

    return ListDetail(
      detail: _open == null ? null : OrderDetailScreen(key: ValueKey(_open), orderId: _open!),
      placeholder: const _NoOrderOpen(),
      list: PbScreen(
      navBar: NavBarStyle.none,
      title: 'Orders',
      controller: _scroll,
      gap: 0,
      onRefresh: _refresh,
      // The voltrack page header: "Orders", the state as a tag ("1 order ready to collect"), what is next.
      header: PageHeader(
        title: 'Orders',
        back: false,
        tags: [
          if (summary != null && head.headline != 'Nothing in progress')
            Pill(label: head.headline, tone: head.headline.contains('ready') ? StatusTone.success : StatusTone.accent, ring: true),
        ],
        subtitle: head.subline ?? 'Track current orders and find past ones.',
        actions: const [NotificationsBell()],
      ),
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            // The toolbar: the search and the sort button side by side.
            Padding(
              padding: context.gutter,
              child: Builder(builder: (context) {
                final search = SearchField(controller: _searchText, placeholder: 'Search orders', onChanged: _onSearch);
                final sort = ToolbarButton(
                  icon: LucideIcons.arrow_down_up,
                  active: _sort != 'newest',
                  label: 'Sorted ${sortLabel.toLowerCase()}. Change',
                  onPressed: _openSort,
                );
                return Row(children: [Expanded(child: search), const SizedBox(width: 8), sort]);
              }),
            ),
            SizedBox(height: context.spacing.stackGap),
            SegmentBar<String>(
              semanticLabel: 'Show orders',
              segments: [
                const Segment('all', 'All'),
                Segment('active', 'In progress', count: activeTotal),
                Segment('cancelled', 'Cancelled', count: cancelledTotal),
                Segment('past', 'Past', count: pastTotal),
              ],
              value: _show,
              onChanged: (value) => setState(() {
                _show = value;
                _pages = 1;
              }),
            ),
            if (offline != null) ...[SizedBox(height: context.spacing.stackGap), offline],
            if (loading) ...[SizedBox(height: context.spacing.stackGap), const SkeletonRows(count: 5)],
          ]),
        ),
        SmoothSwitcher(child: content),
        Container(
          height: 32,
          margin: const EdgeInsets.symmetric(vertical: 12),
          alignment: Alignment.center,
          child: _fetchingMore ? SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.2, color: context.pb.textTertiary)) : null,
        ),
      ],
      ),
    );
  }

  Widget _empty(bool failed, VoidCallback retry) {
    if (failed) {
      return EmptyState(tone: TileTone.danger, title: "Couldn't load your orders.", message: 'Check your connection and try again.', actionLabel: 'Try again', onAction: retry);
    }
    if (_search.isNotEmpty) {
      return EmptyState(icon: LucideIcons.search_x, title: 'No orders match “$_search”.', message: 'Try a shop name, a service or an order number like #6E6488.');
    }
    return switch (_show) {
      'active' => EmptyState(
          icon: LucideIcons.package_search,
          title: 'Nothing in progress.',
          message: 'Orders you place show up here until you collect them.',
          actionLabel: 'Find a shop',
          onAction: () => context.go('/home'),
        ),
      'cancelled' => const EmptyState(
          icon: LucideIcons.circle_check,
          title: 'No cancelled orders.',
          message: 'Orders a shop rejects or that are cancelled show up here, with their refund.',
        ),
      'past' => const EmptyState(icon: LucideIcons.package_search, title: 'No past orders yet.', message: 'Orders you collected, and ones left at the shop, show up here.'),
      _ => EmptyState(icon: LucideIcons.package_search, title: 'No orders yet.', message: 'Orders you place show up here.', actionLabel: 'Find a shop', onAction: () => context.go('/home')),
    };
  }
}

/// One order as a card: shop, ref · service · files, status pill, amount, and the pickup state or when it was placed.
class _OrderCard extends StatelessWidget {
  const _OrderCard({required this.order, required this.onPressed, this.selected = false});
  final Json order;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final items = asInt(order['item_count']) ?? 0;
    final shop = asString(order['vendor_name']) ?? 'Print shop';
    final meta = [serviceInfo(order['service_type']).label, if (items > 0) pluralize(items, 'file')].join(' · ');
    final time = orderCardTime(order);
    final amount = formatPrice(order['total_price']);
    return OrderRow(
      title: shop,
      reference: orderRef(order['id']),
      meta: meta,
      serviceType: order['service_type'],
      status: order['status'],
      amount: amount,
      time: time.time,
      timeTone: time.ready ? TextTone.successText : (time.uncollected ? TextTone.warningText : TextTone.textTertiary),
      onPressed: onPressed,
      selected: selected,
      semanticLabel: '$shop, $amount, $meta, ${orderRef(order['id'])}',
    );
  }
}

/// The detail pane before an order is chosen (wide windows and foldables).
class _NoOrderOpen extends StatelessWidget {
  const _NoOrderOpen();

  @override
  Widget build(BuildContext context) => const ListDetailPlaceholder(
        empty: EmptyState(icon: LucideIcons.package, title: 'Choose an order', message: 'Its status, pickup code and receipt open here.'),
      );
}
