import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_error.dart';
import '../../core/api/json.dart';
import '../../core/auth/session.dart';
import '../../core/theme/tokens.dart';
import '../../features/orders/common.dart';
import '../../features/orders/orders_data.dart';
import '../../ui/ui.dart';
import 'orders/order_format.dart';
import 'payments.dart' show paymentTile;

const _pageSize = 50, _maxPages = 20;

/// One of the customer's payments, by its own id or its order's. The API lists payments (newest first) but has no
/// request for a single one, so this looks through the list.
final paymentDetailProvider = FutureProvider.autoDispose.family<Json, String>(
  (ref, id) async {
    ref.watch(ordersRevisionProvider.select((revision) => revision.payments));
    final client = ref.watch(apiClientProvider);
    for (var page = 1; page <= _maxPages; page++) {
      final rows = PageOf<Json>.fromJson(await client.get('/users/payments', query: {'page': page, 'limit': _pageSize}), (json) => json).items;
      for (final row in rows) {
        if (asString(row['id']) == id || asString(row['order_id']) == id) return row;
      }
      if (rows.length < _pageSize) break;
    }
    throw const ApiError(code: 'NOT_FOUND', message: "This payment isn't in your account.", status: 404);
  },
  retry: queryRetry,
);

/// The order and payment pages open each other inside the tab they are in (`/home`, `/orders` or `/payments`). Coming
/// from the other one, the link goes back to it instead of piling up pages.
void openPaymentPage(BuildContext context, String orderId, {required bool cameFromIt}) {
  if (cameFromIt && context.canPop()) return context.pop();
  final root = GoRouterState.of(context).uri.pathSegments.first;
  final id = Uri.encodeComponent(orderId);
  context.push(root == 'payments' ? '/payments/$id?from=order' : '/$root/payments/$id?from=order');
}

void openOrderPage(BuildContext context, String orderId, {required bool cameFromIt}) {
  if (cameFromIt && context.canPop()) return context.pop();
  final root = GoRouterState.of(context).uri.pathSegments.first;
  final id = Uri.encodeComponent(orderId);
  context.push(root == 'orders' ? '/orders/$id?from=payment' : '/$root/orders/$id?from=payment');
}

/// What the order cost: the subtotal and offer when there was one, then the total with the GST in it.
List<Widget> priceRows(Json order) {
  final discount = asDouble(order['discount']) ?? 0;
  final coupon = order['coupon'] is Map ? asJson(order['coupon']) : null;
  // With a PrintBot coupon the GST is on the full price (the shop's invoice), not on what the customer paid.
  final platformCoupon = coupon?['funded_by'] == 'platform';
  final gst = platformCoupon ? null : asDouble(order['gst_included']);
  final gstLine = platformCoupon ? 'Prices include GST' : (gst != null && gst > 0 ? 'Includes ${formatMoney(gst)} GST' : null);
  final offer = coupon != null ? 'Offer ${asString(coupon['code']) ?? ''}' : 'Offer';
  final price = formatPrice(order['total_price']);
  final total = discount > 0 ? 'Paid' : 'Total';
  return [
    if (discount > 0) ListRow(title: 'Subtotal', value: formatPrice(order['subtotal'] ?? ((asDouble(order['total_price']) ?? 0) + discount))),
    if (discount > 0)
      ListRow(title: offer, trailing: PbText('−${formatMoney(discount)}', tone: TextTone.successText, tabular: true), semanticLabel: '$offer, minus ${formatMoney(discount)}'),
    ListRow(
      title: total,
      subtitle: gstLine,
      trailing: PbText(price, variant: TextVariant.headline, tabular: true),
      semanticLabel: '$total $price${gstLine != null ? ', ${gstLine[0].toLowerCase()}${gstLine.substring(1)}' : ''}',
    ),
  ];
}

/// A payment: how much and whether it went through, its refund, what it was made of, its references, and the order it
/// paid for. Opens inside the tab it was opened from.
class PaymentDetailScreen extends ConsumerWidget {
  const PaymentDetailScreen({super.key, required this.id, this.initial, this.fromOrder = false});

  /// The payment's id, or its order's.
  final String id;

  /// The row tapped in the list: shown at once.
  final Json? initial;
  final bool fromOrder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final query = ref.watch(paymentDetailProvider(id));
    final payment = query.value ?? initial;
    final orderId = asString(payment?['order_id']);
    final order = orderId != null ? ref.watch(orderDetailProvider(orderId)).value : null;
    final Widget body;
    if (payment != null) {
      body = _PaymentBody(key: const ValueKey('payment'), payment: payment, order: order, fromOrder: fromOrder);
    } else if (query.isLoading) {
      body = const SkeletonRows(key: ValueKey('loading'), count: 5);
    } else {
      body = EmptyState(
        key: const ValueKey('error'),
        card: true,
        tone: TileTone.danger,
        title: "Couldn't load this payment.",
        message: query.error != null ? asApiError(query.error!).message : 'Check your connection and try again.',
        actionLabel: 'Try again',
        onAction: () => ref.invalidate(paymentDetailProvider(id)),
      );
    }
    return PbScreen(
      title: 'Payment details',
      header: PageHeader(title: 'Payment details', subtitle: asString(payment?['vendor_name']) ?? 'Your payment'),
      onRefresh: () async {
        if (orderId != null) ref.invalidate(orderDetailProvider(orderId));
        await ref.refresh(paymentDetailProvider(id).future).then((_) {}, onError: (_) {});
      },
      children: [SmoothSwitcher(child: body)],
    );
  }
}

