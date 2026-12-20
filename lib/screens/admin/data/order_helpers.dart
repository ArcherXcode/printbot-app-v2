/// Order helpers the admin screens need (expoPrintbotApp lib/orders/status.ts, lib/orders/statusIcons.ts,
/// lib/checkout/pageSelection.ts and lib/checkout/rules.ts).
library;

import '../../../core/api/json.dart';
import '../../../ui/ui.dart' show normalizeStatus;

export '../../../data/order_items.dart';
export '../../../data/page_selection.dart';
export '../../../data/status.dart' show finalOrderStatuses, isFinalOrderStatus;
export '../../../features/checkout/rules.dart' show serviceFallbackLabels, serviceLabel;

/// EXPIRED: closed after its refund was declined, which can still be refunded after all.
const refundableStatuses = {'PAID', 'ACCEPTED', 'PRINTING', 'READY', 'COMPLETED', 'UNCOLLECTED', 'EXPIRED'};

/// What happened, for the warning shown on a cancelled order.
String cancellationSentence(Json order) {
  final reason = order['cancellation_reason'];
  if (order['cancelled_by'] == 'vendor' || normalizeStatus(order['status']) == 'REJECTED') {
    return reason is String && reason.isNotEmpty ? "The shop couldn't print it: $reason" : "The shop couldn't print this order.";
  }
  if (order['cancelled_by'] == 'admin') return 'PrintBot cancelled this order.';
  return "The shop didn't finish in time.";
}

