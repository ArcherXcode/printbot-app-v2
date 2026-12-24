import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_theme.dart';
import '../../features/fees/fee_widgets.dart';
import '../../features/fees/fees.dart';
import '../../core/api/json.dart';
import '../../core/theme/tokens.dart';
import '../../features/offline/offline.dart';
import '../../features/orders/invoices.dart';
import '../../ui/ui.dart';
import 'data/vendor_api.dart';
import 'logic/vendor_format.dart';

/// "3 orders · paid on 5 Nov · ₹40 taken back for refunds".
String nextPayoutLine(Json summary) {
  final next = asJson(summary['next_payout']);
  final parts = [pluralize(asInt(next['orders']) ?? 0, 'order'), 'paid on ${shortDay('${next['cycle_ends_at'] ?? ''}')}'];
  final deductions = toFiniteNumber(next['deductions']) ?? 0;
  if (deductions > 0) parts.add('${formatPrice(deductions)} taken back for refunds');
  return parts.join(' · ');
}

/// Last 30 days, from sales to what the shop earned.
List<BreakdownLine> last30Lines(Json summary) {
  final last = asJson(summary['last_30_days']);
  return [
    BreakdownLine(key: 'sales', label: 'Sales', hint: '${pluralize(asInt(last['orders']) ?? 0, 'order')} collected or closed', amount: toFiniteNumber(last['sales'])),
    BreakdownLine(key: 'gst', label: 'GST inside your prices (${formatPercent(summary['gst_percent'])})', hint: 'For your GST return. Not taken off.', amount: toFiniteNumber(last['gst_included']), kind: LineKind.info),
    BreakdownLine(key: 'gateway', label: 'Payment processing', hint: '${formatPercent(summary['gateway_fee_percent'])} of each order + GST', amount: toFiniteNumber(last['gateway_fee']), kind: LineKind.minus),
    BreakdownLine(key: 'commission', label: 'PrintBot commission', amount: toFiniteNumber(last['commission']), kind: LineKind.minus),
    BreakdownLine(key: 'commission_gst', label: 'GST on commission', amount: toFiniteNumber(last['commission_gst']), kind: LineKind.minus),
    BreakdownLine(key: 'earnings', label: 'Your earnings', amount: toFiniteNumber(last['earnings']), kind: LineKind.total),
  ];
}

/// Shop Earnings (expoPrintbotApp app/(private)/(tabs)/(stats)/stats.tsx): brand header with the next payout so far (and
/// the cycle end date) → stat cards → last 30 days from sales to earnings → sales chart → payouts (tap for the breakdown
/// and PrintBot's fees invoice) → payments.
class EarningsScreen extends ConsumerStatefulWidget {
  const EarningsScreen({super.key});

  @override
  ConsumerState<EarningsScreen> createState() => _EarningsScreenState();
}

class _EarningsScreenState extends ConsumerState<EarningsScreen> {
  int _range = 14;

