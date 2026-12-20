/// Shop fees, worked out exactly like the API (expoPrintbotApp lib/fees/fees.ts, nestPrintbotBackend
/// `libs/orders/src/fees.ts`), the public fee schedule (`GET /fees`) and money breakdowns in words
/// (components/fees/FeeBreakdown.tsx). Used by shop sign-up, Account, the shop's Earnings, prices and order ticket, and
/// admin.
///
/// Prices include GST; customers pay exactly that price. From each order: the payment processing fee (gateway % of the
/// total, plus GST on it) comes off first, what's left is the payout amount, PrintBot's commission is a % of the payout
/// amount (set by the payout cycle) plus GST on it, and the rest is the shop's. Rates always come from the server:
/// nothing here hard-codes a rate.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/session.dart';
import '../../core/api/json.dart';
import '../../core/format.dart';
import '../../data/status.dart';
import '../orders/common.dart';

// ---------------------------------------------------------------------------------------------------------------
// Payout cycles
// ---------------------------------------------------------------------------------------------------------------

/// Payout cycles in days.
const payoutCycles = [1, 7, 15, 30];

/// New shops get weekly payouts unless they choose otherwise (API default).
const defaultPayoutCycle = 7;

/// Names only (the API sends the same `label`); rates never live here.
const _cycleLabels = {1: 'Daily', 7: 'Weekly', 15: 'Every 15 days', 30: 'Monthly'};

/// Fits a four-segment control on a phone.
const _cycleShortLabels = {1: 'Daily', 7: 'Weekly', 15: '15 days', 30: 'Monthly'};

bool isPayoutCycle(Object? value) => payoutCycles.contains(toFiniteNumber(value));

/// A stored cycle, or weekly for anything unexpected (same rule as the API).
int toPayoutCycle(Object? value) => isPayoutCycle(value) ? toFiniteNumber(value)!.toInt() : defaultPayoutCycle;

String cycleLabel(Object? value) => _cycleLabels[toPayoutCycle(value)]!;
String cycleShortLabel(Object? value) => _cycleShortLabels[toPayoutCycle(value)]!;

/// "every day" / "every week" … for sentences ("We pay you every week").
String cycleSentence(Object? value) => switch (toPayoutCycle(value)) {
      1 => 'every day',
      7 => 'every week',
      15 => 'every 15 days',
      _ => 'every month',
    };

// ---------------------------------------------------------------------------------------------------------------
// The maths
// ---------------------------------------------------------------------------------------------------------------

/// Rounds to paise, half up (JavaScript's `Math.round((value + Number.EPSILON) * 100) / 100`): the same rounding the
/// API uses at every step.
double roundPaise(num value) => ((value + 2.220446049250313e-16) * 100 + 0.5).floorToDouble() / 100;

/// The rates a calculation needs (from `GET /fees` or `GET /admin/fees`).
class FeeRates {
  const FeeRates({required this.gstPercent, required this.gatewayFeePercent, required this.commissionPercent});
  final double gstPercent, gatewayFeePercent;

  /// Commission before GST for one payout cycle.
  final double commissionPercent;
}

/// One price worked through the fees.
class Earnings {
  const Earnings({
    required this.total,
    required this.gstIncluded,
    required this.gatewayFee,
    required this.payoutAmount,
    required this.commission,
    required this.commissionGst,
    required this.vendorEarning,
  });

  final double total;

  /// GST already inside the price.
  final double gstIncluded;

  /// Payment processing fee including GST.
  final double gatewayFee;

  /// Total minus the processing fee: what the commission is charged on.
  final double payoutAmount;
  final double commission, commissionGst;

  /// What the shop receives.
  final double vendorEarning;
}

Earnings computeEarnings(num price, FeeRates rates) {
  final gst = rates.gstPercent / 100;
  final total = roundPaise(price.isFinite && price > 0 ? price : 0);
  final gatewayFee = roundPaise(total * (rates.gatewayFeePercent / 100) * (1 + gst));
  final payoutAmount = roundPaise(total - gatewayFee);
  final commission = roundPaise(payoutAmount * (rates.commissionPercent / 100));
  final commissionGst = roundPaise(commission * gst);
  return Earnings(
    total: total,
    gstIncluded: roundPaise(total - total / (1 + gst)),
    gatewayFee: gatewayFee,
    payoutAmount: payoutAmount,
    commission: commission,
    commissionGst: commissionGst,
    vendorEarning: roundPaise(payoutAmount - commission - commissionGst),
  );
}

