
import '../../../core/api/json.dart';
import '../../../core/format.dart';
import '../../../data/status.dart';

export '../../../core/format.dart';
export '../../../data/status.dart' show isFinalOrderStatus;
export '../../../data/order_items.dart';
export '../../../data/page_selection.dart';
export '../../../features/checkout/rules.dart' show serviceLabel;

/// Order wording and formats, ported from expoPrintbotApp lib/orders/status.ts, lib/orders/statusIcons.ts,
/// lib/checkout/pageSelection.ts; lib/core/format.dart (Expo's lib/format.ts) is re-exported.

/// `orderEtaMinutes`.
int? orderEtaMinutes(Json order) {
  final minutes = asDouble(asJson(order['queue'])['estimated_wait_minutes']);
  return minutes != null && minutes > 0 ? minutes.round() : null;
}

String _shopName(Json order) {
  final name = asString(asJson(order['vendor'])['business_legal_name'])?.trim();
  return name == null || name.isEmpty ? 'The shop' : name;
}

/// Paid while the shop was closed, and it hasn't opened since.
bool waitsForOpening(Json order) =>
    normalizeStatus(order['status']) == 'PAID' &&
    asBool(order['closed_when_placed']) == true &&
    order['shop_opened_at'] == null &&
    asBool(asJson(order['vendor'])['is_open_now']) == false;

/// `statusSentence`: the plain sentence for the top of the order screen.
String statusSentence(Json order) {
  if (waitsForOpening(order)) {
    final opens = asString(asJson(order['vendor'])['opens_at']);
    return opens != null
        ? '${_shopName(order)} is closed. It opens at $opens and checks your order in its first hour.'
        : '${_shopName(order)} is closed. It checks your order once it opens again.';
  }
  final eta = formatEta(orderEtaMinutes(order));
  final shop = _shopName(order);
  switch (normalizeStatus(order['status'])) {
    case 'PAID':
      return 'Waiting for $shop to accept your order.${eta != null ? ' Usually ready in $eta.' : ''}';
    case 'ACCEPTED':
      return '$shop accepted your order${eta != null ? ' — ready in $eta' : ' and will start printing soon'}.';
    case 'PRINTING':
      return 'The shop is printing your order${eta != null ? ' — $eta' : ''}.';
    case 'READY':
      return 'Ready to collect. Show your pickup code at the counter.';
    case 'COMPLETED':
      return 'Collected.';
    case 'UNCOLLECTED':
      final closed = formatDateTimeOf(order['uncollected_at']);
      return 'Not collected. The pickup window closed${closed != null ? ' on $closed' : ''}.';
    case 'REFUND_PENDING':
      return 'This order was cancelled. Your refund is on the way.';
    case 'REFUNDED':
      return 'This order was cancelled and refunded.';
    case 'EXPIRED':
      return "The shop didn't finish in time, so this order was cancelled.";
    default:
      return orderStatusLabel(order['status']);
  }
}

/// What's happening while the order is on its way to being ready (the order screen's hero line), with the queue.
String? progressSentence(Json order) {
  final status = normalizeStatus(order['status']);
  if (!const ['PAID', 'ACCEPTED', 'PRINTING'].contains(status)) return null;
  if (waitsForOpening(order)) return "${statusSentence(order)} You get a full refund if it rejects it, or if it isn't ready within 24 hours of paying.";
  String? queue;
  if (order['queue'] is Map && status != 'PRINTING') {
    final ahead = asInt(asJson(order['queue'])['orders_ahead']) ?? 0;
    queue = ahead == 0 ? "You're next in the queue." : '${pluralize(ahead, 'order')} ahead of you.';
  }
  return [statusSentence(order), queue].whereType<String>().join(' ');
}

/// `cancellationSentence`: what happened, for the warning card of a cancelled order.
String cancellationSentence(Json order) {
  if (order['cancelled_by'] == 'vendor' || normalizeStatus(order['status']) == 'REJECTED') {
    final reason = asString(order['cancellation_reason']);
    return reason != null ? "The shop couldn't print it: $reason" : "The shop couldn't print this order.";
  }
  if (order['cancelled_by'] == 'admin') return 'PrintBot cancelled this order.';
  return "The shop didn't finish in time.";
}

const refundTiming = 'Refunds usually arrive in 24–48 hours (up to 5–7 working days for some banks).';

/// What happens if a ready order isn't collected in time (customer copy).
const pickupWindowRule = 'After that the order closes and the payment goes to the shop.';

/// "Collect by 1 Nov, 3:42 pm" for a READY order, or null when the API didn't send the window.
String? pickupDeadlineLabel(Json order) {
  if (normalizeStatus(order['status']) != 'READY') return null;
  final closes = formatDateTimeOf(order['pickup_closes_at']);
  return closes != null ? 'Collect by $closes' : null;
}

/// When the pickup code stops working. Null while the order is held (its shop is suspended).
DateTime? pickupCodeExpiry(Json order) {
  if (order.containsKey('pickup_closes_at') && order['pickup_closes_at'] == null) return null;
  return asDate(order['otp_expiry']);
}


// ---------------------------------------------------------------------------------------------------------------
// The Orders tab (app/(private)/(tabs)/(orders)/orders.tsx)
// ---------------------------------------------------------------------------------------------------------------

bool isReadyOrder(Json order) => normalizeStatus(order['status']) == 'READY';

/// Newest first puts orders ready to collect on top (the customer has to act); the other sorts keep their order.
List<Json> sortActiveOrders(List<Json> items, String sort) =>
    sort == 'newest' ? [...items.where(isReadyOrder), ...items.where((order) => !isReadyOrder(order))] : items;

/// The Orders header: what's ready or in progress (counted over every order in progress, whatever is searched).
({String? greeting, String headline, String? subline}) ordersHeadline({required bool loaded, int inProgress = 0, int ready = 0}) {
  if (!loaded) return (greeting: null, headline: 'Your orders', subline: null);
  if (ready > 0) {
    return (
      greeting: 'Your orders',
      headline: '${pluralize(ready, 'order')} ready to collect',
      subline: inProgress > ready ? '${inProgress - ready} more in progress.' : 'Show your pickup code at the counter.',
    );
  }
  if (inProgress > 0) return (greeting: 'Your orders', headline: '${pluralize(inProgress, 'order')} in progress', subline: "We'll let you know when they're ready.");
  return (greeting: 'Your orders', headline: 'Nothing in progress', subline: null);
}

/// TanStack's `getNextPageParam` for the paged lists: a short page or every item loaded means there's no more.
/// [knownTotal]: the orders lists ignore a total of 0 (older servers); payments don't.
bool hasMorePages(List<PageOf<Object?>> pages, int limit, {bool knownTotal = true}) {
  if (pages.isEmpty) return false;
  final last = pages.last;
  final loaded = pages.fold<int>(0, (sum, page) => sum + page.items.length);
  if (last.items.length < limit) return false;
  if ((knownTotal ? last.total > 0 : true) && loaded >= last.total) return false;
  return true;
}

/// "Pickup code ready" / "Pickup window closed" / the time it was placed, with the colour of that line.
({String time, bool ready, bool uncollected}) orderCardTime(Json order) {
  final status = normalizeStatus(order['status']);
  final ready = status == 'READY';
  final uncollected = status == 'UNCOLLECTED';
  return (
    time: ready ? 'Pickup code ready' : (uncollected ? 'Pickup window closed' : (formatDateTimeOf(order['created_at']) ?? '')),
    ready: ready,
    uncollected: uncollected,
  );
}


