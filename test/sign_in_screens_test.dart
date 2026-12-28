import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geocoding/geocoding.dart' show Placemark;
import 'package:go_router/go_router.dart';
import 'package:printbot/core/auth/session.dart';
import 'package:printbot/core/theme/design.dart';
import 'package:printbot/features/auth/google_sign_in.dart';
import 'package:printbot/features/auth/platform_credentials.dart';
import 'package:printbot/features/auth/signup_location.dart';
import 'package:printbot/features/fees/fees.dart';
import 'package:printbot/screens/public/code_input.dart';
import 'package:printbot/screens/public/login.dart';
import 'package:printbot/screens/public/signup_email.dart';
import 'package:printbot/screens/public/signup_select.dart';
import 'package:printbot/screens/public/signup_user.dart';
import 'package:printbot/screens/public/signup_vendor.dart';
import 'package:printbot/screens/public/two_factor.dart';
import 'package:printbot/ui/ui.dart';

import 'support/design_fakes.dart';
import 'support/sign_in_fakes.dart';

/// The sign-in screens with passkeys, Google and recovery codes (docs/sign-in-methods.md "What the Flutter app needs"):
/// the real session and API client over a faked API, a faked Credential Manager, and the app's sign-in routes.
void main() {
  late FakeApi api;
  late FakePhone phone;

  setUp(() {
    api = FakeApi();
    phone = FakePhone();
    resetVerifiedSignupEmails();
    // The email check every sign-up passes (our own code, also for Google sign-ups).
    api.routes['POST /auth/signup/email-code'] = (body) => Reply.ok({'verification_id': 'v1', 'resend_after': 60}, status: 201);
    api.routes['POST /auth/signup/email-verify'] = (body) => Reply.ok({'email_verification_token': 'ev-1'}, status: 201);
    api.routes['POST /auth/google/nonce'] = (body) => Reply.ok({'nonce': 'n-1', 'expires_in': 600}, status: 201);
  });

  Map<String, Widget Function(GoRouterState)> screens() => {
        '/login': (_) => const LoginScreen(),
        '/signup': (_) => const SignupSelectScreen(),
        '/signup/user': (_) => const SignupUserScreen(),
        '/signup/vendor': (_) => const SignupVendorScreen(),
        '/two-factor': (state) => TwoFactorScreen(challenge: state.extra is TwoFactorRequired ? state.extra! as TwoFactorRequired : TwoFactorScreen.missing),
      };

  Future<SignInApp> open(WidgetTester tester, String path, {Brightness brightness = Brightness.light, double textScale = 1, Object? extra, GoogleSignupRequired? googleSignup, PbDesign? design}) async {
    late SignInApp app;
    await tester.runAsync(() async {
      app = await SignInApp.create(api: api, phone: phone, screens: screens(), initial: path, initialExtra: extra, extraOverrides: [feesProvider.overrideWith((ref) async => _schedule)]);
    });
    if (googleSignup != null) app.container.read(googleSignupProvider.notifier).start(googleSignup);
    await app.pump(tester, brightness: brightness, textScale: textScale, design: design);
    return app;
  }

  Finder field(String label) => find.descendant(of: find.widgetWithText(PbTextField, label), matching: find.byType(TextField));

  Future<void> tap(WidgetTester tester, Finder target) async {
    await settle(tester, 3);
    await tester.ensureVisible(target);
    await tester.pump();
    await tester.tap(target);
    await settle(tester);
  }

  Future<void> tapButton(WidgetTester tester, String label) => tap(tester, find.widgetWithText(PbButton, label));
  Future<void> tapGoogle(WidgetTester tester, [String label = 'Continue with Google']) => tap(tester, find.bySemanticsLabel(label));

  Future<void> enterEmailCode(WidgetTester tester) async {
    expect(find.text('Check your email'), findsOneWidget);
    await tester.enterText(find.descendant(of: find.byType(CodeInput), matching: find.byType(TextField)), '123456');
    await settle(tester);
  }

  const pending = GoogleSignupRequired(token: 'gs-1', expiresIn: Duration(minutes: 30));

  group('sign-in screen', () {
    testWidgets('an older server: only the password (no passkey, no Google, no extra "or")', (tester) async {
      await open(tester, '/login');
      expect(find.text('Sign in'), findsWidgets);
      expect(find.bySemanticsLabel('Sign in with a passkey'), findsNothing);
      expect(find.bySemanticsLabel('Continue with Google'), findsNothing);
      expect(find.text('or continue with'), findsNothing);
      await finish(tester);
    });

    testWidgets('both buttons when the server offers them; passkeys only on a phone that can', (tester) async {
      api.routes['GET /auth/methods/config'] = (body) => methodsConfig();
      await open(tester, '/login');
      expect(find.bySemanticsLabel('Sign in with a passkey'), findsOneWidget);
      expect(find.bySemanticsLabel('Continue with Google'), findsOneWidget);
      expect(find.text('or continue with'), findsOneWidget);
      expect(tester.getTopLeft(find.bySemanticsLabel('Sign in with a passkey')).dy, greaterThan(tester.getTopLeft(find.widgetWithText(PbButton, 'Sign in')).dy));
      await finish(tester);

      phone.supported = false;
      await open(tester, '/login');
      expect(find.bySemanticsLabel('Sign in with a passkey'), findsNothing);
      expect(find.bySemanticsLabel('Continue with Google'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('a phone that cannot get Google tokens (iOS for now): no Google button, unless the debug mock stands in', (tester) async {
      api.routes['GET /auth/methods/config'] = (body) => methodsConfig();
      phone.google = false;
      await open(tester, '/login');
      expect(find.bySemanticsLabel('Sign in with a passkey'), findsOneWidget);
      expect(find.bySemanticsLabel('Continue with Google'), findsNothing);
      await finish(tester);

      api.routes['GET /auth/methods/config'] = (body) => methodsConfig(mockIssuer: 'http://127.0.0.1:3243');
      await open(tester, '/login');
      expect(find.bySemanticsLabel('Continue with Google'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('Google switched off: only the passkey', (tester) async {
      api.routes['GET /auth/methods/config'] = (body) => methodsConfig(google: false);
      await open(tester, '/login');
      expect(find.bySemanticsLabel('Sign in with a passkey'), findsOneWidget);
      expect(find.bySemanticsLabel('Continue with Google'), findsNothing);
      await finish(tester);
    });

    testWidgets('passkey: options, Credential Manager, then signed in with no second step', (tester) async {
      api.routes['GET /auth/methods/config'] = (body) => methodsConfig();
      api.routes['POST /auth/passkeys/login/options'] = (body) => Reply.ok({'ceremony_id': 'pk-1', 'public_key': requestOptions}, status: 201);
      api.routes['POST /auth/passkeys/login'] = (body) => api.signedIn();
      await open(tester, '/login');
      await tap(tester, find.bySemanticsLabel('Sign in with a passkey'));
      expect(phone.calls, ['get']);
      expect(phone.lastGet, requestOptions);
      expect(api.last('POST /auth/passkeys/login').json, {'ceremony_id': 'pk-1', 'credential': usedCredential});
      expect(find.text('home user'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('passkey: a closed sheet shows nothing; a refused or missing passkey says why', (tester) async {
      api.routes['GET /auth/methods/config'] = (body) => methodsConfig();
      api.routes['POST /auth/passkeys/login/options'] = (body) => Reply.ok({'ceremony_id': 'pk-1', 'public_key': requestOptions}, status: 201);
      api.routes['POST /auth/passkeys/login'] = (body) => Reply.fail(401, "That passkey isn't registered with PrintBot.", code: 'PASSKEY_REFUSED');
      await open(tester, '/login');

      phone.getError = const CredentialCancelled();
      await tap(tester, find.bySemanticsLabel('Sign in with a passkey'));
      expect(find.byType(PbBanner), findsNothing);
      expect(api.calls, isNot(contains('POST /auth/passkeys/login')));

      phone.getError = const CredentialFailed('No passkey for PrintBot was found on this phone.');
      await tap(tester, find.bySemanticsLabel('Sign in with a passkey'));
      expect(find.text('No passkey for PrintBot was found on this phone.'), findsOneWidget);

      phone.getError = null;
      await tap(tester, find.bySemanticsLabel('Sign in with a passkey'));
      expect(find.text("That passkey isn't registered with PrintBot."), findsOneWidget);
      expect(find.text('No passkey for PrintBot was found on this phone.'), findsNothing, reason: 'a new attempt clears the last error');

      api.routes['POST /auth/passkeys/login'] = (body) => Reply.fail(401, 'This passkey may have been copied. Remove it and add it again.', code: 'PASSKEY_COUNTER');
      await tap(tester, find.bySemanticsLabel('Sign in with a passkey'));
      expect(find.text('This passkey may have been copied. Remove it and add it again.'), findsOneWidget);

      api.routes['POST /auth/passkeys/login/options'] = (body) => Reply.fail(404, 'Passkeys are switched off.', code: 'PASSKEYS_OFF');
      await tap(tester, find.bySemanticsLabel('Sign in with a passkey'));
      expect(find.text('Passkeys are switched off.'), findsOneWidget);
      expect(find.text('home user'), findsNothing);
      await finish(tester);
    });

    testWidgets("Google: an existing identity signs in with this server's nonce and client id", (tester) async {
      api.routes['GET /auth/methods/config'] = (body) => methodsConfig();
      api.routes['POST /auth/google'] = (body) => api.signedIn();
      await open(tester, '/login');
      await tapGoogle(tester);
      expect(phone.calls, ['google']);
      expect(phone.lastNonce, 'n-1');
      expect(phone.lastClientId, 'web-client.apps.googleusercontent.com');
      expect(api.last('POST /auth/google').json, {'id_token': 'google-id-token'});
      expect(find.text('home user'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('Google: an account with two-step verification goes on to its code', (tester) async {
      api.routes['GET /auth/methods/config'] = (body) => methodsConfig();
      api.routes['POST /auth/google'] = (body) => Reply.ok({'requires_2fa': true, 'method': 'authenticator', 'challenge_id': 'c-g'});
      await open(tester, '/login');
      await tapGoogle(tester);
      expect(find.text('Enter your code'), findsOneWidget);
      expect(find.text("Can't use your app? Use a recovery code"), findsOneWidget);
      await finish(tester);
    });

    testWidgets("Google: closing Google's sheet shows nothing; refusals in the API's words", (tester) async {
      api.routes['GET /auth/methods/config'] = (body) => methodsConfig();
      await open(tester, '/login');
      phone.googleError = const CredentialCancelled();
      await tapGoogle(tester);
      expect(find.byType(PbBanner), findsNothing);
      expect(api.calls, isNot(contains('POST /auth/google')));

      phone.googleError = const CredentialFailed('Add a Google account to this phone first, then try again.');
      await tapGoogle(tester);
      expect(find.text('Add a Google account to this phone first, then try again.'), findsOneWidget);
      phone.googleError = null;

      for (final (status, code, message) in [
        (401, 'GOOGLE_TOKEN_REFUSED', "Google couldn't confirm who you are. Try again."),
        (401, 'GOOGLE_NONCE', 'This Google sign-in has expired. Try again.'),
        (503, 'GOOGLE_UNAVAILABLE', "Google sign-in isn't working right now. Try again in a few minutes."),
        (403, null, 'This account is suspended. Contact support.'),
      ]) {
        api.routes['POST /auth/google'] = (body) => Reply.fail(status, message, code: code);
        await tapGoogle(tester);
        expect(find.text(message), findsOneWidget, reason: code ?? 'suspended');
      }
      api.routes['POST /auth/google/nonce'] = (body) => Reply.fail(404, 'Google sign-in is switched off.', code: 'GOOGLE_OFF');
      await tapGoogle(tester);
      expect(find.text('Google sign-in is switched off.'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('debug builds: the stand-in for Google picks a test account and asks the mock issuer, not the phone', (tester) async {
      api.routes['GET /auth/methods/config'] = (body) => methodsConfig(mockIssuer: 'http://127.0.0.1:3243');
      api.routes['POST mock/token'] = (body) => Reply(200, {'id_token': 'mock-token'});
      api.routes['POST /auth/google'] = (body) => api.signedIn();
      await open(tester, '/login');
      await tapGoogle(tester);
      expect(find.text('Choose a test Google account'), findsOneWidget);
      expect(find.text('Development build'), findsOneWidget);
      await tester.enterText(field('Google account id'), 'bad id!');
      await tapButton(tester, 'Continue as bad id!');
      expect(find.text('Use letters, numbers, dots, dashes or underscores.'), findsOneWidget);
      await tester.enterText(field('Google account id'), 'dev-google-7');
      await tapButton(tester, 'Continue as dev-google-7');
      expect(api.last('POST mock/token').json, {'sub': 'dev-google-7', 'aud': 'web-client.apps.googleusercontent.com', 'nonce': 'n-1'});
      expect(api.last('POST /auth/google').json, {'id_token': 'mock-token'});
      expect(phone.calls, isEmpty, reason: 'Credential Manager is not asked');
      expect(find.text('home user'), findsOneWidget);
      await finish(tester);
    });
  });

  group('Google sign-up: nothing from Google, no password', () {
    Future<void> fillCustomer(WidgetTester tester) async {
      await tester.enterText(field('First name'), 'Asha');
      await tester.enterText(field('Last name'), 'K');
      await tester.enterText(field('Email'), 'asha@example.in');
      await tapButton(tester, 'Continue');
      expect(find.widgetWithText(PbTextField, 'Password'), findsNothing);
      await tapButton(tester, 'Continue');
      await tester.enterText(field('Phone'), '9876543210');
      await tester.enterText(field('Area / street'), 'MG Road');
      await tapButton(tester, 'Continue');
      expect(find.text('Almost done'), findsOneWidget);
      await tester.enterText(field('City'), 'Bengaluru');
      await tester.enterText(field('Pincode'), '560001');
      await tester.enterText(field('State'), 'Karnataka');
    }

    testWidgets('a new Google account from sign-in: choose customer, fill in everything, signed in', (tester) async {
      api.routes['GET /auth/methods/config'] = (body) => methodsConfig();
      api.routes['POST /auth/google'] = (body) => Reply.ok({'requires_signup': true, 'google_signup_token': 'gs-1', 'expires_in': 1800}, status: 201);
      api.routes['POST /auth/google/signup/user'] = (body) => api.signedIn();
      await open(tester, '/login');
      await tapGoogle(tester);
      expect(find.text('How will you use PrintBot?'), findsOneWidget);
      expect(find.text('Signing up with Google'), findsOneWidget);
      await tap(tester, find.text('I want to print'));

      expect(find.text('Signing up with Google'), findsOneWidget);
      expect(find.widgetWithText(PbTextField, 'Password'), findsNothing, reason: 'the account signs in with Google');
      expect(find.bySemanticsLabel('Sign up with Google'), findsNothing);
      for (final label in ['First name', 'Last name', 'Email']) {
        expect(tester.widget<TextField>(field(label)).controller!.text, isEmpty, reason: '$label is not filled in from Google');
      }
      await fillCustomer(tester);
      await tapButton(tester, 'Create account');
      await enterEmailCode(tester);

      final sent = api.last('POST /auth/google/signup/user').json;
      expect(sent.containsKey('password'), isFalse);
      expect(sent['google_signup_token'], 'gs-1');
      expect(sent['email_verification_token'], 'ev-1');
      expect(sent['email'], 'asha@example.in');
      expect(sent['first_name'], 'Asha');
      expect(api.calls, isNot(contains('POST /auth/signup/user')));
      expect(api.calls, isNot(contains('POST /auth/login')), reason: 'the sign-up answer signs in');
      expect(find.text('home user'), findsOneWidget);
      expect(find.text('Welcome, Asha'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      await finish(tester);
    });

    testWidgets('an email Google vouches for is neither asked for nor proven with a code', (tester) async {
      api.routes['POST /auth/google/signup/user'] = (body) => api.signedIn();
      await open(tester, '/signup/user', googleSignup: const GoogleSignupRequired(token: 'gs-1', expiresIn: Duration(minutes: 30), email: 'asha@gmail.com', emailVerified: true));
      expect(find.text('Signing up as asha@gmail.com'), findsOneWidget);
      expect(find.widgetWithText(PbTextField, 'Email'), findsNothing);
      await tester.enterText(field('First name'), 'Asha');
      await tester.enterText(field('Last name'), 'K');
      await tapButton(tester, 'Continue');
      expect(tester.widget<TextField>(field('Username')).controller!.text, 'asha');
      await tapButton(tester, 'Continue');
      await tester.enterText(field('Phone'), '9876543210');
      await tester.enterText(field('Area / street'), 'MG Road');
      await tapButton(tester, 'Continue');
      await tester.enterText(field('City'), 'Bengaluru');
      await tester.enterText(field('Pincode'), '560001');
      await tester.enterText(field('State'), 'Karnataka');
      await tapButton(tester, 'Create account');
      expect(find.text('Check your email'), findsNothing);
      final sent = api.last('POST /auth/google/signup/user').json;
      expect((sent['email'], sent.containsKey('email_verification_token')), ('asha@gmail.com', false));
      expect(find.text('home user'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      await finish(tester);
    });

    testWidgets('an email Google does not vouch for is filled in, and still proven with our code', (tester) async {
      api.routes['POST /auth/google/signup/user'] = (body) => api.signedIn();
      await open(tester, '/signup/user', googleSignup: const GoogleSignupRequired(token: 'gs-1', expiresIn: Duration(minutes: 30), email: 'asha@shop.in'));
      expect(tester.widget<TextField>(field('Email')).controller!.text, 'asha@shop.in');
      await fillCustomer(tester);
      await tapButton(tester, 'Create account');
      await enterEmailCode(tester);
      expect(api.last('POST /auth/google/signup/user').json['email_verification_token'], 'ev-1');
      await tester.pump(const Duration(seconds: 2));
      await finish(tester);
    });

    testWidgets('the shop form: no password, the shop route, the shop signed in', (tester) async {
      locationAccessRequest = () async => LocationAccess.granted;
      positionRequest = (_) async => (latitude: 12.9719, longitude: 77.6412);
      placemarksAt = (latitude, longitude) async => const <Placemark>[];
      addTearDown(() {
        locationAccessRequest = () async => LocationAccess.denied;
        placemarksAt = (latitude, longitude) async => const [];
      });
      api.role = 'VENDOR';
      api.routes['POST /auth/google/signup/vendor'] = (body) => api.signedIn();
      await open(tester, '/signup/vendor', googleSignup: pending);
      expect(find.text('Signing up with Google'), findsOneWidget);
      expect(find.widgetWithText(PbTextField, 'Password'), findsNothing);
      await tester.enterText(field('First name'), 'Asha');
      await tester.enterText(field('Last name'), 'K');
      await tester.enterText(field('Email'), 'owner@x.in');
      await tapButton(tester, 'Continue');
      expect(find.widgetWithText(PbTextField, 'Password'), findsNothing);
      await tester.enterText(field('Username'), 'ashaprints');
      await tapButton(tester, 'Continue');
      expect(find.text('Your shop'), findsOneWidget);
      await tester.enterText(field('Shop name'), 'Asha Prints');
      await tester.enterText(field('Phone'), '9876543210');
      await tapButton(tester, 'Continue');
      await tapButton(tester, 'Use my current location');
      await tapButton(tester, 'Continue');
      await tester.enterText(field('Shop address'), '12 MG Road');
      await tapButton(tester, 'Continue');
      await tester.enterText(field('City'), 'Bengaluru');
      await tester.enterText(field('Pincode'), '560001');
      await tester.enterText(field('State'), 'Karnataka');
      await tapButton(tester, 'Continue');
      expect(find.text('Your payouts'), findsOneWidget);
      await tapButton(tester, 'Continue');
      await tester.enterText(field('Account number'), '123456789012');
      await tapButton(tester, 'Continue');
      await tester.enterText(field('IFSC'), 'SBIN0001234');
      await tester.enterText(field('Branch address'), 'MG Road branch');
      await tapButton(tester, 'Continue');
      await tester.enterText(field('GSTIN'), '29ABCDE1234F1Z5');
      await tester.enterText(field('PAN'), 'ABCDE1234F');
      await tapButton(tester, 'Register shop');
      await enterEmailCode(tester);
      final sent = api.last('POST /auth/google/signup/vendor').json;
      expect(sent.containsKey('password'), isFalse);
      expect(sent['google_signup_token'], 'gs-1');
      expect(sent['email_verification_token'], 'ev-1');
      expect(sent['business_legal_name'], 'Asha Prints');
      expect([sent['phone'], sent['phone_contact'], sent['phone_legal']], everyElement('9876543210'));
      expect([sent['email'], sent['email_contact'], sent['email_legal']], everyElement('owner@x.in'));
      expect(sent['latitude'], 12.9719);
      expect(find.text('home vendor'), findsOneWidget);
      expect(find.text('Shop registered'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      await finish(tester);
    });

    testWidgets('a sign-up token the server no longer takes ends the Google sign-up: back to step 1, with a password', (tester) async {
      api.routes['POST /auth/google/signup/user'] = (body) => Reply.fail(400, 'Your Google sign-up has expired. Continue with Google again.', code: 'GOOGLE_SIGNUP_EXPIRED');
      final app = await open(tester, '/signup/user', googleSignup: pending);
      await fillCustomer(tester);
      await tapButton(tester, 'Create account');
      await enterEmailCode(tester);
      expect(find.text('Your Google sign-up has expired. Continue with Google again.'), findsOneWidget);
      expect(find.text('Create your account'), findsOneWidget, reason: 'step 1');
      expect(find.text('Signing up with Google'), findsNothing);
      expect(app.container.read(googleSignupProvider), isNull);
      expect(tester.widget<TextField>(field('First name')).controller!.text, 'Asha', reason: 'nothing typed is lost');
      await tapButton(tester, 'Continue');
      expect(find.widgetWithText(PbTextField, 'Password'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('"Use a password instead" brings the password back; sending without one goes back for it', (tester) async {
      await open(tester, '/signup/user', googleSignup: pending);
      await tap(tester, find.text('Use a password instead'));
      expect(find.text('Signing up with Google'), findsNothing);
      await finish(tester);

      final app = await open(tester, '/signup/user', googleSignup: pending);
      await tester.enterText(field('First name'), 'Asha');
      await tester.enterText(field('Last name'), 'K');
      await tester.enterText(field('Email'), 'asha@example.in');
      await tapButton(tester, 'Continue');
      expect(find.widgetWithText(PbTextField, 'Password'), findsNothing);
      await tapButton(tester, 'Continue');
      await tester.enterText(field('Phone'), '9876543210');
      await tester.enterText(field('Area / street'), 'MG Road');
      await tapButton(tester, 'Continue');
      // Its 30 minutes ran out on the last step.
      app.container.read(googleSignupProvider.notifier).cancel();
      await settle(tester);
      await tester.enterText(field('City'), 'Bengaluru');
      await tester.enterText(field('Pincode'), '560001');
      await tester.enterText(field('State'), 'Karnataka');
      await tapButton(tester, 'Create account');
      expect(find.text('Sign-in details'), findsOneWidget);
      expect(find.text('Your Google sign-up has ended. Choose a password, or go back and sign up with Google again.'), findsOneWidget);
      expect(find.text('Use at least 8 characters.'), findsOneWidget);
      expect(api.calls.where((call) => call.contains('signup')), isEmpty, reason: 'nothing sent without a password');
      await finish(tester);
    });

    testWidgets('"Sign up with Google" on the form: an unknown account turns it into a Google sign-up, a known one signs in', (tester) async {
      api.routes['GET /auth/methods/config'] = (body) => methodsConfig();
      api.routes['POST /auth/google'] = (body) => Reply.ok({'requires_signup': true, 'google_signup_token': 'gs-9', 'expires_in': 1800}, status: 201);
      final app = await open(tester, '/signup/user');
      expect(find.text('or sign up with your email'), findsOneWidget);
      await tapGoogle(tester, 'Sign up with Google');
      expect(find.text('Signing up with Google'), findsOneWidget);
      expect(find.widgetWithText(PbTextField, 'Password'), findsNothing);
      expect(find.bySemanticsLabel('Sign up with Google'), findsNothing);
      expect(app.container.read(googleSignupProvider)?.token, 'gs-9');
      await finish(tester);

      api.routes['POST /auth/google'] = (body) => api.signedIn();
      await open(tester, '/signup/vendor');
      await tapGoogle(tester, 'Sign up with Google');
      expect(find.text('home user'), findsOneWidget);
      expect(find.text('Welcome back'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      await finish(tester);
    });

    testWidgets('an older server: the sign-up forms have no Google button', (tester) async {
      await open(tester, '/signup/user');
      expect(find.bySemanticsLabel('Sign up with Google'), findsNothing);
      expect(find.text('or sign up with your email'), findsNothing);
      await finish(tester);
    });
  });

  group('two-step code: a recovery code instead of the authenticator', () {
    const challenge = TwoFactorRequired(challengeId: 'c1', method: 'authenticator');

    testWidgets('"Use a recovery code": typed in any case, signs in, and says how few are left', (tester) async {
      api.routes['POST /auth/2fa/recovery'] = (body) => api.signedIn(extra: {'recovery_codes_remaining': 2});
      await open(tester, '/two-factor', extra: challenge);
      expect(find.text('Enter your code'), findsOneWidget);
      await tap(tester, find.text("Can't use your app? Use a recovery code"));
      expect(find.text('Use a recovery code'), findsOneWidget);
      expect(find.byType(CodeInput), findsNothing);
      await tester.enterText(field('Recovery code'), 'abcde fghjk');
      await settle(tester, 2);
      expect(tester.widget<TextField>(field('Recovery code')).controller!.text, 'ABCDE-FGHJK');
      await tapButton(tester, 'Verify');
      expect(api.last('POST /auth/2fa/recovery').json, {'challenge_id': 'c1', 'code': 'ABCDE-FGHJK'});
      expect(find.text('2 recovery codes left'), findsOneWidget);
      expect(find.text('Make new ones in Settings → Account.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('home user'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('the last code says so; plenty left says nothing', (tester) async {
      api.routes['POST /auth/2fa/recovery'] = (body) => api.signedIn(extra: {'recovery_codes_remaining': 0});
      await open(tester, '/two-factor', extra: challenge);
      await tap(tester, find.text("Can't use your app? Use a recovery code"));
      await tester.enterText(field('Recovery code'), 'ABCDEFGHJK');
      await tapButton(tester, 'Verify');
      expect(find.text('That was your last recovery code'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      await finish(tester);

      api.routes['POST /auth/2fa/recovery'] = (body) => api.signedIn(extra: {'recovery_codes_remaining': 8});
      await open(tester, '/two-factor', extra: challenge);
      await tap(tester, find.text("Can't use your app? Use a recovery code"));
      await tester.enterText(field('Recovery code'), 'ABCDEFGHJK');
      await tapButton(tester, 'Verify');
      expect(find.textContaining('recovery code'), findsNothing);
      await tester.pump(const Duration(seconds: 2));
      await finish(tester);
    });

    testWidgets("a wrong, used or misplaced code: the API's words; back to the app's code", (tester) async {
      await open(tester, '/two-factor', extra: challenge);
      await tap(tester, find.text("Can't use your app? Use a recovery code"));
      await tester.enterText(field('Recovery code'), 'ABCDE-FGHJ');
      await settle(tester, 2);
      expect(tester.widget<PbButton>(find.widgetWithText(PbButton, 'Verify')).onPressed, isNull, reason: 'nine characters');
      await tester.testTextInput.receiveAction(TextInputAction.go);
      await settle(tester);
      expect(find.text('Enter all 10 characters of a recovery code.'), findsOneWidget);
      expect(api.calls, isNot(contains('POST /auth/2fa/recovery')));

      for (final (status, code, message) in [
        (401, 'RECOVERY_CODE_REFUSED', "That recovery code isn't right, or it was used already."),
        (400, 'RECOVERY_NOT_FOR_THIS_STEP', 'Recovery codes only replace authenticator codes. Enter the code we emailed you.'),
        (429, null, 'Too many attempts. Try again in 15 minutes.'),
      ]) {
        api.routes['POST /auth/2fa/recovery'] = (body) => Reply.fail(status, message, code: code);
        await tester.enterText(field('Recovery code'), 'ABCDE-FGHJK');
        await tapButton(tester, 'Verify');
        expect(find.text(message), findsOneWidget, reason: code ?? 'rate limit');
      }
      expect(find.text('home user'), findsNothing);
      await tap(tester, find.text('Use the authenticator app instead'));
      expect(find.text('Enter your code'), findsOneWidget);
      expect(find.byType(CodeInput), findsOneWidget);
      expect(find.byType(PbBanner), findsNothing, reason: 'the last error goes with the recovery code');
      await finish(tester);
    });

    testWidgets('emailed codes have no recovery option', (tester) async {
      await open(tester, '/two-factor', extra: const TwoFactorRequired(challengeId: 'c2', method: 'email_totp'));
      expect(find.text("Can't use your app? Use a recovery code"), findsNothing);
      await finish(tester);
    });
  });

  // The stores' checks (Google's Accessibility Scanner, Apple's guidelines) on the new screens, light and dark, and
  // nothing overflowing at 200% text, as the other screens' tests do; with the built-in design and with a published
  // design file that changes every token (test/fixtures/design_teal.json: pill buttons 28 dp small, 48 dp chips and
  // rows, 52 dp fields), whose touch targets must still be 48 dp.
  for (final (designName, design) in [('built-in design', null), ('a published design', tealDesign())]) {
    group('store checks, $designName', () {
      final cases = <String, Future<void> Function(WidgetTester tester, Brightness brightness, double textScale)>{
        'sign-in with a passkey and Google': (tester, brightness, textScale) async {
          api.routes['GET /auth/methods/config'] = (body) => methodsConfig();
          await open(tester, '/login', brightness: brightness, textScale: textScale, design: design);
          await tester.ensureVisible(find.bySemanticsLabel('Continue with Google'));
          await settle(tester, 3);
        },
        'the recovery code step': (tester, brightness, textScale) async {
          await open(tester, '/two-factor', extra: const TwoFactorRequired(challengeId: 'c1', method: 'authenticator'), brightness: brightness, textScale: textScale, design: design);
          await tap(tester, find.text("Can't use your app? Use a recovery code"));
        },
        'choosing an account for a Google sign-up': (tester, brightness, textScale) async {
          await open(tester, '/signup', googleSignup: pending, brightness: brightness, textScale: textScale, design: design);
        },
        'the customer form of a Google sign-up': (tester, brightness, textScale) async {
          await open(tester, '/signup/user', googleSignup: pending, brightness: brightness, textScale: textScale, design: design);
        },
        'the shop form with "Sign up with Google"': (tester, brightness, textScale) async {
          api.routes['GET /auth/methods/config'] = (body) => methodsConfig();
          await open(tester, '/signup/vendor', brightness: brightness, textScale: textScale, design: design);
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
