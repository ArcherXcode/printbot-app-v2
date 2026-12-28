import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:printbot/core/api/api_error.dart';
import 'package:printbot/core/auth/session.dart';
import 'package:printbot/features/auth/methods_api.dart';
import 'package:printbot/features/auth/platform_credentials.dart';
import 'package:printbot/features/auth/signup_rules.dart';
import 'package:printbot/screens/customer/account/sign_in_security.dart' show passkeySummary;

import 'support/sign_in_fakes.dart';

/// Passkeys, recovery codes and Google sign-in (nestPrintbotBackend docs/sign-in-methods.md): the API's shapes, the
/// phone's Credential Manager at its platform channel, and the session's new sign-ins over the HTTP layer.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('API shapes', () {
    test('config: both methods on, a mock issuer only outside production', () {
      final config = SignInMethodsConfig.fromJson({
        'passkeys': {'enabled': true, 'rp_id': 'printbot.cloud'},
        'google': {'enabled': true, 'client_id': 'web.apps.googleusercontent.com', 'mock_issuer': 'http://127.0.0.1:3243'},
      });
      expect(config.passkeys, isTrue);
      expect(config.rpId, 'printbot.cloud');
      expect(config.google, isTrue);
      expect(config.googleClientId, 'web.apps.googleusercontent.com');
      expect(config.mockIssuer, 'http://127.0.0.1:3243');
    });

    test('config: Google without a client id, or switched off, stays hidden', () {
      expect(SignInMethodsConfig.fromJson({'google': {'enabled': true}}).google, isFalse);
      expect(SignInMethodsConfig.fromJson({'google': {'enabled': true, 'client_id': ''}}).google, isFalse);
      final off = SignInMethodsConfig.fromJson(const {});
      expect([off.passkeys, off.google], [false, false]);
    });

    test('GET /auth/methods: passkeys, recovery codes, Google link, what the server offers', () {
      final methods = SignInMethods.fromJson({
        'two_factor_method': 'authenticator',
        'passkeys': [
          {'id': 'p1', 'name': 'Pixel 8', 'created_at': '2026-12-20T10:00:00Z', 'last_used_at': null, 'transports': ['internal', 'hybrid'], 'synced': true},
        ],
        'recovery_codes': {'available': true, 'remaining': 3, 'total': 10, 'created_at': '2026-12-20T10:00:00Z'},
        'google': {'linked': true, 'linked_at': '2026-12-21T10:00:00Z', 'last_used_at': null},
        'available': {'passkeys': true, 'google': false},
      });
      expect(methods.twoFactorMethod, 'authenticator');
      expect(methods.passkeys.single.name, 'Pixel 8');
      expect(methods.passkeys.single.transports, ['internal', 'hybrid']);
      expect(methods.passkeys.single.synced, isTrue);
      expect(methods.recoveryCodes.remaining, 3);
      expect(methods.recoveryCodes.low, isTrue, reason: 'three or fewer left');
      expect(const RecoveryCodesStatus(available: true, remaining: 4, total: 10).low, isFalse);
      expect(const RecoveryCodesStatus(available: true).low, isTrue, reason: 'none made yet');
      expect(methods.google.linked, isTrue);
      expect([methods.passkeysAvailable, methods.googleAvailable], [true, false]);
    });

    test('a passkey row: synced, added, last used', () {
      final now = DateTime.parse('2026-12-23T12:00:00Z');
      expect(passkeySummary(Passkey(id: 'p1', name: 'Pixel', createdAt: '2026-12-20T06:30:00Z'), now: now), 'Added 20 Dec 2026 · not used yet');
      expect(
        passkeySummary(Passkey(id: 'p1', name: 'Pixel', createdAt: '2026-12-20T06:30:00Z', lastUsedAt: '2026-12-23T11:55:00Z', synced: true), now: now),
        'Synced · Added 20 Dec 2026 · last used 5 min ago',
      );
    });

    test('proof of the holder: the password or a passkey confirmation', () {
      expect(const PasswordProof('pw').toJson(), {'password': 'pw'});
      expect(const PasskeyProof('r1').toJson(), {'reauth_token': 'r1'});
    });

    test('a refused password reads as one; other refusals keep the server message', () {
      expect(passwordErrorMessage(const ApiError(code: 'HTTP_401', message: 'Password is incorrect', status: 401)), "That password isn't right. Try again.");
      expect(passwordErrorMessage(const ApiError(code: 'HTTP_401', message: 'The confirmation expired.', status: 401, reason: 'REAUTH_EXPIRED')), 'The confirmation expired.');
      expect(passwordErrorMessage(const ApiError(code: 'HTTP_409', message: 'Linked to another account.', status: 409, reason: 'GOOGLE_ALREADY_LINKED')), 'Linked to another account.');
    });
  });

  group('recovery codes and the Google sign-up payload', () {
    test('a recovery code as typed: capitals, a dash after five, ten at most', () {
      expect(formatRecoveryCode('abcde'), 'ABCDE');
      expect(formatRecoveryCode('abcdef'), 'ABCDE-F');
      expect(formatRecoveryCode(' 7k3mp hx9q2 '), '7K3MP-HX9Q2');
      expect(formatRecoveryCode('7K3MP-HX9Q2-EXTRA'), '7K3MP-HX9Q2');
      expect(formatRecoveryCode('7k3mp_hx9q2'), '7K3MP-HX9Q2');
    });

    test('recovery code checks: all ten characters, any case, a live sign-in', () {
      expect(recoveryCodeError('c1', '7K3MP-HX9Q2'), isNull);
      expect(recoveryCodeError('c1', '7k3mphx9q2'), isNull);
      expect(recoveryCodeError('c1', '7K3MP-HX9Q'), 'Enter all 10 characters of a recovery code.');
      expect(recoveryCodeError('', '7K3MP-HX9Q2'), 'This sign-in has expired. Go back and sign in again.');
    });

    test('the Google sign-up form: the same fields without a password, plus both tokens', () {
      final payload = googleSignupPayload(
        userSignupPayload({'first_name': 'Asha', 'last_name': 'K', 'email': 'asha@example.in', 'username': 'asha', 'password': 'not sent'}),
        googleToken: 'g1',
        emailToken: 'e1',
      );
      expect(payload.containsKey('password'), isFalse);
      expect(payload['google_signup_token'], 'g1');
      expect(payload['email_verification_token'], 'e1');
      expect(googleSignupPayload(const {}, googleToken: 'g1', emailToken: null), {'google_signup_token': 'g1'}, reason: 'Google proved the email');
      expect(payload['first_name'], 'Asha');
      expect(payload['country'], 'India');
    });

    test('the Google steps skip the password, nothing else', () {
      expect(validate(userStepOneGoogle, const {}).keys, ['first_name', 'last_name', 'email', 'phone']);
      expect(validate(ownerSchemaGoogle, const {}).keys, ['first_name', 'last_name', 'email', 'phone', 'username']);
    });
  });

  group("the phone's Credential Manager (credential_manager at its platform channel)", () {
    const channel = MethodChannel('credential_manager');
    late List<MethodCall> calls;
    late Future<Object?> Function(MethodCall call) answer;

    setUp(() {
      calls = [];
      answer = (_) async => null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'init') return {'message': 'Initialization successful', 'isGmsAvailable': true};
        return answer(call);
      });
    });
    tearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));

    test('making a passkey: the server options go over untouched, the answer comes back as WebAuthn JSON', () async {
      answer = (call) async => jsonEncode({
            'id': 'cred-1',
            'rawId': 'cred-1',
            'type': 'public-key',
            'authenticatorAttachment': 'platform',
            'response': {'clientDataJSON': 'Y2Q', 'attestationObject': 'YW8', 'transports': ['internal', 'hybrid'], 'publicKeyAlgorithm': -7},
            'clientExtensionResults': {'credProps': {'rk': true}},
          });
      final phone = CredentialManagerCredentials(android: true);
      final credential = await phone.createPasskey(Map.of(creationOptions));
      expect(calls.map((call) => call.method), ['init', 'save_public_key_credential']);
      expect(calls.first.arguments, {'prefer_immediately_available_credentials': false, 'google_client_id': null});
      final sent = jsonDecode((calls.last.arguments as Map)['requestJson'] as String) as Map;
      expect(sent, creationOptions, reason: 'exactly the API\'s options: no added nulls, nothing dropped');
      expect((sent['authenticatorSelection'] as Map).containsKey('authenticatorAttachment'), isFalse);
      expect(credential['id'], 'cred-1');
      expect(credential['type'], 'public-key');
      expect(credential['response'], {'clientDataJSON': 'Y2Q', 'attestationObject': 'YW8', 'transports': ['internal', 'hybrid']});
      expect(credential['clientExtensionResults'], {'credProps': {'rk': true}});
      expect(jsonEncode(credential).contains('null'), isFalse, reason: 'no empty fields for the API to refuse');
    });

    test('signing with a passkey: only the passkey option, the answer without attestation fields', () async {
      answer = (call) async => {
            'type': 'PublicKeyCredentials',
            'data': jsonEncode({
              'id': 'cred-1',
              'rawId': 'cred-1',
              'type': 'public-key',
              'response': {'clientDataJSON': 'Y2Q', 'authenticatorData': 'YWQ', 'signature': 'c2ln', 'userHandle': 'dXNlcg'},
              'clientExtensionResults': {},
            }),
          };
      final phone = CredentialManagerCredentials(android: true);
      final credential = await phone.getPasskey(Map.of(requestOptions));
      final call = calls.last;
      expect(call.method, 'get_password_credentials');
      expect(jsonDecode((call.arguments as Map)['passKeyOption'] as String), requestOptions);
      expect(jsonDecode((call.arguments as Map)['fetchOptions'] as String), {'passKey': true, 'googleCredential': false, 'passwordCredential': false});
      expect(credential['response'], {'clientDataJSON': 'Y2Q', 'authenticatorData': 'YWQ', 'signature': 'c2ln', 'userHandle': 'dXNlcg'});
      expect((credential['response'] as Map).containsKey('attestationObject'), isFalse);
    });

    test("Google: the button flow with the server's nonce, for the web client id; only the ID token is used", () async {
      answer = (call) async => {'id': 'x@gmail.com', 'idToken': 'header.payload.sig', 'displayName': 'Not used', 'givenName': 'Not', 'familyName': 'Used'};
      final phone = CredentialManagerCredentials(android: true);
      final token = await phone.googleIdToken(serverClientId: 'web.apps.googleusercontent.com', nonce: 'n-1');
      expect(token, 'header.payload.sig');
      expect(calls.first.arguments, {'prefer_immediately_available_credentials': false, 'google_client_id': 'web.apps.googleusercontent.com'});
      expect(calls.last.method, 'save_google_credential');
      expect(calls.last.arguments, {'useButtonFlow': true, 'nonce': 'n-1'});
      // Once started, it starts again only for another client id.
      await phone.googleIdToken(serverClientId: 'web.apps.googleusercontent.com', nonce: 'n-2');
      expect(calls.where((call) => call.method == 'init'), hasLength(1));
      await phone.getPasskey(Map.of(requestOptions)).catchError((_) => <String, dynamic>{});
      expect(calls.where((call) => call.method == 'init'), hasLength(1), reason: 'passkeys keep the Google client id');
    });

    test('a failed start is tried again next time', () async {
      var first = true;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'init') {
          if (first) {
            first = false;
            return {'message': 'nope'};
          }
          return {'message': 'Initialization successful', 'isGmsAvailable': true};
        }
        return jsonEncode(Map.of(madeCredential));
      });
      final phone = CredentialManagerCredentials(android: true);
      await expectLater(phone.createPasskey(Map.of(creationOptions)), throwsA(isA<CredentialFailed>()));
      await phone.createPasskey(Map.of(creationOptions));
      expect(calls.map((call) => call.method), ['init', 'init', 'save_public_key_credential']);
    });

    test('closing the sheet is a cancel, not an error, for every flow', () async {
      final phone = CredentialManagerCredentials(android: true);
      answer = (call) async => throw PlatformException(code: '601', message: 'Save credentials operation was cancelled');
      await expectLater(phone.createPasskey(Map.of(creationOptions)), throwsA(isA<CredentialCancelled>()));
      answer = (call) async => throw PlatformException(code: '201', message: 'Login cancelled');
      await expectLater(phone.getPasskey(Map.of(requestOptions)), throwsA(isA<CredentialCancelled>()));
      // Google's sheet closed: the package reports a failed login whose details name the cancellation.
      answer = (call) async => throw PlatformException(code: '204', message: 'Login failed activity is cancelled by the user.', details: 'androidx.credentials.exceptions.GetCredentialCancellationException: activity is cancelled by the user.');
      await expectLater(phone.googleIdToken(serverClientId: 'c', nonce: 'n'), throwsA(isA<CredentialCancelled>()));
    });

    test('no passkey on the phone, an old phone, no Play services: said in words', () async {
      final phone = CredentialManagerCredentials(android: true);
      // No passkey: the package answers "no credentials" with an empty result.
      answer = (call) async => throw PlatformException(code: '202', message: 'No credentials found');
      await expectLater(phone.getPasskey(Map.of(requestOptions)), throwsA(isA<CredentialFailed>().having((e) => e.message, 'message', 'No passkey for PrintBot was found on this phone.')));
      answer = (call) async => throw PlatformException(code: '603', message: 'Passkey is not supported on this device');
      await expectLater(phone.createPasskey(Map.of(creationOptions)), throwsA(isA<CredentialFailed>().having((e) => e.message, 'message', contains('Android 11'))));
      answer = (call) async => throw PlatformException(code: '209', message: 'Google Play Services not available');
      await expectLater(phone.googleIdToken(serverClientId: 'c', nonce: 'n'), throwsA(isA<CredentialFailed>().having((e) => e.message, 'message', contains('Google Play services'))));
    });

    test('error codes in words; "too many cancelled prompts" is not a cancel', () {
      expect(credentialError(205, 'Temporarily blocked (due to too many canceled sign-in prompts)'), isA<CredentialFailed>());
      expect((credentialError(205, '') as CredentialFailed).message, 'Too many sign-in sheets were closed. Wait a little, then try again.');
      expect((credentialError(207, '') as CredentialFailed).message, 'Add a Google account to this phone first, then try again.');
      expect((credentialError(602, '') as CredentialFailed).message, contains('may already have one'));
      expect((credentialError(204, 'Login failed: something else') as CredentialFailed).message, "That didn't work. Try again.");
      expect(credentialError(301, ''), isA<CredentialCancelled>());
    });

    test('the WebAuthn answer: empty fields dropped, type and extension results as browsers send them', () {
      expect(credentialJson({'id': 'a', 'rawId': 'a', 'response': {'clientDataJSON': 'x', 'userHandle': null, 'transports': null}, 'publicKey': null}), {
        'id': 'a',
        'rawId': 'a',
        'response': {'clientDataJSON': 'x'},
        'type': 'public-key',
        'clientExtensionResults': <String, dynamic>{},
      });
    });

    test('passkeys and Google only on Android', () {
      expect(CredentialManagerCredentials(android: false).passkeysSupported, isFalse);
      expect(CredentialManagerCredentials(android: false).googleSupported, isFalse);
      expect(CredentialManagerCredentials(android: true).passkeysSupported, isTrue);
      expect(CredentialManagerCredentials(android: true).googleSupported, isTrue);
    });
  });

  group('the session: passkey, recovery code and Google sign-ins over the API', () {
    Future<(SignInApp, FakeApi)> start() async {
      final api = FakeApi();
      final app = await SignInApp.create(api: api, phone: FakePhone(), screens: const {}, initial: '/home');
      addTearDown(app.container.dispose);
      return (app, api);
    }

    test('a passkey signs in with no second step, keeping the refresh cookie', () async {
      final (app, api) = await start();
      api.routes['POST /auth/passkeys/login'] = (body) => api.signedIn();
      final result = await app.container.read(sessionProvider.notifier).signInWithPasskey('ceremony-1', Map.of(usedCredential));
      expect(result, isA<SignedIn>());
      expect(api.last('POST /auth/passkeys/login').json, {'ceremony_id': 'ceremony-1', 'credential': usedCredential});
      expect(app.container.read(sessionProvider).status, SessionStatus.signedIn);
      expect(await app.container.read(tokenStoreProvider).readRefreshToken(), 'r1');
    });

    test('a recovery code: signed in, with the codes left', () async {
      final (app, api) = await start();
      api.routes['POST /auth/2fa/recovery'] = (body) => api.signedIn(extra: {'recovery_codes_remaining': 2});
      final result = await app.container.read(sessionProvider.notifier).verifyRecoveryCode('c1', ' 7k3mp-hx9q2 ');
      expect(api.last('POST /auth/2fa/recovery').json, {'challenge_id': 'c1', 'code': '7k3mp-hx9q2'});
      expect((result as SignedIn).recoveryCodesRemaining, 2);
    });

    test("Google's three answers: signed in, the account's second step, a sign-up to fill in", () async {
      final (app, api) = await start();
      final session = app.container.read(sessionProvider.notifier);
      api.routes['POST /auth/google'] = (body) => Reply.ok({'requires_signup': true, 'google_signup_token': 'gs-1', 'expires_in': 1800}, status: 201);
      final signup = await session.signInWithGoogle('id-token');
      expect(signup, isA<GoogleSignupRequired>().having((r) => r.token, 'token', 'gs-1').having((r) => r.expiresIn, 'expiresIn', const Duration(minutes: 30)));
      expect(signup, isA<GoogleSignupRequired>().having((r) => r.email, 'email', isNull).having((r) => r.emailVerified, 'emailVerified', isFalse));
      api.routes['POST /auth/google'] = (body) => Reply.ok({'requires_signup': true, 'google_signup_token': 'gs-1', 'expires_in': 1800, 'email': 'asha@gmail.com', 'email_verified': true}, status: 201);
      expect(await session.signInWithGoogle('id-token'), isA<GoogleSignupRequired>().having((r) => r.email, 'email', 'asha@gmail.com').having((r) => r.emailVerified, 'emailVerified', isTrue));
      expect(api.last('POST /auth/google').json, {'id_token': 'id-token'});
      expect(app.container.read(sessionProvider).status, SessionStatus.signedOut);

      api.routes['POST /auth/google'] = (body) => Reply.ok({'requires_2fa': true, 'method': 'authenticator', 'challenge_id': 'c9'});
      final challenge = await session.signInWithGoogle('id-token');
      expect(challenge, isA<TwoFactorRequired>().having((r) => r.method, 'method', 'authenticator').having((r) => r.challengeId, 'challengeId', 'c9'));

      api.routes['POST /auth/google'] = (body) => api.signedIn();
      expect(await session.signInWithGoogle('id-token'), isA<SignedIn>());
      expect(app.container.read(sessionProvider).status, SessionStatus.signedIn);
    });

    test('a Google sign-up goes to the customer or the shop route and signs the new account in', () async {
      final (app, api) = await start();
      api.routes['POST /auth/google/signup/vendor'] = (body) => api.signedIn();
      final payload = googleSignupPayload({'first_name': 'Asha', 'password': 'x'}, googleToken: 'gs-1', emailToken: 'ev-1');
      expect(await app.container.read(sessionProvider.notifier).signUpWithGoogle(shop: true, payload: payload), isA<SignedIn>());
      expect(api.last('POST /auth/google/signup/vendor').json, {'first_name': 'Asha', 'google_signup_token': 'gs-1', 'email_verification_token': 'ev-1'});
    });

    test("the API's refusals come through as its own words", () async {
      final (app, api) = await start();
      api.routes['POST /auth/google'] = (body) => Reply.fail(401, 'This Google sign-in has already been used. Try again.', code: 'GOOGLE_NONCE');
      await expectLater(
        app.container.read(sessionProvider.notifier).signInWithGoogle('id-token'),
        throwsA(isA<ApiError>().having((e) => e.reason, 'reason', 'GOOGLE_NONCE').having((e) => e.message, 'message', 'This Google sign-in has already been used. Try again.')),
      );
    });
  });

  group('the methods API', () {
    test('signed-in calls, paths and bodies', () async {
      final api = FakeApi();
      final app = await SignInApp.create(api: api, phone: FakePhone(), screens: const {}, initial: '/home', signIn: true);
      addTearDown(app.container.dispose);
      final methods = app.container.read(methodsApiProvider);
      api.routes['POST /auth/passkeys/registration/options'] = (body) => Reply.ok({'ceremony_id': 'r1', 'public_key': creationOptions});
      api.routes['POST /auth/passkeys/registration'] = (body) => Reply.ok({'passkey': {'id': 'p1', 'name': body['name']}}, status: 201);
      api.routes['PATCH /auth/passkeys/p%201'] = (body) => Reply.ok({'passkey': {'id': 'p 1', 'name': body['name']}});
      api.routes['DELETE /auth/passkeys/p1'] = (body) => Reply.ok({'removed': true, 'id': 'p1'});
      api.routes['POST /auth/recovery-codes'] = (body) => Reply.ok({'codes': ['AAAAA-BBBBB'], 'remaining': 10, 'total': 10, 'created_at': '2026-12-23T10:00:00Z'}, status: 201);
      api.routes['POST /auth/google/link'] = (body) => Reply.ok({'linked': true, 'linked_at': '2026-12-23T10:00:00Z', 'last_used_at': null}, status: 201);
      api.routes['DELETE /auth/google/link'] = (body) => Reply.ok({'linked': false, 'linked_at': null, 'last_used_at': null});

      final ceremony = await methods.registrationOptions(const PasswordProof('pw'));
      expect(ceremony.ceremonyId, 'r1');
      expect(ceremony.publicKey, creationOptions);
      expect((await methods.register('r1', 'Pixel 8', Map.of(madeCredential))).name, 'Pixel 8');
      expect(api.last('POST /auth/passkeys/registration').json, {'ceremony_id': 'r1', 'name': 'Pixel 8', 'credential': madeCredential});
      expect((await methods.rename('p 1', 'Work phone')).name, 'Work phone');
      await methods.remove('p1', const PasskeyProof('re-1'));
      expect(api.last('DELETE /auth/passkeys/p1').json, {'reauth_token': 're-1'});
      final made = await methods.makeRecoveryCodes('pw');
      expect(made.codes, ['AAAAA-BBBBB']);
      expect(made.status.available, isTrue);
      expect((await methods.linkGoogle('tok', 'pw')).linked, isTrue);
      expect(api.last('POST /auth/google/link').json, {'id_token': 'tok', 'password': 'pw'});
      expect((await methods.unlinkGoogle('pw')).linked, isFalse);
      expect(api.last('DELETE /auth/google/link').json, {'password': 'pw'});
      for (final request in api.seen.where((r) => r.path.startsWith('/auth/') && r.path != '/auth/login')) {
        expect(request.method, isNot('GET'), reason: 'only the routes above were called');
      }
    });

    test('an older server: no config means nothing extra, no methods means the old rows', () async {
      final api = FakeApi();
      final app = await SignInApp.create(api: api, phone: FakePhone(), screens: const {}, initial: '/home', signIn: true);
      addTearDown(app.container.dispose);
      final config = await app.container.read(signInMethodsConfigProvider.future);
      expect([config.passkeys, config.google], [false, false]);
      expect(await app.container.read(signInMethodsProvider.future), isNull);
    });

    test('a ceremony without its options is refused before Credential Manager sees it', () {
      expect(() => Ceremony.fromJson({'ceremony_id': 'c'}), throwsA(isA<ApiError>()));
    });
  });
}
