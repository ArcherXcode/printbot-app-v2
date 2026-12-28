import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_error.dart';
import '../../core/api/json.dart';
import '../../core/theme/tokens.dart';
import '../../ui/ui.dart';
import '../../features/fees/fee_widgets.dart';
import '../../features/fees/fees.dart';
import '../../features/device/contact.dart';
import '../../features/orders/invoices.dart';
import 'data/admin_api.dart';
import 'data/admin_format.dart';
import 'data/admin_links.dart';
import 'data/order_helpers.dart';
import 'widgets/admin_rows.dart';
import 'widgets/reason_sheet.dart';

/// Whether an admin can refund the order: a refundable status, paid, and no refund yet (or only a declined one).
bool isRefundable(Json order) {
  final status = normalizeStatus(order['status']);
  final payment = order['payment'];
  final paid = payment is Map ? '${payment['status']}'.toLowerCase() == 'paid' : true;
  final refund = order['refund'];
  return refundableStatuses.contains(status) && paid && (refund is! Map || refund['status'] == 'rejected');
}

/// Why the order is kept out of payouts, while the shop could still be paid for it (a dispute, a refund made at
/// Razorpay); null otherwise.
String? payoutHold(Json order) {
  final hold = asString(asJson(order['earnings'])['payout_hold'])?.trim();
  if (hold == null || hold.isEmpty || isCancelledStatus(order['status'])) return null;
  return hold;
}

/// The hold banner's text: the reason as one sentence, then what it means for the shop.
String holdBannerText(String hold, {required bool paidOut}) =>
    '${hold.replaceFirst(RegExp(r'[.\s]*$'), '.')}${paidOut ? '' : " The shop isn't paid for this order until you lift the hold."}';

/// Admin order detail (expoPrintbotApp app/(private)/admin-order/[id].tsx, §6): facts, the payout hold banner with
/// "Let into payouts" (reason), timeline, payment (with the coupon and who paid it) and refund, GST invoice, shop
/// earning, customer, shop and items; action: Refund order (reason). Refreshes every 10 s until the order is final.
class AdminOrderScreen extends ConsumerWidget {
  const AdminOrderScreen({super.key, required this.orderId});
  final String orderId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final query = ref.watch(adminOrderProvider(orderId));
    final order = query.value;
    final status = normalizeStatus(order?['status']);
    final refundable = order != null && isRefundable(order);
    final service = serviceInfo(order?['service_type']);
    final customer = asJson(order?['customer']);
    final vendor = order?['vendor'] is Map ? asJson(order!['vendor']) : null;
    final customerName = order?['customer'] is Map ? personName(customer['first_name'], customer['last_name']) : null;
    final paidOut = asString(asJson(order?['earnings'])['settlement_id']) != null;

    Future<void> refund() => showReasonSheet(
          context,
          title: 'Refund order',
          consequence:
              "${formatMoneyFixed(order?['total_price'])} goes back to the customer through Razorpay and the order is cancelled.${status == 'COMPLETED' ? ' The order was already collected.' : (status == 'UNCOLLECTED' ? " It was never collected; the shop isn't paid for it (or it's taken back from the shop's next payout)." : '')}",
          confirmLabel: 'Refund ${formatMoneyFixed(order?['total_price'])}',
          destructive: true,
          placeholder: "e.g. Shop couldn't print the file",
          hint: 'The customer and the shop see this reason.',
          onConfirm: (reason) => adminMutation(ref, (api) => api.refundOrder(orderId, reason)),
        );

    Future<void> release() => showReasonSheet(
          context,
          title: 'Let into payouts',
          consequence: paidOut
              ? "The shop was already paid for this order. Lifting the flag doesn't change any payout; do it once this is sorted out."
              : "The shop is paid for this order in its next payout. Do this only when it's sorted out, for example the dispute was decided in PrintBot's favour.",
          confirmLabel: 'Let into payouts',
          placeholder: 'e.g. Dispute won, bank letter on file',
          // The hold exactly as the server sent it, so it can refuse if it changed while this screen was open.
          onConfirm: (reason) => adminMutation(
            ref,
            (api) => api.releasePayoutHold(orderId, reason, expectedHold: asString(asJson(order?['earnings'])['payout_hold'])),
          ),
        );

