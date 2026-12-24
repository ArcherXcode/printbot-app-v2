import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:local_auth/local_auth.dart';
import 'package:local_auth_android/local_auth_android.dart';
import 'package:printbot/core/auth/biometrics.dart';
import 'package:printbot/core/auth/session.dart';
import 'package:printbot/core/preferences.dart';
import 'package:printbot/core/theme/app_theme.dart';
import 'package:printbot/screens/customer/account.dart';
import 'package:printbot/ui/ui.dart' show PbSwitch, ToastHost;
import 'package:printbot/screens/customer/account/account_data.dart';
import 'package:printbot/screens/customer/account/account_sheets.dart' show validShopTime;
import 'package:printbot/screens/customer/account/theme_mode.dart';
import 'package:printbot/features/fees/fees.dart';
import 'package:printbot/core/format.dart' show formatPrice;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  accountScreenTests();

  group('shop fees (expoPrintbotApp lib/fees/fees.ts, same maths as the API)', () {
    const rates = FeeRates(gstPercent: 18, gatewayFeePercent: 2, commissionPercent: 4);

    test('a ₹100 order on weekly payouts', () {
      final earnings = computeEarnings(100, rates);
      expect(earnings.total, 100);
      expect(earnings.gstIncluded, 15.25);
      expect(earnings.gatewayFee, 2.36);
      expect(earnings.payoutAmount, 97.64);
      expect(earnings.commission, 3.91);
      expect(earnings.commissionGst, 0.7);
      expect(earnings.vendorEarning, 93.03);
    });

    test('nothing for a negative or broken price', () {
      expect(computeEarnings(-5, rates).vendorEarning, 0);
      expect(computeEarnings(double.nan, rates).total, 0);
    });

    test('rounding to paise, half up', () {
      expect(roundPaise(1.005), 1.01);
      expect(roundPaise(2.344), 2.34);
    });

    test('percent, typed prices and cycles', () {
      expect(formatPercent(4), '4%');
      expect(formatPercent(2.36), '2.36%');
      expect(formatPercent('0.5'), '0.5%');
      expect(formatPercent('x'), '—');
      expect(parseRupees('1,250.5'), 1250.5);
      expect(parseRupees('₹ 99'), 99);
      expect(parseRupees('.'), isNull);
      expect(parseRupees(''), isNull);
      expect(parseRupees('12.345'), isNull);
      expect(parseRupees('12345678'), isNull);
      expect(toPayoutCycle('15'), 15);
      expect(toPayoutCycle(3), 7);
      expect(toPayoutCycle(null), 7);
      expect(toPayoutCycle(7.5), 7);
      expect(cycleLabel(30), 'Monthly');
      expect(cycleShortLabel(15), '15 days');
      expect(cycleSentence(1), 'every day');
    });

    test('cycle rates and the summary come from GET /fees', () {
      final fees = FeeSchedule.fromJson({
        'gst_percent': 18,
        'gateway_fee_percent': 2,
        'cycles': [
          {'days': 7, 'label': 'Weekly', 'commission_percent': 4, 'example': {'total': 100, 'vendor_earning': 93.03}},
        ],
      });
      final weekly = cycleRates(fees, 7)!;
      expect([weekly.gstPercent, weekly.gatewayFeePercent, weekly.commissionPercent], [18, 2, 4]);
      expect(cycleRates(fees, 1), isNull);
      expect(cycleSummary(fees, 7), '4% commission + GST · you receive ₹93.03 from a ₹100 order');
      expect(cycleSummary(null, 7), isNull);
    });

    test('the breakdown, step by step', () {
      final lines = earningsLines(EarningsFigures.fromEarnings(computeEarnings(100, rates)), const BreakdownRates(gstPercent: 18, gatewayFeePercent: 2, commissionPercent: 4, cycle: 7));
      expect(lines.map((l) => l.label), [
        'Customer pays',
        'GST inside the price (18%)',
        'Payment processing',
        'Payout amount',
        'PrintBot commission',
        'GST on commission',
        'You receive',
      ]);
      expect(lines[2].hint, '2% of the order + 18% GST, charged by the payment gateway');
      expect(lines[4].hint, '4% of the payout amount (weekly payouts)');
      expect(signedAmount(lines[2].amount, lines[2].kind, formatPrice), '−₹2.36');
      expect(signedAmount(lines.last.amount, lines.last.kind, formatPrice), '₹93.03');
      expect(signedAmount(null, LineKind.amount, formatPrice), '—');
    });
  });

  group('shop hours (lib/checkout/vendorFormat.ts)', () {
    // 10:30 in India is 05:00 UTC.
    final morning = DateTime.utc(2026, 12, 19, 5, 0);
    final night = DateTime.utc(2026, 12, 19, 17, 0); // 22:30 IST

    test('inside and outside the hours, including overnight', () {
      expect(isWithinShopHours('09:00:00', '21:00:00', now: morning), isTrue);
      expect(isWithinShopHours('09:00:00', '21:00:00', now: night), isFalse);
      expect(isWithinShopHours('20:00:00', '02:00:00', now: night), isTrue);
      expect(isWithinShopHours(null, '21:00:00', now: night), isTrue);
      expect(isWithinShopHours('09:00:00', '09:00:00', now: night), isTrue);
    });

    test('when customers can order again', () {
      expect(shopOpensAt({'opening_time': '09:00:00', 'closing_time': '21:00:00'}, now: night), '9:00 am');
      expect(shopOpensAt({'opening_time': '09:00:00', 'closing_time': '21:00:00'}, now: morning), isNull);
      expect(formatShopTime('13:05:00'), '1:05 PM');
      expect(formatShopTime('00:30'), '12:30 AM');
      expect(formatShopTime('later'), 'later');
      expect(shopHoursLabel({'opening_time': '09:00:00', 'closing_time': '21:30:00'}), '09:00–21:30');
      expect(shopHoursLabel({'opening_time': '09:00:00'}), 'Not set');
      expect(shopHoursLabel({'opening_time': '00:00:00', 'closing_time': '00:00'}), 'All day');
    });

    test('24-hour times for the hours sheet', () {
      expect(validShopTime('09:00'), isTrue);
      expect(validShopTime('23:59'), isTrue);
      expect(validShopTime(''), isTrue);
      expect(validShopTime('9:00'), isFalse);
      expect(validShopTime('24:00'), isFalse);
    });
  });

  group('appearance (lib/store/theme-store.ts)', () {
    test('follows the phone by default, remembers the choice', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(overrides: [preferencesProvider.overrideWithValue(prefs)]);
      addTearDown(container.dispose);

      expect(container.read(appearanceProvider), AppearanceMode.system);
      expect(container.read(appearanceProvider).themeMode, ThemeMode.system);
      container.read(appearanceProvider.notifier).set(AppearanceMode.dark);
      expect(container.read(appearanceProvider).themeMode, ThemeMode.dark);
      expect(prefs.getString(AppearanceController.storageKey), 'dark');

      final again = ProviderContainer(overrides: [preferencesProvider.overrideWithValue(prefs)]);
      addTearDown(again.dispose);
      expect(again.read(appearanceProvider), AppearanceMode.dark);
    });

    test('an unknown stored value falls back to the phone setting', () {
      expect(AppearanceMode.parse('sepia'), AppearanceMode.system);
      expect(AppearanceMode.parse(null), AppearanceMode.system);
      expect(AppearanceMode.values.map((m) => m.label), ['System', 'Light', 'Dark']);
    });
  });
}