/// `4%` / `2.36%` / `0.5%`; "—" when it isn't a number.
String formatPercent(Object? value) {
  final n = toFiniteNumber(value);
  return n == null ? '—' : '${jsNumber(roundPaise(n))}%';
}

/// Reads a typed rupee amount ("1,250.5", "₹ 99"); null when it isn't a usable price.
double? parseRupees(String text) {
  final clean = text.replaceAll(RegExp(r'[₹,\s]'), '');
  if (clean.isEmpty || clean == '.' || !RegExp(r'^\d{0,7}(\.\d{0,2})?$').hasMatch(clean)) return null;
  return double.tryParse(clean.endsWith('.') ? '${clean}0' : clean);
}

/// A percentage with up to two decimals inside [0, max] ("2", "2.5", "18%"); null otherwise (the admin fees form).
double? readPercent(String text, num max) {
  final clean = text.trim().replaceFirst(RegExp(r'%$'), '');
  if (!RegExp(r'^\d{1,2}(\.\d{0,2})?$').hasMatch(clean)) return null;
  final value = double.parse(clean.endsWith('.') ? '${clean}0' : clean);
  return value >= 0 && value <= max ? value : null;
}

// ---------------------------------------------------------------------------------------------------------------
// The schedule (`GET /fees`)
// ---------------------------------------------------------------------------------------------------------------

/// One payout cycle in `GET /fees`, with the API's worked example (a ₹100 order).
class FeeCycle {
  const FeeCycle({required this.days, required this.label, required this.commissionPercent, this.exampleTotal, this.exampleVendorEarning});
  final int days;
  final String label;

  /// PrintBot's commission before GST, as a % of the payout amount.
  final double commissionPercent;
  final double? exampleTotal, exampleVendorEarning;
}

/// `GET /fees` (public): every rate shops pay, with a ₹100 example per payout cycle.
class FeeSchedule {
  const FeeSchedule({required this.gstPercent, required this.gatewayFeePercent, required this.gatewayFeeWithGstPercent, required this.cycles});
  final double gstPercent, gatewayFeePercent, gatewayFeeWithGstPercent;
  final List<FeeCycle> cycles;

  factory FeeSchedule.fromJson(Json json) => FeeSchedule(
        gstPercent: toFiniteNumber(json['gst_percent']) ?? 0,
        gatewayFeePercent: toFiniteNumber(json['gateway_fee_percent']) ?? 0,
        gatewayFeeWithGstPercent: toFiniteNumber(json['gateway_fee_with_gst_percent']) ?? 0,
        cycles: [
          for (final cycle in asJsonList(json['cycles']))
            if (isPayoutCycle(cycle['days']))
              FeeCycle(
                days: toPayoutCycle(cycle['days']),
                label: asString(cycle['label']) ?? cycleLabel(cycle['days']),
                commissionPercent: toFiniteNumber(cycle['commission_percent']) ?? 0,
                exampleTotal: toFiniteNumber(asJson(cycle['example'])['total']),
                exampleVendorEarning: toFiniteNumber(asJson(cycle['example'])['vendor_earning']),
              ),
        ],
      );

  FeeCycle? cycle(int days) {
    for (final entry in cycles) {
      if (entry.days == days) return entry;
    }
    return null;
  }
}

/// One cycle's rates from the schedule, in the shape [computeEarnings] takes; null when either is missing.
FeeRates? cycleRates(FeeSchedule? fees, int cycle) {
  final entry = fees?.cycle(cycle);
  if (fees == null || entry == null) return null;
  return FeeRates(gstPercent: fees.gstPercent, gatewayFeePercent: fees.gatewayFeePercent, commissionPercent: entry.commissionPercent);
}

