import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:printbot/core/auth/jwt.dart';
import 'package:printbot/core/auth/session.dart';
import 'package:printbot/core/order_link.dart';

class FakeSession extends SessionController {
  FakeSession(this.initial);
  final SessionState initial;

  @override
  SessionState build() => initial;

  void become(SessionState next) => state = next;
}

void main() {
  group('links from outside the app (expoPrintbotApp app/order/[id].tsx, +native-intent.tsx)', () {
    test('an order link, as Flutter hands it over (the whole URL, "order" as the host)', () {
      final link = parseAppLink(Uri.parse('expoprintbotapp://order/8f1c2d3e'));
      expect(link, isA<OrderLink>().having((l) => l.orderId, 'orderId', '8f1c2d3e'));
      expect(parseAppLink(Uri.parse('/order/8f1c2d3e')), isA<OrderLink>());
    });

    test('other app-scheme links become the path they name; an iOS share link opens the share screen', () {
      expect(parseAppLink(Uri.parse('expoprintbotapp://notifications')), isA<PathLink>().having((l) => l.path, 'path', '/notifications'));
      expect(parseAppLink(Uri.parse('expoprintbotapp://support/ticket/7')), isA<PathLink>().having((l) => l.path, 'path', '/support/ticket/7'));
      expect(parseAppLink(Uri.parse('expoprintbotapp://dataUrl=printbotShareKey#file')), isA<PathLink>().having((l) => l.path, 'path', '/share'));
    });

    test('ordinary in-app paths are left alone', () {
      expect(parseAppLink(Uri.parse('/orders/8f1c2d3e')), isNull);
      expect(parseAppLink(Uri.parse('/home/orders/8f1c2d3e')), isNull);
      expect(parseAppLink(Uri.parse('/login')), isNull);
    });
  });

  group('OrderLinkOpener', () {
    Future<(GoRouter, ProviderContainer, FakeSession)> pump(WidgetTester tester, SessionState session) async {
      final fake = FakeSession(session);
      final container = ProviderContainer(overrides: [sessionProvider.overrideWith(() => fake)]);
      addTearDown(container.dispose);
      Widget page(String name) => Scaffold(body: Text(name));
      final router = GoRouter(initialLocation: '/start', routes: [
        GoRoute(path: '/start', builder: (_, _) => page('start')),
        GoRoute(path: '/orders', builder: (_, _) => page('orders'), routes: [
          GoRoute(path: ':id', builder: (_, s) => page('order ${s.pathParameters['id']}')),
        ]),
        GoRoute(path: '/vendor-order/:id', builder: (_, s) => page('ticket ${s.pathParameters['id']}')),
        GoRoute(path: '/admin-order/:id', builder: (_, s) => page('admin order ${s.pathParameters['id']}')),
      ]);
      addTearDown(router.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(routerConfig: router, builder: (context, child) => OrderLinkOpener(router: router, child: child!)),
      ));
      return (router, container, fake);
    }

    SessionState signedIn(Role role) => SessionState(status: SessionStatus.signedIn, role: role);

    testWidgets('customers get the order in the Orders tab, above the list', (tester) async {
      final (router, container, _) = await pump(tester, signedIn(Role.user));
      container.read(orderLinkProvider.notifier).set('abc123');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.text('order abc123'), findsOneWidget);
      expect(router.routerDelegate.currentConfiguration.uri.path, '/orders/abc123');
      expect(container.read(orderLinkProvider), isNull, reason: 'opened once');
    });

    testWidgets('shop owners get the print ticket, admins the admin order', (tester) async {
      final (_, container, fake) = await pump(tester, signedIn(Role.vendor));
      container.read(orderLinkProvider.notifier).set('t1');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.text('ticket t1'), findsOneWidget);

      fake.become(signedIn(Role.admin));
      container.read(orderLinkProvider.notifier).set('a1');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.text('admin order a1'), findsOneWidget);
    });

    testWidgets('a link that arrives signed out or locked waits until someone is in', (tester) async {
      final (_, container, fake) = await pump(tester, SessionState.locked('Ananya'));
      container.read(orderLinkProvider.notifier).set('late1');
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('start'), findsOneWidget);
      expect(container.read(orderLinkProvider), 'late1');

      fake.become(signedIn(Role.user));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.text('order late1'), findsOneWidget);
    });
  });
}
