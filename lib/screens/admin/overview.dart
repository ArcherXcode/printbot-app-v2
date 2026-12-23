import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/json.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/tokens.dart';
import '../../ui/ui.dart';
import 'data/admin_api.dart';
import 'data/admin_format.dart';
import 'data/admin_links.dart';
import '../../features/orders/notifications_bell.dart';

/// The header and stat figures, from `kpis` when the server sends them, else worked out from `summary` and the graphs.
typedef OverviewKpis = ({double gmvToday, double gmv7d, double gmv30d, double ordersToday, double activeShops, double customers});

OverviewKpis overviewKpis(Json data) {
  final summary = asJson(data['summary']);
  final kpis = asJson(data['kpis']);
  final revenue = asJsonList(asJson(data['graphs'])['revenue_last_30_days']);
  final sevenDay = revenue.skip(revenue.length > 7 ? revenue.length - 7 : 0).fold<double>(0, (sum, point) => sum + (toFiniteNumber(point['amount']) ?? 0));
  double pick(String kpi, Object? fallback) => toFiniteNumber(kpis[kpi] ?? fallback) ?? 0;
  return (
    gmvToday: pick('gmv_today', summary['today_revenue']),
    gmv7d: toFiniteNumber(kpis['gmv_7d']) ?? sevenDay,
    gmv30d: pick('gmv_30d', summary['monthly_revenue']),
    ordersToday: pick('orders_today', summary['today_orders']),
    activeShops: pick('active_vendors', summary['approved_vendors']),
    customers: pick('customers', summary['total_users']),
  );
}

/// The "Needs attention" lines, in order.
const attentionKeys = ['pending_vendors', 'failed_refunds', 'pending_refunds', 'payouts_manual', 'open_tickets', 'overdue_orders', 'held_orders'];

/// The attention counts above zero, as `(key, count)` in [attentionKeys] order. Servers without `attention` still
/// report the pending refunds in `summary`.
List<(String, int)> attentionCounts(Json data) {
  final attention = data['attention'] is Map ? asJson(data['attention']) : {'pending_refunds': asJson(data['summary'])['pending_refunds']};
  return [
    for (final key in attentionKeys)
      if ((toFiniteNumber(attention[key]) ?? 0) > 0) (key, toFiniteNumber(attention[key])!.round()),
  ];
}

/// Admin Overview (expoPrintbotApp app/(private)/(tabs)/(overview)/overview.tsx, §6 admin mode): brand header with
/// GMV today and 7 / 30-day chips → "Needs attention" (icon tile, label, count pill, chevron — each opens the filtered
/// list) → stat cards → 30-day charts → top shops. Figures refresh every minute.
class AdminOverviewScreen extends ConsumerWidget {
  const AdminOverviewScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final query = ref.watch(adminDashboardProvider);
    final data = query.value;
    final kpis = data == null ? null : overviewKpis(data);

    // The voltrack page header: "Overview", how the figures refresh; the bell.
    const header = PageHeader(
      title: 'Overview',
      back: false,
      subtitle: 'Platform figures. They refresh every minute.',
      actions: [NotificationsBell()],
    );

    final Widget body;
    if (query.firstLoad) {
      body = const SkeletonRows(key: ValueKey('loading'), count: 6, withLeading: true);
    } else if (query.failed || data == null || kpis == null) {
      body = EmptyState(
        key: const ValueKey('error'),
        tone: TileTone.danger,
        title: "Couldn't load the overview.",
        message: 'Check your connection and try again.',
        actionLabel: 'Try again',
        onAction: () => ref.invalidate(adminDashboardProvider),
      );
    } else {
      body = KeyedSubtree(key: const ValueKey('content'), child: _OverviewContent(data: data, kpis: kpis));
    }

