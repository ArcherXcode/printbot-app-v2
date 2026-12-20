/// The admin console's API (expoPrintbotApp lib/assetHooksApis/admin, plus the coupons, fees, support, orders and
/// notifications calls the admin screens use). Every route needs role ADMIN; lists are paginated (`page`, `limit` ≤
/// 100) and return `{ page, limit, total, items }`. Mutations that move money or restrict an account send a `reason`
/// (3–500 characters) and are written to the audit log by the server.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_error.dart';
import '../../../core/api/json.dart';
import '../../../core/auth/session.dart';
import 'order_helpers.dart';

String _id(String value) => Uri.encodeComponent(value);

/// `{ items, page, limit, total }` plus the coupon list's 30-day totals.
class CouponPage {
  const CouponPage(this.page, this.totals);
  final PageOf<Json> page;
  final Json? totals;
}

class AdminApi {
  AdminApi(this._client);
  final ApiClient _client;

  /// Rows per page of the admin lists.
  static const pageSize = 30;

  static Map<String, Object?> pageQuery(int page, int limit, [Map<String, Object?> filters = const {}]) => {
        'page': page,
        'limit': math.min(limit, 100),
        for (final entry in filters.entries)
          if (entry.key != 'page' && entry.key != 'limit' && entry.value != null && '${entry.value}'.trim().isNotEmpty) entry.key: '${entry.value}'.trim(),
      };

  Future<PageOf<Json>> _list(String path, int page, int limit, Map<String, Object?> filters) async =>
      PageOf.fromJson(await _client.get(path, query: pageQuery(page, limit, filters)), (json) => json);

  Future<dynamic> _post(String path, [Object? body]) => _client.post(path, body);

  // ---- Overview (§13.1) ----
  Future<Json> dashboard() async => asJson(await _client.get('/admin/dashboard'));

  // ---- Customers (§13.2): `role=customer` = accounts that don't own a shop ----
  Future<PageOf<Json>> customers(int page, int limit, {String? q, String? status, String? role}) =>
      _list('/admin/users', page, limit, {'q': q, 'status': status, 'role': role});
  Future<Json> customer(String userId) async => asJson(await _client.get('/admin/users/${_id(userId)}'));
  Future<void> suspendCustomer(String userId, String reason) => _post('/admin/users/${_id(userId)}/suspend', {'reason': reason});
  Future<void> reinstateCustomer(String userId, [String? reason]) =>
      _post('/admin/users/${_id(userId)}/reinstate', reason != null && reason.isNotEmpty ? {'reason': reason} : <String, Object?>{});

  // ---- Shops (§13.3) ----
  Future<PageOf<Json>> shops(int page, int limit, {String? q, String? status}) => _list('/admin/vendors', page, limit, {'q': q, 'status': status});
  Future<Json> shop(String vendorId) async => asJson(await _client.get('/admin/vendors/${_id(vendorId)}'));
  Future<void> approveShop(String vendorId) => _post('/admin/vendors/${_id(vendorId)}/approve');
  Future<void> rejectShop(String vendorId, String reason) => _post('/admin/vendors/${_id(vendorId)}/reject', {'reason': reason});
  Future<void> suspendShop(String vendorId, String reason) => _post('/admin/vendors/${_id(vendorId)}/suspend', {'reason': reason});
  Future<void> reinstateShop(String vendorId, [String? reason]) =>
      _post('/admin/vendors/${_id(vendorId)}/reinstate', reason != null && reason.isNotEmpty ? {'reason': reason} : <String, Object?>{});

  // ---- Orders (§13.4): `overdue=true` past `expiry_at`, `held=true` kept out of payouts ----
  Future<PageOf<Json>> orders(int page, int limit, {String? q, String? status, String? vendorId, String? userId, String? from, bool overdue = false, bool held = false}) =>
      _list('/admin/orders', page, limit, {
        'q': q,
        'status': status,
        'vendor_id': vendorId,
        'user_id': userId,
        'from': from,
        'overdue': overdue ? 'true' : null,
        'held': held ? 'true' : null,
      });

  /// `GET /orders/:id` (the admin sees the shop's earning and the customer).
  Future<Json> order(String orderId) async => asJson(await _client.get('/orders/${_id(orderId)}'));

