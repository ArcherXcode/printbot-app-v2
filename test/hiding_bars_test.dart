import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:printbot/core/auth/session.dart';
import 'package:printbot/core/preferences.dart';
import 'package:printbot/core/theme/app_theme.dart';
import 'package:printbot/screens/customer/account/hide_bars.dart';
import 'package:printbot/screens/shell.dart';
import 'package:printbot/screens/sign_in_greeting.dart';
import 'package:printbot/ui/ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Settings → Scrolling (lib/ui/hiding_bars.dart) and the hello after signing in (lib/screens/sign_in_greeting.dart).
void main() {
  Widget page(String title, int rows) => PbScreen(title: title, showBack: false, children: [for (var i = 0; i < rows; i++) SizedBox(height: 80, child: Text('$title $i'))]);

  Future<void> pump(WidgetTester tester, {bool header = true, bool tabBar = true, Size size = const Size(400, 800), bool screenReader = false, int rows = 40, double keyboard = 0, ValueNotifier<bool>? headerSwitch}) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = size
      ..padding = const FakeViewPadding(top: 30, bottom: 20)
      ..viewPadding = const FakeViewPadding(top: 30, bottom: 20)
      ..viewInsets = FakeViewPadding(bottom: keyboard);
    addTearDown(tester.view.reset);
    if (screenReader) tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(accessibleNavigation: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final router = GoRouter(initialLocation: '/a', routes: [
      StatefulShellRoute.indexedStack(builder: (_, _, shell) => TabShell(shell: shell, tabs: customerTabs.take(2).toList()), branches: [
        StatefulShellBranch(routes: [GoRoute(path: '/a', builder: (_, _) => page('First', rows), routes: [GoRoute(path: 'x', builder: (_, _) => TabSubPage(child: page('Inside', rows)))])]),
        StatefulShellBranch(routes: [GoRoute(path: '/b', builder: (_, _) => page('Second', rows))]),
      ]),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp.router(
        theme: buildTheme(Brightness.light),
        routerConfig: router,
        builder: (_, child) => ValueListenableBuilder(
          valueListenable: headerSwitch ?? ValueNotifier(header),
          builder: (_, on, _) => HideBarsSettings(header: on, tabBar: tabBar, child: child!),
        ),
      ),
    ));
    await tester.pump();
  }

  double bar(WidgetTester tester) => tester.getTopLeft(find.byType(PbTabBar)).dy;
  double header(WidgetTester tester) => tester.getBottomLeft(find.byType(PageHeader).first).dy;
  Future<void> drag(WidgetTester tester, double by) async {
    await tester.drag(find.byType(Scrollable).first, Offset(0, by));
    await tester.pumpAndSettle();
  }

  testWidgets('both slide away on the way down, leaving the blue behind the clock, and come back on the way up', (tester) async {
    await pump(tester);
    final (barAt, headerAt) = (bar(tester), header(tester));
    expect(barAt, lessThan(800));
    expect(tester.getTopLeft(find.text('First 0')).dy, greaterThanOrEqualTo(headerAt), reason: 'the page starts clear of the header');
    await drag(tester, -400);
    expect(bar(tester), greaterThanOrEqualTo(800));
    expect(header(tester), 30, reason: 'as tall as the status bar');
    await drag(tester, 60);
    expect((bar(tester), header(tester)), (barAt, headerAt));
  });

  testWidgets('each switch works alone', (tester) async {
    await pump(tester, header: false);
    final headerAt = header(tester);
    await drag(tester, -400);
    expect(bar(tester), greaterThanOrEqualTo(800));
    expect(header(tester), headerAt);
  });

  testWidgets('switching off brings the header back and leaves the page where it was', (tester) async {
    final on = ValueNotifier(true);
    await pump(tester, tabBar: false, headerSwitch: on);
    final barAt = bar(tester), headerAt = header(tester);
    await drag(tester, -400);
    expect(bar(tester), barAt);
    expect(header(tester), 30);
    final row = tester.getTopLeft(find.text('First 7')).dy;
    on.value = false;
    await tester.pumpAndSettle();
    expect(header(tester), headerAt);
    expect(tester.getTopLeft(find.text('First 7')).dy, row);
  });

  testWidgets('another tab shows the bar again', (tester) async {
    await pump(tester);
    final barAt = bar(tester);
    await drag(tester, -400);
    GoRouter.of(tester.element(find.byType(PbScreen).first)).go('/b');
    await tester.pumpAndSettle();
    expect(find.text('Second 0'), findsOneWidget);
    expect(bar(tester), barAt);
  });

  for (final how in ['push', 'go']) {
    testWidgets('a page opened from a tab has no tab bar, and Back brings it back ($how)', (tester) async {
      final semantics = tester.ensureSemantics();
      await pump(tester, tabBar: false);
      final barAt = bar(tester);
      await drag(tester, -5000);
      final last = tester.getBottomLeft(find.text('First 39')).dy;
      expect(find.semantics.byLabel(RegExp('tab 1 of 2')), findsOne);
      final router = GoRouter.of(tester.element(find.byType(PbScreen).first));
      how == 'push' ? router.push('/a/x').ignore() : router.go('/a/x');
      await tester.pumpAndSettle();
      expect(find.text('Inside 0'), findsOneWidget);
      expect(bar(tester), greaterThanOrEqualTo(800));
      expect(find.semantics.byLabel(RegExp('tab 1 of 2')), findsNothing);
      // Its last row goes down to the phone's edge, not to where the bar was.
      await tester.drag(find.text('Inside 3'), const Offset(0, -5000));
      await tester.pumpAndSettle();
      expect(tester.getBottomLeft(find.text('Inside 39')).dy, inInclusiveRange(barAt, 780));
      await tester.drag(find.text('Inside 38'), const Offset(0, 100));
      await tester.pumpAndSettle();
      expect(bar(tester), greaterThanOrEqualTo(800), reason: 'scrolling back up does not bring it');
      router.pop();
      await tester.pumpAndSettle();
      expect(bar(tester), barAt);
      expect(tester.getBottomLeft(find.text('First 39')).dy, last, reason: 'the page is where it was left');
      semantics.dispose();
    });
  }

  testWidgets('a page inside a tab keeps the side navigation of a tablet', (tester) async {
    await pump(tester, size: const Size(1000, 800));
    GoRouter.of(tester.element(find.byType(PbScreen).first)).go('/a/x');
    await tester.pumpAndSettle();
    expect(find.text('Inside 0'), findsOneWidget);
    expect(find.byType(PbTabBar), findsNothing);
    expect(find.byType(PbSidebar).evaluate().length + find.byType(PbNavRail).evaluate().length, 1);
  });

  testWidgets('the last row clears the tab bar', (tester) async {
    await pump(tester, header: false, tabBar: false);
    await drag(tester, -5000);
    expect(tester.getBottomLeft(find.text('First 39')).dy, lessThan(bar(tester)));
  });

  testWidgets('nothing hides on a short page, on a tablet or with a screen reader', (tester) async {
    for (final (size, reader, rows) in [(const Size(400, 800), false, 6), (const Size(400, 800), true, 40)]) {
      await pump(tester, size: size, screenReader: reader, rows: rows);
      final before = (bar(tester), header(tester));
      await drag(tester, -300);
      expect((bar(tester), header(tester)), before);
      await tester.pumpWidget(const SizedBox());
    }
    await pump(tester, size: const Size(1000, 800));
    final headerAt = header(tester);
    await drag(tester, -400);
    expect(header(tester), headerAt);
  });

  testWidgets('the keyboard covers the tab bar', (tester) async {
    await pump(tester, keyboard: 300);
    expect(bar(tester), greaterThan(500));
    expect(tester.getBottomLeft(find.byType(PbTabBar)).dy, 800);
    // The page goes down to the keyboard, not further up (the search fields' blank half screen in 1.0.8).
    expect(tester.getBottomLeft(find.byType(SingleChildScrollView).first).dy, 500);
    expect(find.text('First 3').hitTestable(), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await pump(tester, keyboard: 300, size: const Size(900, 1200));
    expect(tester.getBottomLeft(find.byType(SingleChildScrollView).first).dy, 900, reason: 'the same beside the tablet navigation');
  });

  test('both are on until switched off, and the choice is kept', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    ProviderContainer open() {
      final container = ProviderContainer(overrides: [preferencesProvider.overrideWithValue(prefs)]);
      addTearDown(container.dispose);
      return container;
    }

    final first = open();
    expect(first.read(hideBarsProvider), (tabBar: true, header: true));
    first.read(hideBarsProvider.notifier).setHeader(false);
    expect(open().read(hideBarsProvider), (tabBar: true, header: false));
  });

  group('hello after signing in', () {
    Future<void> show(WidgetTester tester, {bool reduced = false}) async {
      if (reduced) tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      final container = ProviderContainer();
      addTearDown(container.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: MaterialApp(theme: buildTheme(Brightness.light), builder: (_, child) => SignInGreeting(child: child!), home: const Text('Home')),
      ));
      expect(find.byType(RobotMark), findsNothing, reason: 'not when the app opens signed in');
      var covered = false;
      container.read(signInMomentProvider).greet!('Asha').then((_) => covered = true).ignore();
      await tester.pump();
      expect(covered, reduced, reason: 'the home page waits until the blue covers the sign-in page');
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump();
      expect(covered, isTrue);
    }

    testWidgets('greets by name, then opens onto the home screen', (tester) async {
      await show(tester);
      await tester.pump(const Duration(milliseconds: 900));
      expect(find.text('Hi, Asha'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(find.byType(RobotMark), findsNothing);
      expect(find.text('Home'), findsOneWidget);
    });

    testWidgets('a tap skips it; Reduce Motion leaves it out', (tester) async {
      await show(tester);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tapAt(const Offset(200, 200));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pump();
      expect(find.byType(RobotMark), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await show(tester, reduced: true);
      expect(find.byType(RobotMark), findsNothing);
    });
  });
}