    final hero = BrandHero(
      icon: service.icon,
      eyebrow: order != null ? 'Order · ${serviceLabel(order['service_type'])}' : 'Order',
      title: orderRef(order?['id'] ?? orderId),
      subtitle: order != null ? ([serviceLabel(order['service_type']), ?asString(vendor?['business_legal_name']), ?customerName].join(' · ').nullIfEmpty) : null,
      children: [
        if (order != null)
          BrandChipRow(children: [
            AnimatedSwitcher(
              duration: Motion.of(context, const Duration(milliseconds: 200)),
              child: BrandChip(key: ValueKey(status), icon: orderStatusIcon(order['status']), label: orderStatusLabel(order['status'], Audience.admin), tone: orderStatusTone(order['status'])),
            ),
          ]),
      ],
    );

    final Widget body;
    if (query.firstLoad) {
      body = const SkeletonRows(key: ValueKey('loading'), count: 6, withLeading: true);
    } else if (query.failed || order == null) {
      body = EmptyState(
        key: const ValueKey('error'),
        card: true,
        tone: TileTone.danger,
        icon: LucideIcons.receipt_text,
        title: "Couldn't load this order.",
        message: query.error != null ? asApiError(query.error!).message : null,
        actionLabel: 'Try again',
        onAction: () => ref.invalidate(adminOrderProvider(orderId)),
      );
    } else {
      body = KeyedSubtree(key: const ValueKey('content'), child: _OrderContent(order: order, onRelease: release));
    }

    return PbScreen(
      navBar: NavBarStyle.brand,
      title: orderRef(orderId),
      brandHeader: hero,
      onRefresh: () async {
        ref.invalidate(adminOrderProvider(orderId));
        try {
          await ref.read(adminOrderProvider(orderId).future);
        } catch (_) {
          // The screen shows the error.
        }
      },
      footer: refundable
          ? BottomBar(children: [PbButton(label: 'Refund order', size: ButtonSize.lg, variant: ButtonVariant.destructiveSecondary, fullWidth: true, onPressed: refund)])
          : null,
      children: [SmoothSwitcher(child: body)],
    );
  }
}

extension on String {
  String? get nullIfEmpty => isEmpty ? null : this;
  String? get nullIfBlank => trim().isEmpty ? null : this;
}

class _OrderContent extends StatelessWidget {
  const _OrderContent({required this.order, required this.onRelease});
  final Json order;
  final VoidCallback onRelease;

