import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_error.dart';
import '../../core/api/json.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/tokens.dart';
import '../../ui/ui.dart';
import 'data/vendor_api.dart';
import 'logic/vendor_format.dart';
import 'widgets/animated_items.dart';

const _filters = [
  ('all', 'All', 'COMPLETED,UNCOLLECTED,REFUND_PENDING,REFUNDED,EXPIRED'),
  ('collected', 'Collected', 'COMPLETED'),
  ('uncollected', 'Not collected', 'UNCOLLECTED'),
  ('cancelled', 'Cancelled', 'REFUND_PENDING,REFUNDED,EXPIRED'),
];

const _empty = {
  'all': 'No past orders yet.',
  'collected': 'No collected orders yet.',
  'uncollected': 'No orders were left uncollected.',
  'cancelled': 'No cancelled orders.',
};

/// Orders board → Past orders (expoPrintbotApp app/(private)/(more)/past-orders.tsx): collected, not collected and
/// cancelled orders, newest first. Filter by how they ended, or search by customer, service or order number (on the
/// server, so it covers every page). More load as you near the end; the old list stays while a new filter loads.
class PastOrdersScreen extends ConsumerStatefulWidget {
  const PastOrdersScreen({super.key});

  @override
  ConsumerState<PastOrdersScreen> createState() => _PastOrdersScreenState();
}

class _PastOrdersScreenState extends ConsumerState<PastOrdersScreen> {
  static const _limit = 20;
  final _search = TextEditingController();
  final _scroll = ScrollController();
  Timer? _debounce;
  String _filter = 'all';
  String _q = '';