  Future<void> _refresh() async {
    Future<void> quiet(Future<Object?> future) => future.then<void>((_) {}, onError: (_) {});
    await Future.wait([
      quiet(ref.refresh(vendorDashboardProvider.future)),
      quiet(ref.refresh(payoutSummaryProvider.future)),
      quiet(ref.refresh(payoutsProvider.future)),
      quiet(ref.refresh(vendorPaymentsProvider.future)),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final query = ref.watch(vendorDashboardProvider);
    final summaryQuery = ref.watch(payoutSummaryProvider);
    final payouts = ref.watch(payoutsProvider);
    final payments = ref.watch(vendorPaymentsProvider);
    final data = query.value;
    final summary = summaryQuery.value;
    final summaryLoading = summaryQuery.isLoading && !summaryQuery.hasValue;
    final dataLoading = query.isLoading && !query.hasValue;

    ({List<ChartPoint> chart, double total, double orders})? derived;
    if (data != null) {
      final graphs = asJson(data['graphs']);
      final revenue = asJsonList(graphs['revenue_last_30_days']);
      final orders = asJsonList(graphs['orders_last_30_days']);
      List<Json> last(List<Json> list) => list.length > _range ? list.sublist(list.length - _range) : list;
      derived = (
        chart: [for (final point in last(revenue)) ChartPoint(shortDay('${point['date'] ?? ''}'), toFiniteNumber(point['amount']) ?? 0)],
        total: last(revenue).fold(0.0, (sum, point) => sum + (toFiniteNumber(point['amount']) ?? 0)),
        orders: last(orders).fold(0.0, (sum, point) => sum + (toFiniteNumber(point['count']) ?? 0)),
      );
    }

    final paymentRows = payments.value ?? const <Json>[];
    final payoutPages = payouts.value;
    final payoutRows = payoutPages?.items ?? const <Json>[];
    final cycle = summary != null ? toPayoutCycle(summary['payout_cycle']) : null;
    final laterPayouts = asJsonList(summary?['later_payouts']).where((payout) => (asInt(payout['orders']) ?? 0) > 0).toList();
    final onHoldJson = asJson(summary?['on_hold']);
    final onHold = (asInt(onHoldJson['orders']) ?? 0) > 0 ? onHoldJson : null;
    final inProgress = asJson(summary?['in_progress']);
    final awaiting = asJson(summary?['awaiting_transfer']);

    // The voltrack page header: "Earnings", the payout cycle and commission under it.
    final header = PageHeader(
      title: 'Earnings',
      back: false,
      subtitle: summary != null
          ? '${cycleLabel(summary['payout_cycle'])} payouts · ${formatPercent(summary['commission_percent'])} commission + GST'
          : 'What you earn, your payouts and payments.',
    );
    // Sales per day, oldest first, for the KPI sparklines.
    final revenue = [for (final point in asJsonList(asJson(data?['graphs'])['revenue_last_30_days'])) toFiniteNumber(point['amount']) ?? 0.0];
    final week = revenue.length > 7 ? revenue.sublist(revenue.length - 7) : revenue;

    final loading = dataLoading && summaryLoading;
    final failed = data == null && summary == null && !query.isLoading && !summaryQuery.isLoading;

    final List<Widget?> body;
    if (loading) {
      body = [const SkeletonRows(count: 5)];
    } else if (failed) {
      body = [
        EmptyState(
          tone: TileTone.danger,
          title: "Couldn't load your earnings.",
          message: 'Pull down to try again.',
          actionLabel: 'Try again',
          onAction: () {
            ref.invalidate(vendorDashboardProvider);
            ref.invalidate(payoutSummaryProvider);
          },
        ),
      ];
    } else {
      final summaryJson = asJson(data?['summary']);
      body = [
        offlineNotice(ref, const [vendorDashboardSlot, payoutSummarySlot, vendorPayoutsSlot, vendorPaymentsSlot]),
        if (summaryQuery.hasError && !summaryQuery.isLoading)
          PbBanner(inset: true, tone: BannerTone.warning, text: "Couldn't load your payout summary.", actionLabel: 'Try again', onAction: () => ref.invalidate(payoutSummaryProvider)),
        // KPI tiles (the voltrack `StatGrid`): the payouts, then today's sales and the queue.
        if (summary != null || data != null)
          StatGrid(stats: [
            if (summary != null) ...[
              StatSpec(
                label: 'Next payout so far',
                value: formatPrice(asJson(summary['next_payout'])['amount']),
                delta: nextPayoutLine(summary),
                icon: LucideIcons.wallet,
                tone: TileTone.success,
              ),
              StatSpec(
                label: 'On the way',
                value: formatPrice(inProgress['amount']),
                delta: '${pluralize(asInt(inProgress['orders']) ?? 0, 'order')} not collected yet',
                icon: LucideIcons.hourglass,
                tone: TileTone.neutral,
              ),
            ],
            if (data != null) ...[
              StatSpec(
                label: 'Sales today',
                value: formatPrice(summaryJson['today_revenue']),
                delta: pluralize(asInt(summaryJson['today_orders']) ?? 0, 'order'),
                icon: LucideIcons.calendar_days,
                tone: TileTone.brand,
                spark: week.length > 1 ? week : null,
              ),
              StatSpec(
                label: 'In the queue',
                value: '${(asInt(summaryJson['queue_waiting']) ?? 0) + (asInt(summaryJson['queue_processing']) ?? 0)}',
                delta: '${asInt(summaryJson['new_orders_count']) ?? 0} new · ${asInt(summaryJson['queue_processing']) ?? 0} in progress',
                icon: LucideIcons.printer,
                tone: TileTone.documents,
              ),
            ],
            if (summary != null && (asInt(awaiting['payouts']) ?? 0) > 0)
              StatSpec(
                label: 'Awaiting transfer',
                value: formatPrice(awaiting['amount']),
                delta: '${pluralize(asInt(awaiting['payouts']) ?? 0, 'payout')} on the way to your bank',
                icon: LucideIcons.arrow_left_right,
                tone: TileTone.brand,
              ),
          ]),
        if (laterPayouts.isNotEmpty || onHold != null)
          ListSection(header: 'Not in the next payout', headerIcon: LucideIcons.calendar_clock, children: [
            for (final payout in laterPayouts)
              ListRow(
                icon: LucideIcons.calendar_clock,
                iconTone: TileTone.brand,
                title: 'Paid on ${shortDay('${payout['cycle_ends_at'] ?? ''}')}',
                subtitle: '${pluralize(asInt(payout['orders']) ?? 0, 'order')} placed while you were on a longer payout cycle.',
                value: formatPrice(payout['amount']),
              ),
            if (onHold != null)
              ListRow(
                icon: LucideIcons.hourglass,
                iconTone: TileTone.warning,
                title: 'On hold',
                subtitle: "${pluralize(asInt(onHold['orders']) ?? 0, 'order')} with a payment dispute, or a refund made outside PrintBot. We're sorting it out.",
                value: formatPrice(onHold['amount']),
              ),
          ]),
        if (summary != null)
          (asInt(asJson(summary['last_30_days'])['orders']) ?? 0) > 0
              ? FeeBreakdownSection(
                  header: 'Last 30 days',
                  lines: last30Lines(summary),
                  footer: 'Orders collected, or closed after the pickup window. Each order keeps the rates from when it was placed.',
                )
              : const ListSection(header: 'Last 30 days', headerIcon: LucideIcons.chart_no_axes_column, children: [
                  ListRow(title: 'No collected orders yet', subtitle: 'Your sales, fees and earnings show here once customers collect their orders.'),
                ]),
        // "Sales per day" (a design file may hide it: `sections.earnings.sales_chart`).
        if (data != null && derived != null && context.shows(DesignSection.earningsSalesChart))
          ListSection(
            header: 'Sales per day',
            headerIcon: LucideIcons.chart_column,
            headerSubtitle: '${formatPrice(derived.total)} from ${pluralize(derived.orders, 'order')}, before fees',
            children: [
              ListItem(
                padding: const EdgeInsets.all(16),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  SegmentedControl<int>(
                    semanticLabel: 'Chart range',
                    segments: const [Segment(14, '14 days'), Segment(30, '30 days')],
                    value: _range,
                    onChanged: (next) => setState(() => _range = next),
                  ),
                  const SizedBox(height: 16),
                  BarChart(points: derived.chart, semanticLabel: 'Sales per day for the last $_range days', formatValue: formatPrice),
                ]),
              ),
            ],
          ),
        ListSection(
          header: 'Payouts',
          headerIcon: LucideIcons.landmark,
          footer: payouts.hasError && !payouts.isLoading
              ? "Couldn't load payouts."
              : payoutRows.isEmpty && !payouts.isLoading
                  ? 'No payouts yet. We pay you ${summary != null ? '${cycleLabel(summary['payout_cycle']).toLowerCase()} ' : ''}for the orders collected in each cycle.'
                  : 'Tap a payout to see how it adds up and its fees invoice. Paid payouts show the bank or UTR reference.',
          children: [
            for (final payout in payoutRows) _PayoutRow(payout: payout, onOpen: () => _openPayout(payout)),
            if (payoutPages?.hasMore ?? false)
              ListRow(
                title: payoutPages!.loadingMore ? 'Loading…' : 'Show more',
                tint: true,
                chevron: false,
                disabled: payoutPages.loadingMore,
                onPressed: () => ref.read(payoutsProvider.notifier).loadMore(),
              ),
          ],
        ),
        ListSection(
          header: 'Recent payments',
          headerIcon: LucideIcons.receipt,
          footer: payments.hasError && !payments.isLoading ? "Couldn't load payments." : (paymentRows.isEmpty && !payments.isLoading ? 'No payments yet.' : null),
          children: [
            for (final payment in paymentRows)
              () {
                final orderId = asString(payment['order_id']);
                // A refund outranks "Paid" (same as Payments and the web app).
                final refund = asString(payment['refund_status']);
                final badge = refund != null ? refundBadge(refund) : paymentBadge(payment['order_status'] == 'REFUNDED' ? 'refunded' : payment['status']);
                return ListRow(
                  icon: LucideIcons.indian_rupee,
                  iconTone: tileToneOf(badge.tone),
                  title: formatPrice(payment['amount']),
                  subtitle: [orderId != null ? orderRef(orderId) : null, formatDateTimeOf(payment['paid_at'] ?? payment['created_at'])].whereType<String>().join(' · '),
                  trailing: Pill(label: badge.label, tone: badge.tone),
                  onPressed: orderId != null ? () => context.push('/vendor-order/$orderId') : null,
                );
              }(),
          ],
        ),
        ListSection(
          footer: const Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            PbText(
              "Prices include GST. Payment processing and PrintBot's commission come off each order; the rest is paid to your bank. Change your payout cycle in Settings.",
              variant: TextVariant.footnote,
              tone: TextTone.textTertiary,
            ),
            SizedBox(height: 6),
            PbText('Your full sales register (CSV for your GST return) is in the PrintBot web dashboard.', variant: TextVariant.footnote, tone: TextTone.textTertiary),
          ]),
          children: [
            ListRow(
              icon: LucideIcons.calculator,
              iconTone: TileTone.success,
              title: 'What you receive',
              subtitle: summary != null
                  ? '${cycleLabel(summary['payout_cycle'])} payouts · ${formatPercent(summary['commission_percent'])} commission + GST'
                  : 'Fee breakdown and price calculator',
              onPressed: () => showFeeCalculatorSheet(context, cycle: cycle),
            ),
          ],
        ),
      ];
    }

    return PbScreen(
      navBar: NavBarStyle.none,
      header: header,
      onRefresh: _refresh,
      children: [
        SmoothSwitcher(
          child: Column(
            key: ValueKey(loading ? 'loading' : (failed ? 'failed' : 'content')),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (index, child) in spaced(body, context.spacing.sectionGap).indexed) index.isEven ? StaggeredIn(index: index ~/ 2, child: child) : child,
            ],
          ),
        ),
      ],
    );
  }

  void _openPayout(Json payout) => openPbSheet<void>(context, (_) => PayoutSheet(payout: payout));
}

