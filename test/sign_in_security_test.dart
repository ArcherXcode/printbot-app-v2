import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:printbot/features/auth/platform_credentials.dart';
import 'package:printbot/features/device/device_model.dart';
import 'package:printbot/screens/customer/account.dart';
import 'package:printbot/ui/ui.dart';

import 'support/sign_in_fakes.dart';

/// Account → Sign-in and security (docs/sign-in-methods.md; owner decision 5: shop owners get passkeys and an
/// authenticator, made prominent): the section's place and rows for each role, and the passkey, recovery code, two-step
/// and Google account sheets against the real API client over a faked API and a faked Credential Manager.
void main() {
  late FakeApi api;
  late FakePhone phone;
  late List<String> clipboard;

  setUp(() {
    api = FakeApi();
    phone = FakePhone();
    clipboard = [];
    api.routes['GET /notifications/history'] = (body) => Reply.ok({'items': [], 'page': 1, 'limit': 20, 'total': 0});
    api.routes['GET /secure-devices'] = (body) => Reply.ok({'items': []});
    api.routes['GET /fees'] = (body) => Reply.ok({'gst_percent': 18, 'gateway_fee_percent': 2, 'cycles': []});
    api.routes['GET /vendor/coupons'] = (body) => Reply.ok({'items': [], 'page': 1, 'limit': 50, 'total': 0});
    api.routes['GET /vendor/catalog/services'] = (body) => Reply.ok([]);
    api.routes['GET /auth/methods/config'] = (body) => methodsConfig();
    api.routes['POST /auth/google/nonce'] = (body) => Reply.ok({'nonce': 'n-1', 'expires_in': 600}, status: 201);
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(deviceChannel, (call) async => call.method == 'model' ? 'Google Pixel 8' : null);
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') clipboard.add((call.arguments as Map)['text'] as String);
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(deviceChannel, null);
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    });
  });

  /// `GET /auth/methods` of an account.
  void methods({
    String twoFactor = 'off',
    List<Map<String, Object?>> passkeys = const [],
    Map<String, Object?> recovery = const {'available': false, 'remaining': 0, 'total': 0, 'created_at': null},
    bool googleLinked = false,
    bool passkeysOffered = true,
    bool googleOffered = true,
  }) =>
      api.routes['GET /auth/methods'] = (body) => Reply.ok({
            'two_factor_method': twoFactor,
            'passkeys': passkeys,
            'recovery_codes': recovery,
            'google': {'linked': googleLinked, 'linked_at': googleLinked ? '2026-12-21T10:00:00Z' : null, 'last_used_at': null},
            'available': {'passkeys': passkeysOffered, 'google': googleOffered},
          });

  const pixel = {'id': 'p1', 'name': 'Pixel 8', 'created_at': '2026-12-20T06:30:00Z', 'last_used_at': null, 'transports': ['internal'], 'synced': false};

  Future<SignInApp> open(WidgetTester tester, {String role = 'USER', Brightness brightness = Brightness.light, double textScale = 1}) async {
    api.role = role;
    late SignInApp app;
    await tester.runAsync(() async {
      app = await SignInApp.create(api: api, phone: phone, screens: {'/account': (_) => const AccountScreen()}, initial: '/account', signIn: true);
    });
    await app.pump(tester, brightness: brightness, textScale: textScale);
    return app;
  }

  Finder field(String label) => find.descendant(of: find.widgetWithText(PbTextField, label), matching: find.byType(TextField));
  Finder screenScroll() => find.byType(Scrollable).first;
  Finder sheetScroll() => find.byType(Scrollable).last;

  Future<void> tap(WidgetTester tester, Finder target) async {
    await settle(tester, 3);
    await tester.ensureVisible(target);
    await tester.pump();
    await tester.tap(target);
    await settle(tester);
  }

  Future<void> tapButton(WidgetTester tester, String label) => tap(tester, find.widgetWithText(PbButton, label).last);

  Future<void> openRow(WidgetTester tester, String title) async {
    await tester.scrollUntilVisible(find.text(title), 200, scrollable: screenScroll());
    await tap(tester, find.text(title));
  }

  double top(WidgetTester tester, String text) => tester.getTopLeft(find.text(text)).dy;

  group('the section on the Account page', () {
    testWidgets("shop owner: Sign-in and security comes first, with a nudge until there's a passkey or two-step", (tester) async {
      methods();
      await open(tester, role: 'VENDOR');
      expect(find.text('Protect your shop account'), findsOneWidget);
      expect(find.text("Add a passkey or turn on an authenticator app, so a stolen password alone can't get in."), findsOneWidget);
      // The page's order: profile, then Sign-in and security, then the shop.
      expect(top(tester, 'Ananya Rao'), lessThan(top(tester, 'Protect your shop account')));
      expect(top(tester, 'Protect your shop account'), lessThan(top(tester, 'Sign-in and security')));
      await tester.scrollUntilVisible(find.text('Shop'), 200, scrollable: screenScroll());
      expect(top(tester, 'Sign-in and security'), lessThan(top(tester, 'Shop')));
      await tester.scrollUntilVisible(find.text('Payouts and fees'), 200, scrollable: screenScroll());
      expect(top(tester, 'Shop'), lessThan(top(tester, 'Payouts and fees')));
      await tester.scrollUntilVisible(find.text('Preferences'), 200, scrollable: screenScroll());
      expect(top(tester, 'Payouts and fees'), lessThan(top(tester, 'Preferences')));
      expect(find.text("Your shop's payouts depend on this account. Keep it locked down."), findsOneWidget);
      await finish(tester);
    });

    testWidgets("the nudge's action adds a passkey; gone once there is one, or two-step is on", (tester) async {
      methods();
      await open(tester, role: 'VENDOR');
      await tap(tester, find.text('Add a passkey'));
      expect(find.text('No passkeys yet'), findsOneWidget);
      await finish(tester);

      methods(passkeys: [pixel]);
      await open(tester, role: 'VENDOR');
      expect(find.text('Protect your shop account'), findsNothing);
      expect(find.text('Sign-in and security'), findsOneWidget);
      await finish(tester);

      methods(twoFactor: 'authenticator', recovery: {'available': true, 'remaining': 10, 'total': 10, 'created_at': '2026-12-20T06:30:00Z'});
      api.profile = {'is_2fa_enabled': true};
      await open(tester, role: 'VENDOR');
      expect(find.text('Protect your shop account'), findsNothing);
      await finish(tester);
    });

    testWidgets('customer: in place of Security, rows for what the server offers', (tester) async {
      methods();
      await open(tester);
      expect(find.text('Protect your shop account'), findsNothing, reason: 'the nudge is for shops');
      await tester.scrollUntilVisible(find.text('Sign out of all devices'), 200, scrollable: screenScroll());
      expect(find.text('Security'), findsNothing);
      expect(top(tester, 'Sign-in and security'), lessThan(top(tester, 'Change password')));
      expect(find.text('Passkeys'), findsOneWidget);
      expect(find.text('Not set up'), findsOneWidget);
      expect(find.text('Google account'), findsOneWidget);
      expect(find.text('Not linked'), findsOneWidget);
      expect(find.text('Recovery codes'), findsNothing, reason: 'no authenticator app');
      expect(find.text('Secure devices'), findsOneWidget);
      expect(top(tester, 'Change password'), lessThan(top(tester, 'Passkeys')));
      expect(top(tester, 'Passkeys'), lessThan(top(tester, 'Two-step verification')));
      expect(top(tester, 'Two-step verification'), lessThan(top(tester, 'Google account')));
      expect(top(tester, 'Google account'), lessThan(top(tester, 'Sign out of all devices')));
      expect(top(tester, 'Preferences'), lessThan(top(tester, 'Sign-in and security')), reason: 'a customer keeps it after Preferences');
      await finish(tester);
    });

    testWidgets("authenticator on: its recovery codes and what's left; a linked Google account", (tester) async {
      methods(passkeys: [pixel, {...pixel, 'id': 'p2', 'name': 'Work laptop'}], twoFactor: 'authenticator', recovery: {'available': true, 'remaining': 3, 'total': 10, 'created_at': '2026-12-20T06:30:00Z'}, googleLinked: true);
      api.profile = {'is_2fa_enabled': true};
      await open(tester);
      await tester.scrollUntilVisible(find.text('Recovery codes'), 200, scrollable: screenScroll());
      expect(find.text('Authenticator app'), findsOneWidget);
      expect(find.text('3 of 10 left'), findsOneWidget);
      expect(find.text('2'), findsOneWidget, reason: 'two passkeys');
      expect(find.text('Linked'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('admin: passkeys, never Google', (tester) async {
      methods();
      await open(tester, role: 'ADMIN');
      await tester.scrollUntilVisible(find.text('Sign out of all devices'), 200, scrollable: screenScroll());
      expect(find.text('Passkeys'), findsOneWidget);
      expect(find.text('Google account'), findsNothing);
      await finish(tester);
    });

    testWidgets('an older server: only the rows it had, and no nudge', (tester) async {
      await open(tester, role: 'VENDOR');
      expect(find.text('Protect your shop account'), findsNothing);
      await tester.scrollUntilVisible(find.text('Sign out of all devices'), 200, scrollable: screenScroll());
      expect(find.text('Change password'), findsOneWidget);
      expect(find.text('Two-step verification'), findsOneWidget);
      expect(find.text('Passkeys'), findsNothing);
      expect(find.text('Google account'), findsNothing);
      await finish(tester);
    });
  });

  group('passkeys', () {
    void ceremonies() {
      api.routes['POST /auth/passkeys/registration/options'] = (body) => Reply.ok({'ceremony_id': 'reg-1', 'public_key': creationOptions}, status: 201);
      api.routes['POST /auth/passkeys/registration'] = (body) => Reply.ok({'passkey': {...pixel, 'name': body['name']}}, status: 201);
      api.routes['POST /auth/passkeys/reauth/options'] = (body) => Reply.ok({'ceremony_id': 're-1', 'public_key': requestOptions}, status: 201);
      api.routes['POST /auth/passkeys/reauth'] = (body) => Reply.ok({'reauth_token': 'proof-1', 'expires_in': 300}, status: 201);
    }

    testWidgets("add one with the password: named after the phone, made by Credential Manager, the list follows", (tester) async {
      methods();
      ceremonies();
      await open(tester);
      await openRow(tester, 'Passkeys');
      expect(find.text('No passkeys yet'), findsOneWidget);
      expect(tester.widget<TextField>(field('Name')).controller!.text, 'Google Pixel 8');
      await tapButton(tester, 'Add passkey');
      expect(find.text('Enter your password.'), findsOneWidget);
      expect(api.calls, isNot(contains('POST /auth/passkeys/registration/options')));

      await tester.enterText(field('Your password'), 'secret123');
      methods(passkeys: [pixel]);
      await tapButton(tester, 'Add passkey');
      expect(api.last('POST /auth/passkeys/registration/options').json, {'password': 'secret123'});
      expect(phone.lastCreate, creationOptions);
      expect(api.last('POST /auth/passkeys/registration').json, {'ceremony_id': 'reg-1', 'name': 'Google Pixel 8', 'credential': madeCredential});
      expect(find.text('Passkey added'), findsOneWidget);
      expect(find.text('Your passkeys'), findsOneWidget);
      expect(find.text('Pixel 8'), findsOneWidget);
      expect(find.text('Added 20 Dec 2026 · not used yet'), findsOneWidget);
      expect(tester.widget<TextField>(field('Your password')).controller!.text, isEmpty);
      await finish(tester);
    });

    testWidgets("refusals: a wrong password, one this phone has, an unconfirmed email, a closed sheet, no name", (tester) async {
      methods();
      ceremonies();
      await open(tester);
      await openRow(tester, 'Passkeys');
      await tester.enterText(field('Your password'), 'wrong');

      api.routes['POST /auth/passkeys/registration/options'] = (body) => Reply.fail(401, 'Password is incorrect');
      await tapButton(tester, 'Add passkey');
      expect(find.text("That password isn't right. Try again."), findsOneWidget);
      expect(phone.calls, isEmpty);

      api.routes['POST /auth/passkeys/registration/options'] = (body) => Reply.fail(400, 'Confirm your email address before adding a passkey.', code: 'EMAIL_NOT_VERIFIED');
      await tapButton(tester, 'Add passkey');
      expect(find.text('Confirm your email address before adding a passkey.'), findsOneWidget);

      ceremonies();
      api.routes['POST /auth/passkeys/registration'] = (body) => Reply.fail(409, 'This passkey is already on your account.', code: 'PASSKEY_EXISTS');
      await tapButton(tester, 'Add passkey');
      expect(find.text('This passkey is already on your account.'), findsOneWidget);

      phone.createError = const CredentialCancelled();
      final before = api.seen.length;
      await tapButton(tester, 'Add passkey');
      expect(find.byType(PbBanner), findsNothing, reason: 'a closed sheet says nothing');
      expect(api.calls.skip(before), isNot(contains('POST /auth/passkeys/registration')));

      phone.createError = const CredentialFailed("This phone can't make passkeys. It needs Android 11 or later.");
      await tapButton(tester, 'Add passkey');
      expect(find.text("This phone can't make passkeys. It needs Android 11 or later."), findsOneWidget);

      await tester.enterText(field('Name'), '   ');
      await tapButton(tester, 'Add passkey');
      expect(find.text('Give the passkey a name, so you can tell it apart later.'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('add one with an existing passkey instead of the password', (tester) async {
      methods(passkeys: [pixel]);
      ceremonies();
      await open(tester);
      await openRow(tester, 'Passkeys');
      await tester.enterText(field('Name'), 'Tablet');
      await tapButton(tester, 'Use a passkey instead of your password');
      expect(phone.calls, ['get', 'create']);
      expect(api.last('POST /auth/passkeys/reauth').json, {'ceremony_id': 're-1', 'credential': usedCredential});
      expect(api.last('POST /auth/passkeys/registration/options').json, {'reauth_token': 'proof-1'});
      expect(api.last('POST /auth/passkeys/registration').json['name'], 'Tablet');
      expect(find.text('Passkey added'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('a phone that cannot make passkeys says so instead of the form', (tester) async {
      methods();
      phone.supported = false;
      await open(tester);
      await openRow(tester, 'Passkeys');
      expect(find.text("This phone can't make passkeys. Add one from PrintBot on the web or another phone."), findsOneWidget);
      expect(find.widgetWithText(PbButton, 'Add passkey'), findsNothing);
      await finish(tester);
    });

    testWidgets('rename one', (tester) async {
      methods(passkeys: [pixel]);
      api.routes['PATCH /auth/passkeys/p1'] = (body) => Reply.ok({'passkey': {...pixel, 'name': body['name']}});
      await open(tester);
      await openRow(tester, 'Passkeys');
      await tap(tester, find.text('Pixel 8'));
      await tap(tester, find.text('Rename'));
      expect(find.text('Rename passkey'), findsOneWidget);
      await tester.enterText(field('Name').last, '');
      await tapButton(tester, 'Save');
      expect(find.text('Enter a name.'), findsOneWidget);
      await tester.enterText(field('Name').last, 'My Pixel');
      await tapButton(tester, 'Save');
      expect(api.last('PATCH /auth/passkeys/p1').json, {'name': 'My Pixel'});
      expect(find.text('Passkey renamed'), findsOneWidget);
      expect(find.text('Rename passkey'), findsNothing);
      await finish(tester);
    });

    testWidgets('remove one with the password, or with a passkey; an expired confirmation says so', (tester) async {
      methods(passkeys: [pixel]);
      api.routes['DELETE /auth/passkeys/p1'] = (body) => Reply.ok({'removed': true, 'id': 'p1'});
      ceremonies();
      await open(tester);
      await openRow(tester, 'Passkeys');
      await tap(tester, find.text('Pixel 8'));
      await tap(tester, find.text('Remove'));
      expect(find.text('Remove “Pixel 8”?'), findsOneWidget);
      await tapButton(tester, 'Remove passkey');
      expect(find.text('Enter your password.'), findsOneWidget);
      api.routes['DELETE /auth/passkeys/p1'] = (body) => Reply.fail(401, 'Password is incorrect');
      await tester.enterText(field('Your password').last, 'wrong');
      await tapButton(tester, 'Remove passkey');
      expect(find.text("That password isn't right. Try again."), findsOneWidget);

      api.routes['POST /auth/passkeys/reauth'] = (body) => Reply.fail(401, 'The passkey confirmation expired. Try again.', code: 'REAUTH_EXPIRED');
      await tapButton(tester, 'Confirm with a passkey instead');
      expect(find.text('The passkey confirmation expired. Try again.'), findsOneWidget);

      ceremonies();
      api.routes['DELETE /auth/passkeys/p1'] = (body) => Reply.ok({'removed': true, 'id': 'p1'});
      methods();
      await tapButton(tester, 'Confirm with a passkey instead');
      expect(api.last('DELETE /auth/passkeys/p1').json, {'reauth_token': 'proof-1'});
      expect(find.text('Passkey removed'), findsOneWidget);
      expect(find.text('“Pixel 8” can no longer sign you in.'), findsOneWidget);
      expect(find.text('No passkeys yet'), findsOneWidget, reason: 'the list follows');
      await finish(tester);
    });
  });

  group('recovery codes', () {
    const codes = ['7K3MP-HX9Q2', 'AB2CD-EF3GH', 'JK4MN-PQ5RS', 'TU6VW-XY7Z2', '23456-789AB', 'CDEFG-HJKMN', 'PQRST-UVWXY', 'Z2345-6789A', 'BCDEF-GHJKM', 'NPQRS-TUVWX'];

    testWidgets("what's left; new codes with the password, shown once, copied", (tester) async {
      methods(twoFactor: 'authenticator', recovery: {'available': true, 'remaining': 3, 'total': 10, 'created_at': '2026-12-20T06:30:00Z'});
      api.profile = {'is_2fa_enabled': true};
      api.routes['POST /auth/recovery-codes'] = (body) => Reply.ok({'codes': codes, 'remaining': 10, 'total': 10, 'created_at': '2026-12-23T10:00:00Z'}, status: 201);
      await open(tester);
      await openRow(tester, 'Recovery codes');
      expect(find.text('3 of 10 left'), findsWidgets);
      expect(find.text('Made on 20 Dec 2026. Making new codes stops the old ones from working.'), findsOneWidget);
      await tapButton(tester, 'Make new codes');
      expect(find.text('Enter your password.'), findsOneWidget);
      api.routes['POST /auth/recovery-codes'] = (body) => Reply.fail(401, 'Password is incorrect');
      await tester.enterText(field('Your password'), 'wrong');
      await tapButton(tester, 'Make new codes');
      expect(find.text("That password isn't right. Try again."), findsOneWidget);

      api.routes['POST /auth/recovery-codes'] = (body) => Reply.ok({'codes': codes, 'remaining': 10, 'total': 10, 'created_at': '2026-12-23T10:00:00Z'}, status: 201);
      await tester.enterText(field('Your password'), 'secret123');
      await tapButton(tester, 'Make new codes');
      expect(api.last('POST /auth/recovery-codes').json, {'password': 'secret123'});
      expect(find.text('Save these codes now'), findsOneWidget);
      for (final code in codes) {
        expect(find.text(code), findsOneWidget);
      }
      await tapButton(tester, 'Copy codes');
      expect(clipboard, [codes.join('\n')]);
      expect(find.text('Copied'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      expect(find.text('Copy codes'), findsOneWidget);
      await tapButton(tester, "I've saved them");
      expect(find.text('Save these codes now'), findsNothing);
      await finish(tester);
    });

    testWidgets('none made yet; an account whose authenticator went off meanwhile', (tester) async {
      methods(twoFactor: 'authenticator', recovery: {'available': true, 'remaining': 0, 'total': 0, 'created_at': null});
      api.profile = {'is_2fa_enabled': true};
      api.routes['POST /auth/recovery-codes'] = (body) => Reply.fail(400, 'Recovery codes need an authenticator app. Turn it on first.', code: 'AUTHENTICATOR_OFF');
      await open(tester);
      await tester.scrollUntilVisible(find.text('Recovery codes'), 200, scrollable: screenScroll());
      expect(find.text('Not made yet. Make them in case you lose your phone.'), findsOneWidget);
      await openRow(tester, 'Recovery codes');
      expect(find.text('None made yet'), findsOneWidget);
      await tester.enterText(field('Your password'), 'secret123');
      await tapButton(tester, 'Make recovery codes');
      expect(find.text('Recovery codes need an authenticator app. Turn it on first.'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('turning on the authenticator app shows the new recovery codes once', (tester) async {
      methods();
      api.routes['POST /auth/2fa/authenticator/setup'] = (body) => Reply.ok({'secret': 'JBSWY3DPEHPK3PXP', 'otpauth_url': 'otpauth://totp/PrintBot:demo?secret=JBSWY3DPEHPK3PXP'}, status: 201);
      api.routes['POST /auth/2fa/authenticator/enable'] = (body) => Reply.ok({'enabled': true}, status: 201);
      api.routes['POST /auth/recovery-codes'] = (body) => Reply.ok({'codes': codes, 'remaining': 10, 'total': 10, 'created_at': '2026-12-23T10:00:00Z'}, status: 201);
      await open(tester);
      await openRow(tester, 'Two-step verification');
      await tap(tester, find.text('Authenticator app'));
      await tester.enterText(field('Your password'), 'secret123');
      await tapButton(tester, 'Set up authenticator app');
      await tester.enterText(field('6-digit code'), '123456');
      await tapButton(tester, 'Confirm');
      expect(api.last('POST /auth/2fa/authenticator/enable').json, {'code': '123456', 'password': 'secret123'});
      expect(api.last('POST /auth/recovery-codes').json, {'password': 'secret123'});
      expect(find.text('Your authenticator app is on. If you ever lose your phone, a recovery code signs you in instead.'), findsOneWidget);
      expect(find.text('7K3MP-HX9Q2'), findsOneWidget);
      expect(find.text('Authenticator app is on'), findsOneWidget);
      await tapButton(tester, "I've saved them");
      expect(find.text('7K3MP-HX9Q2'), findsNothing);
      await finish(tester);
    });

    testWidgets('an older server without recovery codes: the authenticator turns on as before', (tester) async {
      api.routes['POST /auth/2fa/authenticator/setup'] = (body) => Reply.ok({'secret': 'JBSWY3DPEHPK3PXP', 'otpauth_url': 'otpauth://totp/x'}, status: 201);
      api.routes['POST /auth/2fa/authenticator/enable'] = (body) => Reply.ok({'enabled': true}, status: 201);
      await open(tester);
      await openRow(tester, 'Two-step verification');
      await tap(tester, find.text('Authenticator app'));
      await tester.enterText(field('Your password'), 'secret123');
      await tapButton(tester, 'Set up authenticator app');
      await tester.enterText(field('6-digit code'), '123456');
      await tapButton(tester, 'Confirm');
      expect(find.text('Two-step verification is on'), findsWidgets);
      expect(find.text('Save these codes now'), findsNothing);
      await finish(tester);
    });
  });

  group('Google account', () {
    testWidgets('link with the password (Google proves the account; nothing else is kept)', (tester) async {
      methods();
      api.routes['POST /auth/google/link'] = (body) => Reply.ok({'linked': true, 'linked_at': '2026-12-23T10:00:00Z', 'last_used_at': null}, status: 201);
      await open(tester);
      await openRow(tester, 'Google account');
      expect(find.text("Link a Google account to sign in with it. PrintBot keeps only the account's id: not your Google email, name or photo."), findsOneWidget);
      expect(find.text('Enter your password first.'), findsOneWidget);
      await tap(tester, find.bySemanticsLabel('Continue with Google'));
      expect(phone.calls, isEmpty, reason: 'nothing happens without the password');
      await tester.enterText(field('Your PrintBot password'), 'secret123');
      await settle(tester, 2);
      methods(googleLinked: true);
      await tap(tester, find.bySemanticsLabel('Continue with Google'));
      expect(phone.lastNonce, 'n-1');
      expect(api.last('POST /auth/google/link').json, {'id_token': 'google-id-token', 'password': 'secret123'});
      expect(find.text('Google account linked'), findsOneWidget);
      expect(find.text('Linked'), findsWidgets);
      expect(find.widgetWithText(PbButton, 'Unlink Google account'), findsOneWidget);
      await finish(tester);
    });

    testWidgets("link refusals in the API's words; a closed Google sheet says nothing", (tester) async {
      methods();
      await open(tester);
      await openRow(tester, 'Google account');
      await tester.enterText(field('Your PrintBot password'), 'secret123');
      await settle(tester, 2);
      for (final (status, code, message) in [
        (409, 'GOOGLE_ALREADY_LINKED', 'That Google account signs in to another PrintBot account.'),
        (409, 'GOOGLE_LINKED_ALREADY', 'This account already has a Google account. Unlink it first.'),
        (401, 'GOOGLE_TOKEN_REFUSED', "Google couldn't confirm who you are. Try again."),
        (401, null, "That password isn't right. Try again."),
      ]) {
        api.routes['POST /auth/google/link'] = (body) => Reply.fail(status, code == null ? 'Password is incorrect' : message, code: code);
        await tap(tester, find.bySemanticsLabel('Continue with Google'));
        expect(find.text(message), findsOneWidget, reason: code ?? 'password');
      }
      phone.googleError = const CredentialCancelled();
      await tap(tester, find.bySemanticsLabel('Continue with Google'));
      expect(find.byType(PbBanner), findsNothing);
      await finish(tester);
    });

    testWidgets('unlink with the password', (tester) async {
      methods(googleLinked: true);
      api.routes['DELETE /auth/google/link'] = (body) => Reply.fail(401, 'Password is incorrect');
      await open(tester);
      await openRow(tester, 'Google account');
      expect(find.text('Linked on 21 Dec 2026. You can sign in with Google.'), findsOneWidget);
      expect(tester.widget<PbButton>(find.widgetWithText(PbButton, 'Unlink Google account')).onPressed, isNull);
      await tester.enterText(field('Your PrintBot password'), 'wrong');
      await tapButton(tester, 'Unlink Google account');
      expect(find.text("That password isn't right. Try again."), findsOneWidget);
      api.routes['DELETE /auth/google/link'] = (body) => Reply.ok({'linked': false, 'linked_at': null, 'last_used_at': null});
      methods();
      await tester.enterText(field('Your PrintBot password'), 'secret123');
      await tapButton(tester, 'Unlink Google account');
      expect(api.last('DELETE /auth/google/link').json, {'password': 'secret123'});
      expect(find.text('Google account unlinked'), findsOneWidget);
      expect(find.text('Not linked'), findsWidgets);
      await finish(tester);
    });
  });

  // The stores' checks on the new section and sheets, light and dark, and 200% text, as the other screens' tests do.
  group('store checks', () {
    final cases = <String, Future<void> Function(WidgetTester tester, Brightness brightness, double textScale)>{
      "a shop owner's Account with the nudge": (tester, brightness, textScale) async {
        methods();
        await open(tester, role: 'VENDOR', brightness: brightness, textScale: textScale);
      },
      'the passkeys sheet with a passkey': (tester, brightness, textScale) async {
        methods(passkeys: [pixel]);
        await open(tester, brightness: brightness, textScale: textScale);
        await openRow(tester, 'Passkeys');
      },
      'new recovery codes': (tester, brightness, textScale) async {
        methods(twoFactor: 'authenticator', recovery: {'available': true, 'remaining': 2, 'total': 10, 'created_at': '2026-12-20T06:30:00Z'});
        api.profile = {'is_2fa_enabled': true};
        api.routes['POST /auth/recovery-codes'] = (body) =>
            Reply.ok({'codes': List.generate(10, (i) => 'ABCDE-FGH${i}K'), 'remaining': 10, 'total': 10, 'created_at': '2026-12-23T10:00:00Z'}, status: 201);
        await open(tester, brightness: brightness, textScale: textScale);
        await openRow(tester, 'Recovery codes');
        await tester.enterText(field('Your password'), 'secret123');
        await tapButton(tester, 'Make new codes');
        await tester.drag(sheetScroll(), const Offset(0, 400));
        await settle(tester, 3);
      },
      'the Google account sheet': (tester, brightness, textScale) async {
        methods();
        await open(tester, brightness: brightness, textScale: textScale);
        await openRow(tester, 'Google account');
        await tester.enterText(field('Your PrintBot password'), 'secret123');
        await settle(tester, 3);
      },
    };
    for (final entry in cases.entries) {
      for (final brightness in Brightness.values) {
        testWidgets('${entry.key} in ${brightness.name}: contrast, tap targets, labels', (tester) async {
          final semantics = tester.ensureSemantics();
          await entry.value(tester, brightness, 1);
          await expectStoreChecks(tester);
          semantics.dispose();
          await finish(tester);
        });
      }
      testWidgets('${entry.key} at 200% text: nothing overflows', (tester) async {
        await entry.value(tester, Brightness.light, 2);
        expect(tester.takeException(), isNull);
        await finish(tester);
      });
    }
  });
}
