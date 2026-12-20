import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';
import '../../core/api/json.dart';
import '../../core/auth/session.dart';
import 'common.dart';

/// The customer's orders (expoPrintbotApp lib/assetHooksApis/orders/api.ts + hooks.ts), as raw JSON like the Expo
/// app reads it (`OrderRecord`, `OrderDetail`).

/// `GET /orders/history` filters. `status` is a comma-separated list ("PAID,ACCEPTED"); `q` searches the shop, the
/// service and the order reference (#6E6488); `sort` is newest (default), oldest, price_high or price_low.
typedef HistoryQuery = ({String? status, String? q, String? sort, int page, int limit});

const activeStatusList = 'PAID,ACCEPTED,PRINTING,READY';

/// Collected, not collected (closed after the pickup window) and cancelled orders.
const pastStatusList = 'COMPLETED,UNCOLLECTED,REFUND_PENDING,REFUNDED,EXPIRED';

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

final orderHistoryProvider = FutureProvider.autoDispose.family<PageOf<Json>, HistoryQuery>(
  (ref, query) async {
    ref.watch(ordersRevisionProvider.select((revision) => revision.orders));
    return PageOf.fromJson(
    await ref.watch(apiClientProvider).get('/orders/history', query: {
      'status': query.status,
      'q': query.q,
      'sort': query.sort,
      'page': query.page,
      'limit': query.limit,
    }),
    (json) => json,
  );
  },
  retry: listRetry,
);

/// `GET /orders/:id`. The order screen refreshes it every 10 s while it's open and the order can still change.
final orderDetailProvider = FutureProvider.autoDispose.family<Json, String>(
  (ref, id) async => asJson(await ref.watch(apiClientProvider).get('/orders/${Uri.encodeComponent(id)}')),
  retry: queryRetry,
);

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