class _PaymentBody extends StatelessWidget {
  const _PaymentBody({super.key, required this.payment, required this.order, required this.fromOrder});
  final Json payment;

  /// Null until it has loaded, and for a payment that never became an order.
  final Json? order;
  final bool fromOrder;

  @override
  Widget build(BuildContext context) {
    final order = this.order;
    final orderId = asString(payment['order_id']);
    final status = '${payment['status'] ?? ''}'.toLowerCase();
    final refund = order?['refund'] is Map ? asJson(order!['refund']) : null;
    final refundStatus = asString(refund?['status']) ?? asString(payment['refund_status']);
    final badge = paymentBadge(payment['status']);
    final tile = paymentTile(payment['status'], refundStatus);
    final amount = formatPrice(payment['amount']);
    final refundAmount = formatPrice(refund?['amount'] ?? payment['amount']);
    final reference = asString(payment['razorpay_payment_id']);
    final when = formatDateTimeOf(payment['paid_at'] ?? payment['created_at']);
    final needsHelp = refundStatus == 'failed' || refundStatus == 'rejected';
    void help() => context.push(orderId != null ? '/support/create?orderId=${Uri.encodeComponent(orderId)}' : '/support/create');

    final children = <Widget?>[
      ListSection(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
          child: MergeSemantics(
            child: Column(children: [
              IconTile(tile.icon, tone: tile.tone, size: 52, iconSize: 26),
              const SizedBox(height: 14),
              PbText(amount, variant: TextVariant.largeTitle, tabular: true),
              const SizedBox(height: 10),
              Pill(label: badge.label, tone: badge.tone),
              if (when != null) ...[const SizedBox(height: 10), PbText(when, variant: TextVariant.subhead, tone: TextTone.textSecondary)],
            ]),
          ),
        ),
      ]),
      if (status == 'failed')
        PbBanner(inset: true, tone: BannerTone.danger, title: "This payment didn't go through", text: asString(payment['failure_reason']) ?? 'No order was placed for it.')
      else if (orderId == null && status != 'paid')
        const PbBanner(inset: true, tone: BannerTone.info, title: 'Payment not finished', text: 'No order was placed for it.'),
      if (refundStatus != null)
        ListSection(header: 'Refund', footer: refundStatus == 'processed' ? null : (needsHelp ? "This refund didn't go through. Contact us and we'll sort it out." : refundTiming), children: [
          ListRow(title: 'Refund', value: refundAmount, trailing: Pill(label: refundBadge(refundStatus).label, tone: refundBadge(refundStatus).tone)),
          if (formatDateTimeOf(refund?['created_at']) case final date?) ListRow(title: 'Started', value: date),
          if (formatDateTimeOf(refund?['processed_at']) case final date?) ListRow(title: 'Refunded on', value: date),
          if (needsHelp) ListRow(title: 'Get help with this refund', tint: true, onPressed: help),
        ]),
      if (orderId != null)
        ListSection(header: 'Order', children: [
          ListRow(
            icon: LucideIcons.package,
            iconTone: TileTone.brand,
            title: 'Order ${orderRef(orderId)}',
            subtitle: [if (order != null) serviceLabel(order['service_type']), orderStatusLabel(order?['status'] ?? payment['order_status'])].join(' · '),
            semanticHint: 'Opens the order details',
            onPressed: () => openOrderPage(context, orderId, cameFromIt: fromOrder),
          ),
        ]),
      if (order != null) ListSection(header: 'Price', children: priceRows(order)),
      ListSection(header: 'Reference', footer: reference != null ? 'Share the payment ID if you contact support or your bank.' : null, children: [
        if (reference != null)
          ListRow(
            title: 'Payment ID',
            subtitle: reference,
            chevron: false,
            trailing: const Icon(LucideIcons.copy, size: 18),
            semanticHint: 'Copies it',
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: reference));
              Toasts.success('Payment ID copied');
            },
          ),
        ListRow(title: 'Paid to', value: asString(payment['vendor_name']) ?? 'PrintBot'),
        if (reference == null && formatDateTimeOf(payment['created_at']) != null) ListRow(title: 'Started', value: formatDateTimeOf(payment['created_at'])),
      ]),
      ListSection(children: [ListRow(icon: LucideIcons.life_buoy, iconTone: TileTone.brand, title: 'Get help with this payment', onPressed: help)]),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced(children, 20));
  }
}
