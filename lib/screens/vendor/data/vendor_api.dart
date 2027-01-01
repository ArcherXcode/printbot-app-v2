/// The shop's API calls (expoPrintbotApp lib/assetHooksApis/orders (vendor parts), cataloge, coupons, fees, payments,
/// invoices, notifications and sealed) and the Riverpod providers that stand in for its TanStack queries.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_error.dart';
import '../../../core/api/json.dart';
import '../../../core/auth/session.dart';
import '../../../core/config.dart';
import '../../../core/offline/cache_policy.dart';
import '../../../core/offline/read_through.dart';
import '../labels/label.dart' show LabelSettings;

String _id(String value) => Uri.encodeComponent(value);

class VendorApi {
  VendorApi(this._client);
  final ApiClient _client;

  // ---- orders (contract v2 §4) ----

  /// The shop's orders, newest first (`limit` at most 100). `status` is a comma-separated list.
  Future<PageOf<Json>> orders({String? status, String? q, int page = 1, int limit = 20}) async =>
      PageOf.fromJson(await _client.get('/vendor/orders', query: {'status': status, 'q': q, 'page': page, 'limit': limit}), (json) => json);

  /// Every open order: the list is newest first, so a single page would leave out the most urgent ones (10 pages at most).
  Future<List<Json>> openOrders() async {
    final byId = <String, Json>{};
    for (var page = 1; page <= 10; page++) {
      final result = await orders(status: 'PAID,ACCEPTED,PRINTING,READY', page: page, limit: 100);
      for (final order in result.items) {
        byId['${order['id']}'] = order;
      }
      if (result.items.length < 100 || page * 100 >= result.total) break;
    }
    return byId.values.toList();
  }

  Future<Json> order(String id) async => asJson(await _client.get('/orders/${_id(id)}'));

  Future<void> accept(String id) => _client.post('/vendor/orders/${_id(id)}/accept');
  Future<void> reject(String id, String reason) => _client.post('/vendor/orders/${_id(id)}/reject', {'reason': reason});
  Future<void> startPrint(String id) => _client.post('/vendor/orders/${_id(id)}/start-print');
  Future<void> markReady(String id) => _client.post('/vendor/orders/${_id(id)}/mark-ready');

  /// `POST /orders/:id/verify-otp`: checks this order's pickup code.
  Future<Json> verifyOrderOtp(String id, String otp) async => asJson(await _client.post('/orders/${_id(id)}/verify-otp', {'otp': otp}));

  /// `POST /vendor/orders/verify-pickup`: the server finds the shop's READY order this code belongs to.
  Future<Json> verifyPickupCode(String otp) async => asJson(await _client.post('/vendor/orders/verify-pickup', {'otp': otp}));

  // ---- pickup labels (backend docs/printing-api.md) ----

  Future<LabelSettings> labelSettings() async => LabelSettings.fromJson(asJson(asJson(await _client.get('/vendor/print-settings'))['label']));
  Future<LabelSettings> saveLabelSettings(LabelSettings settings) async => LabelSettings.fromJson(asJson(await _client.put('/vendor/print-settings/label', settings.toJson())));

  /// These orders have their label: an order remembers it until the customer gets a new code.
  Future<void> markLabelsPrinted(List<String> orderIds) => _client.post('/vendor/orders/labels-printed', {'order_ids': orderIds});

  // ---- the shop (contract v2 §8) ----

  /// `PUT /vendor`: `is_open` is the Open/Closed switch.
  Future<void> updateBusiness(Json payload) => _client.put('/vendor', payload);


  /// The shop's public catalog (only priced services are listed).
  Future<Json> vendorCatalog(String vendorId) async => asJson(await _client.get('/vendors/${_id(vendorId)}/catalog'));

  // ---- earnings ----