/// "4% commission + GST · you receive ₹93.03 from a ₹100 order", from the API's worked example.
String? cycleSummary(FeeSchedule? fees, int cycle) {
  final entry = fees?.cycle(cycle);
  if (entry == null) return null;
  return '${formatPercent(entry.commissionPercent)} commission + GST · you receive ${formatMoney(entry.exampleVendorEarning)} from a ${formatMoney(entry.exampleTotal)} order';
}

/// The public fee schedule (sign-up, calculator, payout cycle choice, the shop's prices), loaded while a screen shows it
/// (Expo's `useFees`).
final feesProvider = FutureProvider.autoDispose<FeeSchedule>(
  (ref) async => FeeSchedule.fromJson(asJson(await ref.read(apiClientProvider).get('/fees'))),
  retry: queryRetry,
);

// ---------------------------------------------------------------------------------------------------------------
// Breakdowns in words (components/fees/FeeBreakdown.tsx)
// ---------------------------------------------------------------------------------------------------------------

/// `minus` lines are taken off ("−₹2.36") and `plus` lines added ("+₹50", what PrintBot pays towards its offers);
/// `info` lines are shown for reference but are not part of the sum (the GST inside a price); `total` is the result.
enum LineKind { amount, minus, plus, info, total }

/// One line of a money breakdown.
class BreakdownLine {
  const BreakdownLine({required this.key, required this.label, this.hint, required this.amount, this.kind = LineKind.amount});
  final String key, label;

  /// Plain-words explanation under the label.
  final String? hint;
  final double? amount;
  final LineKind kind;
}

/// `formatPrice` (shops: "₹93.03", "₹100") or `formatMoneyFixed` (admin: "₹100.00").
typedef MoneyFormat = String Function(Object? value);

/// "−₹2.36" / "+₹50" / "₹100"; "—" without an amount.
String signedAmount(double? amount, LineKind kind, MoneyFormat format) {
  if (amount == null) return '—';
  if (kind == LineKind.minus) return '−${format(amount.abs())}';
  return kind == LineKind.plus ? '+${format(amount.abs())}' : format(amount);
}

/// Rates used to explain a breakdown in words; any of them may be unknown.
class BreakdownRates {
  const BreakdownRates({this.gstPercent, this.gatewayFeePercent, this.commissionPercent, this.cycle});
  final double? gstPercent, gatewayFeePercent, commissionPercent;
  final int? cycle;
}

/// The coupon an order was placed with (`coupon` and `subtotal` on `GET /orders/:id`).
class BreakdownOffer {
  const BreakdownOffer({required this.code, required this.fundedBy, required this.discount, this.subtotal});
  final String code, fundedBy;
  final double discount;
  final double? subtotal;
}

BreakdownOffer? orderOffer(Json order) {
  final coupon = order['coupon'];
  if (coupon is! Map) return null;
  final json = asJson(coupon);
  return BreakdownOffer(code: '${json['code'] ?? ''}', fundedBy: '${json['funded_by'] ?? ''}', discount: toFiniteNumber(json['discount']) ?? 0, subtotal: toFiniteNumber(order['subtotal']));
}

/// The money fields a breakdown reads, from a calculation or an order's `earnings` (where any may be missing).
class EarningsFigures {
  const EarningsFigures({this.total, this.gstIncluded, this.gatewayFee, this.payoutAmount, this.commission, this.commissionGst, this.vendorEarning, this.offerDiscount = 0});

  factory EarningsFigures.fromEarnings(Earnings e) => EarningsFigures(
        total: e.total,
        gstIncluded: e.gstIncluded,
        gatewayFee: e.gatewayFee,
        payoutAmount: e.payoutAmount,
        commission: e.commission,
        commissionGst: e.commissionGst,
        vendorEarning: e.vendorEarning,
      );

  /// `earnings` on `GET /orders/:id`, with the order's total.
  factory EarningsFigures.fromOrder(Json earnings, Object? total) => EarningsFigures(
        total: toFiniteNumber(total),
        gstIncluded: toFiniteNumber(earnings['gst_included']),
        gatewayFee: toFiniteNumber(earnings['gateway_fee']),
        payoutAmount: toFiniteNumber(earnings['payout_amount']),
        commission: toFiniteNumber(earnings['commission']),
        commissionGst: toFiniteNumber(earnings['commission_gst']),
        vendorEarning: toFiniteNumber(earnings['vendor_earning']),
        offerDiscount: toFiniteNumber(earnings['offer_discount']) ?? 0,
      );