  /// Admin refund of an unfinished or completed order.
  Future<void> refundOrder(String orderId, String reason) => _post('/payments/${_id(orderId)}/refund', {'reason': reason});

  /// Lets an order kept out of payouts into the next payout again; the reason is audit-logged.
  /// [expectedHold] is the hold the admin was shown: if it changed since (a new dispute), the server answers 409 instead
  /// of lifting it.
  Future<void> releasePayoutHold(String orderId, String reason, {String? expectedHold}) =>
      _post('/admin/orders/${_id(orderId)}/release-hold', {'reason': reason, 'expected_hold': ?expectedHold});

  // ---- Payments, refunds, payouts (§13.4–13.5) ----
  Future<PageOf<Json>> payments(int page, int limit, {String? q, String? status}) => _list('/admin/payments', page, limit, {'q': q, 'status': status});
  Future<PageOf<Json>> refunds(int page, int limit, {String? status}) => _list('/admin/refunds', page, limit, {'status': status});
  Future<void> retryRefund(String refundId) => _post('/admin/refunds/${_id(refundId)}/retry');
  Future<void> declineRefund(String refundId, String reason) => _post('/admin/refunds/${_id(refundId)}/resolve', {'action': 'rejected', 'reason': reason});
  Future<PageOf<Json>> payouts(int page, int limit, {String? status, String? payoutStatus}) =>
      _list('/admin/settlements', page, limit, {'status': status, 'payout_status': payoutStatus});
  Future<void> markPayoutPaid(String settlementId, {required String reference, String? note}) =>
      _post('/admin/settlements/${_id(settlementId)}/mark-paid', {'reference': reference, if (note != null && note.isNotEmpty) 'note': note});

  // ---- Audit (§13.7) ----
  Future<PageOf<Json>> audit(int page, int limit, {String? targetType}) => _list('/admin/audit', page, limit, {'target_type': targetType});

  // ---- System ----
  Future<Json> health() async => asJson(await _client.get('/health'));
  Future<Json> counters() async => asJson(await _client.get('/admin/system/metrics'));

  // ---- Support tickets ----
  Future<PageOf<Json>> tickets(int page, int limit, {String? status}) async =>
      PageOf.fromJson(await _client.get('/support/tickets', query: {'page': page, 'limit': limit, 'status': status}), (json) => json);

  /// Tickets in any of [statuses] (all when empty): the API filters by one status at a time, so each page asks for
  /// that page of every status (admin hooks `useAdminTickets`).
  Future<PageOf<Json>> ticketsIn(List<String> statuses, int page, int limit) async {
    final lists = await Future.wait((statuses.isEmpty ? <String?>[null] : statuses).map((status) => tickets(page, limit, status: status)));
    final total = lists.fold<int>(0, (sum, list) => sum + list.total);
    final more = lists.any((list) => page * limit < list.total);
    return PageOf(items: [for (final list in lists) ...list.items], page: page, limit: more ? limit : 0, total: more ? total : 0);
  }

  Future<Json> ticket(String ticketId) async => asJson(await _client.get('/support/tickets/${_id(ticketId)}'));
  Future<void> replyTicket(String ticketId, String message) => _post('/support/tickets/${_id(ticketId)}/reply', {'message': message});
  Future<void> setTicketStatus(String ticketId, String status, {String? note}) =>
      _post('/support/tickets/${_id(ticketId)}/status', {'status': status, if (note != null && note.isNotEmpty) 'note': note});

  // ---- Fees ----
  Future<Json> fees() async => asJson(await _client.get('/admin/fees'));
  Future<Json> updateFees(Json payload) async => asJson(await _client.put('/admin/fees', payload));

  // ---- Coupons ----
  Future<CouponPage> coupons(int page, int limit, {String? owner}) async {
    final data = await _client.get('/admin/coupons', query: {'owner': owner, 'page': page, 'limit': limit});
    return CouponPage(PageOf.fromJson(data, (json) => json), data is Map && data['totals'] is Map ? asJson(data['totals']) : null);
  }

  Future<Json> createCoupon(Json payload) async => asJson(await _client.post('/admin/coupons', payload));
  Future<Json> updateCoupon(String couponId, Json payload) async => asJson(await _client.patch('/admin/coupons/${_id(couponId)}', payload));
  Future<void> deleteCoupon(String couponId) => _client.delete('/admin/coupons/${_id(couponId)}');

