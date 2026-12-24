import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';
import '../../core/api/api_error.dart';
import '../../core/api/json.dart';
import '../../core/auth/session.dart';

/// Passkeys, recovery codes and Google sign-in (nestPrintbotBackend docs/sign-in-methods.md, the API contract written
/// for this app; reactPrintbotDashboard src/modules/auth/methods/api.ts is the web app's side). The sign-ins themselves
/// go through [SessionController] (`signInWithPasskey`, `signInWithGoogle`, …), which keeps the session; this is
/// everything around them. Signed-in `/auth/*` calls refresh the access token first: a 401 from them can mean "wrong
/// password" and isn't retried.

/// `GET /auth/methods/config`: which methods this server offers. Off when the server doesn't have them (an older API
/// answers 404), so the buttons stay hidden.
class SignInMethodsConfig {
  const SignInMethodsConfig({this.passkeys = false, this.rpId, this.google = false, this.googleClientId, this.mockIssuer});

  static const off = SignInMethodsConfig();

  factory SignInMethodsConfig.fromJson(Json json) {
    final passkeys = asJson(json['passkeys']);
    final google = asJson(json['google']);
    final clientId = asString(google['client_id']);
    return SignInMethodsConfig(
      passkeys: asBool(passkeys['enabled']) ?? false,
      rpId: asString(passkeys['rp_id']),
      // Google needs the client id it signs tokens for: without one there is nothing to ask for.
      google: (asBool(google['enabled']) ?? false) && clientId != null && clientId.isNotEmpty,
      googleClientId: clientId,
      mockIssuer: asString(google['mock_issuer']),
    );
  }

  final bool passkeys, google;
  final String? rpId, googleClientId;

  /// Local development only (the API refuses one in production): the stand-in Google issuer
  /// (nestPrintbotBackend tests/flow/google-mock.mjs). Only debug builds of the app ever use it.
  final String? mockIssuer;
}

/// One of the account's passkeys.
class Passkey {
  const Passkey({required this.id, required this.name, this.createdAt, this.lastUsedAt, this.transports = const [], this.synced = false});

  factory Passkey.fromJson(Json json) => Passkey(
        id: asString(json['id']) ?? '',
        name: asString(json['name']) ?? 'Passkey',
        createdAt: asString(json['created_at']),
        lastUsedAt: asString(json['last_used_at']),
        transports: _list(json['transports']).whereType<String>().toList(),
        synced: asBool(json['synced']) ?? false,
      );

  final String id, name;
  final String? createdAt, lastUsedAt;
  final List<String> transports;

  /// Backed up to the person's password manager (works on their other devices).
  final bool synced;
}

/// Recovery codes of an account with an authenticator app: how many of the last set are left.
class RecoveryCodesStatus {
  const RecoveryCodesStatus({this.available = false, this.remaining = 0, this.total = 0, this.createdAt});

  factory RecoveryCodesStatus.fromJson(Json json) => RecoveryCodesStatus(
        available: asBool(json['available']) ?? false,
        remaining: asInt(json['remaining']) ?? 0,
        total: asInt(json['total']) ?? 0,
        createdAt: asString(json['created_at']),
      );

  /// The account has an authenticator app (recovery codes only replace its codes).
  final bool available;
  final int remaining, total;
  final String? createdAt;

  /// None made yet, or three or fewer left.
  bool get low => total == 0 || remaining <= 3;
}

/// The account's Google link.
class GoogleLink {
  const GoogleLink({this.linked = false, this.linkedAt, this.lastUsedAt});

  factory GoogleLink.fromJson(Json json) =>
      GoogleLink(linked: asBool(json['linked']) ?? false, linkedAt: asString(json['linked_at']), lastUsedAt: asString(json['last_used_at']));

  final bool linked;
  final String? linkedAt, lastUsedAt;
}

/// `GET /auth/methods`: everything Sign-in and security shows.
class SignInMethods {
  const SignInMethods({
    this.twoFactorMethod = 'off',
    this.passkeys = const [],
    this.recoveryCodes = const RecoveryCodesStatus(),
    this.google = const GoogleLink(),
    this.passkeysAvailable = false,
    this.googleAvailable = false,
  });