  final double? total, gstIncluded, gatewayFee, payoutAmount, commission, commissionGst, vendorEarning;
  final double offerDiscount;
}

/// Price → what the shop receives, step by step (calculator and order ticket). The GST inside the price is shown for
/// the shop's GST return; it is not taken off. With a shop's own offer the price starts at the shop's price less the
/// offer ("Your offer CODE −₹X"); with PrintBot's, PrintBot pays its part on top of what the customer paid ("Paid by
/// PrintBot (offer CODE) +₹X"), so the fees and the earning are on the full price.
List<BreakdownLine> earningsLines(
  EarningsFigures earnings,
  BreakdownRates rates, {
  String? totalLabel,
  String? resultLabel,
  String? gstHint,
  String? shopOfferLabel,
  String? priceLabel,
  BreakdownOffer? offer,
}) {
  final total = earnings.total;
  final gst = rates.gstPercent;
  final gateway = rates.gatewayFeePercent;
  final commission = rates.commissionPercent;
  final paidByPrintBot = earnings.offerDiscount;
  final shopOffer = offer != null && offer.fundedBy == 'shop' && offer.discount > 0 ? offer : null;
  return [
    if (shopOffer != null && total != null) ...[
      BreakdownLine(key: 'price', label: priceLabel ?? 'Your price', amount: shopOffer.subtotal ?? total + shopOffer.discount),
      BreakdownLine(key: 'offer', label: '${shopOfferLabel ?? 'Your offer'} ${shopOffer.code}', hint: 'Taken off the price', amount: shopOffer.discount, kind: LineKind.minus),
    ],
    if (total != null) BreakdownLine(key: 'total', label: totalLabel ?? 'Customer pays', amount: total),
    if (paidByPrintBot > 0)
      BreakdownLine(
        key: 'offer_discount',
        label: 'Paid by PrintBot${offer != null && offer.code.isNotEmpty ? ' (offer ${offer.code})' : ''}',
        hint: "PrintBot's offer: fees and earning are on the full price",
        amount: paidByPrintBot,
        kind: LineKind.plus,
      ),
    BreakdownLine(
      key: 'gst',
      label: 'GST inside the price${gst != null ? ' (${formatPercent(gst)})' : ''}',
      hint: gstHint ?? 'Part of your price, for your GST return. Not taken off.',
      amount: earnings.gstIncluded,
      kind: LineKind.info,
    ),
    BreakdownLine(
      key: 'gateway',
      label: 'Payment processing',
      hint: gateway != null ? '${formatPercent(gateway)} of the order${gst != null ? ' + ${formatPercent(gst)} GST' : ' + GST'}, charged by the payment gateway' : 'Payment gateway fee, with GST',
      amount: earnings.gatewayFee,
      kind: LineKind.minus,
    ),
    BreakdownLine(key: 'payout', label: 'Payout amount', hint: "What's left after payment processing", amount: earnings.payoutAmount),
    BreakdownLine(
      key: 'commission',
      label: 'PrintBot commission',
      hint: commission != null
          ? '${formatPercent(commission)} of the payout amount${rates.cycle != null && rates.cycle != 0 ? ' (${cycleLabel(rates.cycle).toLowerCase()} payouts)' : ''}'
          : 'A share of the payout amount, set by your payout cycle',
      amount: earnings.commission,
      kind: LineKind.minus,
    ),
    BreakdownLine(key: 'commission_gst', label: 'GST on commission', hint: gst != null ? '${formatPercent(gst)} of the commission' : null, amount: earnings.commissionGst, kind: LineKind.minus),
    BreakdownLine(key: 'receive', label: resultLabel ?? 'You receive', amount: earnings.vendorEarning, kind: LineKind.total),
  ];
}

