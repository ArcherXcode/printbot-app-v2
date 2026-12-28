import '../../core/api/api_client.dart';
import '../../core/api/api_error.dart';
import '../../core/api/json.dart';

/// expoPrintbotApp lib/checkout/pay-intent.ts and the server side of lib/checkout/pending-payment.ts.

/// What the Review screen showed: the payment is created for that total and with the coupon that quote applied, and
/// the server refuses it if either has changed since (COUPON_* or PRICE_CHANGED).
class ReviewedPrice {
  const ReviewedPrice({required this.total, required this.couponCode, this.acceptClosed = false});

  /// The total on the Pay button (rupees).
  final double total;

  /// The code the Review quote applied; null without one.
  final String? couponCode;

  /// Review said the shop is closed, and the customer pays all the same.
  final bool acceptClosed;
}

({DateTime at, ReviewedPrice price})? _armed;

/// Set by Review's Pay button and consumed once by the Pay screen, so a link to the Pay screen can't open Razorpay
/// without the customer having just reviewed the order.
void armPayIntent(ReviewedPrice price) => _armed = (at: DateTime.now(), price: price);

ReviewedPrice? consumePayIntent() {
  final armed = _armed;
  _armed = null;
  return armed != null && DateTime.now().difference(armed.at) < const Duration(seconds: 60) ? armed.price : null;
}

/// Checkouts the server has closed as abandoned by then (it does after 48 hours) aren't worth asking about.
const watchUnpaidFor = Duration(hours: 48);

/// What the server says about a payment. Nothing else may tell the customer they paid, or that they didn't.
sealed class PaymentCheck {
  const PaymentCheck();
}

/// The order is placed.
class PaymentOrdered extends PaymentCheck {
  const PaymentOrdered(this.orderId);
  final String orderId;
}

/// Paid, but the order couldn't be placed: the money is going back (rupees).
class PaymentRefunded extends PaymentCheck {
  const PaymentRefunded(this.amount);
  final double? amount;
}

/// Paid; the order isn't placed yet.
class PaymentPaid extends PaymentCheck {
  const PaymentPaid();
}

/// No money has arrived so far. [reason]: why the last try failed, when there was one.
class PaymentUnpaid extends PaymentCheck {
  const PaymentUnpaid([this.reason]);
  final String? reason;
}

/// The server couldn't be asked, so it may be paid.
class PaymentUnknown extends PaymentCheck {
  const PaymentUnknown();
}

/// `GET /payments/checkout/:razorpay_order_id` with a short timeout: callers ask again, and on a bad connection the
/// customer shouldn't wait 30 s for each answer.
Future<PaymentCheck> fetchPaymentCheck(ApiClient api, String razorpayOrderId) async {
  try {
    final status = asJson(await api.send('GET', '/payments/checkout/${Uri.encodeComponent(razorpayOrderId)}', timeout: const Duration(seconds: 10)));
    return paymentCheckOf(status);
  } on ApiError catch (error) {
    // The server has no such payment: there is nothing to wait for.
    if (error.status == 404) return const PaymentUnpaid();
    return const PaymentUnknown();
  } catch (_) {
    return const PaymentUnknown();
  }
}

/// The check a `CheckoutPaymentStatus` answer means.
PaymentCheck paymentCheckOf(Json status) {
  final orderId = asString(status['order_id']);
  if (orderId != null) return PaymentOrdered(orderId);
  if (status['refund'] is Map) return PaymentRefunded(asDouble(asJson(status['refund'])['amount']));
  if (status['status'] == 'paid') return const PaymentPaid();
  return PaymentUnpaid(status['status'] == 'failed' ? asString(status['failure_reason']) : null);
}
