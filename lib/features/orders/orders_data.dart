import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';
import '../../core/api/json.dart';
import '../../core/auth/session.dart';
import '../../core/offline/cache_policy.dart';
import '../../core/offline/offline_store.dart';
import '../../core/offline/read_through.dart';
import '../../data/status.dart';
import 'common.dart';

/// The customer's orders (expoPrintbotApp lib/assetHooksApis/orders/api.ts + hooks.ts), as raw JSON like the Expo
/// app reads it (`OrderRecord`, `OrderDetail`).

/// `GET /orders/history` filters. `status` is a comma-separated list ("PAID,ACCEPTED"); `q` searches the shop, the
/// service and the order reference (#6E6488); `sort` is newest (default), oldest, price_high or price_low.
typedef HistoryQuery = ({String? status, String? q, String? sort, int page, int limit});

const activeStatusList = 'PAID,ACCEPTED,PRINTING,READY';

/// Rejected by the shop, cancelled by PrintBot or past the shop's deadline: all of them are refunded.
const cancelledStatusList = 'REFUND_PENDING,REFUNDED,EXPIRED';

/// Collected, and not collected (closed after the pickup window).
const pastStatusList = 'COMPLETED,UNCOLLECTED';

/// Everything that is over, for "All": one list, so it pages newest first.
const finishedStatusList = '$pastStatusList,$cancelledStatusList';

/// Bumped when something outside the orders screens changes the customer's orders or payments: checkout placing an
/// order (both) or refunding a payment (payments). The order lists (Orders, Home's preview) and the payments list watch
/// it, so they load again — Expo's `invalidateQueries(["orders"])` / `(["users", "payments"])`.
class OrdersRevision extends Notifier<({int orders, int payments})> {
  @override
  ({int orders, int payments}) build() => (orders: 0, payments: 0);

  /// An order was placed: its lists and the payments list are out of date.
  void orderPlaced() => state = (orders: state.orders + 1, payments: state.payments + 1);

  /// A payment was refunded instead: the payments list is out of date.
  void paymentRefunded() => state = (orders: state.orders, payments: state.payments + 1);
}

final ordersRevisionProvider = NotifierProvider<OrdersRevision, ({int orders, int payments})>(OrdersRevision.new);

/// Where a history list is kept offline; searches aren't kept.
CacheSlot? orderHistorySlot(HistoryQuery query) => (query.q ?? '').isEmpty
    ? CacheSlot(CacheKind.orderList, 'status=${query.status ?? ''};sort=${query.sort ?? ''};page=${query.page};limit=${query.limit}')
    : null;

final orderHistoryProvider = FutureProvider.autoDispose.family<PageOf<Json>, HistoryQuery>(
  (ref, query) {
    ref.watch(ordersRevisionProvider.select((revision) => revision.orders));
    final api = ref.watch(apiClientProvider);
    final store = ref.read(offlineStoreProvider);
    return readThrough(
      ref,
      orderHistorySlot(query),
      () async {
        final page = PageOf.fromJson(
          await api.get('/orders/history', query: {'status': query.status, 'q': query.q, 'sort': query.sort, 'page': query.page, 'limit': query.limit}),
          (json) => json,
        );
        unawaited(forgetPickupCodes(store, page.items));
        return page;
      },
      encode: encodeJsonPage,
      decode: decodeJsonPage,
    );
  },
  retry: listRetry,
);

/// `GET /orders/:id`. A push about the order loads it again at once (core/push/push_refresh.dart); the screens that show
/// it also follow it themselves ([FollowsOrder]).
final orderDetailProvider = FutureProvider.autoDispose.family<Json, String>(
  (ref, id) {
    final api = ref.watch(apiClientProvider);
    return readOrderThrough(ref, id, () async => asJson(await api.get('/orders/${Uri.encodeComponent(id)}')));
  },
  retry: queryRetry,
);

