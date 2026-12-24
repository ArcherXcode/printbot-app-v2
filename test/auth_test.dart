import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:printbot/core/api/api_error.dart';
import 'package:printbot/core/auth/session.dart';
import 'package:printbot/core/theme/app_theme.dart';
import 'package:geocoding/geocoding.dart' show Placemark;
import 'package:printbot/features/auth/auth_api.dart';
import 'package:printbot/features/auth/methods_api.dart';
import 'package:printbot/features/auth/signup_location.dart';
import 'package:printbot/features/fees/fees.dart';
import 'package:printbot/features/auth/signup_rules.dart';
import 'package:printbot/features/legal/policies.dart';
import 'package:printbot/screens/legal/policy.dart';
import 'package:printbot/screens/public/code_input.dart';
import 'package:printbot/screens/public/confirm_reset.dart';
import 'package:printbot/features/fees/fee_widgets.dart';
import 'package:printbot/screens/public/login.dart';
import 'package:printbot/screens/public/request_reset.dart';
import 'package:printbot/screens/public/signup_email.dart';
import 'package:printbot/screens/public/signup_select.dart';
import 'package:printbot/screens/public/signup_user.dart';
import 'package:printbot/screens/public/signup_vendor.dart';
import 'package:printbot/screens/public/two_factor.dart';
import 'package:printbot/screens/sign_in_greeting.dart';
import 'package:printbot/ui/ui.dart';

/// The robot's hello after signing in (it has its own tests in hiding_bars_test.dart).
final _greeting = find.byWidgetPredicate((w) => w is Semantics && (w.properties.label?.endsWith('You are signed in.') ?? false));