  // ---- Invoices and notifications ----
  /// A signed link to the PDF that works without the token for 5 minutes.
  Future<String> invoiceLink(String invoiceId) async => asString(asJson(await _post('/invoices/${_id(invoiceId)}/link'))['url']) ?? '';

}

final adminApiProvider = Provider<AdminApi>((ref) => AdminApi(ref.watch(apiClientProvider)));

/// Bumped by every admin mutation: any of them can change counts anywhere in the console, so every admin query
/// loads again (admin hooks `refreshAdmin`; cheap, admin-only).
final adminRevisionProvider = NotifierProvider<AdminRevision, int>(AdminRevision.new);

class AdminRevision extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state++;
}

/// Runs an admin mutation and refreshes the console when the server accepts it.
Future<T> adminMutation<T>(WidgetRef ref, Future<T> Function(AdminApi api) run) async {
  final result = await run(ref.read(adminApiProvider));
  ref.read(adminRevisionProvider.notifier).bump();
  return result;
}

/// The Expo app's query retry: none for 4xx (the answer won't change), one more try otherwise.
Duration? adminRetry(int retryCount, Object error) {
  final status = error is ApiError ? (error.status ?? 0) : 0;
  if (status >= 400 && status < 500) return null;
  if (error is ApiError && error.code == 'ABORTED') return null;
  return retryCount < 1 ? const Duration(seconds: 1) : null;
}

/// Loads the provider again every [every] while something on screen listens (`refetchInterval`).
void _poll(Ref ref, Duration every) {
  final timer = Timer(every, ref.invalidateSelf);
  ref.onDispose(timer.cancel);
}

/// `GET /admin/dashboard`, every minute.
final adminDashboardProvider = FutureProvider.autoDispose<Json>((ref) {
  ref.watch(adminRevisionProvider);
  _poll(ref, const Duration(seconds: 60));
  return ref.read(adminApiProvider).dashboard();
}, retry: adminRetry);

final adminShopProvider = FutureProvider.autoDispose.family<Json, String>((ref, id) {
  ref.watch(adminRevisionProvider);
  return ref.read(adminApiProvider).shop(id);
}, retry: adminRetry);

final adminCustomerProvider = FutureProvider.autoDispose.family<Json, String>((ref, id) {
  ref.watch(adminRevisionProvider);
  return ref.read(adminApiProvider).customer(id);
}, retry: adminRetry);

/// An order on screen: every 10 s until it can't change any more.
final adminOrderProvider = FutureProvider.autoDispose.family<Json, String>((ref, id) async {
  ref.watch(adminRevisionProvider);
  final order = await ref.read(adminApiProvider).order(id);
  if (!isFinalOrderStatus(order['status'])) _poll(ref, const Duration(seconds: 10));
  return order;
}, retry: adminRetry);

final adminTicketProvider = FutureProvider.autoDispose.family<Json, String>((ref, id) {
  ref.watch(adminRevisionProvider);
  return ref.read(adminApiProvider).ticket(id);
}, retry: adminRetry);

/// `/health`, every 30 s.
final systemHealthProvider = FutureProvider.autoDispose<Json>((ref) {
  ref.watch(adminRevisionProvider);
  _poll(ref, const Duration(seconds: 30));
  return ref.read(adminApiProvider).health();
}, retry: adminRetry);

/// `/admin/system/metrics`, every 30 s.
final systemCountersProvider = FutureProvider.autoDispose<Json>((ref) {
  ref.watch(adminRevisionProvider);
  _poll(ref, const Duration(seconds: 30));
  return ref.read(adminApiProvider).counters();
}, retry: adminRetry);

final adminFeesProvider = FutureProvider.autoDispose<Json>((ref) {
  ref.watch(adminRevisionProvider);
  return ref.read(adminApiProvider).fees();
}, retry: adminRetry);


/// TanStack Query's flags for a Riverpod query: `firstLoad` = nothing to show yet (skeleton, also while it retries),
/// `failed` = the latest load failed after its retry (or nothing came back), so the screen shows its error state. While
/// data on screen reloads, or a background reload is retried, the data stays.
extension AdminQueryState<T> on AsyncValue<T> {
  bool get firstLoad => isLoading && !hasValue;
  bool get failed => !isLoading && (hasError || !hasValue);
}