  Future<Json> dashboard() async => asJson(await _client.get('/vendor/dashboard'));
  Future<Json> payoutSummary() async => asJson(await _client.get('/vendor/payouts/summary'));
  Future<PageOf<Json>> payouts(int page, int limit) async => PageOf.fromJson(await _client.get('/vendor/settlements', query: {'page': page, 'limit': limit}), (json) => json);
  Future<PageOf<Json>> payments({int page = 1, int limit = 10}) async => PageOf.fromJson(await _client.get('/vendor/payments', query: {'page': page, 'limit': limit}), (json) => json);

  /// `GET /fees` (public): every rate shops pay, with a ₹100 example per payout cycle.

  /// A signed link to an invoice PDF that works without the token for 5 minutes.
  Future<Uri> invoiceLink(String invoiceId) async {
    final data = asJson(await _client.post('/invoices/${_id(invoiceId)}/link'));
    return Uri.parse(AppConfig.resolveApiUrl(asString(data['url']) ?? ''));
  }

  // ---- offers (backend docs/coupons.md) ----

  Future<PageOf<Json>> myOffers() async => PageOf.fromJson(await _client.get('/vendor/coupons', query: {'limit': 50}), (json) => json);
  Future<Json> createOffer(Json payload) async => asJson(await _client.post('/vendor/coupons', payload));
  Future<Json> updateOffer(String id, Json payload) async => asJson(await _client.patch('/vendor/coupons/${_id(id)}', payload));
  Future<void> deleteOffer(String id) => _client.delete('/vendor/coupons/${_id(id)}');

  // ---- prices and services ----

  Future<List<Json>> services() async => asJsonList(await _client.get('/vendor/catalog/services'));
  Future<void> updateServices(List<Json> services) =>
      _client.put('/vendor/catalog/services', {'services': [for (final s in services) {...s, 'is_enabled': s['is_enabled'] == true}]});

  /// The shop's price list: every group with the shop's prices (0 where none is set).
  Future<List<Json>> templates() async => asJsonList(await _client.get('/vendor/catalog/templates'));

  /// PrintBot's built-in items, to tell them apart from the ones a shop added itself.
  Future<List<Json>> builtInTemplates() async => asJsonList(await _client.get('/vendor/catalog/service-templates'));

  /// Replaces the prices of one group (and only that group).
  Future<void> updateGroup(String group, List<Json> payload) => _client.put('/vendor/catalog/templates/${_id(group)}', payload);

  /// Every stationery item of the shop, hidden ones too (100 per page at most).
  Future<List<Json>> stationery() async {
    final items = <Json>[];
    for (var page = 1;; page++) {
      final result = PageOf.fromJson(await _client.get('/vendor/catalog/stationery/items', query: {'page': page, 'limit': 100}), (json) => json);
      items.addAll(result.items);
      if (result.items.isEmpty || items.length >= result.total) return items;
    }
  }

  Future<Json> createStationery(Json payload) async => asJson(await _client.post('/vendor/catalog/stationery/items', payload));
  Future<Json> updateStationery(String id, Json payload) async => asJson(await _client.put('/vendor/catalog/stationery/items/${_id(id)}', payload));

  // ---- legal documents ----

  Future<Json> sealedFile(String fileId) async => asJson(await _client.get('/sealed-files/${_id(fileId)}'));

  // ---- viewing an order's files (backend docs/printing-api.md "Print sessions"; data/shop_files.dart) ----

  /// Opening a session can take a while the first time: the server makes the order's print plan then, drawing photo
  /// sheets and converting Word files (up to 30 s in the queue plus 45 s per conversion), so it gets longer than the
  /// usual 30 s without an answer. The content route converts a Word file too if that hasn't happened yet.
  static const viewSessionTimeout = Duration(seconds: 90);

  /// `POST /vendor/orders/:id/print-session` in `view` mode: 15 minutes in which the items' content can be fetched
  /// (nothing can be marked printed).
  Future<Json> openViewSession(String orderId) async =>
      asJson(await _client.send('POST', '/vendor/orders/${_id(orderId)}/print-session', body: const {'mode': 'view'}, timeout: viewSessionTimeout));

