import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/format.dart';
import '../../core/offline/network_status.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/tokens.dart';
import '../../features/checkout/catalog.dart';
import '../../features/checkout/checkout_state.dart';
import '../../features/checkout/payments.dart';
import '../../features/checkout/quote.dart';
import '../../features/checkout/rules.dart';
import '../../features/offline/offline.dart';
import '../../ui/ui.dart';
import 'checkout/checkout_header.dart';
import 'checkout/common.dart';
import 'checkout/extras.dart';
import 'checkout/follow_stock.dart';
import 'checkout/offers.dart';
import 'checkout/price_summary.dart';
import 'checkout/receipt.dart';

/// Step 4 — Review & pay (expoPrintbotApp app/(private)/(checkout)/review.tsx): a receipt (shop and service, files with
/// their settings as tags, extras, the server's price breakdown with the offer and the GST inside the total), offers,
/// pickup details, the terms, and a sticky Pay button.
class ReviewScreen extends ConsumerStatefulWidget {
  const ReviewScreen({super.key});

  @override
  ConsumerState<ReviewScreen> createState() => _ReviewScreenState();
}

class _ReviewScreenState extends ConsumerState<ReviewScreen> {
  Timer? _shopPoll;
  bool _opening = false;
  late final _terms = TapGestureRecognizer()..onTap = () => context.push('/legal/terms');
  late final _refund = TapGestureRecognizer()..onTap = () => context.push('/legal/refund');

  @override
  void dispose() {
    _shopPoll?.cancel();
    _terms.dispose();
    _refund.dispose();
    super.dispose();
  }

  /// The server refuses a payment while the shop is closed (SHOP_CLOSED): ask again every 30 s until it opens.
  void _pollShop(String vendorId, bool closed) {
    if (closed && _shopPoll == null) {
      _shopPoll = Timer.periodic(const Duration(seconds: 30), (_) => ref.invalidate(checkoutVendorProvider(vendorId)));
    } else if (!closed && _shopPoll != null) {
      _shopPoll!.cancel();
      _shopPoll = null;
    }
  }

  void _editOptions({bool extras = false}) {
    if (context.canPop()) {
      context.pop(extras ? 'extras' : null);
    } else {
      context.go('/checkout/options${extras ? '?edit=extras' : ''}');
    }
  }