  factory SignInMethods.fromJson(Json json) {
    final available = asJson(json['available']);
    return SignInMethods(
      twoFactorMethod: asString(json['two_factor_method']) ?? 'off',
      passkeys: asJsonList(json['passkeys']).map(Passkey.fromJson).toList(),
      recoveryCodes: RecoveryCodesStatus.fromJson(asJson(json['recovery_codes'])),
      google: GoogleLink.fromJson(asJson(json['google'])),
      passkeysAvailable: asBool(available['passkeys']) ?? false,
      googleAvailable: asBool(available['google']) ?? false,
    );
  }

  /// `off`, `email_totp` or `authenticator`.
  final String twoFactorMethod;
  final List<Passkey> passkeys;
  final RecoveryCodesStatus recoveryCodes;
  final GoogleLink google;

  /// The server offers them (its route group is on and the method configured).
  final bool passkeysAvailable, googleAvailable;
}

/// A WebAuthn ceremony's options: [publicKey] goes to Credential Manager, [ceremonyId] back with its answer.
class Ceremony {
  const Ceremony({required this.ceremonyId, required this.publicKey});

  factory Ceremony.fromJson(Json json) {
    final id = asString(json['ceremony_id']);
    final publicKey = json['public_key'];
    if (id == null || publicKey is! Map) throw const ApiError(code: 'UNKNOWN', message: "The passkey couldn't start. Please try again.");
    return Ceremony(ceremonyId: id, publicKey: asJson(publicKey));
  }

  final String ceremonyId;
  final Json publicKey;
}

/// Proof it's the account holder before adding or removing a passkey: the password, or a token from confirming with
/// one of the account's passkeys (valid 5 minutes, once).
sealed class HolderProof {
  const HolderProof();
  Json toJson();
}

class PasswordProof extends HolderProof {
  const PasswordProof(this.password);
  final String password;

  @override
  Json toJson() => {'password': password};
}

class PasskeyProof extends HolderProof {
  const PasskeyProof(this.reauthToken);
  final String reauthToken;

  @override
  Json toJson() => {'reauth_token': reauthToken};
}

/// Freshly made recovery codes (shown once) and the new count.
class NewRecoveryCodes {
  const NewRecoveryCodes({required this.codes, required this.status});
  final List<String> codes;
  final RecoveryCodesStatus status;
}

class MethodsApi {
  const MethodsApi(this._client);
  final ApiClient _client;

  Future<Json> _signedIn(Future<dynamic> Function() call) async {
    await _client.ensureFreshAccessToken();
    return asJson(await call());
  }

  /// `GET /auth/methods/config` (public).
  Future<SignInMethodsConfig> config() async => SignInMethodsConfig.fromJson(asJson(await _client.get('/auth/methods/config')));

  /// `POST /auth/passkeys/login/options` (public): options without `allowCredentials` (any of this site's passkeys).
  Future<Ceremony> passkeyLoginOptions() async => Ceremony.fromJson(asJson(await _client.post('/auth/passkeys/login/options')));

  /// `POST /auth/google/nonce` (public): the nonce Google must put in the ID token (10 minutes, once).
  Future<String> googleNonce() async {
    final nonce = asString(asJson(await _client.post('/auth/google/nonce'))['nonce']);
    if (nonce == null || nonce.isEmpty) throw const ApiError(code: 'UNKNOWN', message: "Google sign-in couldn't start. Please try again.");
    return nonce;
  }

  /// `GET /auth/methods`.
  Future<SignInMethods> methods() async => SignInMethods.fromJson(await _signedIn(() => _client.get('/auth/methods')));

  /// `POST /auth/passkeys/reauth/options`: a ceremony over the account's own passkeys.
  Future<Ceremony> reauthOptions() async => Ceremony.fromJson(await _signedIn(() => _client.post('/auth/passkeys/reauth/options')));

