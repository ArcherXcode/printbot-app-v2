import 'dart:io' show Platform;

import 'package:credential_manager/credential_manager.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/json.dart';

/// What the phone does for passkeys and Google sign-in: Android's Credential Manager, through the `credential_manager`
/// package (pub.dev). Behind this interface so tests (and nothing else) can stand in for the phone.
///
/// The API hands WebAuthn options over as JSON (`public_key`) and wants the authenticator's answer as JSON
/// (docs/sign-in-methods.md): the options go to Credential Manager exactly as the server sent them
/// ([ServerCreationOptions], [ServerRequestOptions]), and the answer comes back as the WebAuthn JSON without empty
/// fields ([credentialJson]).
abstract interface class PlatformCredentials {
  /// This phone can make and use passkeys (Android; Credential Manager decides the rest and says so).
  bool get passkeysSupported;

  /// This phone can get Google ID tokens here (Android's Credential Manager; iOS isn't set up for it yet).
  bool get googleSupported;

  /// Makes a passkey with the server's creation options; the `credential` for `POST /auth/passkeys/registration`.
  Future<Json> createPasskey(Json publicKey);

  /// Signs the server's challenge with a passkey the person picks; the `credential` for the sign-in or confirmation.
  Future<Json> getPasskey(Json publicKey);

  /// A Google ID token for [serverClientId] (the web client id from `GET /auth/methods/config`) carrying [nonce]
  /// (from `POST /auth/google/nonce`), after the person picks an account in Google's sheet.
  Future<String> googleIdToken({required String serverClientId, required String nonce});
}

/// The person closed the sheet: nothing to show.
class CredentialCancelled implements Exception {
  const CredentialCancelled();
  @override
  String toString() => 'CredentialCancelled';
}

/// Credential Manager couldn't do it; [message] is for people.
class CredentialFailed implements Exception {
  const CredentialFailed(this.message);
  final String message;
  @override
  String toString() => 'CredentialFailed($message)';
}

final platformCredentialsProvider = Provider<PlatformCredentials>((ref) => CredentialManagerCredentials());

/// [PlatformCredentials] on Android's Credential Manager.
class CredentialManagerCredentials implements PlatformCredentials {
  CredentialManagerCredentials({CredentialManager? manager, @visibleForTesting bool? android})
      : _manager = manager ?? CredentialManager(),
        _android = android ?? (!kIsWeb && Platform.isAndroid);

  final CredentialManager _manager;
  final bool _android;
  Future<void>? _ready;
  String? _readyFor;

  @override
  bool get passkeysSupported => _android;

  @override
  bool get googleSupported => _android;

  /// `init` once, and again when Google's client id becomes known (it is the server client id of every Google request).
  /// `preferImmediatelyAvailableCredentials: false`: a person without a passkey on this phone still gets the sheet
  /// (a passkey on another device, by QR code) rather than a silent failure.
  Future<void> _init([String? googleClientId]) {
    if (_ready != null && (googleClientId == null || googleClientId == _readyFor)) return _ready!;
    _readyFor = googleClientId ?? _readyFor;
    final ready = _manager.init(preferImmediatelyAvailableCredentials: false, googleClientId: _readyFor);
    // A failed start is tried again next time.
    _ready = ready.catchError((Object error) {
      _ready = null;
      throw error;
    });
    return _ready!;
  }

  @override
  Future<Json> createPasskey(Json publicKey) => _guard(() async {
        await _init();
        final credential = await _manager.savePasskeyCredentials(request: ServerCreationOptions(publicKey));
        return credentialJson(credential.toJson());
      });

  @override
  Future<Json> getPasskey(Json publicKey) => _guard(() async {
        await _init();
        final result = await _manager.getCredentials(passKeyOption: ServerRequestOptions(publicKey), fetchOptions: FetchOptionsAndroid(passKey: true));
        final credential = result.publicKeyCredential;
        if (credential == null) throw const CredentialFailed('No passkey for PrintBot was found on this phone.');
        return credentialJson(credential.toJson());
      });

  @override
  Future<String> googleIdToken({required String serverClientId, required String nonce}) => _guard(() async {
        await _init(serverClientId);
        // The "Sign in with Google" button flow: every Google account on the phone, and adding one.
        final credential = await _manager.saveGoogleCredential(useButtonFlow: true, nonce: nonce);
        final token = credential?.idToken;
        if (token == null || token.isEmpty) throw const CredentialFailed("Google didn't sign you in. Try again.");
        return token;
      });