  @override
  Widget build(BuildContext context) {
    final status = normalizeStatus(order['status']);
    final deadline = orderDeadline(order);
    final open = const ['PAID', 'ACCEPTED', 'PRINTING'].contains(status);
    final overdue = deadline != null && open && deadline.isBefore(DateTime.now());
    final items = asJsonList(order['items']);
    final stationery = asJsonList(order['stationery_items']);
    final customer = order['customer'] is Map ? asJson(order['customer']) : null;
    final customerName = customer != null ? personName(customer['first_name'], customer['last_name']) : null;
    final vendor = order['vendor'] is Map ? asJson(order['vendor']) : null;
    final coupon = order['coupon'] is Map ? asJson(order['coupon']) : null;
    final discount = toFiniteNumber(order['discount']) ?? 0;
    final withCoupon = coupon != null && discount > 0;
    final payment = order['payment'] is Map ? asJson(order['payment']) : null;
    final refund = order['refund'] is Map ? asJson(order['refund']) : null;
    final earnings = order['earnings'] is Map ? asJson(order['earnings']) : null;
    final hold = payoutHold(order);
    final paidOut = asString(earnings?['settlement_id']) != null;
    final note = earningNote(order, shop: false, format: formatMoneyFixed);
    final total = order['total_price'];
    final platformCoupon = coupon?['funded_by'] == 'platform';
    final couponTitle = '${platformCoupon ? 'PrintBot coupon' : "Shop's offer"} ${coupon?['code'] ?? ''}';

    final HeaderFact timing = switch (status) {
      'READY' => HeaderFact('Pickup closes', formatAdminDateTime(order['pickup_closes_at']) ?? 'On hold (shop suspended)'),
      'UNCOLLECTED' => HeaderFact('Closed, not collected', formatAdminDateTime(order['uncollected_at']) ?? ''),
      _ => HeaderFact(overdue ? 'Deadline passed' : 'Deadline', open && deadline != null ? formatAdminDateTime(deadline) ?? '' : ''),
    };

    final cancelledBy = order['cancelled_by'];
    var stagger = 0;
    Widget enter(Widget child) => StaggeredIn(index: stagger++, child: child);

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
      AdminFactsCard(facts: [
        HeaderFact('Amount', formatMoneyFixed(total)),
        HeaderFact('Items', '${items.length + stationery.length}'),
        HeaderFact('Placed', formatAdminDateTime(order['created_at']) ?? ''),
        timing,
      ]),
      if (overdue) const PbBanner(inset: true, tone: BannerTone.warning, text: 'Past its deadline and not ready. The system refunds it automatically when it expires, or refund it now.'),
      if (status == 'UNCOLLECTED')
        PbBanner(
          inset: true,
          tone: BannerTone.warning,
          title: 'Not collected',
          text:
              "Nobody picked it up within the pickup window${formatAdminDateTime(order['uncollected_at']) != null ? ' (closed ${formatAdminDateTime(order['uncollected_at'])})' : ''}. The order is closed, the customer wasn't refunded and the shop is paid for it.",
        ),
      if (hold != null)
        PbBanner(
          inset: true,
          tone: BannerTone.warning,
          title: paidOut ? 'Flagged after it was paid out' : 'Kept out of payouts',
          text: holdBannerText(hold, paidOut: paidOut),
          actionLabel: 'Let into payouts',
          onAction: onRelease,
        ),
      if (isCancelledStatus(status))
        PbBanner(
          inset: true,
          tone: BannerTone.warning,
          title: cancelledBy == 'admin' ? 'Cancelled by an admin' : (cancelledBy == 'vendor' ? 'Rejected by the shop' : 'Cancelled'),
          text: asString(order['cancellation_reason']) ?? cancellationSentence(order),
        ),
      enter(OrderTimeline(order: order, audience: Audience.admin, formatTime: formatAdminDateTime)),
      enter(ListSection(header: 'Payment', children: [
        if (withCoupon) ListRow(title: 'Subtotal', value: formatMoneyFixed(toFiniteNumber(order['subtotal']) ?? (toFiniteNumber(total) ?? 0) + discount)),
        if (withCoupon)
          ListRow(
            title: couponTitle,
            subtitle: platformCoupon ? 'PrintBot pays this to the shop' : 'The shop gives this discount',
            trailing: PbText('−${formatMoneyFixed(discount)}', tone: TextTone.successText, tabular: true),
            semanticLabel: '$couponTitle, minus ${formatMoneyFixed(discount)}',
          ),
        ListRow(
          title: withCoupon ? 'Customer paid' : 'Amount',
          trailing: PbText(formatMoneyFixed(total), variant: TextVariant.bodyStrong, tabular: true),
          semanticLabel: 'Amount ${formatMoneyFixed(total)}',
        ),
        ListRow(title: 'Payment', trailing: _Badge(paymentBadge(payment?['status'] ?? 'paid'))),
        if (asString(payment?['razorpay_order_id']) != null) ListRow(title: 'Razorpay order', value: asString(payment!['razorpay_order_id']), monoValue: true),
        if (refund != null)
          ListRow(
            title: 'Refund',
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              PbText(formatMoneyFixed(refund['amount']), variant: TextVariant.bodyStrong, tabular: true),
              const SizedBox(width: 8),
              _Badge(refundBadge(refund['status']), dot: false),
            ]),
            semanticLabel: 'Refund ${formatMoneyFixed(refund['amount'])}, ${refundBadge(refund['status']).label}',
          ),
        if (asString(refund?['processed_at']) != null) ListRow(title: 'Refunded on', value: formatAdminDateTime(refund!['processed_at'])),
      ])),
      if (asJsonList(order['invoices']).isNotEmpty) enter(InvoiceSection(invoices: asJsonList(order['invoices']), format: formatMoneyFixed)),
      if (earnings != null)
        enter(FeeBreakdownSection(
          header: 'Shop earning',
          format: formatMoneyFixed,
          lines: earningsLines(
            EarningsFigures.fromOrder(earnings, total),
            BreakdownRates(feePercent: toFiniteNumber(earnings['fee_percent']), cycle: toCount(earnings['payout_cycle'])),
            totalLabel: coupon != null ? 'Customer paid' : 'Order total',
            resultLabel: 'Shop receives',
            gstHint: "Part of the price, the shop's GST. Not taken off.",
            priceLabel: "Shop's price",
            shopOfferLabel: "Shop's offer",
            offer: orderOffer(order),
            admin: true,
          ),
          footer: note.nothing ? 'Not paid out. ${note.text}' : '${note.text} Fees were fixed when the order was placed.',
          notice: note.hold,
        )),
      enter(ListSection(header: 'Customer', children: [
        ListRow(
          leading: Avatar(name: customerName ?? 'Customer', size: 36),
          leadingWidth: 36,
          title: customerName ?? 'Customer',
          subtitle: asString(customer?['phone']),
          onPressed: asString(customer?['id']) != null ? () => AdminNav.openCustomer(context, '${customer!['id']}') : null,
        ),
        if (asString(customer?['phone']) != null) ListRow(icon: LucideIcons.phone, title: 'Call customer', tint: true, chevron: false, onPressed: () => callPhone(asString(customer!['phone']))),
      ])),
      if (vendor != null)
        enter(ListSection(header: 'Shop', children: [
          ListRow(
            leading: Avatar(name: '${vendor['business_legal_name'] ?? ''}', size: 36),
            leadingWidth: 36,
            title: '${vendor['business_legal_name'] ?? ''}',
            subtitle: joinAddress([vendor['address_line_1'], vendor['city']]).nullIfBlank,
            onPressed: () => AdminNav.openShop(context, '${vendor['id']}'),
          ),
          if (asString(vendor['phone_contact']) != null) ListRow(icon: LucideIcons.phone, title: 'Call shop', tint: true, chevron: false, onPressed: () => callPhone(asString(vendor['phone_contact']))),
        ])),
      enter(ListSection(header: 'Items (${items.length + stationery.length})', children: [
        for (final item in items) _ItemRow(item: item),
        for (final entry in stationery)
          ListRow(icon: LucideIcons.pencil, iconTone: TileTone.stationery, title: '${entry['name'] ?? ''} × ${entry['quantity'] ?? ''}', value: formatMoneyFixed(entry['line_total'])),
        if (items.isEmpty && stationery.isEmpty) const ListRow(title: 'No items'),
      ])),
      ListSection(flat: true, children: [ListRow(title: 'Order ID', subtitle: '${order['id'] ?? ''}')]),
    ], 24));
  }
}

