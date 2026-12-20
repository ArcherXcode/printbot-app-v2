import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/json.dart';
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

    final header = BrandHeader(
      leading: const Wordmark(onBrand: true),
      actions: const [NotificationsBell()],
      greeting: 'GMV today',
      title: kpis != null ? formatMoneyFixed(kpis.gmvToday) : (query.firstLoad ? '…' : '—'),
      subtitle: kpis != null ? '${jsNumber(kpis.ordersToday)} ${kpis.ordersToday == 1 ? 'order' : 'orders'} today' : null,
      children: [
        if (kpis != null)
          BrandChipRow(children: [
            BrandChip(label: '7 days', value: formatMoneyCompact(kpis.gmv7d), semanticLabel: 'GMV, 7 days: ${formatMoneyFixed(kpis.gmv7d)}'),
            BrandChip(label: '30 days', value: formatMoneyCompact(kpis.gmv30d), semanticLabel: 'GMV, 30 days: ${formatMoneyFixed(kpis.gmv30d)}'),
          ]),
      ],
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
      brandHeader: header,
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

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
      // The first card overlaps the brand header, so its title sits inside the card (never on brand).
      ListSection(children: [
        ListItem(
          child: Row(children: [
            Expanded(child: Semantics(header: true, child: const PbText('Needs attention', variant: TextVariant.headline))),
            if (needs.isNotEmpty) ...[
              const SizedBox(width: 8),
              AnimatedSwitcher(
                duration: Motion.of(context, Motion.press),
                child: PbText('$itemCount items', key: ValueKey(itemCount), variant: TextVariant.footnote, tone: TextTone.textSecondary, tabular: true),
              ),
            ],
          ]),
        ),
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
                    child: Pill(
                      key: ValueKey(count),
                      label: '$count',
                      tone: row.tone == TileTone.danger ? StatusTone.danger : (row.tone == TileTone.warning ? StatusTone.warning : StatusTone.accent),
                      dot: false,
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
      StatGrid(stats: [
        StatSpec(label: 'Active shops', value: jsNumber(kpis.activeShops), icon: LucideIcons.store, onPressed: () => openAdminTab(context, ref, '/shops', {'status': 'approved'})),
        StatSpec(label: 'Customers', value: jsNumber(kpis.customers), icon: LucideIcons.users, onPressed: () => context.go('/more/customers')),
      ]),
      ListSection(
        header: 'Orders, last 30 days',
        footer: '${jsNumber(orders30.fold<double>(0, (sum, point) => sum + point.value))} orders',
        children: [Padding(padding: const EdgeInsets.all(16), child: BarChart(points: orders30, semanticLabel: 'Orders per day for the last 30 days'))],
      ),
      ListSection(
        header: 'GMV, last 30 days',
        footer: formatMoneyFixed(gmv30.fold<double>(0, (sum, point) => sum + point.value)),
        children: [Padding(padding: const EdgeInsets.all(16), child: BarChart(points: gmv30, semanticLabel: 'GMV per day for the last 30 days', formatValue: formatMoneyFixed))],
      ),
      if (topShops.isNotEmpty)
        ListSection(header: 'Top shops, 30 days', children: [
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
      const Padding(
        padding: EdgeInsets.symmetric(horizontal: 20),
        child: PbText('GMV counts paid orders that still earn money. Figures refresh every minute.', variant: TextVariant.footnote, tone: TextTone.textTertiary),
      ),
    ], 24));
  }
}
