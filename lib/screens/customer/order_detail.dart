import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_error.dart';
import '../../core/api/json.dart';
import '../../core/auth/session.dart';
import '../../core/offline/network_status.dart';
import '../../core/theme/tokens.dart';
import '../../features/orders/common.dart';
import '../../features/orders/invoices.dart';
import '../../features/orders/orders_data.dart';
import '../../features/orders/rating_card.dart';
import '../../features/device/contact.dart';
import '../../features/offline/offline.dart';
import '../../ui/ui.dart';
import '../secure/widgets/legal_document_item.dart' show LegalDocumentItem;
import 'orders/order_format.dart';

/// Order detail (expoPrintbotApp app/(private)/(tabs)/(orders)/[id].tsx, §6 v4): a cobalt hero (service, order ref,
/// shop, what's happening, status · total · items) → the pickup ticket when ready, otherwise the timeline,
/// overlapping it → shop card, items card, payment card (with the subtotal and offer when a coupon was used), GST
/// invoice (once collected), help row. Refreshes every 10 s while open and the order can still change. The same screen
/// opens inside the Orders tab (`/orders/:id`) and the Shops tab (`/home/orders/:id`).
class OrderDetailScreen extends ConsumerStatefulWidget {
  const OrderDetailScreen({super.key, required this.orderId});
  final String orderId;

  @override
  ConsumerState<OrderDetailScreen> createState() => _OrderDetailScreenState();
}

class _OrderDetailScreenState extends ConsumerState<OrderDetailScreen> with ReloadOnResume {
  Timer? _poll;

  @override
  void reloadOnResume() => ref.invalidate(orderDetailProvider(widget.orderId));