// ---------------------------------------------------------------------------------------------------------------
// Account, rendered for each role against an API faked at the HTTP layer.
// ---------------------------------------------------------------------------------------------------------------

/// A phone with a fingerprint sensor; [allow] says whether the person passes the prompt.
class _FakeAuth extends LocalAuthentication {
  bool allow = true;
  final prompts = <String>[];

  @override
  Future<bool> isDeviceSupported() async => true;

  @override
  Future<bool> get canCheckBiometrics async => true;

  @override
  Future<List<BiometricType>> getAvailableBiometrics() async => [BiometricType.fingerprint];

  @override
  Future<bool> authenticate({
    required String localizedReason,
    Iterable<Object> authMessages = const [],
    bool biometricOnly = false,
    bool sensitiveTransaction = true,
    bool persistAcrossBackgrounding = false,
  }) async {
    // What the sheet shows: on Android the title (the reason is an invisible placeholder there).
    prompts.add(authMessages.whereType<AndroidAuthMessages>().firstOrNull?.signInTitle ?? localizedReason);
    return allow;
  }
}

class _FakeHttp implements HttpClientAdapter {
  _FakeHttp(this.role, this.routes);
  final String role;
  final Map<String, Object> routes;
  final requests = <RequestOptions>[];

  static String jwt(Map<String, Object> claims) => 'x.${base64Url.encode(utf8.encode(jsonEncode(claims))).replaceAll('=', '')}.y';

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    requests.add(options);
    final key = '${options.method} ${options.path}';
    if (key == 'POST /auth/login') {
      final exp = DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/ 1000;
      return ResponseBody.fromString(jsonEncode({'success': true, 'data': {'access_token': jwt({'sub': 'u1', 'role': role, 'exp': exp})}}), 200,
          headers: {'content-type': ['application/json'], 'set-cookie': ['refresh_token=r1; Path=/v1/api/auth; HttpOnly']});
    }
    final data = routes[key];
    if (data == null) return ResponseBody.fromString('{"success":false,"error":{"code":"HTTP_404","message":"Not found"}}', 404);
    return ResponseBody.fromString(jsonEncode({'success': true, 'data': data}), 200, headers: {'content-type': ['application/json']});
  }

  @override
  void close({bool force = false}) {}
}