/// Where an order's money is, in plain words, for the shop ([shop]) or admin ("the shop's"). `nothing`: it was
/// cancelled before any payout, so there is nothing to show. `reversed` means a payout has already taken the money back;
/// until then a refunded, paid-out order still owes it. `hold`: PrintBot keeps the order out of payouts for now (a
/// dispute, or a refund made outside PrintBot), and why.
({bool nothing, String text, ({String title, String text})? hold}) earningNote(Json order, {bool shop = true, MoneyFormat format = formatPrice}) {
  final earnings = asJson(order['earnings']);
  final your = shop ? 'your' : "the shop's";
  final amount = format(earnings['vendor_earning']);
  final status = normalizeStatus(order['status']);
  final settled = asString(earnings['settlement_id']) != null;
  if (asBool(earnings['reversed']) == true) return (nothing: false, text: 'Refunded after it was paid out, so $amount was taken back from a later payout.', hold: null);
  if (isCancelledStatus(status)) {
    final declined = asJson(order['refund'])['status'] == 'rejected';
    if (!settled) return (nothing: true, text: declined ? 'This order was cancelled before it was collected.' : 'This order was refunded to the customer.', hold: null);
    if (!declined) return (nothing: false, text: 'Refunded after it was paid out, so $amount comes off $your next payout.', hold: null);
  }
  final reason = isCancelledStatus(status) ? null : asString(earnings['payout_hold']);
  if (settled) {
    return (
      nothing: false,
      text: shop ? 'Included in a payout. See Earnings for the transfer.' : 'Included in a payout.',
      hold: reason != null ? (title: 'Flagged after it was paid out', text: '$reason.') : null,
    );
  }
  if (reason != null) return (nothing: false, text: 'Other orders are paid out as usual.', hold: (title: 'On hold', text: "$reason. Kept out of payouts until it's sorted out."));
  if (status == 'COMPLETED' || status == 'UNCOLLECTED') return (nothing: false, text: 'Included in $your next payout.', hold: null);
  return (nothing: false, text: 'Paid in $your next payout once the customer collects the order (or the pickup window closes).', hold: null);
}

/// True when a payout carries the itemised fees (payouts made before fees were itemised don't).
bool hasPayoutBreakdown(Json payout) => toFiniteNumber(payout['gross_amount']) != null;

/// Sales + PrintBot's offers − fees (− refunds taken back) = the payout. Null for older payouts without a breakdown.
List<BreakdownLine>? payoutLines(Json payout, {String? resultLabel}) {
  final gross = toFiniteNumber(payout['gross_amount']);
  if (gross == null) return null;
  final orders = toFiniteNumber(payout['order_count']);
  final adjustments = toFiniteNumber(payout['adjustments']) ?? 0;
  final offers = toFiniteNumber(payout['offer_discount']) ?? 0;
  final cycle = toFiniteNumber(payout['payout_cycle']);
  return [
    BreakdownLine(key: 'sales', label: 'Sales', hint: orders != null ? '${pluralize(orders, 'order')}, prices include GST' : null, amount: gross),
    if (offers > 0) BreakdownLine(key: 'offers', label: 'Paid by PrintBot offers', hint: "PrintBot's part of orders placed with its coupons", amount: offers, kind: LineKind.plus),
    BreakdownLine(key: 'gateway', label: 'Payment processing', hint: 'With GST', amount: toFiniteNumber(payout['gateway_fee']), kind: LineKind.minus),
    BreakdownLine(key: 'commission', label: 'PrintBot commission', hint: cycle != null && cycle != 0 ? '${cycleLabel(cycle)} payouts' : null, amount: toFiniteNumber(payout['commission']), kind: LineKind.minus),
    BreakdownLine(key: 'commission_gst', label: 'GST on commission', amount: toFiniteNumber(payout['commission_gst']), kind: LineKind.minus),
    if (adjustments < 0) BreakdownLine(key: 'adjustments', label: 'Refunds taken back', hint: 'Orders refunded after they were paid out', amount: adjustments, kind: LineKind.minus),
    BreakdownLine(key: 'amount', label: resultLabel ?? 'Payout', amount: toFiniteNumber(payout['amount']), kind: LineKind.total),
  ];
}

/// One line per step of a payout breakdown (admin action sheets).
String? payoutSummaryText(Json payout, MoneyFormat format) {
  final lines = payoutLines(payout);
  if (lines == null) return null;
  return lines.map((line) => '${line.label}: ${signedAmount(line.amount, line.kind, format)}').join('\n');
}