class _ItemRow extends StatelessWidget {
  const _ItemRow({required this.item});
  final Json item;

  @override
  Widget build(BuildContext context) {
    final sealed = item['sealed'] == true;
    final document = item['type'] == 'document';
    final pages = asInt(item['page_count']);
    final settings = item['settings'];
    final notes = settings is Map ? asString(settings['notes']) : null;
    final subtitle = [
      if (pages != null && pages != 0) pluralize(pages, 'page'),
      describeItemSettings(settings, pages, document).join(' · '),
    ].where((part) => part.isNotEmpty).join(' · ');
    final detail = [if (notes != null) 'Note: $notes', if (item['file_available'] == false) 'File deleted after 24 hours'].join('\n');
    return ListRow(
      icon: sealed ? LucideIcons.file_lock : (document ? LucideIcons.file_text : LucideIcons.image),
      iconTone: sealed ? TileTone.legal : (document ? TileTone.documents : TileTone.photos),
      title: sealed ? "Legal document · end-to-end encrypted (PrintBot can't open it)" : (asString(item['original_name']) ?? (document ? 'Document' : 'Photo')),
      subtitle: subtitle,
      detail: detail.isEmpty ? null : detail,
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge(this.spec, {this.dot = true});
  final BadgeSpec spec;
  final bool dot;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
        duration: Motion.of(context, Motion.press),
        child: Pill(key: ValueKey(spec.label), label: spec.label, tone: spec.tone, dot: dot),
      );
}
