import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'dart:async';

import '../../core/api/json.dart';
import '../../core/auth/session.dart';
import '../../core/format.dart';
import '../../core/offline/cache_policy.dart';
import '../../core/offline/offline_store.dart';
import '../../core/offline/read_through.dart';
import '../../data/models.dart';
import '../../data/status.dart';
import 'shops.dart';
import '../orders/orders_data.dart' show forgetPickupCodes, ordersRevisionProvider, readOrderThrough;

// ---------------------------------------------------------------------------------------------------------------------
// Home: orders in progress, the ready order's code, the bell's unread dot. (A payment being checked, the draft and the
// last shop come from the checkout: `checkoutProvider`, `lastShopProvider`.)
// ---------------------------------------------------------------------------------------------------------------------

/// `ACTIVE_ORDERS_PREVIEW` (expoPrintbotApp lib/orders/status.ts): open orders, newest first, five at most.
final activeOrdersPreviewProvider = FutureProvider.autoDispose<List<Json>>((ref) {
  ref.watch(ordersRevisionProvider.select((revision) => revision.orders));
  final api = ref.watch(apiClientProvider);
  final store = ref.read(offlineStoreProvider);
  return readThrough(ref, activeOrdersPreviewSlot, () async {
    final data = await api.get('/orders/history', query: {'status': activeStatuses.join(','), 'page': 1, 'limit': 5});
    final items = PageOf<Json>.fromJson(data, (j) => j).items;
    unawaited(forgetPickupCodes(store, items));
    return items;
  }, encode: encodeJsonList, decode: decodeJsonList);
}, retry: retryOnce);

const activeOrdersPreviewSlot = CacheSlot(CacheKind.orderList, 'preview');

/// READY first — it's the one the customer needs to act on — then the next one: two at most.
List<Json> homeActiveOrders(List<Json> items) {
  final indexed = [for (var i = 0; i < items.length; i++) (i, items[i])];
  int ready(Json order) => normalizeStatus(order['status']) == 'READY' ? 1 : 0;
  indexed.sort((a, b) {
    final c = ready(b.$2) - ready(a.$2);
    return c != 0 ? c : a.$1 - b.$1;
  });
  return indexed.map((e) => e.$2).take(2).toList();
}

/// `GET /orders/:id` for the ready order's pickup code (the order screen asks the same).
final homeOrderDetailProvider = FutureProvider.autoDispose.family<Json, String>((ref, id) {
  final api = ref.watch(apiClientProvider);
  return readOrderThrough(ref, id, () async => asJson(await api.get('/orders/$id')));
}, retry: retryOnce);

/// `pickupCodeExpiry`: no expiry once the pickup window has closed (`pickup_closes_at` is null), else `otp_expiry`.
DateTime? pickupCodeExpiry(Json? order) {
  if (order == null) return null;
  if (order.containsKey('pickup_closes_at') && order['pickup_closes_at'] == null) return null;
  return asDate(order['otp_expiry']);
}


// ---------------------------------------------------------------------------------------------------------------------
// The shop page: the shop, its catalog and its offers.
// ---------------------------------------------------------------------------------------------------------------------

/// `GET /vendors/:id` (distance from the customer's position when given).
final shopDetailProvider = FutureProvider.autoDispose.family<Vendor, ShopDetailArgs>((ref, args) {
  final coords = args.lat != null && args.lng != null ? {'lat': args.lat, 'lng': args.lng} : const <String, Object?>{};
  final api = ref.watch(apiClientProvider);
  return readThrough(
    ref,
    shopSlot(args.vendorId),
    () async => Vendor(asJson(await api.get('/vendors/${Uri.encodeComponent(args.vendorId)}', query: coords))),
    encode: (vendor) => vendor.json,
    decode: (json) => Vendor(asJson(json)),
  );
}, retry: retryOnce);

CacheSlot shopSlot(String vendorId) => CacheSlot(CacheKind.shop, vendorId);
CacheSlot shopCatalogSlot(String vendorId) => CacheSlot(CacheKind.shopCatalog, vendorId);

class ShopDetailArgs {
  const ShopDetailArgs(this.vendorId, {this.lat, this.lng});
  final String vendorId;
  final double? lat, lng;

  @override
  bool operator ==(Object other) => other is ShopDetailArgs && other.vendorId == vendorId && other.lat == lat && other.lng == lng;

  @override
  int get hashCode => Object.hash(vendorId, lat, lng);
}

