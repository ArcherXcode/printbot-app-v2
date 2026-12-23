import 'dart:async';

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
import '../../features/orders/notifications_bell.dart';

const _filters = [Segment('all', 'All'), Segment('pending', 'Review'), Segment('approved', 'Active'), Segment('suspended', 'Suspended')];

/// Admin Shops (expoPrintbotApp app/(private)/(tabs)/(shops)/shops.tsx, §6), laid out like Overview: a brand header
/// (how many shops wait for review, search) → the status filter on a card overlapping it → the review queue first (the
/// API sorts pending first), swipe left on one to approve it.
class AdminShopsScreen extends ConsumerStatefulWidget {
  const AdminShopsScreen({super.key});

  @override
  ConsumerState<AdminShopsScreen> createState() => _AdminShopsScreenState();
}

class _AdminShopsScreenState extends ConsumerState<AdminShopsScreen> with AdminLinkTarget {
  final _search = TextEditingController();
  final _scroll = ScrollController();
  final _query = PagedQuery(pageSize: AdminApi.pageSize);
  String _filter = 'all';
  String _q = '';
  Timer? _debounce;

  @override
  String get linkPath => '/shops';

  /// Overview links here with `status=pending` (and `approved`).
  @override
  void applyLink(Map<String, String> params) {
    final next = params['status'];
    if (next == null || !_filters.any((option) => option.value == next)) return;
    _filter = next;
    _search.clear();
    _q = '';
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
    _debounce?.cancel();
    _search.dispose();
    _scroll.dispose();
    _query.dispose();
    super.dispose();
  }

  void _reload() {
    final api = ref.read(adminApiProvider);
    final q = _q;
    final status = _filter == 'all' ? null : _filter;
    _query.setQuery((q, status), (page, limit) => api.shops(page, limit, q: q.isEmpty ? null : q, status: status));
  }

  void _onSearch(String text) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () {
      if (!mounted) return;
      setState(() => _q = text.trim());
      _reload();
    });
  }

  Future<void> _approveNow(Json shop) async {
    final name = '${shop['business_legal_name'] ?? ''}';
    try {
      await adminMutation(ref, (api) => api.approveShop('${shop['id']}'));
      Toasts.success('$name approved');
    } catch (error) {
      Toasts.error("Couldn't approve the shop", description: asApiError(error).message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dashboard = ref.watch(adminDashboardProvider).value;
    final pending = toFiniteNumber(asJson(dashboard?['attention'])['pending_vendors']);
    final allShops = toFiniteNumber(asJson(dashboard?['summary'])['total_vendors']);
    final hasPending = pending != null && pending != 0;

    final header = BrandHeader(
      leading: const Wordmark(onBrand: true),
      actions: const [NotificationsBell()],
      pageTitle: 'Shops',
      headlineTone: hasPending ? StatusTone.warning : StatusTone.neutral,
      title: hasPending ? '${pluralize(pending, 'shop')} to review' : (allShops != null ? '${pluralize(allShops, 'shop')} on PrintBot' : 'All shops'),
      subtitle: hasPending ? 'Swipe left on one to approve it.' : (dashboard != null ? 'None waiting for review.' : null),
      children: [SearchField(controller: _search, placeholder: 'Shop, owner or city', textCapitalization: TextCapitalization.words, onChanged: _onSearch)],
    );

    return ListenableBuilder(
      listenable: _query,
      builder: (context, _) {
        final shops = _query.items;
        final total = _query.total;
        return PbScreen(
          // The filter tabs sit under the header, not across its edge.
          brandOverlap: false,
          navBar: NavBarStyle.none,
          title: 'Shops',
          brandHeader: header,
          controller: _scroll,
          gap: 12,
          onRefresh: _query.refresh,
          children: [
            SegmentBar<String>(semanticLabel: 'Shop status', segments: _filters, value: _filter, onChanged: (next) => setState(() {
                  _filter = next;
                  _reload();
                })),
            if (!_query.isLoading && shops.isNotEmpty) ListCount('$total ${total == 1 ? 'shop' : 'shops'}${_q.isNotEmpty ? ' matching “$_q”' : ''}'),
            SmoothSwitcher(child: _body(shops)),
            ListFooter(loading: _query.isFetchingNextPage),
          ],
        );
      },
    );
  }

  Widget _body(List<Json> shops) {
    if (_query.isLoading) return const SkeletonRows(key: ValueKey('loading'), count: 6, withLeading: true);
    if (shops.isEmpty) {
      if (_query.isError) {
        return EmptyState(
          key: const ValueKey('error'),
          tone: TileTone.danger,
          title: "Couldn't load shops.",
          message: asApiError(_query.error!).message,
          actionLabel: 'Try again',
          onAction: _query.refresh,
        );
      }
      if (_filter == 'pending' && _q.isEmpty) {
        return const EmptyState(key: ValueKey('none-pending'), icon: LucideIcons.badge_check, tone: TileTone.success, title: 'No shops are waiting for review.');
      }
      return EmptyState(
        key: ValueKey('empty-$_filter-$_q'),
        icon: _q.isNotEmpty ? LucideIcons.search_x : LucideIcons.store,
        title: _filter == 'pending' ? 'No shops are waiting for review.' : (_q.isNotEmpty ? 'No shops match your search.' : 'No shops yet.'),
      );
    }
    return ListSection(key: const ValueKey('list'), children: [
      for (var index = 0; index < shops.length; index++)
        StaggeredIn(key: ValueKey(shops[index]['id']), index: index, child: _ShopRow(shop: shops[index], separator: index < shops.length - 1, onApprove: _approveNow)),
    ]);
  }
}

class _ShopRow extends StatelessWidget {
  const _ShopRow({required this.shop, required this.separator, required this.onApprove});
  final Json shop;
  final bool separator;
  final Future<void> Function(Json shop) onApprove;

  @override
  Widget build(BuildContext context) {
    final badge = shopBadge(shop['status']);
    final orders = toFiniteNumber(shop['orders_30d']);
    final gmv = toFiniteNumber(shop['gmv_30d']);
    final pending = '${shop['status']}' == 'pending';
    final name = '${shop['business_legal_name'] ?? ''}';
    final city = asString(shop['city']);
    final username = asString(shop['username']);
    return SwipeActions(
      enabled: pending,
      actions: [SwipeAction(label: 'Approve', tone: SwipeTone.success, onPressed: () => onApprove(shop))],
      child: ListRow(
        leading: Avatar(name: name, size: 40),
        leadingWidth: 40,
        title: name,
        subtitle: [?city, if (username != null) '@$username'].join(' · '),
        detail: orders != null && !pending ? '${jsNumber(orders)} orders · ${formatMoneyFixed(gmv ?? 0)} in 30 days' : null,
        trailing: Pill(label: badge.label, tone: badge.tone),
        onPressed: () => AdminNav.openShop(context, '${shop['id']}'),
        separator: separator,
        semanticLabel: [name, ?city, badge.label].where((part) => part.isNotEmpty).join(', '),
        semanticHint: pending ? 'Opens the shop. Swipe left to approve.' : 'Opens the shop',
      ),
    );
  }
}