  @override
  void initState() {
    super.initState();
    _poll = Timer.periodic(const Duration(seconds: 10), (_) {
      if (!mounted || !screenIsLive(context)) return;
      final order = ref.read(orderDetailProvider(widget.orderId)).value;
      if (!isFinalOrderStatus(order?['status'])) ref.invalidate(orderDetailProvider(widget.orderId));
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    ref.invalidate(sealedFileProvider);
    await ref.refresh(orderDetailProvider(widget.orderId).future).catchError((_) => <String, dynamic>{});
  }

  @override
  Widget build(BuildContext context) {
    final query = ref.watch(orderDetailProvider(widget.orderId));
    final order = query.value;
    final Widget body;
    if (order == null && query.isLoading) {
      body = const SkeletonRows(key: ValueKey('loading'), count: 6);
    } else if (order == null) {
      body = EmptyState(
        key: const ValueKey('error'),
        card: true,
        tone: TileTone.danger,
        title: "Couldn't load this order.",
        message: query.error != null ? asApiError(query.error!).message : 'Check your connection and try again.',
        actionLabel: 'Try again',
        onAction: () => ref.invalidate(orderDetailProvider(widget.orderId)),
      );
    } else {
      body = _OrderBody(key: const ValueKey('order'), order: order, onHelp: () => context.push('/support/create?orderId=${Uri.encodeComponent(asString(order['id']) ?? widget.orderId)}'));
    }
    return PbScreen(
      navBar: NavBarStyle.brand,
      title: orderRef(widget.orderId),
      onRefresh: _refresh,
      brandHeader: _OrderHero(order: order, orderId: widget.orderId),
      children: [SmoothSwitcher(child: body)],
    );
  }
}

class _OrderHero extends StatelessWidget {
  const _OrderHero({required this.order, required this.orderId});
  final Json? order;
  final String orderId;

  @override
  Widget build(BuildContext context) {
    final service = serviceInfo(order?['service_type']);
    final order_ = order;
    if (order_ == null) return BrandHero(icon: service.icon, eyebrow: 'Order ${orderRef(orderId)}', title: 'Your order');
    final fileCount = asJsonList(order_['items']).length + asJsonList(order_['stationery_items']).length;
    final price = formatPrice(order_['total_price']);
    final status = order_['status'];
    return BrandHero(
      icon: service.icon,
      eyebrow: 'Order ${orderRef(order_['id'])} · ${serviceLabel(order_['service_type'])}',
      title: asString(asJson(order_['vendor'])['business_legal_name']) ?? 'Your order',
      subtitle: progressSentence(order_),
      children: [
        AnimatedSwitcher(
          duration: Motion.of(context, const Duration(milliseconds: 200)),
          layoutBuilder: (current, previous) => Stack(alignment: Alignment.topLeft, children: [...previous, ?current]),
          child: BrandChipRow(key: ValueKey('$status|$price|$fileCount'), children: [
            BrandChip(icon: orderStatusIcon(status), label: orderStatusLabel(status)),
            BrandChip(label: price, semanticLabel: 'Total $price'),
            if (fileCount > 0) BrandChip(icon: LucideIcons.files, label: pluralize(fileCount, 'item')),
          ]),
        ),
      ],
    );
  }
}

class _OrderBody extends ConsumerStatefulWidget {
  const _OrderBody({super.key, required this.order, required this.onHelp});
  final Json order;
  final VoidCallback onHelp;

  @override
  ConsumerState<_OrderBody> createState() => _OrderBodyState();
}

class _OrderBodyState extends ConsumerState<_OrderBody> {
  bool _regenerating = false;

  Json get order => widget.order;
  String get _id => asString(order['id']) ?? '';

  Future<void> _askNewCode() async {
    if (refuseOffline(ref.read(networkStatusProvider), 'A new pickup code', result: 'Your current code still works.')) return;
    final ok = await confirmAction(context, title: 'Get a new pickup code?', message: 'Your current code will stop working.', confirmLabel: 'New code');
    if (!ok || !mounted) return;
    setState(() => _regenerating = true);
    try {
      await regenerateOrderOtp(ref.read(apiClientProvider), _id);
      Toasts.success('New pickup code ready');
      invalidateOrder(ref, _id);
    } catch (error) {
      toastApiError(error);
    } finally {
      if (mounted) setState(() => _regenerating = false);
    }
  }

  Future<void> _callShop() async {
    final ok = await callPhone(asJson(order['vendor'])['phone_contact']);
    if (!ok && mounted) notify(context, "Can't place a call", "The shop's phone number is unavailable.");
  }

  @override
  Widget build(BuildContext context) {
    final status = normalizeStatus(order['status']);
    final cancelled = isCancelledStatus(status);
    final vendor = order['vendor'] is Map ? asJson(order['vendor']) : null;
    final items = asJsonList(order['items']);
    final stationery = asJsonList(order['stationery_items']);
    final refund = order['refund'] is Map ? asJson(order['refund']) : null;
    final refundAmount = formatPrice(refund?['amount'] ?? order['total_price']);
    final refunded = status == 'REFUNDED' || refund?['status'] == 'processed';
    // Invoices are issued at collection; orders cancelled before that never get one.
    final invoiceLater = const ['PAID', 'ACCEPTED', 'PRINTING', 'READY'].contains(status);
    final address = vendor != null ? joinAddress([vendor['address_line_1'], vendor['address_line_2'], vendor['city'], vendor['pincode']]) : '';
    final service = serviceInfo(order['service_type']);
    final fileCount = items.length + stationery.length;
    final discount = asDouble(order['discount']) ?? 0;
    final coupon = order['coupon'] is Map ? asJson(order['coupon']) : null;
    // With a PrintBot coupon the GST is on the full price (the shop's invoice), not on what the customer paid.
    final platformCoupon = coupon?['funded_by'] == 'platform';
    final gstIncluded = platformCoupon ? null : asDouble(order['gst_included']);
    final gstLine = platformCoupon ? 'Prices include GST' : (gstIncluded != null && gstIncluded > 0 ? 'Includes ${formatMoney(gstIncluded)} GST' : null);
    final collectBy = pickupDeadlineLabel(order);
    final closesAt = asDate(order['pickup_closes_at']);
    // The reminder goes out a day before the window closes; from then on the note turns amber.
    final closingSoon = closesAt != null && closesAt.difference(DateTime.now()) < const Duration(hours: 24);
    final shopName = asString(vendor?['business_legal_name']);
    final hasPhone = asString(vendor?['phone_contact']) != null;
    final refundNeedsHelp = refund?['status'] == 'failed' || refund?['status'] == 'rejected';
    final code = asString(order['pickup_otp']);
    final price = formatPrice(order['total_price']);
    final invoices = asJsonList(order['invoices']);
    final offerTitle = coupon != null ? 'Offer ${asString(coupon['code']) ?? ''}' : 'Offer';
    final uncollectedAt = formatDateTimeOf(order['uncollected_at']);
    // Offline: what was saved, and when (the code shown is the one saved while the order was ready).
    final offline = offlineNotice(ref, [orderSlot(_id)], note: status == 'READY' ? 'Show this code at the shop. Getting a new one needs the internet.' : null);

    final children = <Widget?>[
      // Overlaps the hero: the pickup code once it's ready, otherwise where the order is.
      SmoothSwitcher(
        child: status == 'READY'
            ? AnimatedSwitcher(
                key: const ValueKey('ticket'),
                duration: Motion.of(context, const Duration(milliseconds: 220)),
                child: PickupTicket(
                  key: ValueKey(code),
                  code: code,
                  validUntil: pickupCodeExpiry(order),
                  onRegenerate: _askNewCode,
                  regenerating: _regenerating,
                  reference: orderRef(order['id']),
                  meta: [serviceLabel(order['service_type']), if (fileCount > 0) pluralize(fileCount, 'item'), price],
                ),
              )
            : OrderTimeline(key: const ValueKey('timeline'), order: order),
      ),
      offline,
      if (collectBy != null) PbBanner(inset: true, tone: closingSoon ? BannerTone.warning : BannerTone.info, icon: LucideIcons.hourglass, title: collectBy, text: pickupWindowRule),
      if (status == 'UNCOLLECTED')
        PbBanner(
          inset: true,
          tone: BannerTone.warning,
          icon: LucideIcons.package_x,
          title: 'Not collected',
          text:
              "The pickup window closed${uncollectedAt != null ? ' on $uncollectedAt' : ''}, so this order is closed and the payment went to ${shopName ?? 'the shop'}. Contact the shop if you'd still like your prints.",
          actionLabel: hasPhone ? 'Call the shop' : null,
          onAction: hasPhone ? _callShop : null,
        ),
      if (cancelled)
        PbBanner(
          inset: true,
          tone: BannerTone.warning,
          title: refunded ? 'Refunded' : 'Refund in progress',
          text: '${cancellationSentence(order)} ${refunded ? '$refundAmount went back to your payment method.' : 'A full refund of $refundAmount has started. $refundTiming'}',
          actionLabel: refundNeedsHelp ? 'Get help' : null,
          onAction: refundNeedsHelp ? widget.onHelp : null,
        ),
      if (status == 'READY')
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const ListHeader(title: 'Progress', topPadding: 0),
          OrderTimeline(order: order),
        ]),
      if (status == 'COMPLETED') RatingCard(order: order),
      if (vendor != null)
        ListSection(header: 'Shop', children: [
          ListRow(icon: LucideIcons.map_pin, iconTone: TileTone.neutral, title: shopName ?? '', subtitle: address.isEmpty ? null : address),
          ListRow(icon: LucideIcons.phone, iconTone: TileTone.brand, title: 'Call the shop', tint: true, chevron: false, disabled: !hasPhone, onPressed: _callShop),
          ListRow(
            icon: LucideIcons.navigation,
            iconTone: TileTone.brand,
            title: 'Directions',
            tint: true,
            chevron: false,
            disabled: asDouble(vendor['latitude']) == null || asDouble(vendor['longitude']) == null,
            onPressed: () async {
              final ok = await openDirections(vendor['latitude'], vendor['longitude'], shopName ?? '');
              if (!ok && context.mounted) notify(context, 'Directions unavailable', "This shop hasn't shared its map location.");
            },
          ),
        ]),
      ListSection(header: items.isNotEmpty ? 'Items (${items.length + stationery.length})' : 'Items', children: [
        for (var i = 0; i < items.length; i++)
          if (items[i]['sealed'] == true)
            LegalDocumentItem(key: ValueKey(items[i]['id']), item: items[i], audience: 'customer', separator: i < items.length - 1 || stationery.isNotEmpty)
          else
            _ItemRow(item: items[i], tone: service.tone),
        for (final entry in stationery)
          ListRow(
            icon: LucideIcons.pencil,
            iconTone: TileTone.stationery,
            title: '${asString(entry['name']) ?? ''} × ${asInt(entry['quantity']) ?? 1}',
            value: formatPrice(entry['line_total']),
          ),
        if (items.isEmpty && stationery.isEmpty) const ListRow(title: 'No items'),
      ]),
      ListSection(
        header: 'Payment',
        footer: refund != null && !refunded ? refundTiming : (invoiceLater ? 'Your GST invoice is ready once you collect the order.' : null),
        children: [
          if (discount > 0) ListRow(title: 'Subtotal', value: formatPrice(order['subtotal'] ?? ((asDouble(order['total_price']) ?? 0) + discount))),
          if (discount > 0)
            ListRow(
              title: offerTitle,
              trailing: PbText('−${formatMoney(discount)}', tone: TextTone.successText, tabular: true),
              semanticLabel: '$offerTitle, minus ${formatMoney(discount)}',
            ),
          ListRow(
            title: discount > 0 ? 'Paid' : 'Total',
            subtitle: gstLine,
            trailing: PbText(price, variant: TextVariant.headline, tabular: true),
            semanticLabel: '${discount > 0 ? 'Paid' : 'Total'} $price${gstLine != null ? ', ${gstLine.toLowerCase()}' : ''}',
          ),
          ListRow(title: 'Payment', trailing: _Badge(paymentBadge(asJson(order['payment'])['status'] ?? 'paid'))),
          ListRow(title: 'Paid on', value: formatDateTimeOf(order['created_at']) ?? '—'),
          if (refund != null) ListRow(title: 'Refund', value: refundAmount, trailing: _Badge(refundBadge(refund['status']), dot: false)),
        ],
      ),
      if (invoices.isNotEmpty) InvoiceSection(invoices: invoices),
      ListSection(children: [
        ListRow(icon: LucideIcons.life_buoy, iconTone: TileTone.brand, title: 'Get help with this order', onPressed: widget.onHelp),
        ListRow(icon: LucideIcons.hash, iconTone: TileTone.neutral, title: 'Order reference', value: orderRef(order['id']), monoValue: true),
      ]),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced(children, 24));
  }
}

class _ItemRow extends StatelessWidget {
  const _ItemRow({required this.item, required this.tone});
  final Json item;
  final TileTone tone;

  @override
  Widget build(BuildContext context) {
    final isDocument = item['type'] == 'document';
    final note = asString(asJson(item['settings'])['notes']);
    final detail = [if (note != null) 'Note: $note', if (item['file_available'] == false) 'File deleted after 24 hours for your privacy.'].join('\n');
    return ListRow(
      icon: isDocument ? LucideIcons.file_text : LucideIcons.image,
      iconTone: isDocument ? tone : TileTone.photos,
      title: asString(item['original_name']) ?? (isDocument ? 'Document' : 'Photo'),
      subtitle: describeItemSettings(item['settings'], item['page_count'], isDocument).join(' · '),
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