const _fees = {
  'gst_percent': 18,
  'gateway_fee_percent': 2,
  'cycles': [
    {'days': 1, 'label': 'Daily', 'commission_percent': 6, 'example': {'total': 100, 'vendor_earning': 91.09}},
    {'days': 7, 'label': 'Weekly', 'commission_percent': 4, 'example': {'total': 100, 'vendor_earning': 93.03}},
    {'days': 15, 'label': 'Every 15 days', 'commission_percent': 3, 'example': {'total': 100, 'vendor_earning': 94.18}},
    {'days': 30, 'label': 'Monthly', 'commission_percent': 2, 'example': {'total': 100, 'vendor_earning': 95.33}},
  ],
};

Map<String, Object> _routesFor(String role) => {
      'GET /users/me': {
        'id': 'u1',
        'username': 'demo',
        'first_name': 'Ananya',
        'last_name': 'Rao',
        'email': 'ananya@example.com',
        'is_2fa_enabled': false,
        if (role == 'USER') 'gstin': '27AAPFU0939F1ZV',
        if (role == 'USER') 'gst_legal_name': 'Rao Prints LLP',
        if (role == 'VENDOR')
          'vendor': {'id': 'v1', 'business_legal_name': 'Sharma Xerox', 'status': 'approved', 'is_open': true, 'opening_time': '09:00:00', 'closing_time': '21:00:00', 'settlement_period': 7, 'gstin': '29ABCDE1234F1Z5'},
      },
      'GET /notifications/history': {'items': [], 'page': 1, 'limit': 20, 'total': 0},
      'GET /secure-devices': {'items': [{'id': 'd1'}]},
      'GET /fees': _fees,
      'GET /vendor/coupons': {'items': [{'id': 'c1', 'status': 'active'}, {'id': 'c2', 'status': 'paused'}], 'page': 1, 'limit': 50, 'total': 2},
      'GET /vendor/catalog/services': [{'service_type': 'LEGAL_DOCUMENTS', 'is_enabled': true}],
    };

Future<(ProviderContainer, _FakeHttp)> _pumpSettings(WidgetTester tester, String role) => _pumpAccount(tester, role, path: '/settings');

Future<(ProviderContainer, _FakeHttp)> _pumpAccount(WidgetTester tester, String role, {String path = '/settings/account'}) async {
  FlutterSecureStorage.setMockInitialValues({});
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final http = _FakeHttp(role, _routesFor(role));
  final container = ProviderContainer(overrides: [httpAdapterProvider.overrideWithValue(http), preferencesProvider.overrideWithValue(prefs)]);
  addTearDown(container.dispose);
  await tester.runAsync(() async {
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await container.read(sessionProvider.notifier).signIn('demo', 'password123');
  });
  final router = GoRouter(initialLocation: path, routes: [
    GoRoute(path: '/settings', builder: (_, _) => const SettingsScreen(), routes: [GoRoute(path: 'account', builder: (_, _) => const AccountScreen())]),
  ]);
  addTearDown(router.dispose);
  await tester.binding.setSurfaceSize(const Size(412, 915));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: Consumer(
      builder: (context, ref, _) => MaterialApp.router(
        theme: buildTheme(Brightness.light),
        darkTheme: buildTheme(Brightness.dark),
        themeMode: ref.watch(appearanceProvider).themeMode,
        routerConfig: router,
        builder: (context, child) => ToastHost(child: child!),
      ),
    ),
  ));
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  return (container, http);
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _finish(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 6));
}