/// Keeps the order on a screen as it is now while it can still change: loads it again every few seconds while the screen
/// is in front, and as soon as the app comes back to the front (from the payment app, say). Pushes do it faster still,
/// but not everyone allows notifications.
mixin FollowsOrder<T extends ConsumerStatefulWidget> on ReloadOnResume<T> {
  static const every = Duration(seconds: 5);
  Timer? _follow;

  String get followedOrderId;

  @override
  void reloadOnResume() => ref.invalidate(orderDetailProvider(followedOrderId));

  @override
  void initState() {
    super.initState();
    _follow = Timer.periodic(every, (_) {
      if (!mounted || !screenIsLive(context)) return;
      final order = ref.read(orderDetailProvider(followedOrderId));
      if (order.isLoading || isFinalOrderStatus(order.value?['status'])) return;
      ref.invalidate(orderDetailProvider(followedOrderId));
    });
  }

  @override
  void dispose() {
    _follow?.cancel();
    super.dispose();
  }
}

CacheSlot orderSlot(String id) => CacheSlot(CacheKind.order, id);
CacheSlot pickupCodeSlot(String id) => CacheSlot(CacheKind.pickupCode, id);

/// A customer's order with the phone's saved copy behind it (docs/offline.md). The copy never holds the pickup code:
/// that is kept apart, only while the order is ready and the code valid, and goes as soon as an answer shows the order
/// collected, refunded or closed.
Future<Json> readOrderThrough(Ref ref, String id, Future<Json> Function() fetch) async {
  final store = ref.read(offlineStoreProvider);
  final order = await readThrough<Json>(
    ref,
    orderSlot(id),
    () async {
      final generation = store.generation;
      final order = await fetch();
      await keepPickupCode(store, id, order, generation: generation);
      return order;
    },
    encode: encodeJson,
    decode: decodeJson,
  );
  if (order.containsKey('pickup_otp') || normalizeStatus(order['status']) != 'READY') return order;
  // The saved copy of a ready order: its code, while it is still valid.
  final saved = asJson((await store.read(pickupCodeSlot(id)))?.json);
  final code = asString(saved['code']);
  final validUntil = asDate(saved['valid_until']);
  if (code == null || (validUntil != null && validUntil.isBefore(DateTime.now()))) return order;
  return {...order, 'pickup_otp': code, 'otp_expiry': saved['valid_until']};
}

/// Saves a ready order's pickup code (apart from the order), or forgets it once the order is anything else.
Future<void> keepPickupCode(OfflineStore store, String id, Json order, {int? generation}) async {
  final code = asString(order['pickup_otp']);
  if (normalizeStatus(order['status']) == 'READY' && code != null) {
    await store.write(pickupCodeSlot(id), {'code': code, 'valid_until': order['otp_expiry']}, generation: generation);
  } else {
    await store.remove(pickupCodeSlot(id));
  }
}

/// A list showed these orders: the codes of those that are no longer ready go.
Future<void> forgetPickupCodes(OfflineStore store, List<Json> orders) async {
  for (final order in orders) {
    final id = asString(order['id']);
    if (id != null && normalizeStatus(order['status']) != 'READY') await store.remove(pickupCodeSlot(id));
  }
}

/// `GET /sealed-files/:id`: what a legal document on an order is (kind, pages, who edited it, whether it can change).
final sealedFileProvider = FutureProvider.autoDispose.family<Json, String>(
  (ref, fileId) async => asJson(await ref.watch(apiClientProvider).get('/sealed-files/${Uri.encodeComponent(fileId)}')),
  retry: queryRetry,
);

/// `POST /orders/:id/regenerate-otp`: a new pickup code (the old one stops working).
Future<void> regenerateOrderOtp(ApiClient api, String orderId) => api.post('/orders/${Uri.encodeComponent(orderId)}/regenerate-otp');

/// `POST /orders/:id/review`: COMPLETED orders only, once.
Future<void> submitOrderReview(ApiClient api, String orderId, int rating, String comment) => api.post(
      '/orders/${Uri.encodeComponent(orderId)}/review',
      {'rating': rating, if (comment.trim().isNotEmpty) 'comment': comment.trim()},
    );

/// After a change to an order: the order and every list that shows it load again.
void invalidateOrder(WidgetRef ref, String orderId) {
  ref.invalidate(orderDetailProvider(orderId));
  ref.invalidate(orderHistoryProvider);
}