    return PbScreen(
      navBar: NavBarStyle.none,
      title: 'Overview',
      header: header,
      onRefresh: () async {
        try {
          ref.invalidate(adminDashboardProvider);
          await ref.read(adminDashboardProvider.future);
        } catch (_) {
          // The screen shows the error.
        }
      },
      children: [SmoothSwitcher(child: body)],
    );
  }
}

class _AttentionRow {
  const _AttentionRow(this.title, this.icon, this.tone, this.open);
  final String title;
  final IconData icon;
  final TileTone tone;
  final void Function(BuildContext context, WidgetRef ref) open;
}

final _attentionRows = <String, _AttentionRow>{
  'pending_vendors': _AttentionRow('Shops awaiting review', LucideIcons.store, TileTone.warning, (c, r) => openAdminTab(c, r, '/shops', {'status': 'pending'})),
  'failed_refunds': _AttentionRow('Failed refunds', LucideIcons.triangle_exclamation_point, TileTone.danger, (c, r) => openAdminTab(c, r, '/money', {'tab': 'refunds', 'status': 'failed'})),
  'pending_refunds': _AttentionRow('Refunds waiting', LucideIcons.rotate_ccw, TileTone.warning, (c, r) => openAdminTab(c, r, '/money', {'tab': 'refunds', 'status': 'pending'})),
  'payouts_manual': _AttentionRow('Payouts to pay manually', LucideIcons.landmark, TileTone.warning, (c, r) => openAdminTab(c, r, '/money', {'tab': 'payouts', 'status': 'manual_required'})),
  'open_tickets': _AttentionRow('Open support tickets', LucideIcons.life_buoy, TileTone.brand, (c, r) => openAdminTab(c, r, '/more/tickets', {'status': 'open'})),
  'overdue_orders': _AttentionRow('Orders past their deadline', LucideIcons.clock, TileTone.danger, (c, r) => openAdminTab(c, r, '/all-orders', {'overdue': 'true'})),
  'held_orders': _AttentionRow('Orders kept out of payouts', LucideIcons.circle_pause, TileTone.warning, (c, r) => openAdminTab(c, r, '/all-orders', {'held': 'true'})),
};

class _OverviewContent extends ConsumerWidget {
  const _OverviewContent({required this.data, required this.kpis});
  final Json data;
  final OverviewKpis kpis;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final needs = attentionCounts(data);
    final graphs = asJson(data['graphs']);
    final orders30 = [for (final point in asJsonList(graphs['orders_last_30_days'])) ChartPoint(shortDay('${point['date'] ?? ''}'), toFiniteNumber(point['count']) ?? 0)];
    final gmv30 = [for (final point in asJsonList(graphs['revenue_last_30_days'])) ChartPoint(shortDay('${point['date'] ?? ''}'), toFiniteNumber(point['amount']) ?? 0)];
    final topShops = asJsonList(graphs['top_vendors_last_30_days']);
    final itemCount = needs.fold<int>(0, (sum, row) => sum + row.$2);