/// The one password sheet before any security setting.
Future<void> _unlock(WidgetTester tester) async {
  expect(find.text('Enter your password'), findsOneWidget);
  await tester.enterText(find.byType(TextField).last, 'password123');
  await tester.tap(find.text('Unlock').last);
  await _settle(tester);
}

Finder _scrollable() => find.byType(Scrollable).first;

void accountScreenTests() {
  group('Account renders for each role (fake API)', () {
    testWidgets('customer Settings: the account, preferences, help, sign out; appearance applies at once', (tester) async {
      final (container, _) = await _pumpSettings(tester, 'USER');
      expect(find.text('Ananya Rao'), findsOneWidget);
      expect(find.text('Your account and preferences.'), findsOneWidget);
      expect(find.text('27AAPFU0939F1ZV'), findsNothing, reason: 'a customer GSTIN on file is no longer shown or used');
      expect(find.text('Current location'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Appearance'), 200, scrollable: _scrollable());
      await tester.tap(find.text('Appearance'));
      await _settle(tester);
      await tester.tap(find.text('Dark'));
      await _settle(tester);
      expect(container.read(appearanceProvider), AppearanceMode.dark);
      expect(Theme.of(tester.element(find.text('Your account and preferences.'))).brightness, Brightness.dark);
      await tester.tap(find.text('Done'));
      await _settle(tester);
      await tester.scrollUntilVisible(find.text('Sign out'), 200, scrollable: _scrollable());
      await tester.scrollUntilVisible(find.text('© ${DateTime.now().year} Madhusons Group. All rights reserved.'), 200, scrollable: _scrollable());
      expect(find.textContaining('you agree'), findsNothing, reason: 'only on the signed-out screens');
      expect(find.text('Payments and refunds'), findsNothing, reason: 'its own tab');
      expect(find.text('Help and support'), findsOneWidget);
      expect(find.text('Change password'), findsNothing, reason: 'inside Account');
      await tester.scrollUntilVisible(find.text('Ananya Rao'), -200, scrollable: _scrollable());
      await tester.tap(find.text('Ananya Rao'));
      await _settle(tester);
      expect(find.text('Profile, sign-in and security.'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Secure devices'), 200, scrollable: _scrollable());
      expect(find.text("For legal documents. This phone isn't set up."), findsOneWidget);
      expect(find.text('Delete account'), findsNothing, reason: 'it is inside Edit profile');
      await _finish(tester);
    });

    testWidgets('customer: Delete account is at the bottom of Edit profile and opens its confirmation', (tester) async {
      await _pumpAccount(tester, 'USER');
      await tester.tap(find.text('Edit profile'));
      await _settle(tester);
      await tester.scrollUntilVisible(find.text('Delete account'), 200, scrollable: find.byType(Scrollable).last);
      await tester.tap(find.text('Delete account'));
      await _settle(tester);
      expect(find.text('Profile'), findsNothing, reason: 'the profile sheet closed');
      expect(find.text('Delete your account?'), findsOneWidget);
      await _finish(tester);
    });

    testWidgets('biometric unlock: shown when the phone has it, asks before turning on, confirms before turning off', (tester) async {
      final original = BiometricsController.auth;
      final auth = _FakeAuth();
      BiometricsController.auth = auth;
      addTearDown(() => BiometricsController.auth = original);
      final (container, _) = await _pumpAccount(tester, 'USER');
      await tester.scrollUntilVisible(find.text('Unlock with your fingerprint'), 200, scrollable: _scrollable());

      auth.allow = false;
      await tester.tap(find.byType(PbSwitch).last);
      await _settle(tester);
      expect(auth.prompts, isEmpty, reason: 'the password first');
      await _unlock(tester);
      expect(auth.prompts, ['Unlock with your fingerprint']);
      expect(container.read(biometricsProvider).enabled, isFalse, reason: 'cancelled at the prompt');

      auth.allow = true;
      await tester.tap(find.byType(PbSwitch).last);
      await _settle(tester);
      final state = container.read(biometricsProvider);
      expect(state.enabled, isTrue);
      expect(state.account, 'u1');
      expect(state.lockedName, 'Ananya');

      await tester.tap(find.byType(PbSwitch).last);
      await _settle(tester);
      expect(find.text('Turn off biometric unlock?'), findsOneWidget);
      expect(find.text('PrintBot will open without asking for your fingerprint.'), findsOneWidget);
      await tester.tap(find.text('Turn off'));
      await _settle(tester);
      expect(container.read(biometricsProvider).enabled, isFalse);
      expect(find.text('Unlock with your fingerprint'), findsOneWidget);
      await _finish(tester);
    });

    testWidgets('customer: a refused password change says why and stays open', (tester) async {
      final (_, http) = await _pumpAccount(tester, 'USER');
      await tester.scrollUntilVisible(find.text('Change password'), 200, scrollable: _scrollable());
      await tester.tap(find.text('Change password'));
      await _settle(tester);
      await _unlock(tester);
      expect(find.text('Current password'), findsNothing);
      await tester.enterText(find.byType(TextField).first, 'short');
      await tester.tap(find.text('Change password').last);
      await _settle(tester);
      expect(find.text('Use at least 8 characters for the new password.'), findsOneWidget);
      expect(http.requests.where((r) => r.path == '/auth/change-password'), isEmpty);
      await _finish(tester);
    });

    testWidgets('customer: no GST details (always a regular invoice); the two-step sheet opens', (tester) async {
      await _pumpAccount(tester, 'USER');
      expect(find.text('GST details'), findsNothing);
      await tester.scrollUntilVisible(find.text('Two-step verification'), 200, scrollable: _scrollable());
      await tester.tap(find.text('Two-step verification'));
      await _settle(tester);
      await _unlock(tester);
      expect(find.text('Email code'), findsOneWidget);
      expect(find.text('Turn on email codes'), findsOneWidget);
      await _finish(tester);
    });

    testWidgets('shop: shop rows, offers running, legal documents, payout cycle and calculator', (tester) async {
      await _pumpSettings(tester, 'VENDOR');
      expect(find.text('Your account, shop and payouts.'), findsOneWidget);
      expect(find.text('Open for orders'), findsOneWidget);
      expect(find.text('09:00–21:00'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Status'), 200, scrollable: _scrollable());
      expect(find.text('1 running'), findsOneWidget);
      expect(find.text('Legal documents'), findsOneWidget);
      expect(find.text('Approved'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('What you receive'), 200, scrollable: _scrollable());
      expect(find.text('4% commission + GST'), findsOneWidget);
      await tester.tap(find.text('What you receive'));
      await _settle(tester);
      expect(find.text('From a ₹100 order'), findsOneWidget);
      expect(find.text('₹93.03'), findsWidgets);
      await tester.tap(find.text('Done'));
      await _settle(tester);
      await tester.ensureVisible(find.text('Payout cycle'));
      await _settle(tester);
      await tester.tap(find.text('Payout cycle'));
      await _settle(tester);
      await tester.ensureVisible(find.text('Monthly'));
      await _settle(tester);
      await tester.tap(find.text('Monthly'));
      await _settle(tester);
      expect(find.text('Switch to monthly payouts'), findsOneWidget);
      await _finish(tester);
    });

    testWidgets('admin: pushed under the cobalt bar, no shop or customer rows', (tester) async {
      await _pumpAccount(tester, 'ADMIN');
      expect(find.text('PrintBot admin'), findsOneWidget);
      expect(find.text('Profile, sign-in and security.'), findsOneWidget);
      expect(find.text('Location'), findsNothing);
      await tester.scrollUntilVisible(find.text('Sign out of all devices'), 200, scrollable: _scrollable());
      expect(find.text('Secure devices'), findsNothing);
      expect(find.text('Help and support'), findsNothing);
      expect(find.text('Delete account'), findsNothing);
      expect(find.textContaining('Unlock with'), findsNothing, reason: 'no biometrics on this phone');
      await tester.scrollUntilVisible(find.text('Edit profile'), -200, scrollable: _scrollable());
      await tester.tap(find.text('Edit profile'));
      await _settle(tester);
      expect(find.text('Delete account'), findsNothing, reason: 'an admin account has no delete button');
      await _finish(tester);
    });
  });
}