/// `GET /vendors/:id/catalog`: the parsed catalog the checkout uses, and the raw JSON (hard-binding covers and
/// stationery prices the model doesn't keep).
class ShopCatalog {
  ShopCatalog(this.json) : catalog = Catalog(json);
  final Json json;
  final Catalog catalog;

  List<CatalogService> get services => catalog.services;
}

final shopCatalogProvider = FutureProvider.autoDispose.family<ShopCatalog, String>((ref, vendorId) {
  final api = ref.watch(apiClientProvider);
  return readThrough(
    ref,
    shopCatalogSlot(vendorId),
    () async => ShopCatalog(asJson(await api.get('/vendors/${Uri.encodeComponent(vendorId)}/catalog'))),
    encode: (catalog) => catalog.json,
    decode: (json) => ShopCatalog(asJson(json)),
  );
}, retry: retryOnce);

/// `GET /vendors/:id/coupons` (public): listed offers usable at the shop now, the shop's first.
class ShopOffer {
  const ShopOffer({required this.code, required this.summary, this.endsAt});
  final String code, summary;
  final String? endsAt;
}

final shopOffersProvider = FutureProvider.autoDispose.family<List<ShopOffer>, String>((ref, vendorId) async {
  final data = await ref.watch(apiClientProvider).get('/vendors/${Uri.encodeComponent(vendorId)}/coupons');
  final list = data is List ? asJsonList(data) : PageOf<Json>.fromJson(data, (j) => j).items;
  return [
    for (final offer in list)
      if (asString(offer['code']) != null) ShopOffer(code: asString(offer['code'])!, summary: asString(offer['summary']) ?? '', endsAt: asString(offer['ends_at'])),
  ];
}, retry: retryOnce);

// ---------------------------------------------------------------------------------------------------------------------
// expoPrintbotApp components/checkout/serviceCopy.ts (`serviceLabel` and `firstCheckoutStep` are in
// features/checkout/rules.dart)
// ---------------------------------------------------------------------------------------------------------------------

/// One plain line per service for the shop page tiles (the catalog's own descriptions use shop jargon).
const serviceDescriptions = {
  'NORMAL_PRINT': 'PDF or Word, black & white or colour',
  'PASSPORT_PHOTOS': 'Passport, stamp-size and photo prints',
  'LEGAL_DOCUMENTS': 'Agreements and affidavits, end-to-end encrypted',
  'ARCHITECTURAL_DESIGN_PRINT': 'Plans and posters, A3 to A0',
  'HARD_BINDING': 'Thesis and reports with a hard cover',
  'STATIONERY_ITEMS': 'Files, pens, registers and more',
};

double? _lowest(Iterable<Object?> values) {
  final prices = values.map(toFiniteNumber).whereType<double>().where((v) => v > 0);
  return prices.isEmpty ? null : prices.reduce((a, b) => a < b ? a : b);
}

/// "from ₹2/page" for a service tile, from the shop's own price list (display only — the quote is the price). Null when
/// the shop hasn't priced anything for it yet.
String? startingPrice(Json? catalog, Json service) {
  if (catalog == null) return null;
  final options = asJson(catalog['options']);
  switch (service['service_type']) {
    case 'PASSPORT_PHOTOS':
      final price = _lowest(asJsonList(options['photo_sizes']).map((s) => s['price_per_copy']));
      return price != null ? 'from ${formatMoney(price)}' : null;
    case 'HARD_BINDING':
      final price = _lowest(asJsonList(options['hard_binding_covers']).map((c) => c['price_per_copy']));
      return price != null ? 'Cover from ${formatMoney(price)}' : null;
    case 'STATIONERY_ITEMS':
      final price = _lowest(asJsonList(catalog['stationery_items']).where((i) => (toFiniteNumber(i['stock_qty']) ?? 0) > 0).map((i) => i['unit_price']));
      return price != null ? 'from ${formatMoney(price)}' : null;
    default:
      // `availablePaperSizes`: hard binding prints on A4 only; otherwise the sizes the service allows.
      final allowed = service['service_type'] == 'HARD_BINDING'
          ? const ['A4']
          : (service['paper_sizes'] is List ? (service['paper_sizes'] as List).whereType<String>().toList() : const <String>[]);
      final byKey = {for (final size in asJsonList(options['paper_sizes'])) '${size['key']}': size};
      final sizes = allowed.map((key) => byKey[key]).whereType<Json>();
      final price = _lowest(sizes.expand((s) => [s['bw_price'], s['color_price']]));
      return price != null ? 'from ${formatMoney(price)}/page' : null;
  }
}