  // Paged results for the current filter and search.
  List<Json>? _orders;
  int _total = 0;
  int _pages = 0;
  bool _hasMore = false;
  bool _loading = true;
  bool _loadingMore = false;
  ApiError? _error;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    _scroll
      ..removeListener(_onScroll)
      ..dispose();
    super.dispose();
  }

  String get _status => _filters.firstWhere((f) => f.$1 == _filter).$3;

  /// First page for the current filter; the list on screen stays until it arrives.
  Future<void> _load() async {
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await ref.read(vendorApiProvider).orders(status: _status, q: _q.isEmpty ? null : _q, page: 1, limit: _limit);
      if (!mounted || generation != _generation) return;
      setState(() {
        _orders = _dedupe(page.items);
        _total = page.total;
        _pages = 1;
        _hasMore = _more(page, page.items.length);
        _loading = false;
      });
    } catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _error = asApiError(error);
        _loading = false;
      });
    }
  }

  Future<void> _loadMore() async {
    if (!_hasMore || _loadingMore || _loading) return;
    final generation = _generation;
    setState(() => _loadingMore = true);
    try {
      final page = await ref.read(vendorApiProvider).orders(status: _status, q: _q.isEmpty ? null : _q, page: _pages + 1, limit: _limit);
      if (!mounted || generation != _generation) return;
      final loaded = [...?_orders, ...page.items];
      setState(() {
        _orders = _dedupe(loaded);
        _pages++;
        _hasMore = _more(page, loaded.length);
        _loadingMore = false;
      });
    } catch (_) {
      if (mounted && generation == _generation) setState(() => _loadingMore = false);
    }
  }

  bool _more(PageOf<Json> last, int loaded) => !(last.items.length < _limit) && !(last.total > 0 && loaded >= last.total);

  /// An order that finishes while you scroll moves the pages along by one: show it once.
  List<Json> _dedupe(List<Json> orders) => {for (final order in orders) '${order['id']}': order}.values.toList();

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    if (position.pixels >= position.maxScrollExtent - position.viewportDimension * 0.4) _loadMore();
  }

  void _onSearch(String text) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () {
      final next = text.trim();
      if (next == _q) return;
      _q = next;
      _load();
    });
  }

  @override
  Widget build(BuildContext context) {
    final orders = _orders ?? const <Json>[];
    final firstLoad = _loading && _orders == null;

    Widget list;
    if (firstLoad) {
      list = const SizedBox(key: ValueKey('loading'));
    } else if (orders.isEmpty) {
      list = _error != null
          ? EmptyState(key: const ValueKey('error'), tone: TileTone.danger, title: "Couldn't load past orders.", message: _error!.message, actionLabel: 'Try again', onAction: _load)
          : _q.isNotEmpty
              ? EmptyState(key: ValueKey('nomatch-$_q'), icon: LucideIcons.search_x, title: 'No orders match “$_q”.', message: "Try a customer's name or an order number like #6E6488.")
              : EmptyState(key: ValueKey('empty-$_filter'), icon: LucideIcons.rotate_ccw_clock, title: _empty[_filter]!);
    } else {
      list = AnimatedItems(key: ValueKey('list-$_filter-$_q'), items: [for (final order in orders) KeyedItem('${order['id']}', _PastOrderRow(order: order))]);
    }

    return PbScreen(
      navBar: NavBarStyle.brand,
      title: 'Past orders',
      controller: _scroll,
      gap: 12,
      // The filter chips sit under the header, not across its edge.
      brandOverlap: false,
      onRefresh: _load,
      brandHeader: BrandHero(
        icon: LucideIcons.rotate_ccw_clock,
        eyebrow: 'Your shop',
        title: 'Past orders',
        subtitle: 'Collected, not collected and cancelled orders.',
        children: [SearchField(controller: _search, placeholder: 'Customer or order number', onChanged: _onSearch, onBrand: true)],
      ),
      children: [
        // Filter chips on the canvas under the header (one scrolling row), not in a card across its edge.
        Semantics(
          label: 'Show orders',
          container: true,
          child: ChipGroup(scroll: true, children: [
            for (final option in _filters)
              PbChip(
                label: option.$2,
                selected: _filter == option.$1,
                onPressed: () {
                  if (_filter == option.$1) return;
                  setState(() => _filter = option.$1);
                  _load();
                },
              ),
          ]),
        ),
        if (orders.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
            child: AnimatedSwitcher(
              duration: Motion.of(context, Motion.press),
              layoutBuilder: (current, previous) => Stack(alignment: Alignment.centerLeft, children: [...previous, ?current]),
              child: PbText(pluralize(_total, 'order'), key: ValueKey(_total), variant: TextVariant.footnote, tone: TextTone.textSecondary),
            ),
          ),
        if (firstLoad) const SkeletonRows(count: 5),
        AnimatedOpacity(
          // A new filter is loading: the old list dims until the new one arrives.
          opacity: _loading && _orders != null ? 0.5 : 1,
          duration: Motion.of(context, Motion.press),
          child: SmoothSwitcher(child: list),
        ),
        SizedBox(
          height: 56,
          child: _loadingMore ? Center(child: SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.4, color: context.pb.textTertiary))) : null,
        ),
      ],
    );
  }
}

class _PastOrderRow extends StatelessWidget {
  const _PastOrderRow({required this.order});
  final Json order;

  @override
  Widget build(BuildContext context) {
    final files = toFiniteNumber(order['item_count'])?.round() ?? 0;
    final customer = firstName(order['customer_name']).isNotEmpty ? firstName(order['customer_name']) : 'Customer';
    final meta = [serviceInfo(order['service_type']).label, files > 0 ? pluralize(files, 'file') : null].whereType<String>().join(' · ');
    final ref = orderRef(order['id']);
    return OrderRow(
      title: customer,
      reference: ref,
      meta: meta,
      serviceType: order['service_type'],
      status: order['status'],
      audience: Audience.vendor,
      amount: formatPrice(order['total_price']),
      time: formatDateTimeOf(order['created_at']),
      onPressed: () => context.push('/vendor-order/${order['id']}'),
      semanticLabel: 'Order $ref from $customer, ${formatPrice(order['total_price'])}, $meta',
      semanticHint: 'Opens the print ticket',
    );
  }
}
