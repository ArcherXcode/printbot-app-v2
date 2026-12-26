import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../screens/customer/checkout/pending_payment_watcher.dart';
import '../screens/admin/admin_customer.dart';
import '../screens/admin/admin_order.dart';
import '../screens/admin/admin_shop.dart';
import '../screens/admin/admin_ticket.dart';
import '../screens/admin/all_orders.dart';
import '../screens/admin/audit.dart';
import '../screens/admin/coupons.dart';
import '../screens/admin/customers.dart';
import '../screens/admin/fees.dart';
import '../screens/admin/money.dart';
import '../screens/admin/more.dart';
import '../screens/admin/overview.dart';
import '../screens/admin/shops.dart';
import '../screens/admin/system.dart';
import '../screens/admin/tickets.dart';
import 'api/json.dart';
import '../screens/customer/account.dart';
import '../screens/customer/chat.dart';
import '../screens/customer/files.dart';
import '../screens/customer/home.dart';
import '../screens/customer/notifications.dart';
import '../screens/customer/options.dart';
import '../screens/customer/order_detail.dart';
import '../screens/customer/orders.dart';
import '../screens/customer/pages.dart';
import '../screens/customer/pay.dart';
import '../screens/customer/payment_detail.dart';
import '../screens/customer/payments.dart';
import '../screens/customer/photo.dart';
import '../screens/customer/review.dart';
import '../screens/customer/share.dart';
import '../screens/customer/shop.dart';
import '../screens/customer/success.dart';
import '../screens/customer/support.dart';
import '../screens/customer/support_create.dart';
import '../screens/customer/support_ticket.dart';
import '../screens/customer/your_document.dart';
import '../screens/legal/policy.dart';
import '../screens/public/confirm_reset.dart';
import '../screens/public/login.dart';
import '../screens/public/request_reset.dart';
import '../screens/public/signup_select.dart';
import '../screens/public/signup_user.dart';
import '../screens/public/signup_vendor.dart';
import '../screens/public/two_factor.dart';
import '../screens/public/welcome.dart';
import '../screens/secure/document_editor.dart';
import '../screens/secure/sealed.dart';
import '../screens/secure/secure_devices.dart';
import '../screens/shell.dart';
import '../screens/vendor/board.dart';
import '../screens/vendor/earnings.dart';
import '../screens/vendor/offers.dart';
import '../screens/vendor/order_file.dart';
import '../screens/vendor/past_orders.dart';
import '../screens/vendor/prices.dart';
import '../screens/vendor/stationery.dart';
import '../screens/vendor/vendor_order.dart';
import '../ui/hiding_bars.dart' show TabSubPage;
import 'auth/jwt.dart';
import 'auth/session.dart';
import 'navigation.dart';
import 'order_link.dart';
import 'preferences.dart';

/// Re-runs the router's redirect whenever the session changes (signed in, out, expired, restored).
class _SessionListenable extends ChangeNotifier {
  _SessionListenable(Ref ref) {
    ref.listen(sessionProvider, (previous, next) {
      if (previous?.status != next.status || previous?.role != next.role) notifyListeners();
    });
    ref.listen(welcomeSeenProvider, (_, _) => notifyListeners());
    ref.listen(splashIntroDoneProvider, (_, _) => notifyListeners());
  }
}

/// Signed-out screens (expoPrintbotApp app/(public)).
const _publicPaths = {'/welcome', '/login', '/signup', '/signup/user', '/signup/vendor', '/two-factor', '/forgot-password', '/reset-password'};

/// Each role's home (expoPrintbotApp lib/navigation/tabLinks.ts `homeRoute`).
String homeFor(Role? role) => switch (role) {
      Role.vendor => '/board',
      Role.admin => '/overview',
      _ => '/home',
    };

/// Screens only one role has (RN `Stack.Protected` / `Tabs.Protected`): anyone else is sent to their home.
/// The order and payment pages, in each customer tab that opens them: they link to each other without leaving the tab.
GoRoute _order(String path) => _subPage(path, (s) => OrderDetailScreen(orderId: s.pathParameters['id']!, fromPayment: s.uri.queryParameters['from'] == 'payment'));
GoRoute _payment(String path) => _subPage(
      path,
      (s) => PaymentDetailScreen(id: s.pathParameters['id']!, initial: s.extra is Json ? s.extra! as Json : null, fromOrder: s.uri.queryParameters['from'] == 'order'),
    );

bool _allowed(String path, Role? role) {
  bool starts(List<String> prefixes) => prefixes.any((p) => path == p || path.startsWith('$p/'));
  const customer = ['/home', '/orders', '/payments', '/settings', '/shop', '/checkout', '/share'];
  const vendor = ['/board', '/earnings', '/shop-settings', '/vendor-order', '/order-file', '/past-orders', '/offers', '/prices', '/stationery'];
  const admin = ['/overview', '/shops', '/all-orders', '/money', '/more', '/admin-order', '/admin-shop', '/admin-customer', '/admin-ticket'];
  if (starts(customer)) return role == Role.user;
  if (starts(vendor)) return role == Role.vendor;
  if (starts(admin)) return role == Role.admin;
  return true;
}

