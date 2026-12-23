import '../auth/jwt.dart';

/// What a push says (expoPrintbotApp lib/notifications/push.ts `PushPayload`, contract §12):
/// `data = { type, order_id, ticket_id, status, notification_id, url }`.
class PushPayload {
  const PushPayload({this.type, this.orderId, this.ticketId, this.notificationId, this.url});

  final String? type;
  final String? orderId;

  /// Support messages and status changes: the conversation.
  final String? ticketId;
  final String? notificationId;
  final String? url;
}

/// JavaScript's `String(value)` for a finite number: `5`, `5.5` (Dart would write `5.0`).
String? _readId(Object? value) {
  if (value is String && value.isNotEmpty) return value;
  if (value is num && value.isFinite) {
    return value is double && value == value.truncateToDouble() ? value.toInt().toString() : value.toString();
  }
  return null;
}

/// A push's `data` (FCM delivers every value as a string; numbers are read as ids too, as Expo does).
PushPayload readPushPayload(Map<String, dynamic>? data) {
  final type = data?['type'];
  final eventType = data?['event_type'];
  final url = data?['url'];
  return PushPayload(
    type: type is String ? type : (eventType is String ? eventType : null),
    orderId: _readId(data?['order_id']),
    ticketId: _readId(data?['ticket_id']),
    notificationId: _readId(data?['notification_id']),
    url: url is String ? url : null,
  );
}

/// An order id from a push `data.url` such as `/app/orders/<id>` or `/vendor/orders/<id>`
/// (expoPrintbotApp lib/navigation/tabLinks.ts `orderIdFromUrl`).
String? orderIdFromUrl(Object? url) {
  if (url is! String) return null;
  return RegExp(r'/orders/([A-Za-z0-9-]+)').firstMatch(url)?.group(1);
}

String _lower(Object? type) => (type ?? '').toString().toLowerCase();

/// A notification about a new secure device opens Secure devices (it has no order) (tabLinks.ts `opensSecureDevices`).
bool opensSecureDevices(Object? type) => _lower(type) == 'security.device_added';

/// A message or a status change on a support conversation: `support.message`, `support.status` (tabLinks.ts).
bool isSupportUpdate(Object? type) => _lower(type).startsWith('support.');

/// PrintBot support replied in the live chat (`support.chat`, docs/live-chat.md "Notifications when you're away").
bool isChatReply(Object? type) => _lower(type) == 'support.chat';

/// Orders took stock: `inventory.*` (expoPrintbotApp lib/navigation/webDashboard.ts `isStockAlert`).
bool isStockAlert(Object? type) => _lower(type).startsWith('inventory.');

/// Where a tapped notification leads.
sealed class PushTarget {
  const PushTarget();
}

/// An order: handed to `orderLinkProvider`, which opens it for the signed-in role (customer order, shop print ticket,
/// admin order) once someone is signed in.
class PushOrderTarget extends PushTarget {
  const PushOrderTarget(this.orderId);
  final String orderId;

  @override
  bool operator ==(Object other) => other is PushOrderTarget && other.orderId == orderId;

  @override
  int get hashCode => orderId.hashCode;

  @override
  String toString() => 'PushOrderTarget($orderId)';
}

/// A screen: pushed over the current one, or for [tab] a tab of the shell switched to (Expo `openTabRoute`).
class PushPathTarget extends PushTarget {
  const PushPathTarget(this.path, {this.tab = false});
  final String path;
  final bool tab;

  @override
  bool operator ==(Object other) => other is PushPathTarget && other.path == path && other.tab == tab;

  @override
  int get hashCode => Object.hash(path, tab);

  @override
  String toString() => 'PushPathTarget($path${tab ? ', tab' : ''})';
}

/// The order a push is about: `data.order_id`, or the one in `data.url`.
String? pushOrderId(PushPayload payload) => payload.orderId ?? orderIdFromUrl(payload.url);

/// The screen a tap opens (expoPrintbotApp components/notifications/PushNotificationsBridge.tsx `openResponse`), in
/// the same order: a new secure device → Secure devices; a stock alert → the shop's stationery; a chat reply → the
/// chat; a support update → the conversation (or the list); no order → Notifications; otherwise the order.
PushTarget pushTargetFor(PushPayload payload, Role? role) {
  if (opensSecureDevices(payload.type)) return const PushPathTarget('/secure-devices');
  if (isStockAlert(payload.type)) return const PushPathTarget('/stationery');
  // A reply in the live chat opens the chat (customers and shops; admins don't chat in the app).
  if (isChatReply(payload.type) && role != Role.admin) return const PushPathTarget('/support/chat');
  // Before the order check: a ticket can be about an order too (tabLinks.ts `openSupportTicket`).
  if (isSupportUpdate(payload.type)) {
    final ticketId = payload.ticketId;
    if (role == Role.admin) {
      return ticketId != null ? PushPathTarget('/admin-ticket/${Uri.encodeComponent(ticketId)}') : const PushPathTarget('/more/tickets', tab: true);
    }
    return ticketId != null ? PushPathTarget('/support/ticket/${Uri.encodeComponent(ticketId)}') : const PushPathTarget('/support');
  }
  final orderId = pushOrderId(payload);
  if (orderId == null) return const PushPathTarget('/notifications');
  return PushOrderTarget(orderId);
}