  /// `GET /print/sessions/:sid/items/:item/content`: the item's bytes (a PDF, a Word file as its converted PDF, or the
  /// picture), `no-store`, kept in memory by the caller.
  Future<Uint8List> viewSessionContent(String sessionId, String orderItemId) async =>
      await _client.send('GET', '/print/sessions/${_id(sessionId)}/items/${_id(orderItemId)}/content', binary: true, timeout: viewSessionTimeout) as Uint8List;

  /// `GET /files/:id`, only for an API without print sessions (before the printing routes are switched on; the Rust
  /// API answers shops 403 `PRINT_FROM_PRINT_VIEW`).
  Future<Uint8List> fileBytes(String fileId) => _client.getBytes('/files/${_id(fileId)}');
}

final vendorApiProvider = Provider<VendorApi>((ref) => VendorApi(ref.watch(apiClientProvider)));

/// TanStack Query's default here: no retry for 4xx, one retry after a second otherwise (Riverpod would retry 10 times).
Duration? vendorRetry(int count, Object error) {
  if (error is ApiError && (error.status ?? 0) >= 400 && (error.status ?? 0) < 500) return null;
  return count < 1 ? const Duration(seconds: 1) : null;
}

// ---- providers ----

// The shop's board, its orders, earnings and settings keep a saved copy on the phone (docs/offline.md): shown at once
// and when the network can't be reached. Files, bank and tax details never go into it.

const vendorBoardSlot = CacheSlot(CacheKind.vendorBoard, 'open');
CacheSlot vendorOrderSlot(String id) => CacheSlot(CacheKind.vendorOrder, id);
const vendorDashboardSlot = CacheSlot(CacheKind.vendorDashboard, 'dashboard');
const payoutSummarySlot = CacheSlot(CacheKind.vendorPayoutSummary, 'summary');
const vendorPaymentsSlot = CacheSlot(CacheKind.vendorPayments, 'recent');
const vendorPayoutsSlot = CacheSlot(CacheKind.vendorPayouts, 'first');
const vendorServicesSlot = CacheSlot(CacheKind.vendorServices, 'services');
const vendorStationerySlot = CacheSlot(CacheKind.vendorStationery, 'items');

final openVendorOrdersProvider = FutureProvider.autoDispose<List<Json>>((ref) {
  final api = ref.watch(vendorApiProvider);
  return readThrough(ref, vendorBoardSlot, api.openOrders, encode: encodeJsonList, decode: decodeJsonList);
}, retry: vendorRetry);

final vendorOrderProvider = FutureProvider.autoDispose.family<Json, String>((ref, id) {
  final api = ref.watch(vendorApiProvider);
  return readThrough(ref, vendorOrderSlot(id), () => api.order(id), encode: encodeJson, decode: decodeJson);
}, retry: vendorRetry);


/// Whether customers can order anything from the shop (its public catalog lists only priced services).
final shopHasPricesProvider = FutureProvider.autoDispose.family<bool, String>((ref, vendorId) async {
  final catalog = await ref.watch(vendorApiProvider).vendorCatalog(vendorId);
  return asJsonList(catalog['services']).isNotEmpty;
}, retry: vendorRetry);

final vendorDashboardProvider = FutureProvider.autoDispose<Json>((ref) {
  final api = ref.watch(vendorApiProvider);
  return readThrough(ref, vendorDashboardSlot, api.dashboard, encode: encodeJson, decode: decodeJson);
}, retry: vendorRetry);
final payoutSummaryProvider = FutureProvider.autoDispose<Json>((ref) {
  final api = ref.watch(vendorApiProvider);
  return readThrough(ref, payoutSummarySlot, api.payoutSummary, encode: encodeJson, decode: decodeJson);
}, retry: vendorRetry);
final vendorPaymentsProvider = FutureProvider.autoDispose<List<Json>>((ref) {
  final api = ref.watch(vendorApiProvider);
  return readThrough(ref, vendorPaymentsSlot, () async => (await api.payments()).items, encode: encodeJsonList, decode: decodeJsonList);
}, retry: vendorRetry);