/// A page opened from a tab's own page, in that tab: phones hide the tab bar on it.
GoRoute _subPage(String path, Widget Function(GoRouterState state) build, {List<RouteBase> routes = const []}) =>
    GoRoute(path: path, builder: (_, s) => TabSubPage(child: build(s)), routes: routes);

/// Settings, with Account inside it. It is a tab of its own, but for admins a page of More.
GoRoute _settings(String path) {
  final account = _subPage('account', (_) => const AccountScreen());
  return path.startsWith('/')
      ? GoRoute(path: path, builder: (_, _) => const SettingsScreen(), routes: [account])
      : _subPage(path, (_) => const SettingsScreen(), routes: [account]);
}

GoRoute _route(String path, Widget Function(GoRouterState state) build, {bool modal = false}) => GoRoute(
      path: path,
      pageBuilder: (context, state) => MaterialPage(key: state.pageKey, fullscreenDialog: modal, child: build(state)),
    );

/// Routes mirror expoPrintbotApp's: the public stack, one tab shell per role, and the private stack pushed over the
/// tabs. Paths are the names every screen navigates by (`context.push('/checkout/review')`).
final routerProvider = Provider<GoRouter>((ref) {
  final listenable = _SessionListenable(ref);
  ref.onDispose(listenable.dispose);
  return GoRouter(
    navigatorKey: rootNavigatorKey,
    initialLocation: '/splash',
    refreshListenable: listenable,
    redirect: (context, state) {
      // A link from outside (a notification, a Live Activity): an order is noted for OrderLinkOpener, which opens it
      // once someone is signed in; any other app-scheme link becomes the path it names. Before the session check, so
      // a link that starts the app isn't lost while the session restores.
      switch (parseAppLink(state.uri)) {
        case OrderLink(:final orderId):
          Future.microtask(() => ref.read(orderLinkProvider.notifier).set(orderId));
          return '/';
        case PathLink(:final path):
          return path;
        case null:
          break;
      }
      final session = ref.read(sessionProvider);
      final path = state.uri.path;
      // A cold start stays on the splash until its opening animation has played (SplashScreen).
      if (path == '/splash' && !ref.read(splashIntroDoneProvider)) return null;
      if (path.startsWith('/legal/') && session.status != SessionStatus.restoring) return null;
      switch (session.status) {
        case SessionStatus.restoring:
          return path == '/splash' ? null : '/splash';
        case SessionStatus.locked:
          // The sign-in screen shows the password form under biometric unlock: its links (forgot password, create an
          // account) and the two-step code after a password sign-in stay reachable.
          if (path == '/login' || (_publicPaths.contains(path) && path != '/welcome')) return null;
          return '/login';
        case SessionStatus.signedOut:
          if (_publicPaths.contains(path)) return null;
          return ref.read(welcomeSeenProvider) ? '/login' : '/welcome';
        case SessionStatus.signedIn:
          final home = homeFor(session.role);
          if (path == '/splash' || path == '/' || _publicPaths.contains(path)) return home;
          if (!_allowed(path, session.role)) return home;
          return null;
      }
    },
    routes: [
      _route('/splash', (_) => const SplashScreen()),
      _route('/', (_) => const SplashScreen()),

      // ---- Signed out (app/(public)) ----
      _route('/welcome', (_) => const WelcomeScreen()),
      _route('/login', (_) => const LoginScreen()),
      _route('/signup', (_) => const SignupSelectScreen()),
      _route('/signup/user', (_) => const SignupUserScreen()),
      _route('/signup/vendor', (_) => const SignupVendorScreen()),
      // The challenge comes as `extra`; a rebuild of the route can come without it (on the way home after the code).
      _route('/two-factor', (s) => TwoFactorScreen(challenge: s.extra is TwoFactorRequired ? s.extra! as TwoFactorRequired : TwoFactorScreen.missing)),
      _route('/forgot-password', (_) => const RequestResetScreen()),
      _route('/reset-password', (s) => ConfirmResetScreen(email: s.extra as String?)),
      _route('/legal/:key', (s) => PolicyScreen(policyKey: s.pathParameters['key']!)),

      // ---- Customer tabs: Shop, Orders, Payments, Settings (an order opens inside its tab, without the tab bar) ----
      StatefulShellRoute.indexedStack(
        // Follows an unfinished payment wherever the customer is (Expo's private layout mounts the same watcher).
        builder: (_, _, shell) => PendingPaymentWatcher(child: TabShell(shell: shell, tabs: customerTabs)),
        branches: [
          StatefulShellBranch(routes: [
            GoRoute(path: '/home', builder: (_, _) => const CustomerHomeScreen(), routes: [
              _order('orders/:id'),
              _payment('payments/:id'),
            ]),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(path: '/orders', builder: (_, _) => const OrdersScreen(), routes: [
              _order(':id'),
              _payment('payments/:id'),
            ]),
          ]),
          StatefulShellBranch(routes: [GoRoute(path: '/payments', builder: (_, _) => const PaymentsScreen(), routes: [_payment(':id'), _order('orders/:id')])]),
          StatefulShellBranch(routes: [_settings('/settings')]),
        ],
      ),

      // ---- Shop tabs: Orders, Earnings, Account ----
      StatefulShellRoute.indexedStack(
        builder: (_, _, shell) => TabShell(shell: shell, tabs: vendorTabs),
        branches: [
          StatefulShellBranch(routes: [GoRoute(path: '/board', builder: (_, _) => const VendorBoardScreen())]),
          StatefulShellBranch(routes: [GoRoute(path: '/earnings', builder: (_, _) => const EarningsScreen())]),
          StatefulShellBranch(routes: [_settings('/shop-settings')]),
        ],
      ),

      // ---- Admin tabs: Overview, Shops, Orders, Money, More ----
      StatefulShellRoute.indexedStack(
        builder: (_, _, shell) => TabShell(shell: shell, tabs: adminTabs),
        branches: [
          StatefulShellBranch(routes: [GoRoute(path: '/overview', builder: (_, _) => const AdminOverviewScreen())]),
          StatefulShellBranch(routes: [GoRoute(path: '/shops', builder: (_, _) => const AdminShopsScreen())]),
          StatefulShellBranch(routes: [GoRoute(path: '/all-orders', builder: (_, _) => const AdminOrdersScreen())]),
          StatefulShellBranch(routes: [GoRoute(path: '/money', builder: (_, _) => const AdminMoneyScreen())]),
          StatefulShellBranch(routes: [
            GoRoute(path: '/more', builder: (_, _) => const AdminMoreScreen(), routes: [
              _subPage('audit', (_) => const AdminAuditScreen()),
              _subPage('coupons', (_) => const AdminCouponsScreen()),
              _subPage('customers', (_) => const AdminCustomersScreen()),
              _subPage('fees', (_) => const AdminFeesScreen()),
              _subPage('system', (_) => const AdminSystemScreen()),
              _subPage('tickets', (_) => const AdminTicketsScreen()),
              _settings('settings'),
            ]),
          ]),
        ],
      ),

      // ---- Pushed over the tabs (no tab bar), as RN's private stack ----
      _route('/shop/:id', (s) => ShopScreen(vendorId: s.pathParameters['id']!)),
      _route('/checkout/files', (_) => const FilesScreen()),
      _route('/checkout/your-document', (_) => const YourDocumentScreen()),
      _route('/checkout/options', (_) => const OptionsScreen()),
      _route('/checkout/pages', (_) => const PagesScreen(), modal: true),
      _route('/checkout/photo', (_) => const PhotoScreen()),
      _route('/checkout/review', (_) => const ReviewScreen()),
      _route('/checkout/pay', (_) => const PayScreen()),
      _route('/checkout/success/:orderId', (s) => SuccessScreen(orderId: s.pathParameters['orderId']!)),
      _route('/share', (_) => const ShareScreen()),
      _route('/notifications', (_) => const NotificationsScreen()),
      _route('/support', (_) => const SupportScreen()),
      _route('/support/create', (_) => const SupportCreateScreen(), modal: true),
      // Live chat with PrintBot support (customers and shop owners; the screen says so to anyone else).
      _route('/support/chat', (state) => ChatScreen(ticketId: state.uri.queryParameters['ticket'])),
      _route('/support/ticket/:id', (s) => SupportTicketScreen(ticketId: s.pathParameters['id']!)),
      _route('/vendor-order/:id', (s) => VendorOrderScreen(orderId: s.pathParameters['id']!)),
      _route('/order-file/:id', (s) => OrderFileScreen(itemId: s.pathParameters['id']!, orderId: s.uri.queryParameters['orderId'] ?? '')),
      _route('/past-orders', (_) => const PastOrdersScreen()),
      _route('/offers', (_) => const OffersScreen()),
      _route('/prices', (_) => const PricesScreen()),
      _route('/stationery', (_) => const StationeryScreen()),
      _route('/secure-devices', (_) => const SecureDevicesScreen()),
      _route('/document-editor', (_) => const DocumentEditorScreen()),
      _route('/sealed/:id', (s) => SealedScreen(fileId: s.pathParameters['id']!)),
      _route('/admin-order/:id', (s) => AdminOrderScreen(orderId: s.pathParameters['id']!)),
      _route('/admin-shop/:id', (s) => AdminShopScreen(vendorId: s.pathParameters['id']!)),
      _route('/admin-customer/:id', (s) => AdminCustomerScreen(userId: s.pathParameters['id']!)),
      _route('/admin-ticket/:id', (s) => AdminTicketScreen(ticketId: s.pathParameters['id']!)),
    ],
  );
});
