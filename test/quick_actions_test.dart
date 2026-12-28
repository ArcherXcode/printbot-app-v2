import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:printbot/core/api/json.dart';
import 'package:printbot/core/auth/jwt.dart';
import 'package:printbot/core/auth/session.dart';
import 'package:printbot/core/order_link.dart';
import 'package:printbot/core/quick_actions.dart';
import 'package:printbot/features/discovery/discovery_data.dart';
import 'package:quick_actions/quick_actions.dart';

class FakeBridge extends QuickActionsPlatformBridge {
  void Function(String type)? handler;
  final menus = <List<ShortcutItem>>[];

  @override
  void initialize(void Function(String type) handler) => this.handler = handler;

  @override
  Future<void> setItems(List<ShortcutItem> items) async => menus.add(items);
}

class FakeSession extends SessionController {
  FakeSession(this.initial);
  final SessionState initial;

  @override
  SessionState build() => initial;

  void become(SessionState next) => state = next;
}

void main() {
  group('the menu per role (expoPrintbotApp lib/quick-actions.ts)', () {
    List<String> titles(List<ShortcutItem> items) => [for (final item in items) item.localizedTitle];

    test('customers: new order, orders, help, search; "Pickup code" first while an order is ready', () {
      expect(titles(shortcutsFor(Role.user, null)), ['New order', 'My orders', 'Get help', 'Search shops']);
      final ready = shortcutsFor(Role.user, (id: 'o1', shop: 'Sharma Xerox & Prints'));
      expect(titles(ready), ['Pickup code', 'New order', 'My orders', 'Search shops']);
      expect(ready.first.localizedSubtitle, 'Sharma Xerox & Prints · ready to collect');
      expect(ready.first.type, 'pickup:o1');
    });

    test('shops and admins; nothing when signed out', () {
      expect(titles(shortcutsFor(Role.vendor, null)), ['Verify code', 'New orders', 'Earnings', 'Get help']);
      expect(titles(shortcutsFor(Role.admin, null)), ['Overview', 'All orders', 'Shops', 'Tickets']);
      expect(shortcutsFor(null, null), isEmpty);
    });

    test("Android uses the Expo app's shortcut_<id> icons", () {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      expect([for (final item in shortcutsFor(Role.admin, null)) item.icon], ['shortcut_overview', 'shortcut_all_orders', 'shortcut_shops', 'shortcut_tickets']);
    });
  });

  group('where a shortcut leads', () {
    test('per role', () {
      expect((shortcutTarget('pickup:o1', Role.user) as OrderTarget).orderId, 'o1');
      expect((shortcutTarget('pickup', Role.user) as TabTarget).path, '/orders');
      expect((shortcutTarget('search', Role.user) as TabTarget).path, '/home?focus=search');
      expect((shortcutTarget('help', Role.user) as PushTarget).path, '/support');
      expect((shortcutTarget('verify', Role.vendor) as TabTarget).path, '/board?verify=1');
      expect((shortcutTarget('earnings', Role.vendor) as TabTarget).path, '/earnings');
      expect((shortcutTarget('all_orders', Role.admin) as TabTarget).path, '/all-orders');
      expect((shortcutTarget('tickets', Role.admin) as TabTarget).path, '/more/tickets');
    });

    test("a menu left over from another account does nothing", () {
      expect(shortcutTarget('verify', Role.user), isNull);
      expect(shortcutTarget('overview', Role.vendor), isNull);
      expect(shortcutTarget('nonsense', Role.admin), isNull);
    });
  });

  group('HomeScreenShortcuts', () {
    late FakeBridge bridge;

    Future<(GoRouter, ProviderContainer, FakeSession)> pump(WidgetTester tester, SessionState session, {List<Json> active = const []}) async {
      bridge = FakeBridge();
      quickActionsBridge = bridge;
      final fake = FakeSession(session);
      final container = ProviderContainer(overrides: [
        sessionProvider.overrideWith(() => fake),
        activeOrdersPreviewProvider.overrideWith((ref) async => active),
      ]);
      addTearDown(container.dispose);
      Widget page(String name) => Scaffold(body: Text(name));
      final router = GoRouter(initialLocation: '/start', routes: [
        GoRoute(path: '/start', builder: (_, _) => page('start')),
        GoRoute(path: '/board', builder: (_, s) => page('board ${s.uri.query}')),
        GoRoute(path: '/support', builder: (_, _) => page('support')),
        GoRoute(path: '/orders', builder: (_, _) => page('orders')),
      ]);
      addTearDown(router.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(routerConfig: router, builder: (context, child) => HomeScreenShortcuts(router: router, child: child!)),
      ));
      await tester.pump();
      return (router, container, fake);
    }

    SessionState signedIn(Role role) => SessionState(status: SessionStatus.signedIn, role: role);

    testWidgets('keeps the menu in step: "Pickup code" while a ready order exists', (tester) async {
      await pump(tester, signedIn(Role.user), active: [
        {'id': 'o9', 'status': 'ready', 'vendor_name': 'Copy Corner'},
      ]);
      await tester.pump();
      expect(bridge.menus.last.first.type, 'pickup:o9');
      expect(bridge.menus.last.first.localizedSubtitle, 'Copy Corner · ready to collect');
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('a shortcut used while signed out waits for sign-in, then opens', (tester) async {
      final (_, _, fake) = await pump(tester, const SessionState.signedOut());
      bridge.handler!('verify');
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('start'), findsOneWidget);
      fake.become(signedIn(Role.vendor));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.text('board verify=1'), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('"Pickup code" hands the order to the order link; "Get help" opens on top', (tester) async {
      final (_, container, _) = await pump(tester, signedIn(Role.user));
      bridge.handler!('pickup:o7');
      await tester.pump(const Duration(milliseconds: 300));
      expect(container.read(orderLinkProvider), 'o7');

      bridge.handler!('help');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.text('support'), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('signing out clears the menu', (tester) async {
      final (_, _, fake) = await pump(tester, signedIn(Role.admin));
      expect(bridge.menus.last, hasLength(4));
      fake.become(const SessionState.signedOut());
      await tester.pump();
      await tester.pump();
      expect(bridge.menus.last, isEmpty);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  });
}
