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

/// Customers (expoPrintbotApp app/(private)/(tabs)/(admin-more)/customers.tsx, §6): name, username, contact, orders,
/// spent, status. Search by name, username, email or phone. Customers only; shop owners are managed from Shops.
class AdminCustomersScreen extends ConsumerStatefulWidget {
  const AdminCustomersScreen({super.key});

  @override
  ConsumerState<AdminCustomersScreen> createState() => _AdminCustomersScreenState();
}

class _AdminCustomersScreenState extends ConsumerState<AdminCustomersScreen> {
  final _search = TextEditingController();
  final _scroll = ScrollController();
  final _query = PagedQuery(pageSize: AdminApi.pageSize);
  String _filter = 'all';
  String _q = '';
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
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
    _query.setQuery((q, status), (page, limit) => api.customers(page, limit, role: 'customer', q: q.isEmpty ? null : q, status: status));
  }

  void _onSearch(String text) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () {
      if (!mounted) return;
      setState(() => _q = text.trim());
      _reload();
    });
  }

  @override
  Widget build(BuildContext context) {
    final dashboard = ref.watch(adminDashboardProvider).value;
    final customerCount = toFiniteNumber(asJson(dashboard?['kpis'])['customers']);
    final hero = BrandHero(
      icon: LucideIcons.users,
      eyebrow: 'People',
      title: 'Customers',
      subtitle: customerCount != null ? '${pluralize(customerCount, 'customer')} on PrintBot.' : null,
      children: [SearchField(controller: _search, placeholder: 'Name, username, email or phone', onChanged: _onSearch)],
    );
    return ListenableBuilder(
      listenable: _query,
      builder: (context, _) {
        final customers = _query.items;
        final total = _query.total;
        return PbScreen(
          // The filter tabs sit under the header, not across its edge.
          brandOverlap: false,
          navBar: NavBarStyle.brand,
          title: 'Customers',
          brandHeader: hero,
          controller: _scroll,
          gap: 12,
          onRefresh: _query.refresh,
          children: [
            SegmentBar<String>(
              semanticLabel: 'Account status',
              segments: const [Segment('all', 'All'), Segment('active', 'Active'), Segment('suspended', 'Suspended')],
              value: _filter,
              onChanged: (next) => setState(() {
                _filter = next;
                _reload();
              }),
            ),
            if (!_query.isLoading && customers.isNotEmpty) ListCount('$total ${total == 1 ? 'account' : 'accounts'}'),
            SmoothSwitcher(child: _body(customers)),
            ListFooter(loading: _query.isFetchingNextPage),
          ],
        );
      },
    );
  }

  Widget _body(List<Json> customers) {
    if (_query.isLoading) return const SkeletonRows(key: ValueKey('loading'), count: 8, withLeading: true);
    if (customers.isEmpty) {
      if (_query.isError) {
        return EmptyState(
          key: const ValueKey('error'),
          tone: TileTone.danger,
          title: "Couldn't load customers.",
          message: asApiError(_query.error!).message,
          actionLabel: 'Try again',
          onAction: _query.refresh,
        );
      }
      return EmptyState(
        key: ValueKey('empty-$_filter-$_q'),
        icon: _q.isNotEmpty ? LucideIcons.search_x : (_filter == 'suspended' ? LucideIcons.user_check : LucideIcons.users),
        tone: _q.isEmpty && _filter == 'suspended' ? TileTone.success : TileTone.brand,
        title: _q.isNotEmpty ? 'No customers match “$_q”.' : (_filter == 'suspended' ? 'No suspended accounts.' : 'No customers yet.'),
      );
    }
    return ListSection(key: const ValueKey('list'), children: [
      for (var index = 0; index < customers.length; index++)
        StaggeredIn(key: ValueKey(customers[index]['id']), index: index, child: _CustomerRow(customer: customers[index], separator: index < customers.length - 1)),
    ]);
  }
}

class _CustomerRow extends StatelessWidget {
  const _CustomerRow({required this.customer, required this.separator});
  final Json customer;
  final bool separator;

  @override
  Widget build(BuildContext context) {
    final orders = toFiniteNumber(customer['orders_count']) ?? 0;
    final suspended = '${customer['status'] ?? 'active'}' == 'suspended';
    final name = personName(customer['first_name'], customer['last_name'], customer['username']);
    final username = asString(customer['username']);
    final contact = asString(customer['phone']) ?? asString(customer['email']);
    final badge = accountBadge('suspended');
    return ListRow(
      leading: Avatar(name: name, size: 40),
      leadingWidth: 40,
      title: name,
      subtitle: [if (username != null) '@$username', ?contact].join(' · '),
      detail: '${jsNumber(orders)} ${orders == 1 ? 'order' : 'orders'} · ${formatMoneyFixed(customer['total_spent'] ?? 0)} spent',
      trailing: suspended ? Pill(label: badge.label, tone: badge.tone) : null,
      chevron: true,
      separator: separator,
      onPressed: () => AdminNav.openCustomer(context, '${customer['id']}'),
      semanticLabel: [name, if (username != null) '@$username', if (suspended) 'Suspended'].join(', '),
    );
  }
}