    final orderTotal = orders30.fold<double>(0, (sum, point) => sum + point.value);
    List<double> recent(List<ChartPoint> points) => [for (final point in points.skip(points.length > 14 ? points.length - 14 : 0)) point.value];

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
      // KPI tiles (the voltrack `StatGrid`): today's GMV and orders with their last two weeks, the shops and customers.
      StatGrid(stats: [
        StatSpec(label: 'GMV today', value: formatMoneyFixed(kpis.gmvToday), delta: '${formatMoneyFixed(kpis.gmv7d)} in 7 days', icon: LucideIcons.indian_rupee, spark: gmv30.length > 1 ? recent(gmv30) : null),
        StatSpec(label: 'Orders today', value: jsNumber(kpis.ordersToday), delta: '${jsNumber(orderTotal)} in 30 days', icon: LucideIcons.shopping_bag, spark: orders30.length > 1 ? recent(orders30) : null),
        StatSpec(label: 'Active shops', value: jsNumber(kpis.activeShops), delta: 'Taking orders now', icon: LucideIcons.store, onPressed: () => openAdminTab(context, ref, '/shops', {'status': 'approved'})),
        StatSpec(label: 'Customers', value: jsNumber(kpis.customers), delta: 'Signed-up accounts', icon: LucideIcons.users, onPressed: () => context.go('/more/customers')),
      ]),
      ListSection(
        header: 'Needs attention',
        headerIcon: LucideIcons.triangle_exclamation_point,
        headerSubtitle: needs.isEmpty ? 'Nothing to triage' : '$itemCount ${itemCount == 1 ? 'item' : 'items'} to triage',
        children: [
        if (needs.isNotEmpty)
          for (var i = 0; i < needs.length; i++)
            StaggeredIn(
              key: ValueKey(needs[i].$1),
              index: i,
              child: Builder(builder: (context) {
                final row = _attentionRows[needs[i].$1]!;
                final count = needs[i].$2;
                return ListRow(
                  icon: row.icon,
                  iconTone: row.tone,
                  title: row.title,
                  trailing: AnimatedSwitcher(
                    duration: Motion.of(context, Motion.press),
                    child: CountPill(
                      key: ValueKey(count),
                      count: count,
                      tone: row.tone == TileTone.danger ? StatusTone.danger : (row.tone == TileTone.warning ? StatusTone.warning : StatusTone.neutral),
                    ),
                  ),
                  chevron: true,
                  onPressed: () => row.open(context, ref),
                  semanticLabel: '${row.title}: $count',
                );
              }),
            )
        else
          const ListRow(icon: LucideIcons.circle_check, iconTone: TileTone.success, title: 'Nothing needs attention.', subtitle: 'Reviews, refunds, payouts and tickets are all clear.'),
      ]),
      ListSection(
        header: 'Orders, last 30 days',
        headerIcon: LucideIcons.shopping_bag,
        headerSubtitle: 'Orders placed per day',
        headerTrailing: PbText(jsNumber(orderTotal), variant: TextVariant.calloutStrong, tabular: true),
        children: [Padding(padding: const EdgeInsets.all(16), child: BarChart(points: orders30, semanticLabel: 'Orders per day for the last 30 days'))],
      ),
      ListSection(
        header: 'GMV, last 30 days',
        headerIcon: LucideIcons.indian_rupee,
        headerSubtitle: 'Paid orders that still earn money',
        headerTrailing: PbText(formatMoneyFixed(gmv30.fold<double>(0, (sum, point) => sum + point.value)), variant: TextVariant.calloutStrong, tabular: true),
        children: [Padding(padding: const EdgeInsets.all(16), child: BarChart(points: gmv30, semanticLabel: 'GMV per day for the last 30 days', formatValue: formatMoneyFixed))],
      ),
      if (topShops.isNotEmpty)
        ListSection(header: 'Top shops, 30 days', headerIcon: LucideIcons.trophy, headerSubtitle: 'By GMV', headerActionLabel: 'All shops', headerAction: () => openAdminTab(context, ref, '/shops', {'status': 'approved'}), children: [
          for (var index = 0; index < topShops.length && index < 5; index++)
            ListRow(
              leading: Avatar(initials: '${index + 1}', size: 28),
              leadingWidth: 28,
              title: '${topShops[index]['business_legal_name'] ?? ''}',
              subtitle: '${jsNumber(toFiniteNumber(topShops[index]['orders_count']) ?? 0)} orders',
              value: formatMoneyFixed(topShops[index]['revenue']),
              onPressed: () => AdminNav.openShop(context, '${topShops[index]['vendor_id']}'),
            ),
        ]),
      if (!data.containsKey('attention')) const PbBanner(inset: true, tone: BannerTone.info, text: "This server doesn't report the attention counts yet. Showing what it does report."),
      const PageIntro('GMV counts paid orders that still earn money. Figures refresh every minute.'),
    ], context.spacing.sectionGap));
  }
}
