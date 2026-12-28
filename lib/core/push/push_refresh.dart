import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/chat/chat_availability.dart' show chatOverviewProvider;
import '../../features/discovery/discovery_data.dart' show activeOrdersPreviewProvider, homeOrderDetailProvider;
import '../../features/orders/notifications_bell.dart' show notificationHistoryProvider;
import '../../features/orders/orders_data.dart' as orders show orderDetailProvider, orderHistoryProvider, sealedFileProvider;
import '../../features/update/app_update.dart' show appUpdateProvider;
import '../../screens/admin/data/admin_api.dart' show adminRevisionProvider;
import '../../screens/customer/account/account_data.dart' show meProvider;
import '../../screens/customer/support/tickets.dart' show supportTicketProvider, supportTicketsProvider;
import '../../screens/secure/legal/api.dart' show legalFileProvider;
import '../../screens/secure/legal/devices.dart' show deviceOverviewProvider;
import '../../screens/vendor/data/vendor_api.dart' as vendor
    show myStationeryProvider, openVendorOrdersProvider, payoutSummaryProvider, payoutsProvider, sealedFileProvider, vendorDashboardProvider, vendorOrderProvider, vendorPaymentsProvider;
import '../auth/session.dart';
import 'push_payload.dart';

/// What a push makes out of date (expoPrintbotApp PushNotificationsBridge.tsx `invalidateForPush`, the TanStack query
/// keys mapped to this app's providers): notifications, the customer's and the shop's order lists, the shop's dashboard,
/// payouts and payments, and the order itself. Providers nobody shows are left alone.
void refreshForPush(ProviderContainer container, String? type, String? orderId) {
  // ["notifications"]
  container.invalidate(notificationHistoryProvider);
  // ["orders", "history"]
  container.invalidate(orders.orderHistoryProvider);
  container.invalidate(activeOrdersPreviewProvider);
  // ["orders", "vendor", "list"]
  container.invalidate(vendor.openVendorOrdersProvider);
  // ["dashboard", "vendor"]
  container.invalidate(vendor.vendorDashboardProvider);
  // ["vendor", "payouts"]
  container.invalidate(vendor.payoutsProvider);
  container.invalidate(vendor.payoutSummaryProvider);
  // ["payments", "vendor"]
  container.invalidate(vendor.vendorPaymentsProvider);
  if (orderId != null) {
    // ["orders", orderId]: the customer's order and the shop's print ticket.
    container.invalidate(orders.orderDetailProvider(orderId));
    container.invalidate(homeOrderDetailProvider(orderId));
    container.invalidate(vendor.vendorOrderProvider(orderId));
  }
  // The shop was approved, rejected or suspended: its status is on the profile (["users", "me"]).
  if (type != null && type.startsWith('vendor.')) {
    container.invalidate(meProvider);
    if (container.read(sessionProvider).status == SessionStatus.signedIn) {
      container.read(sessionProvider.notifier).refreshProfile().ignore();
    }
  }
  // For admins: the counts and lists that show it (["admin"]).
  if (type == 'payment.flagged' || type == 'refund.failed') container.read(adminRevisionProvider.notifier).bump();
  // A newer version is out: Settings offers it without waiting for its hourly check.
  if (isAppUpdate(type)) container.read(appUpdateProvider.notifier).check(force: true).ignore();
  // ["support", "tickets"]
  if (isSupportUpdate(type)) {
    container.invalidate(supportTicketsProvider);
    container.invalidate(supportTicketProvider);
  }
  // A live chat reply: Help's "Chat with us" shows the unread count. Solving a request also ends its chat.
  if (isChatReply(type) || isSupportUpdate(type)) container.invalidate(chatOverviewProvider);
  // Orders took stock: the shop's stationery list is out of date (["vendor", "catalog", "stationery"]).
  if (isStockAlert(type)) container.invalidate(vendor.myStationeryProvider);
}

/// A device was added to the account's secure devices (["secure-devices"]).
void refreshSecureDevices(ProviderContainer container) => container.invalidate(deviceOverviewProvider);

/// The other side edited a legal document on this order: its version and "last edited" changed (["sealed-files"]).
void refreshSealedFiles(ProviderContainer container) {
  container.invalidate(legalFileProvider);
  container.invalidate(orders.sealedFileProvider);
  container.invalidate(vendor.sealedFileProvider);
}