class _PayoutRow extends StatelessWidget {
  const _PayoutRow({required this.payout, required this.onOpen});
  final Json payout;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final badge = shopPayoutBadge(payout['status'], payout['payout_status']);
    final start = asString(payout['period_start']);
    final end = asString(payout['period_end']);
    final period = start != null && end != null ? '${shortDay(start)} – ${shortDay(end)}' : null;
    final paid = '${payout['status'] ?? ''}'.toLowerCase() == 'completed';
    final itemised = hasPayoutBreakdown(payout);
    final openable = itemised || asString(payout['invoice_id']) != null || asString(payout['credit_note_id']) != null;
    final fees = (toFiniteNumber(payout['gateway_fee']) ?? 0) + (toFiniteNumber(payout['commission']) ?? 0) + (toFiniteNumber(payout['commission_gst']) ?? 0);
    final breakdown = itemised ? '${pluralize(toFiniteNumber(payout['order_count']) ?? 0, 'order')} · ${formatPrice(payout['gross_amount'])} sales − ${formatPrice(fees)} fees' : null;
    final paidLine = paid
        ? [asString(payout['paid_at']) != null ? 'Paid ${formatDate(payout['paid_at'])}' : null, asString(payout['reference']) != null ? 'Ref ${payout['reference']}' : null].whereType<String>().join(' · ')
        : null;
    final subtitle = [period, breakdown].whereType<String>().join('\n');
    return ListRow(
      icon: LucideIcons.landmark,
      iconTone: tileToneOf(badge.tone),
      title: formatPrice(payout['amount']),
      subtitle: subtitle.isEmpty ? null : subtitle,
      detail: paidLine == null || paidLine.isEmpty ? null : paidLine,
      trailing: Pill(label: badge.label, tone: badge.tone),
      onPressed: openable ? onOpen : null,
      semanticHint: openable ? 'Shows how this payout adds up' : null,
    );
  }
}