final myOffersProvider = FutureProvider.autoDispose<List<Json>>((ref) async => (await ref.watch(vendorApiProvider).myOffers()).items, retry: vendorRetry);
final myServicesProvider = FutureProvider.autoDispose<List<Json>>((ref) {
  final api = ref.watch(vendorApiProvider);
  return readThrough(ref, vendorServicesSlot, api.services, encode: encodeJsonList, decode: decodeJsonList);
}, retry: vendorRetry);
final serviceTemplatesProvider = FutureProvider.autoDispose<List<Json>>((ref) => ref.watch(vendorApiProvider).templates(), retry: vendorRetry);
final builtInTemplatesProvider = FutureProvider<List<Json>>((ref) => ref.watch(vendorApiProvider).builtInTemplates(), retry: vendorRetry);
final myStationeryProvider = FutureProvider.autoDispose<List<Json>>((ref) {
  final api = ref.watch(vendorApiProvider);
  return readThrough(ref, vendorStationerySlot, api.stationery, encode: encodeJsonList, decode: decodeJsonList);
}, retry: vendorRetry);
final sealedFileProvider = FutureProvider.autoDispose.family<Json, String>((ref, fileId) => ref.watch(vendorApiProvider).sealedFile(fileId), retry: vendorRetry);

/// The shop's payouts, newest first, ten at a time (`GET /vendor/settlements`).
class PayoutPages {
  const PayoutPages({this.items = const [], this.total = 0, this.loadingMore = false});
  final List<Json> items;
  final int total;
  final bool loadingMore;
  bool get hasMore => items.length < total;
}

class PayoutsController extends AsyncNotifier<PayoutPages> {
  static const pageSize = 10;

  @override
  Future<PayoutPages> build() {
    final api = ref.watch(vendorApiProvider);
    return readThrough(
      ref,
      vendorPayoutsSlot,
      () async {
        final first = await api.payouts(1, pageSize);
        return PayoutPages(items: first.items, total: first.total);
      },
      encode: (pages) => {'items': pages.items, 'total': pages.total},
      decode: (json) => PayoutPages(items: asJsonList(asJson(json)['items']), total: asInt(asJson(json)['total']) ?? 0),
    );
  }

  Future<void> loadMore() async {
    final current = state.value;
    if (current == null || current.loadingMore || !current.hasMore) return;
    state = AsyncData(PayoutPages(items: current.items, total: current.total, loadingMore: true));
    try {
      final next = await ref.read(vendorApiProvider).payouts(current.items.length ~/ pageSize + 1, pageSize);
      state = AsyncData(PayoutPages(items: [...current.items, ...next.items], total: next.total));
    } on ApiError {
      state = AsyncData(PayoutPages(items: current.items, total: current.total));
    }
  }
}

final payoutsProvider = AsyncNotifierProvider.autoDispose<PayoutsController, PayoutPages>(PayoutsController.new, retry: vendorRetry);

/// After an order changes (accept, start, ready, verify, reject): the board, the ticket, earnings and past orders.
/// Takes the container (`ProviderScope.containerOf`), which outlives the screen that started the change.
void invalidateVendorOrder(ProviderContainer container, String orderId) {
  container.invalidate(openVendorOrdersProvider);
  container.invalidate(vendorOrderProvider(orderId));
  container.invalidate(vendorDashboardProvider);
  container.invalidate(payoutSummaryProvider);
  container.invalidate(payoutsProvider);
  container.invalidate(vendorPaymentsProvider);
}

/// Calls [tick] every [interval] while [active] says so (the screen is in front and the app is open), like TanStack
/// Query's `refetchInterval` with `refetchIntervalInBackground: false`.
Timer pollWhile(Duration interval, bool Function() active, void Function() tick) => Timer.periodic(interval, (_) {
      final lifecycle = WidgetsBinding.instance.lifecycleState;
      if (lifecycle != null && lifecycle != AppLifecycleState.resumed) return;
      if (active()) tick();
    });