  static Future<T> _guard<T>(Future<T> Function() run) async {
    try {
      return await run();
    } on CredentialException catch (error) {
      throw credentialError(error.code, '${error.details ?? ''} ${error.message}');
    } on CredentialFailed {
      rethrow;
    } catch (error) {
      if (error is CredentialCancelled) rethrow;
      throw const CredentialFailed("That didn't work. Try again.");
    }
  }
}

/// `credential_manager`'s error codes (its CredentialManagerExceptions.kt) in words people understand; a cancelled
/// sheet is [CredentialCancelled] (Google's sign-in reports it as a failed login whose details name the cancellation).
@visibleForTesting
Exception credentialError(int code, String details) {
  final cancelledLogin = code == 204 && RegExp(r'CancellationException|cancelled by the user', caseSensitive: false).hasMatch(details);
  if (code == 201 || code == 301 || code == 601 || cancelledLogin) return const CredentialCancelled();
  return CredentialFailed(switch (code) {
    202 => 'No passkey for PrintBot was found on this phone.',
    205 => 'Too many sign-in sheets were closed. Wait a little, then try again.',
    207 => 'Add a Google account to this phone first, then try again.',
    209 => "Google sign-in needs Google Play services, which this phone doesn't have.",
    603 => "This phone can't make passkeys. It needs Android 11 or later.",
    602 || 401 => "The passkey couldn't be made. This phone may already have one for your account.",
    _ => "That didn't work. Try again.",
  });
}

/// The authenticator's answer as the WebAuthn JSON the API takes: without the empty fields the package's model adds
/// (an assertion has no `attestationObject`, for instance), and with `clientExtensionResults` as browsers send it.
@visibleForTesting
Json credentialJson(Map<String, dynamic> raw) {
  Object? clean(Object? value) {
    if (value is Map) {
      return <String, dynamic>{
        for (final entry in value.entries)
          if (entry.value != null) '${entry.key}': clean(entry.value),
      };
    }
    if (value is List) return [for (final item in value) if (item != null) clean(item)];
    return value;
  }

  final json = clean(raw)! as Json;
  json.putIfAbsent('type', () => 'public-key');
  json.putIfAbsent('clientExtensionResults', () => <String, dynamic>{});
  return json;
}

/// Creation options handed to Credential Manager exactly as the API sent them: the package's own model would drop
/// fields and add empty ones (an `authenticatorAttachment` of null, which Android reads as the word "null").
class ServerCreationOptions implements CredentialCreationOptions {
  ServerCreationOptions(this.json) : _parsed = CredentialCreationOptions.fromJson(json);
  final Json json;
  final CredentialCreationOptions _parsed;

  @override
  Map<String, dynamic> toJson() => json;
  @override
  String get challenge => _parsed.challenge;
  @override
  Rp get rp => _parsed.rp;
  @override
  User get user => _parsed.user;
  @override
  List<PublicKeyCredentialParameters> get pubKeyCredParams => _parsed.pubKeyCredParams;
  @override
  int get timeout => _parsed.timeout;
  @override
  String get attestation => _parsed.attestation;
  @override
  List<ExcludeCredential> get excludeCredentials => _parsed.excludeCredentials;
  @override
  AuthenticatorSelectionCriteria get authenticatorSelection => _parsed.authenticatorSelection;
}

/// Request options handed over as the API sent them (see [ServerCreationOptions]).
class ServerRequestOptions implements CredentialLoginOptions {
  ServerRequestOptions(this.json) : _parsed = CredentialLoginOptions.fromJson(json);
  final Json json;
  final CredentialLoginOptions _parsed;

  @override
  Map<String, dynamic> toJson() => json;
  @override
  String get challenge => _parsed.challenge;
  @override
  String get rpId => _parsed.rpId;
  @override
  String get userVerification => _parsed.userVerification;
  @override
  int get timeout => _parsed.timeout;
  @override
  bool get conditionalUI => _parsed.conditionalUI;
  @override
  List<AllowCredential> get allowCredentials => _parsed.allowCredentials;
}