/// One payout: sales − fees (− refunds taken back) = what was paid, plus its status, bank reference and PrintBot's fees
/// invoice (and credit note) for it.
class PayoutSheet extends ConsumerStatefulWidget {
  const PayoutSheet({super.key, required this.payout});
  final Json payout;

  @override
  ConsumerState<PayoutSheet> createState() => _PayoutSheetState();
}

class _PayoutSheetState extends ConsumerState<PayoutSheet> {
  /// The document whose link is on its way.
  String? _opening;

  Future<void> _open(String invoiceId) async {
    if (_opening != null) return;
    setState(() => _opening = invoiceId);
    await openInvoice(ref, invoiceId);
    if (mounted) setState(() => _opening = null);
  }

  @override
  Widget build(BuildContext context) {
    final payout = widget.payout;
    final lines = payoutLines(payout, resultLabel: 'Paid to you');
    final badge = shopPayoutBadge(payout['status'], payout['payout_status']);
    final start = asString(payout['period_start']);
    final end = asString(payout['period_end']);
    final period = start != null && end != null ? '${shortDay(start)} – ${shortDay(end)}' : null;
    final invoiceId = asString(payout['invoice_id']);
    final invoiceNumber = asString(payout['invoice_number']);
    final creditId = asString(payout['credit_note_id']);
    final creditNumber = asString(payout['credit_note_number']);
    final close = Navigator.of(context).pop;
    return PbSheet(
      title: 'Payout',
      cancelLabel: 'Close',
      action: SheetAction(label: 'Done', onPressed: () => close()),
      children: [
        if (lines != null) FeeBreakdownSection(header: period != null ? 'Orders from $period' : 'How it adds up', lines: lines, footer: 'Prices include GST. The fees on each order were set when it was placed.'),
        ListSection(children: [
          ListRow(title: 'Status', trailing: Pill(label: badge.label, tone: badge.tone)),
          if (asString(payout['paid_at']) != null) ListRow(title: 'Paid on', value: formatDate(payout['paid_at'])),
          if (asString(payout['reference']) != null) ListRow(title: 'Bank reference', value: '${payout['reference']}', monoValue: true),
          if (invoiceId != null && invoiceNumber != null)
            InvoiceRow(invoice: {'id': invoiceId, 'kind': 'fees', 'number': invoiceNumber}, subtitle: 'From PrintBot', opening: _opening == invoiceId, onOpen: _open),
          if (creditId != null && creditNumber != null)
            InvoiceRow(invoice: {'id': creditId, 'kind': 'fees_credit', 'number': creditNumber}, subtitle: 'For refunded orders', opening: _opening == creditId, onOpen: _open),
        ]),
      ],
    );
  }
}