  /// `POST /auth/passkeys/reauth`: the passkey's answer → a short-lived proof instead of the password.
  Future<PasskeyProof> reauth(String ceremonyId, Json credential) async {
    final data = await _signedIn(() => _client.post('/auth/passkeys/reauth', {'ceremony_id': ceremonyId, 'credential': credential}));
    final token = asString(data['reauth_token']);
    if (token == null) throw const ApiError(code: 'UNKNOWN', message: "The passkey didn't work. Try again.");
    return PasskeyProof(token);
  }

  /// `POST /auth/passkeys/registration/options` with the password or a passkey proof.
  Future<Ceremony> registrationOptions(HolderProof proof) async =>
      Ceremony.fromJson(await _signedIn(() => _client.post('/auth/passkeys/registration/options', proof.toJson())));

  /// `POST /auth/passkeys/registration`.
  Future<Passkey> register(String ceremonyId, String name, Json credential) async {
    final data = await _signedIn(() => _client.post('/auth/passkeys/registration', {'ceremony_id': ceremonyId, 'name': name, 'credential': credential}));
    return Passkey.fromJson(asJson(data['passkey']));
  }

  /// `PATCH /auth/passkeys/:id`.
  Future<Passkey> rename(String id, String name) async {
    final data = await _signedIn(() => _client.patch('/auth/passkeys/${Uri.encodeComponent(id)}', {'name': name}));
    return Passkey.fromJson(asJson(data['passkey']));
  }

  /// `DELETE /auth/passkeys/:id` with the password or a passkey proof.
  Future<void> remove(String id, HolderProof proof) => _signedIn(() => _client.delete('/auth/passkeys/${Uri.encodeComponent(id)}', proof.toJson()));

  /// `POST /auth/recovery-codes`: ten new codes (the old ones stop working), shown this once.
  Future<NewRecoveryCodes> makeRecoveryCodes(String password) async {
    final data = await _signedIn(() => _client.post('/auth/recovery-codes', {'password': password}));
    return NewRecoveryCodes(codes: _list(data['codes']).whereType<String>().toList(), status: RecoveryCodesStatus.fromJson({...data, 'available': true}));
  }

  /// `POST /auth/google/link`: links the Google account the token is for (password checked).
  Future<GoogleLink> linkGoogle(String idToken, String password) async =>
      GoogleLink.fromJson(await _signedIn(() => _client.post('/auth/google/link', {'id_token': idToken, 'password': password})));

  /// `DELETE /auth/google/link` (password checked).
  Future<GoogleLink> unlinkGoogle(String password) async => GoogleLink.fromJson(await _signedIn(() => _client.delete('/auth/google/link', {'password': password})));
}

final methodsApiProvider = Provider<MethodsApi>((ref) => MethodsApi(ref.watch(apiClientProvider)));

/// Asked once per start (the contract's rule); a server without the routes, or one that can't be reached, means
/// "nothing extra" and the sign-in screen shows only the password (the next start asks again).
final signInMethodsConfigProvider = FutureProvider<SignInMethodsConfig>((ref) async {
  try {
    return await ref.watch(methodsApiProvider).config();
  } on ApiError {
    return SignInMethodsConfig.off;
  }
});

/// The signed-in account's methods (Account → Sign-in and security). Null when the server has no such routes (an older
/// API): then only the password, two-step and sign-out rows show.
final signInMethodsProvider = FutureProvider.autoDispose<SignInMethods?>((ref) async {
  try {
    return await ref.watch(methodsApiProvider).methods();
  } on ApiError catch (error) {
    if (error.status == 404) return null;
    rethrow;
  }
});

/// "Password is incorrect" is a 401 without a code of its own (an ended session has [ApiError.sessionExpired]).
bool isWrongPassword(ApiError error) => error.status == 401 && error.reason == null && !identical(error, ApiError.sessionExpired);

/// The message for a refused password in the sheets that check it ("Password is incorrect" comes as a 401).
String passwordErrorMessage(ApiError error) => isWrongPassword(error) ? "That password isn't right. Try again." : error.message;

List<Object?> _list(Object? value) => value is List ? value : const [];