void main() {
  group('customer sign-up checks (same rules and messages as signupUser.tsx)', () {
    test('an empty step 1 asks for every field', () {
      expect(validate(userStepOne, const {}), {
        'first_name': 'Enter your first name.',
        'last_name': 'Enter your last name.',
        'email': 'Enter a valid email.',
        'phone': 'Enter a valid phone number.',
        'password': 'Use at least 8 characters.',
      });
    });

    test('a filled step 1 passes; values are trimmed except the password', () {
      final form = {'first_name': ' Asha ', 'last_name': 'K', 'email': ' asha@example.in ', 'phone': '+91 98765 43210', 'password': '        '};
      expect(validate(userStepOne, form), isEmpty);
      expect(validate(userStepOne, {...form, 'first_name': '   '}), {'first_name': 'Enter your first name.'});
      expect(validate(userStepOne, {...form, 'password': 'short'}), {'password': 'Use at least 8 characters.'});
    });

    test('phone numbers: digits with spaces or dashes, an optional +, at least 10 characters', () {
      String? phone(String value) => validate(userStepOne, {'phone': value})['phone'];
      expect(phone('9876543210'), isNull);
      expect(phone('+91-98765-43210'), isNull);
      expect(phone('987654321'), isNull); // 1 + 8 more
      expect(phone('98765432'), 'Enter a valid phone number.');
      expect(phone('+91 abc 43210'), 'Enter a valid phone number.');
      expect(phone('-9876543210'), 'Enter a valid phone number.');
    });

    test('emails follow zod', () {
      String? mail(String value) => validate(userStepOne, {'email': value})['email'];
      expect(mail('a@b.co'), isNull);
      expect(mail('first.last+print@shop.co.in'), isNull);
      expect(mail('a..b@c.in'), 'Enter a valid email.');
      expect(mail('a@b'), 'Enter a valid email.');
      expect(mail('.a@b.co'), 'Enter a valid email.');
    });

    test('step 2: username first by length, then by characters; 6-digit pincode', () {
      expect(validate(userStepTwo, const {}), {
        'username': 'At least 3 characters.',
        'address': 'Enter your area or street.',
        'city': 'Enter your city.',
        'state': 'Enter your state.',
        'pincode': 'Enter a 6-digit pincode.',
      });
      String? username(String value) => validate(userStepTwo, {'username': value})['username'];
      expect(username('ab'), 'At least 3 characters.');
      expect(username('asha k'), 'Letters, numbers, dots and dashes only.');
      expect(username(' asha.k_1-2 '), isNull);
      String? pincode(String value) => validate(userStepTwo, {'pincode': value})['pincode'];
      expect(pincode('560001'), isNull);
      expect(pincode('56001'), 'Enter a 6-digit pincode.');
      expect(pincode('5600011'), 'Enter a 6-digit pincode.');
    });

    test('suggests a username from the email', () {
      expect(suggestUsername('Asha.K+print@example.in'), 'asha.kprint');
      expect(suggestUsername(' ravi_99@x.com'), 'ravi_99');
      expect(suggestUsername(''), '');
    });

    test('payload: trimmed, middle name empty, country India, password as typed', () {
      final payload = userSignupPayload({
        'first_name': ' Asha ',
        'last_name': 'K',
        'email': 'asha@example.in ',
        'phone': '98765 43210',
        'username': 'asha',
        'address': 'MG Road',
        'city': 'Bengaluru',
        'state': 'Karnataka',
        'pincode': '560001',
        'password': ' secret pw ',
      });
      expect(payload['first_name'], 'Asha');
      expect(payload['middle_name'], '');
      expect(payload['email'], 'asha@example.in');
      expect(payload['country'], 'India');
      expect(payload['password'], ' secret pw ');
    });
  });

  group('shop sign-up checks (signupVendor.tsx)', () {
    test('owner step adds the username to the customer rules', () {
      expect(validate(ownerSchema, const {}).keys, ['first_name', 'last_name', 'email', 'phone', 'username', 'password']);
    });

    test('the shop contact defaults to the owner, the legal contact to the shop', () {
      final form = {'email': 'owner@x.in', 'phone': '9876543210', 'email_contact': '', 'phone_contact': '9123456789', 'email_legal': 'legal@x.in', 'phone_legal': ''};
      final same = vendorShopValues(form, legalDifferent: false);
      expect(same['email_contact'], 'owner@x.in');
      expect(same['phone_contact'], '9123456789');
      expect(same['email_legal'], 'owner@x.in');
      expect(same['phone_legal'], '9123456789');
      final different = vendorShopValues(form, legalDifferent: true);
      expect(different['email_legal'], 'legal@x.in');
      expect(different['phone_legal'], '');
    });

    test('shop step messages', () {
      expect(validate(shopSchema, const {}), {
        'business_legal_name': 'Enter the shop or business name.',
        'phone_contact': 'Enter the shop phone number.',
        'email_contact': 'Enter a valid email.',
        'email_legal': 'Enter a valid email.',
        'phone_legal': 'Enter a valid phone number.',
        'address_line_1': 'Enter the shop address.',
        'city': 'Enter the city.',
        'state': 'Enter the state.',
        'pincode': 'Enter a 6-digit pincode.',
      });
    });

    test('bank and tax: IFSC any case, SWIFT optional, GSTIN and PAN in capitals', () {
      final valid = {
        'bank_account_holder_name': 'Asha K',
        'bank_account_number': '123456789012',
        'bank_ifsc_code': 'sbin0001234',
        'bank_branch_address': 'MG Road',
        'bank_swift_code': '',
        'gstin': '22AAAAA0000A1Z5',
        'pan_number': 'AAAAA0000A',
      };
      expect(validate(bankSchema, valid), isEmpty);
      expect(validate(bankSchema, {...valid, 'bank_swift_code': 'SBININBB'}), isEmpty);
      expect(validate(bankSchema, {...valid, 'bank_swift_code': 'sbininbb123'}), isEmpty);
      expect(validate(bankSchema, {...valid, 'bank_swift_code': 'SBININ'}), {'bank_swift_code': 'SWIFT is 8 or 11 characters.'});
      expect(validate(bankSchema, {...valid, 'bank_ifsc_code': 'SBIN1001234'}), {'bank_ifsc_code': 'IFSC looks like SBIN0001234.'});
      expect(validate(bankSchema, {...valid, 'bank_account_number': '12345'}), {'bank_account_number': 'Enter a valid account number.'});
      expect(validate(bankSchema, {...valid, 'gstin': '22aaaaa0000a1z5'}), {'gstin': 'GSTIN looks like 22AAAAA0000A1Z5.'});
      expect(validate(bankSchema, {...valid, 'pan_number': 'AAAA0000A'}), {'pan_number': 'PAN looks like AAAAA0000A.'});
    });

    test('payload: identifiers in capitals, the cycle in days, the position to 6 places', () {
      final payload = vendorSignupPayload(
        {
          'first_name': 'Asha',
          'last_name': 'K',
          'email': 'owner@x.in',
          'phone': '9876543210',
          'username': 'ashaprints',
          'password': 'secret123',
          'business_legal_name': ' Asha Prints ',
          'address_line_1': '12 MG Road',
          'address_line_2': '',
          'city': 'Bengaluru',
          'state': 'Karnataka',
          'pincode': '560001',
          'bank_ifsc_code': 'sbin0001234',
          'bank_swift_code': 'sbininbb',
          'gstin': '22aaaaa0000a1z5',
          'pan_number': 'aaaaa0000a',
        },
        legalDifferent: false,
        payoutCycle: 15,
        latitude: 12.97159876,
        longitude: 77.594563,
      );
      expect(payload['business_legal_name'], 'Asha Prints');
      expect(payload['address'], '12 MG Road');
      expect(payload['email_contact'], 'owner@x.in');
      expect(payload['phone_legal'], '9876543210');
      expect(payload['bank_ifsc_code'], 'SBIN0001234');
      expect(payload['bank_swift_code'], 'SBININBB');
      expect(payload['gstin'], '22AAAAA0000A1Z5');
      expect(payload['pan_number'], 'AAAAA0000A');
      expect(payload['settlement_period'], 15);
      expect(payload['latitude'], 12.971599);
      expect(payload['longitude'], 77.594563);
      expect(payload['country'], 'India');
    });
  });

  group('codes and password reset', () {
    test('a code keeps its first six digits', () {
      expect(sanitizeCode('12 34-56'), '123456');
      expect(sanitizeCode('1234567'), '123456');
      expect(sanitizeCode('ab1'), '1');
      expect(sanitizeCode('98765', 4), '9876');
    });

    test('two-step code', () {
      expect(twoFactorError('', '123456'), 'This sign-in has expired. Go back and sign in again.');
      expect(twoFactorError('c1', '12345'), 'Enter the 6-digit code.');
      expect(twoFactorError('c1', '123456'), isNull);
    });

    test('reset request needs an email', () {
      expect(requestResetError(' asha@example.in '), isNull);
      expect(requestResetError('asha'), 'Enter the email you signed up with.');
      expect(requestResetError(''), 'Enter the email you signed up with.');
    });

    test('new password: email, then code, then password', () {
      expect(confirmResetError(email: 'nope', code: '', password: ''), 'Enter your account email.');
      expect(confirmResetError(email: 'a@b.in', code: '12345', password: ''), 'Enter the 6-digit code from the email.');
      expect(confirmResetError(email: 'a@b.in', code: '123456', password: 'short'), 'Use at least 8 characters for your new password.');
      expect(confirmResetError(email: ' a@b.in ', code: '123456', password: 'longenough'), isNull);
    });
  });

  group('shop fees (same maths as the API)', () {
    const rates = FeeRates(gstPercent: 18, gatewayFeePercent: 2, commissionPercent: 4);

    test('a ₹100 order on 4% commission pays the shop ₹93.03', () {
      final e = computeEarnings(100, rates);
      expect(e.total, 100);
      expect(e.gstIncluded, 15.25);
      expect(e.gatewayFee, 2.36);
      expect(e.payoutAmount, 97.64);
      expect(e.commission, 3.91);
      expect(e.commissionGst, 0.7);
      expect(e.vendorEarning, 93.03);
    });

    test('negative or impossible prices count as nothing', () {
      expect(computeEarnings(-5, rates).vendorEarning, 0);
      expect(computeEarnings(double.nan, rates).total, 0);
    });

    test('rounds to paise, half up', () {
      expect(roundPaise(1.005), 1.01);
      expect(roundPaise(2.344), 2.34);
      expect(roundPaise(2.345), 2.35);
    });

    test('percent labels', () {
      expect(formatPercent(4), '4%');
      expect(formatPercent(2.36), '2.36%');
      expect(formatPercent(0.5), '0.5%');
      expect(formatPercent(18.0), '18%');
      expect(formatPercent('x'), '—');
    });

    test('reads typed prices', () {
      expect(parseRupees('100'), 100);
      expect(parseRupees('₹ 1,250.5'), 1250.5);
      expect(parseRupees('12.50'), 12.5);
      expect(parseRupees('5.'), 5);
      expect(parseRupees('.5'), 0.5);
      expect(parseRupees(''), isNull);
      expect(parseRupees('.'), isNull);
      expect(parseRupees('1.234'), isNull);
      expect(parseRupees('12345678'), isNull);
      expect(parseRupees('-5'), isNull);
    });

    test('payout cycles', () {
      expect(payoutCycles.map(cycleLabel), ['Daily', 'Weekly', 'Every 15 days', 'Monthly']);
      expect(payoutCycles.map(cycleShortLabel), ['Daily', 'Weekly', '15 days', 'Monthly']);
      expect(toPayoutCycle('15'), 15);
      expect(toPayoutCycle(3), defaultPayoutCycle);
      expect(cycleLabel(null), 'Weekly');
    });

    test('the schedule from GET /fees and its one-line summary', () {
      final fees = FeeSchedule.fromJson({
        'gst_percent': 18,
        'gateway_fee_percent': 2,
        'gateway_fee_with_gst_percent': 2.36,
        'cycles': [
          {'days': 7, 'label': 'Weekly', 'commission_percent': 4, 'example': {'total': 100, 'vendor_earning': 93.03}},
          {'days': 2, 'label': 'Odd', 'commission_percent': 9},
        ],
      });
      expect(fees.cycles.map((c) => c.days), [7]);
      expect(cycleSummary(fees, 7), '4% commission + GST · you receive ₹93.03 from a ₹100 order');
      expect(cycleSummary(fees, 1), isNull);
      expect(cycleRates(fees, 7)?.commissionPercent, 4);
      expect(cycleRates(null, 7), isNull);
    });
  });

  group('policies', () {
    test('section headings lose their own numbers', () {
      expect(headingText('1. Pickup only, no shipping'), 'Pickup only, no shipping');
      expect(headingText(' 12) Contact'), 'Contact');
      expect(headingText('Contact us'), 'Contact us');
    });

    test('reading time is at least a minute, ~200 words a minute', () {
      Policy policy(int words) => Policy(
            title: 'T',
            websitePath: '/t',
            summary: false,
            intro: [List.filled(words, 'word').join(' ')],
            sections: const [],
          );
      expect(readingMinutes(policy(10)), 1);
      expect(readingMinutes(policy(500)), 3); // 2.5 rounds up, like Math.round
      expect(readingMinutes(policy(1290)), 6);
    });

    test('the bundled asset has the four policies with their blocks', () {
      final library = PolicyLibrary.fromJson(jsonDecode(File('assets/legal/policies.json').readAsStringSync()) as Map<String, dynamic>);
      expect(library.policies.keys, containsAll(['terms', 'privacy', 'refund', 'pickup']));
      expect(library.support.email, isNotEmpty);
      expect(library.lastUpdated, isNotEmpty);
      for (final key in policyPaths.keys) {
        final policy = library.policies[key]!;
        expect(policy.websitePath, policyPaths[key]);
        expect(policy.sections, isNotEmpty);
        expect(policy.sections.expand((s) => s.blocks).whereType<PolicyContact>(), isNotEmpty);
        expect(readingMinutes(policy), greaterThanOrEqualTo(1));
      }
      expect(library.policies['terms']!.summary, isTrue);
      expect(library.policies['refund']!.summary, isFalse);
      final table = library.policies['refund']!.sections.expand((s) => s.blocks).whereType<PolicyTable>().first;
      expect(table.head, hasLength(2));
      expect(table.rows, isNotEmpty);
      final lead = library.policies['privacy']!.sections.expand((s) => s.blocks).whereType<PolicyList>().expand((l) => l.items).firstWhere((i) => i.lead != null);
      expect(lead.text, isNotEmpty);
    });

    test('blocks it does not know are skipped', () {
      expect(PolicyBlock.fromJson({'kind': 'video'}), isNull);
      final list = PolicyBlock.fromJson({
        'kind': 'list',
        'ordered': true,
        'items': [
          'plain',
          {'lead': 'Bold.', 'text': 'rest'},
        ],
      })! as PolicyList;
      expect(list.ordered, isTrue);
      expect(list.items.last.lead, 'Bold.');
    });
  });

  group('screens', () {
    late _FakeSession session;
    late _FakeAuthApi api;

    setUp(() {
      session = _FakeSession();
      api = _FakeAuthApi();
      resetVerifiedSignupEmails();
    });

    Future<void> pumpScreen(WidgetTester tester, Widget screen) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.625;
      addTearDown(tester.view.reset);
      final router = GoRouter(routes: [
        GoRoute(path: '/', builder: (_, _) => screen),
        for (final path in ['/login', '/signup', '/signup/user', '/signup/vendor', '/reset-password', '/two-factor', '/forgot-password'])
          GoRoute(path: path, builder: (_, _) => Scaffold(body: Text('route $path'))),
        GoRoute(path: '/legal/:key', builder: (_, state) => Scaffold(body: Text('route legal ${state.pathParameters['key']}'))),
      ]);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          sessionProvider.overrideWith(() => session),
          authApiProvider.overrideWithValue(api),
          feesProvider.overrideWith((ref) async => _schedule),
          // A server without passkeys or Google (sign_in_screens_test.dart covers them).
          signInMethodsConfigProvider.overrideWith((ref) async => SignInMethodsConfig.off),
        ],
        child: MaterialApp.router(theme: buildTheme(Brightness.light), routerConfig: router, builder: (context, child) => SignInGreeting(child: ToastHost(child: child!))),
      ));
      await _settle(tester);
    }

    testWidgets('choosing how to use PrintBot', (tester) async {
      await pumpScreen(tester, const SignupSelectScreen());
      expect(find.text('How will you use PrintBot?'), findsOneWidget);
      await tester.tap(find.text('I want to print'));
      await _settle(tester);
      expect(find.text('route /signup/user'), findsOneWidget);
    });

    testWidgets('customer sign-up: refused steps, a suggested username, account created', (tester) async {
      await pumpScreen(tester, const SignupUserScreen());
      await _tapButton(tester, 'Continue');
      expect(find.text('Enter your first name.'), findsOneWidget);
      expect(find.text('Enter a valid email.'), findsOneWidget);

      await tester.enterText(_field('First name'), 'Asha');
      await tester.enterText(_field('Last name'), 'K');
      await tester.enterText(_field('Email'), 'Asha.K@example.in');
      expect(find.text('Enter your first name.'), findsNothing);
      await _tapButton(tester, 'Continue');
      expect(find.text('Sign-in details'), findsOneWidget);
      expect(find.bySemanticsLabel('Step 2 of 4'), findsOneWidget);
      expect(tester.widget<TextField>(_field('Username')).controller!.text, 'asha.k');

      // Back returns to step 1 with everything kept.
      await tester.tap(find.bySemanticsLabel('Back'));
      await _settle(tester);
      expect(find.text('Create your account'), findsOneWidget);
      expect(tester.widget<TextField>(_field('First name')).controller!.text, 'Asha');
      await _tapButton(tester, 'Continue');
      await _tapButton(tester, 'Continue');
      expect(find.text('Use at least 8 characters.'), findsOneWidget);
      await tester.enterText(_field('Password'), 'secret123');
      await _tapButton(tester, 'Continue');
      expect(find.text('Phone and address'), findsOneWidget);
      await tester.enterText(_field('Phone'), '9876543210');
      await tester.enterText(_field('Area / street'), 'MG Road');
      await _tapButton(tester, 'Continue');
      expect(find.text('Almost done'), findsOneWidget);
      await tester.enterText(_field('City'), 'Bengaluru');
      await tester.enterText(_field('Pincode'), '560001');
      await tester.enterText(_field('State'), 'Karnataka');
      await _tapButton(tester, 'Create account');
      await _settle(tester);
      // The email is proven before the account exists: a code sheet, a wrong code, then the right one.
      expect(find.text('Check your email'), findsOneWidget);
      expect(find.textContaining('Asha.K@example.in'), findsOneWidget);
      final code = find.descendant(of: find.byType(CodeInput), matching: find.byType(TextField));
      await tester.enterText(code, '111111');
      await _settle(tester);
      expect(find.text('That code is wrong or has expired.'), findsOneWidget);
      expect(api.calls, ['code Asha.K@example.in', 'check 111111'], reason: 'no account yet');
      await tester.enterText(code, '123456');
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 80));
      }
      expect(api.calls, ['code Asha.K@example.in', 'check 111111', 'check 123456', 'user asha.k token-1']);
      expect(session.calls, ['signIn asha.k']);
      expect(find.text('Welcome, Asha'), findsOneWidget);
      expect(_greeting, findsOneWidget);
      await tester.pump(const Duration(milliseconds: 2300));
      await tester.pump();
      expect(_greeting, findsNothing);
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('customer sign-up: "Use my current location" fills the address the way Expo does', (tester) async {
      locationAccessRequest = () async => LocationAccess.granted;
      positionRequest = (_) async => (latitude: 12.9719, longitude: 77.6412);
      placemarksAt = (latitude, longitude) async => [
            const Placemark(
              name: '12',
              street: '12, 100 Feet Road, Indiranagar, Bengaluru, Karnataka 560038, India',
              thoroughfare: '100 Feet Road',
              subLocality: 'Indiranagar',
              locality: 'Bengaluru',
              subAdministrativeArea: 'Bangalore Urban',
              administrativeArea: 'Karnataka',
              postalCode: '560038',
            ),
          ];
      addTearDown(() {
        locationAccessRequest = () async => LocationAccess.denied;
        placemarksAt = (latitude, longitude) async => const [];
      });
      await pumpScreen(tester, const SignupUserScreen());
      await tester.enterText(_field('First name'), 'Asha');
      await tester.enterText(_field('Last name'), 'K');
      await tester.enterText(_field('Email'), 'asha@example.in');
      await _tapButton(tester, 'Continue');
      await tester.enterText(_field('Password'), 'secret123');
      await _tapButton(tester, 'Continue');
      await tester.enterText(_field('Phone'), '9876543210');
      await _tapButton(tester, 'Use my current location');
      await _settle(tester);
      String text(String label) => tester.widget<TextField>(_field(label)).controller!.text;
      // Expo: [name, street (thoroughfare), district].join(', '), not the full first address line.
      expect(text('Area / street'), '12, 100 Feet Road, Indiranagar');
      await _tapButton(tester, 'Continue');
      expect(text('City'), 'Bengaluru');
      expect(text('State'), 'Karnataka');
      expect(text('Pincode'), '560038');
      await tester.tap(find.bySemanticsLabel('Back'));
      await _settle(tester);

      // No address for this spot: Expo's message, and the fields stay as they were.
      placemarksAt = (latitude, longitude) async => const [];
      await _tapButton(tester, 'Use my current location');
      await _settle(tester);
      expect(find.text("We couldn't read your address. Please type it."), findsOneWidget);
      expect(text('Area / street'), '12, 100 Feet Road, Indiranagar');
    });

    testWidgets('a geocoder that never answers (Android 13+ on an error) gives up after 15 s', (tester) async {
      placemarksAt = (latitude, longitude) => Completer<List<Placemark>>().future;
      addTearDown(() => placemarksAt = (latitude, longitude) async => const []);
      Object? failure;
      reverseGeocode(12.97, 77.64).then((_) {}, onError: (Object error) {
        failure = error;
      });
      await tester.pump(const Duration(seconds: 14));
      expect(failure, isNull);
      await tester.pump(const Duration(seconds: 2));
      expect(failure, isA<TimeoutException>());
    });

    testWidgets('customer sign-up: the API refusing shows its message', (tester) async {
      api.fail = const ApiError(code: 'HTTP_409', message: 'That username is taken.', status: 409);
      await pumpScreen(tester, const SignupUserScreen());
      await tester.enterText(_field('First name'), 'Asha');
      await tester.enterText(_field('Last name'), 'K');
      await tester.enterText(_field('Email'), 'asha@example.in');
      await _tapButton(tester, 'Continue');
      await tester.enterText(_field('Password'), 'secret123');
      await _tapButton(tester, 'Continue');
      await tester.enterText(_field('Phone'), '9876543210');
      await tester.enterText(_field('Area / street'), 'MG Road');
      await _tapButton(tester, 'Continue');
      await tester.enterText(_field('City'), 'Bengaluru');
      await tester.enterText(_field('Pincode'), '560001');
      await tester.enterText(_field('State'), 'Karnataka');
      await _tapButton(tester, 'Create account');
      await _settle(tester);
      await tester.enterText(find.descendant(of: find.byType(CodeInput), matching: find.byType(TextField)), '123456');
      await _settle(tester);
      expect(find.text('That username is taken.'), findsOneWidget);
      expect(session.calls, isEmpty);
      // Sending it again reuses the proven email: no second code.
      await _tapButton(tester, 'Create account');
      await _settle(tester);
      expect(find.text('Check your email'), findsNothing);
      expect(api.calls.where((call) => call.startsWith('code ')).length, 1);
      expect(api.calls.where((call) => call.startsWith('user ')).length, 2);
    });

    testWidgets('shop sign-up: owner, then shop with contact defaults, legal toggle and the location rule', (tester) async {
      await pumpScreen(tester, const SignupVendorScreen());
      expect(find.text('Register your shop'), findsOneWidget);
      await _tapButton(tester, 'Continue');
      expect(find.text('Enter your last name.'), findsOneWidget);

      await tester.enterText(_field('First name'), 'Asha');
      await tester.enterText(_field('Last name'), 'K');
      await tester.enterText(_field('Email'), 'owner@x.in');
      await _tapButton(tester, 'Continue');
      expect(find.text('Sign-in details'), findsOneWidget);
      await tester.enterText(_field('Username'), 'ashaprints');
      await tester.enterText(_field('Password'), 'secret123');
      await _tapButton(tester, 'Continue');
      expect(find.text('Your shop'), findsOneWidget);
      expect(find.bySemanticsLabel('Step 3 of 11'), findsOneWidget);
      await tester.enterText(_field('Shop name'), 'Asha Prints');
      await tester.enterText(_field('Your phone'), '9876543210');
      await _tapButton(tester, 'Continue');
      expect(find.text('Shop contact'), findsOneWidget);
      expect(tester.widget<TextField>(_field('Shop email')).controller!.text, 'owner@x.in');
      expect(tester.widget<TextField>(_field('Shop phone')).controller!.text, '9876543210');

      // Its own step, only for a shop with a different legal contact.
      await tester.tap(find.byType(PbSwitch));
      await _settle(tester);
      await _tapButton(tester, 'Continue');
      expect(find.text('Legal contact'), findsOneWidget);
      await _tapButton(tester, 'Continue');
      expect(find.text('Enter a valid email.'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Back'));
      await _settle(tester);
      await tester.tap(find.byType(PbSwitch));
      await _settle(tester);
      await _tapButton(tester, 'Continue');
      expect(find.text('Legal contact'), findsNothing);

      expect(find.text('Put your shop on the map'), findsWidgets);
      await _tapButton(tester, 'Continue');
      expect(find.text('Tap “Use my current location” while you are at the shop.'), findsOneWidget);
    });

    testWidgets('payout cycles and the fee calculator', (tester) async {
      var cycle = 7;
      await pumpScreen(
        tester,
        Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => ListView(children: [
              PayoutCycleOptions(value: cycle, onChanged: (next) => setState(() => cycle = next)),
              PbButton(label: 'Open calculator', onPressed: () => showFeeCalculatorSheet(context, cycle: cycle)),
            ]),
          ),
        ),
      );
      expect(find.text('4% commission + GST · you receive ₹93.03 from a ₹100 order'), findsOneWidget);
      await tester.tap(find.text('Daily'));
      await _settle(tester);
      expect(cycle, 1);

      await tester.tap(find.text('Open calculator'));
      await _settle(tester);
      expect(find.text('What you receive'), findsOneWidget);
      expect(find.text('From a ₹100 order'), findsOneWidget);
      expect(find.text('You receive'), findsOneWidget);
      await tester.enterText(_field('Price, including GST'), 'abc');
      await _settle(tester);
      expect(find.text('Enter a price like 2, 12.50 or 450.'), findsOneWidget);
      expect(find.text('Enter a price to see the breakdown.'), findsOneWidget);
      await tester.enterText(_field('Price, including GST'), '100');
      await _settle(tester);
      await tester.ensureVisible(find.text('Weekly').last);
      await _settle(tester);
      await tester.tap(find.text('Weekly').last);
      await _settle(tester);
      expect(find.text('₹93.03'), findsWidgets);
      await tester.tap(find.text('Done'));
      await _settle(tester);
      expect(find.text('What you receive'), findsNothing);
    });

    testWidgets('biometric unlock on: the password form and Sign in, then the unlock button under them', (tester) async {
      session.lockedName = 'Sujeev';
      await pumpScreen(tester, const LoginScreen());
      expect(find.text('Welcome back, Sujeev'), findsOneWidget);
      expect(find.text('Email or username'), findsOneWidget);
      expect(find.text('Password'), findsOneWidget);
      final signIn = find.text('Sign in').last;
      final unlock = find.text('Unlock');
      expect(unlock, findsOneWidget);
      expect(tester.getTopLeft(unlock).dy, greaterThan(tester.getTopLeft(signIn).dy), reason: 'unlock comes after Sign in');
      expect(find.text('Sign in with password instead'), findsNothing);
      expect(session.calls, ['unlock'], reason: 'offered once on arrival; cancelling leaves the form');
      await tester.tap(unlock);
      await _settle(tester);
      expect(session.calls, ['unlock', 'unlock']);
    });

    testWidgets('biometric unlock off: only the form and Sign in', (tester) async {
      await pumpScreen(tester, const LoginScreen());
      expect(find.text('Email or username'), findsOneWidget);
      expect(find.text('Unlock'), findsNothing);
      expect(session.calls, isEmpty);
    });

    testWidgets('two-step code: a wrong code shakes and clears, the right one signs in', (tester) async {
      await pumpScreen(tester, const TwoFactorScreen(challenge: TwoFactorRequired(challengeId: 'c1', method: 'authenticator')));
      expect(find.text('Open your authenticator app and type the 6-digit code.'), findsOneWidget);
      final input = find.descendant(of: find.byType(CodeInput), matching: find.byType(TextField));
      await tester.enterText(input, '111111');
      await _settle(tester);
      expect(session.calls, ['verify 111111']);
      expect(find.text('That code is not right.'), findsOneWidget);
      expect(tester.widget<TextField>(input).controller!.text, '');

      await tester.enterText(input, '123456');
      await tester.pump();
      expect(_greeting, findsOneWidget);
      await tester.pump(const Duration(milliseconds: 2300));
      await tester.pump();
      expect(_greeting, findsNothing);
    });

    testWidgets('an older account confirms its email, then its authenticator, on the same screen', (tester) async {
      await pumpScreen(tester, const TwoFactorScreen(challenge: TwoFactorRequired(challengeId: 'verify-email', method: 'email_verification', emailHint: 'as…@example.in')));
      expect(find.text('Confirm your email'), findsOneWidget);
      expect(find.textContaining('as…@example.in'), findsOneWidget);
      final input = find.descendant(of: find.byType(CodeInput), matching: find.byType(TextField));
      await tester.enterText(input, '123456');
      await _settle(tester);
      expect(find.text('Email confirmed. Now enter the code from your authenticator app.'), findsOneWidget);
      expect(find.text('Open your authenticator app and type the 6-digit code.'), findsOneWidget);
      expect(_greeting, findsNothing, reason: 'not signed in yet');
      expect(tester.widget<TextField>(input).controller!.text, '');
      await tester.enterText(input, '123456');
      await tester.pump();
      expect(session.calls, ['verify 123456', 'verify 123456']);
      expect(_greeting, findsOneWidget);
      await tester.pump(const Duration(milliseconds: 2300));
    });

    testWidgets('two-step code without its challenge: says the sign-in has expired', (tester) async {
      await pumpScreen(tester, const TwoFactorScreen(challenge: TwoFactorScreen.missing));
      expect(find.text("We've emailed you a 6-digit code. It expires in a few minutes."), findsOneWidget);
      await tester.enterText(find.descendant(of: find.byType(CodeInput), matching: find.byType(TextField)), '123456');
      await _settle(tester);
      expect(session.calls, isEmpty);
      expect(find.text('This sign-in has expired. Go back and sign in again.'), findsOneWidget);
    });

    testWidgets('two-step code: a rebuild of the route without its challenge keeps the screen as it was', (tester) async {
      final challenge = ValueNotifier<TwoFactorRequired>(const TwoFactorRequired(challengeId: 'c1', method: 'authenticator'));
      addTearDown(challenge.dispose);
      await pumpScreen(tester, ValueListenableBuilder(valueListenable: challenge, builder: (_, value, _) => TwoFactorScreen(challenge: value)));
      challenge.value = TwoFactorScreen.missing;
      await tester.pump();
      expect(find.text('Open your authenticator app and type the 6-digit code.'), findsOneWidget);
      await tester.enterText(find.descendant(of: find.byType(CodeInput), matching: find.byType(TextField)), '123456');
      await tester.pump();
      expect(session.calls, ['verify 123456']);
      await tester.pump(const Duration(milliseconds: 1300));
    });

    testWidgets('password reset: email, check your email, then the new password', (tester) async {
      await pumpScreen(tester, const RequestResetScreen());
      await _tapButton(tester, 'Send code');
      expect(find.text('Enter the email you signed up with.'), findsOneWidget);
      await tester.enterText(_field('Email'), 'asha@example.in');
      await tester.pump();
      expect(find.text('Enter the email you signed up with.'), findsNothing);
      await _tapButton(tester, 'Send code');
      expect(api.calls, ['reset asha@example.in']);
      expect(find.text('Check your email'), findsOneWidget);
      expect(find.text("If asha@example.in has an account, we've sent a reset code. Check spam too."), findsOneWidget);
      await _tapButton(tester, 'Enter reset code');
      expect(find.text('route /reset-password'), findsOneWidget);
    });

    testWidgets('new password: refusals one at a time, then back to sign in', (tester) async {
      // Without an address, it asks for that first.
      await pumpScreen(tester, const ConfirmResetScreen());
      expect(find.byType(CodeInput), findsNothing);
      await _tapButton(tester, 'Continue');
      expect(find.text('Enter your account email.'), findsOneWidget);
      await tester.enterText(_field('Email'), 'asha@example.in');
      await _tapButton(tester, 'Continue');
      expect(find.byType(CodeInput), findsOneWidget);
      await tester.pumpWidget(const SizedBox());

      await pumpScreen(tester, const ConfirmResetScreen(email: 'asha@example.in'));
      expect(find.text('Code sent to asha@example.in', findRichText: true), findsOneWidget);
      await _tapButton(tester, 'Save new password');
      expect(find.text('Enter the 6-digit code from the email.'), findsOneWidget);
      await tester.enterText(find.descendant(of: find.byType(CodeInput), matching: find.byType(TextField)), '654321');
      await tester.enterText(_field('New password'), 'newsecret1');
      await _tapButton(tester, 'Save new password');
      expect(api.calls, ['confirm asha@example.in 654321']);
      expect(find.text('route /login'), findsOneWidget);
      expect(find.text('Password changed'), findsOneWidget);
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('a policy: hero, contents that jump to a section, the full-policy card', (tester) async {
      await pumpScreen(tester, const PolicyScreen(policyKey: 'refund'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await _settle(tester);
      expect(find.text('Refund & Cancellation Policy'), findsOneWidget);
      expect(find.text('PrintBot policies'), findsOneWidget);
      expect(find.text('On this page'), findsOneWidget);
      expect(find.text('Full policy'), findsOneWidget);
      await tester.ensureVisible(find.bySemanticsLabel(RegExp(r'^Section 8: ')));
      await _settle(tester);
      await tester.tap(find.bySemanticsLabel(RegExp(r'^Section 8: ')));
      await _settle(tester);
      await tester.scrollUntilVisible(find.text('Open on printbot.cloud'), 300);
      expect(find.text('Also on printbot.cloud'), findsOneWidget);
    });
  });
}

/// Pumps through the screen's animations (skeletons and spinners never settle, so no pumpAndSettle).
Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Finder _field(String label) => find.descendant(of: find.widgetWithText(PbTextField, label), matching: find.byType(TextField));

Future<void> _tapButton(WidgetTester tester, String label) async {
  await _settle(tester); // a focused field may still be scrolling itself into view
  final button = find.widgetWithText(PbButton, label);
  await tester.ensureVisible(button);
  await tester.pump();
  await tester.tap(button);
  await _settle(tester);
}

const _schedule = FeeSchedule(
  gstPercent: 18,
  gatewayFeePercent: 2,
  gatewayFeeWithGstPercent: 2.36,
  cycles: [
    FeeCycle(days: 1, label: 'Daily', commissionPercent: 6, exampleTotal: 100, exampleVendorEarning: 91.11),
    FeeCycle(days: 7, label: 'Weekly', commissionPercent: 4, exampleTotal: 100, exampleVendorEarning: 93.03),
    FeeCycle(days: 15, label: 'Every 15 days', commissionPercent: 3, exampleTotal: 100, exampleVendorEarning: 93.98),
    FeeCycle(days: 30, label: 'Monthly', commissionPercent: 2, exampleTotal: 100, exampleVendorEarning: 94.94),
  ],
);

class _FakeSession extends SessionController {
  final calls = <String>[];

  /// Set before pumping: the stored session behind biometric unlock (SessionStatus.locked) of this first name.
  String? lockedName;

  @override
  SessionState build() => lockedName != null ? SessionState.locked(lockedName) : const SessionState.signedOut();

  @override
  Future<String?> unlock() async {
    calls.add('unlock');
    return '';
  }

  @override
  Future<SignInResult> signIn(String usernameOrEmail, String password) async {
    calls.add('signIn $usernameOrEmail');
    await ref.read(signInMomentProvider).greet?.call('Asha');
    state = const SessionState(status: SessionStatus.signedIn);
    return const SignedIn();
  }

  @override
  Future<SignInResult> verifyTwoFactor(String challengeId, String code) async {
    calls.add('verify $code');
    if (code != '123456') throw const ApiError(code: 'HTTP_401', message: 'That code is not right.', status: 401);
    // An older account's email check, for an account that also has an authenticator: the next challenge.
    if (challengeId == 'verify-email') return const TwoFactorRequired(challengeId: 'c2', method: 'authenticator');
    await ref.read(signInMomentProvider).greet?.call('Asha');
    state = const SessionState(status: SessionStatus.signedIn);
    return const SignedIn();
  }
}

class _FakeAuthApi implements AuthApi {
  final calls = <String>[];
  ApiError? fail;

  Future<void> _record(String call) async {
    calls.add(call);
    if (fail != null) throw fail!;
  }

  @override
  Future<SignupEmailCode> sendSignupEmailCode(String email) async {
    calls.add('code $email');
    return const SignupEmailCode(verificationId: 'v1', resendAfter: Duration(seconds: 60));
  }

  @override
  Future<String> verifySignupEmailCode(String verificationId, String code) async {
    calls.add('check $code');
    if (code != '123456') throw const ApiError(code: 'HTTP_400', message: 'That code is wrong or has expired.', status: 400);
    return 'token-1';
  }

  @override
  Future<void> signupUser(Map<String, Object> payload) => _record('user ${payload['username']} ${payload['email_verification_token']}');

  @override
  Future<void> signupVendor(Map<String, Object> payload) => _record('vendor ${payload['username']} ${payload['email_verification_token']}');

  @override
  Future<void> requestPasswordReset(String email) => _record('reset $email');

  @override
  Future<void> confirmPasswordReset({required String email, required String code, required String password}) => _record('confirm $email $code');
}