  Future<void> _pay(double total, String? couponCode) async {
    // A double tap must not open two payments.
    if (_opening) return;
    // Never queued: paying offline is refused now.
    if (refuseOffline(ref.read(networkStatusProvider), 'Paying', result: 'Nothing was charged.')) return;
    _opening = true;
    // Pay for exactly what this quote shows: its total and the coupon it applied.
    armPayIntent(ReviewedPrice(total: total, couponCode: couponCode));
    await context.push('/checkout/pay');
    _opening = false;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final draft = ref.watch(checkoutProvider);
    final vendor = draft.vendor;
    final serviceType = draft.serviceType;
    if (vendor == null || serviceType == null) {
      return PbScreen(title: 'Review', children: [
        EmptyState(icon: LucideIcons.shopping_bag, title: 'Your order is empty.', message: 'Pick a print shop to start an order.', actionLabel: 'Find a shop', onAction: () => context.go('/home')),
      ]);
    }

    final catalog = ref.watch(checkoutCatalogProvider(vendor.id)).value;
    followStock(context, ref, vendor.id, catalog);
    final shop = ref.watch(checkoutVendorProvider(vendor.id)).value;
    final draftQuote = ref.watch(draftQuoteProvider);
    final quote = draftQuote.quote;
    final payload = draftQuote.payload;
    final error = draftQuote.error;
    final updating = draftQuote.isUpdating;
    final files = draft.files;
    final stationeryOnly = isStationeryService(serviceType);
    final extras = (catalog?.stationeryItems ?? const <StationeryItem>[]).where((item) => (draft.stationery[item.id] ?? 0) > 0).toList();
    // It may have gone through: paying again waits until the server says (PendingPaymentWatcher asks).
    final unresolved = isPaymentUnresolved(draft.pendingPayment) ? draft.pendingPayment : null;
    final total = quote != null && payload != null ? formatMoney(quote.total) : null;
    final tile = serviceInfo(serviceType);
    final tint = tileColors(context, tile.tone);

    final address = shop != null ? joinAddress([shop.json['address_line_1'], shop.json['address_line_2'], shop.json['city']]) : '';
    final eta = formatTurnaround(shop?.json['estimated_wait_minutes']);
    final openState = vendorOpenState(shop?.json['is_open'], shop?.json['is_open_now']);
    final closed = shop != null && openState != OpenTone.open;
    final opens = openState == OpenTone.closedNow ? formatShopTime(shop?.openingTime)?.toLowerCase() : null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _pollShop(vendor.id, closed);
    });

    final online = isOnline(ref);
    final hint = !online
        ? "You're offline. Paying needs an internet connection."
        : unresolved != null
        ? 'You can pay once we know about your earlier payment.'
        : closed
            ? 'You can pay once the shop opens${opens != null ? ' at $opens' : ''}.'
            : error != null
                ? null
                : payload == null
                    ? (stationeryOnly ? 'Add at least one item to pay.' : 'Finish uploading your files to pay.')
                    : null;

    return CheckoutScaffold(
      shopName: vendor.name,
      serviceType: serviceType,
      onRefresh: () => ref.read(draftQuoteProvider.notifier).refetch(),
      footer: BottomBar(
        value: total,
        hint: hint,
        note: Row(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: const EdgeInsets.only(top: 3), child: Icon(LucideIcons.lock, size: 12, color: p.textTertiary)),
          const SizedBox(width: 6),
          const Flexible(child: PbText("Paid securely with Razorpay. Full refund if the shop can't print it.", variant: TextVariant.footnote, tone: TextTone.textTertiary)),
        ]),
        children: [
          PbButton(
            label: total != null && !updating ? 'Pay $total' : 'Pay',
            size: ButtonSize.lg,
            fullWidth: true,
            loading: payload != null && updating && error == null,
            onPressed: !online || !draftQuote.canPay || unresolved != null || closed ? null : () => _pay(quote!.total, quote.coupon?.code),
          ),
        ],
      ),
      children: withStepHeader(
        CheckoutStepHeader(step: 4, serviceType: serviceType, title: 'Review your order', note: 'Check everything once, then pay.'),
        [
          if (unresolved != null)
            PbBanner(
              inset: true,
              tone: BannerTone.warning,
              title: 'A payment you started is still being checked',
              text: '${formatMoney(unresolved.amount)} to ${unresolved.vendorName.isNotEmpty ? unresolved.vendorName : vendor.name} may have gone through. If it did, your order is placed on its own.',
              actionLabel: 'Check payment',
              onAction: () => context.push('/checkout/pay?resume=1'),
            ),
          if (closed)
            PbBanner(
              inset: true,
              tone: BannerTone.warning,
              title: opens != null ? 'Closed now · Opens $opens' : 'This shop is closed right now',
              text: 'Your order stays here. You can pay once the shop opens.',
            ),
          if (serviceType == 'LEGAL_DOCUMENTS') EncryptedBanner(shopName: vendor.name),

          // The receipt: shop → items → price.
          Padding(
            padding: context.gutter,
            child: Container(
              decoration: Depth.raised(context, radius: context.radii.ticket),
              child: SurfaceScope(
                level: SurfaceLevel.surface,
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
                    child: Row(children: [
                      Avatar(name: vendor.name, size: 44),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          PbText(vendor.name, variant: TextVariant.headline, maxLines: 2),
                          const SizedBox(height: 4),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(color: tint.bg, borderRadius: BorderRadius.circular(999)),
                            child: Row(mainAxisSize: MainAxisSize.min, children: [
                              Icon(tile.icon, size: 12, color: tint.fg),
                              const SizedBox(width: 4),
                              PbText(tile.label, variant: TextVariant.captionStrong, color: tint.fg),
                            ]),
                          ),
                        ]),
                      ),
                    ]),
                  ),
                  const Perforation(),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
                      if (!stationeryOnly)
                        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
                          ReceiptHeading(
                            title: '${serviceType == 'PASSPORT_PHOTOS' ? 'Photos' : (serviceType == 'LEGAL_DOCUMENTS' ? 'Document' : 'Files')} (${files.length})',
                            actionLabel: 'Edit',
                            onAction: _editOptions,
                            actionSemanticLabel: 'Edit print options',
                          ),
                          for (var i = 0; i < files.length; i++)
                            StaggeredIn(
                              index: i,
                              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                FileThumb(file: files[i], serviceType: serviceType, size: 40),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                                    ConstrainedBox(
                                      constraints: const BoxConstraints(minHeight: 20),
                                      child: Row(children: [
                                        Expanded(child: MiddleText(files[i].name, variant: TextVariant.subheadStrong)),
                                        if (files[i].uploaded != null && draftQuote.linesByFile[files[i].uploaded!.fileId] != null) ...[
                                          const SizedBox(width: 8),
                                          Amount(formatMoney(draftQuote.linesByFile[files[i].uploaded!.fileId]!.amount), variant: TextVariant.subheadStrong, dim: updating),
                                        ],
                                      ]),
                                    ),
                                    const SizedBox(height: 6),
                                    SettingTags(parts: describeSettings(files[i], serviceType, catalog)),
                                  ]),
                                ),
                              ]),
                            ),
                        ], 12)),
                      if (extras.isNotEmpty || stationeryOnly)
                        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
                          ReceiptHeading(
                            title: stationeryOnly ? 'Items' : 'Extras',
                            actionLabel: 'Edit',
                            onAction: () => _editOptions(extras: !stationeryOnly),
                            actionSemanticLabel: stationeryOnly ? 'Edit items' : 'Edit extras',
                          ),
                          if (extras.isEmpty) const PbText('No items yet.', variant: TextVariant.subhead, tone: TextTone.textSecondary),
                          for (final item in extras)
                            MoneyRow(
                              label: '${item.name} × ${draft.stationery[item.id]}',
                              detail: '${formatMoney(item.unitPrice)} each',
                              amount: formatMoney(item.unitPrice * (draft.stationery[item.id] ?? 0)),
                              dim: updating,
                            ),
                        ], 12)),
                    ], 14)),
                  ),
                  const Perforation(),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      const ReceiptHeading(title: 'Price'),
                      const SizedBox(height: 14),
                      SmoothSwitcher(
                        child: error != null
                            ? PbBanner(
                                key: const ValueKey('error'),
                                tone: BannerTone.danger,
                                text: error,
                                actionLabel: 'Try again',
                                onAction: () => ref.read(draftQuoteProvider.notifier).refetch(),
                              )
                            : payload == null
                                ? PbText(
                                    stationeryOnly ? 'Add at least one item to see the price.' : 'Finish uploading your files to see the price.',
                                    key: const ValueKey('empty'),
                                    variant: TextVariant.subhead,
                                    tone: TextTone.textSecondary,
                                  )
                                : quote == null
                                    ? PriceSummarySkeleton(key: const ValueKey('skeleton'), rows: files.length.clamp(1, 3))
                                    : PriceSummary(key: const ValueKey('summary'), quote: quote, updating: updating, detailed: true),
                      ),
                    ]),
                  ),
                ]),
              ),
            ),
          ),

          if (quote != null && payload != null && error == null) FadeSlideIn(child: OffersSection(quote: quote, couponCode: draftQuote.couponCode, updating: updating)),

          // "Pickup" (a design file may hide it: `sections.review.pickup`).
          if (context.shows(DesignSection.reviewPickup))
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: Semantics(header: true, child: const PbText('Pickup', variant: TextVariant.calloutStrong))),
              const SizedBox(height: 10),
              Padding(
                padding: context.gutter,
                child: Container(
                  padding: const EdgeInsets.all(16),
                  decoration: Depth.raised(context),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
                    _PickupRow(icon: LucideIcons.map_pin, title: vendor.name, detail: address.isNotEmpty ? address : "Collect from the shop's counter."),
                    if (eta != null) _PickupRow(icon: LucideIcons.clock, title: 'Usually ready in about $eta', detail: "We tell you as soon as the shop accepts and when it's ready."),
                    const _PickupRow(icon: LucideIcons.ticket, title: 'Show your pickup code', detail: "It appears in your order when it's ready to collect."),
                  ], 14)),
                ),
              ),
            ]),

          PullUp(
            by: 8,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text.rich(
                TextSpan(children: [
                  const TextSpan(text: "By paying you agree to PrintBot's "),
                  TextSpan(text: 'Terms of service', style: PbText.styleOf(context, TextVariant.footnoteStrong, color: p.link), recognizer: _terms),
                  const TextSpan(text: ' and '),
                  TextSpan(text: 'Refund policy', style: PbText.styleOf(context, TextVariant.footnoteStrong, color: p.link), recognizer: _refund),
                  TextSpan(text: ". Prices are from ${vendor.name}'s price list and checked again when you pay."),
                ]),
                style: PbText.styleOf(context, TextVariant.footnote, color: p.textSecondary),
                textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.8),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PickupRow extends StatelessWidget {
  const _PickupRow({required this.icon, required this.title, required this.detail});
  final IconData icon;
  final String title, detail;

  @override
  Widget build(BuildContext context) => Semantics(
        container: true,
        label: '$title. $detail',
        excludeSemantics: true,
        child: Row(children: [
          IconTile(icon, tone: TileTone.brand, size: 36, iconSize: 18),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              PbText(title, variant: TextVariant.subheadStrong),
              PbText(detail, variant: TextVariant.footnote, tone: TextTone.textSecondary),
            ]),
          ),
        ]),
      );
}
