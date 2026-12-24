import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geocoding/geocoding.dart' show Placemark;
import 'package:go_router/go_router.dart';
import 'package:printbot/core/auth/session.dart';
import 'package:printbot/features/auth/google_sign_in.dart';
import 'package:printbot/features/auth/signup_location.dart';
import 'package:printbot/screens/public/confirm_reset.dart';
import 'package:printbot/screens/public/login.dart';
import 'package:printbot/screens/public/request_reset.dart';
import 'package:printbot/screens/public/signup_select.dart';
import 'package:printbot/screens/public/signup_user.dart';
import 'package:printbot/screens/public/signup_vendor.dart';
import 'package:printbot/screens/public/two_factor.dart';
import 'package:printbot/screens/public/welcome.dart';
import 'package:printbot/ui/ui.dart';

import 'support/sign_in_fakes.dart';

/// The owner's rule: a sign-in screen is one view, it never scrolls. Every one of them, and every sign-up step, on the
/// small and the usual phones, with the system bars, everything the server can offer switched on.
void main() {
  // The app's own type: the test font is much wider, so its lines would wrap where the app's don't.
  setUpAll(() async {
    final inter = FontLoader('Inter');
    for (final file in ['400Regular', '500Medium', '600SemiBold', '700Bold']) {
      inter.addFont(Future.value(ByteData.sublistView(File('assets/fonts/Inter_$file.ttf').readAsBytesSync())));
    }
    await inter.load();
  });

  const sizes = [Size(360, 640), Size(360, 800), Size(393, 873), Size(412, 915)];
  const bars = EdgeInsets.only(top: 24, bottom: 24);

  final screens = <String, Widget Function(GoRouterState)>{
    '/welcome': (_) => const WelcomeScreen(),
    '/login': (_) => const LoginScreen(),
    '/signup': (_) => const SignupSelectScreen(),
    '/signup/user': (_) => const SignupUserScreen(),
    '/signup/vendor': (_) => const SignupVendorScreen(),
    '/two-factor': (state) => TwoFactorScreen(challenge: state.extra! as TwoFactorRequired),
    '/forgot-password': (_) => const RequestResetScreen(),
    '/reset-password': (_) => const ConfirmResetScreen(email: 'asha@example.in'),
  };

  Future<SignInApp> open(WidgetTester tester, String path, Size size, {bool google = false, double inset = 0}) async {
    final api = FakeApi();
    api.routes['GET /auth/methods/config'] = (body) => methodsConfig();
    late SignInApp app;
    await tester.runAsync(() async {
      app = await SignInApp.create(api: api, phone: FakePhone(), screens: screens, initial: path, initialExtra: const TwoFactorRequired(challengeId: 'c1', method: 'authenticator'));
    });
    if (google) app.container.read(googleSignupProvider.notifier).start(const GoogleSignupRequired(token: 'gs-1', expiresIn: Duration(minutes: 30)));
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    tester.view.padding = FakeViewPadding(top: bars.top, bottom: inset > 0 ? 0 : bars.bottom);
    tester.view.viewPadding = FakeViewPadding(top: bars.top, bottom: bars.bottom);
    tester.view.viewInsets = FakeViewPadding(bottom: inset);
    addTearDown(tester.view.reset);
    await app.pump(tester, size: size);
    return app;
  }

  /// How far the card could scroll: nothing.
  double overflow(WidgetTester tester) => tester
      .stateList<ScrollableState>(find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down))
      .where((state) => state.context.findAncestorWidgetOfExactType<EditableText>() == null)
      .map((state) => state.position.maxScrollExtent)
      .fold(0, (a, b) => a > b ? a : b);

  testWidgets('the terms and the privacy policy open from the line under a form', (tester) async {
    screens['/legal/terms'] = (_) => const Text('the terms');
    screens['/legal/privacy'] = (_) => const Text('the privacy policy');
    addTearDown(() => screens
      ..remove('/legal/terms')
      ..remove('/legal/privacy'));
    for (final (link, page) in [('Terms\u00A0of\u00A0Service', 'the terms'), ('Privacy\u00A0Policy', 'the privacy policy')]) {
      await open(tester, '/login', sizes.last);
      await tester.tapOnText(find.textRange.ofSubstring(link));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text(page), findsOneWidget);
      await finish(tester);
    }
  });

  for (final size in sizes) {
    final name = '${size.width.round()}×${size.height.round()}';
    // Gboard with its number row and toolbar is about 370 dp on a tall phone; small phones get a shorter one.
    final keyboard = size.height < 700 ? 280.0 : 370.0;
    for (final path in ['/welcome', '/login', '/signup', '/signup/user', '/signup/vendor', '/two-factor', '/forgot-password', '/reset-password']) {
      testWidgets('$path fits $name', (tester) async {
        await open(tester, path, size);
        expect(overflow(tester), 0);
        // What they agree to, at the foot of every one.
        final action = switch (path) {
          '/login' || '/two-factor' => 'By signing in',
          '/signup' || '/signup/user' || '/signup/vendor' => 'By signing up',
          _ => 'By continuing',
        };
        expect(find.text('$action, you agree to our Terms\u00A0of\u00A0Service and Privacy\u00A0Policy.'), findsOneWidget);
        expect(find.textContaining('©'), findsNothing, reason: 'only in Settings');
        await finish(tester);
      });
    }

    testWidgets('a Google sign-up fits $name', (tester) async {
      for (final path in ['/signup', '/signup/user', '/signup/vendor']) {
        await open(tester, path, size, google: true);
        expect(overflow(tester), 0, reason: path);
        await finish(tester);
      }
    });

    for (final (path, steps) in [('/signup/user', 4), ('/signup/vendor', 11)]) {
      testWidgets('every step of $path fits $name', (tester) async {
        locationAccessRequest = () async => LocationAccess.granted;
        positionRequest = (_) async => (latitude: 12.9719, longitude: 77.6412);
        placemarksAt = (latitude, longitude) async => const <Placemark>[];
        addTearDown(() => locationAccessRequest = () async => LocationAccess.denied);
        await open(tester, path, size);
        const values = {
          'First name': 'Asha', 'Last name': 'K', 'Email': 'asha@example.in', 'Phone': '9876543210', 'Your phone': '9876543210', 'Area / street': '12 MG Road', 'Username': 'ashak', 'Password': 'secret123', //
          'Shop name': 'Asha Prints', 'Shop address': '12 MG Road', 'City': 'Bengaluru', 'Pincode': '560001', 'State': 'Karnataka',
          'Account number': '123456789012', 'IFSC': 'SBIN0001234', 'Branch address': 'MG Road',
        };
        for (var step = 1; step <= steps; step++) {
          expect(find.bySemanticsLabel('Step $step of $steps'), findsOneWidget);
          expect(overflow(tester), 0, reason: 'step $step');
          // And with the keyboard open, where there is something to type: the fields and the button above it.
          if (find.byType(TextField).evaluate().isNotEmpty) {
            tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
            await settle(tester);
            expect(overflow(tester), 0, reason: 'step $step, typing');
            expect(tester.getRect(find.byType(PbButton).last).bottom, lessThanOrEqualTo(size.height - keyboard), reason: 'step $step, typing');
            tester.view.viewInsets = FakeViewPadding.zero;
            await settle(tester);
          }
          if (step == steps) break;
          for (final entry in values.entries) {
            final field = find.descendant(of: find.widgetWithText(PbTextField, entry.key), matching: find.byType(TextField));
            if (field.evaluate().isNotEmpty) await tester.enterText(field, entry.value);
          }
          if (find.text('Use my current location').evaluate().isNotEmpty) {
            await tester.tap(find.text('Use my current location'));
            await settle(tester);
            expect(overflow(tester), 0, reason: 'step $step, location saved');
          }
          await tester.tap(find.widgetWithText(PbButton, 'Continue'));
          await settle(tester);
        }
        await finish(tester);
      });
    }

    testWidgets('typing at $name: the fields and the button stay in view above the keyboard', (tester) async {
      for (final path in ['/login', '/two-factor', '/forgot-password', '/reset-password']) {
        await open(tester, path, size, inset: keyboard);
        expect(overflow(tester), 0, reason: path);
        final button = tester.getRect(find.byType(PbButton).first);
        expect(button.bottom, lessThanOrEqualTo(size.height - keyboard), reason: path);
        await finish(tester);
      }
    });
  }

  testWidgets('opening the keyboard keeps the focus and what was typed', (tester) async {
    await open(tester, '/login', const Size(360, 800));
    await tester.tap(find.widgetWithText(PbTextField, 'Password'));
    await tester.enterText(find.byType(TextField).last, 'secret');
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await settle(tester);
    expect(tester.widget<TextField>(find.byType(TextField).last).focusNode!.hasFocus, isTrue);
    expect(tester.widget<TextField>(find.byType(TextField).last).controller!.text, 'secret');
    expect(find.bySemanticsLabel('Continue with Google'), findsNothing, reason: 'out of the way while typing');
    tester.view.viewInsets = FakeViewPadding.zero;
    await settle(tester);
    expect(find.bySemanticsLabel('Continue with Google'), findsOneWidget);
    await finish(tester);
  });
}
