import 'package:dio/dio.dart' show HttpClientAdapter;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/api_client.dart';
import '../api/api_error.dart';
import '../api/json.dart';
import 'biometrics.dart';
import 'jwt.dart';
import 'token_store.dart';

/// `locked`: a stored session that waits for biometric unlock (expoPrintbotApp auth store `isLocked`); the app shows the
/// unlock screen and nothing else until it is passed.
enum SessionStatus { restoring, locked, signedOut, signedIn }

class SessionState {
  const SessionState({required this.status, this.accessToken, this.role, this.user = const {}});

  const SessionState.restoring() : this(status: SessionStatus.restoring);
  const SessionState.signedOut() : this(status: SessionStatus.signedOut);
  SessionState.locked(String? firstName) : this(status: SessionStatus.locked, user: {'first_name': ?firstName});

  final SessionStatus status;
  final String? accessToken;
  final Role? role;

  /// `GET /users/me`: name, email, phone, and `vendor` for shop accounts.
  final Json user;

  String get firstName => asString(user['first_name']) ?? '';
  Json get vendor => asJson(user['vendor']);
  String? get userId => asString(user['id']) ?? JwtClaims.tryParse(accessToken)?.subject;

  SessionState copyWith({SessionStatus? status, String? accessToken, Role? role, Json? user}) => SessionState(
        status: status ?? this.status,
        accessToken: accessToken ?? this.accessToken,
        role: role ?? this.role,
        user: user ?? this.user,
      );
}

/// Sign-in either signs in or asks for the two-step code.
sealed class SignInResult {
  const SignInResult();
}

class SignedIn extends SignInResult {
  const SignedIn({this.recoveryCodesRemaining});

  /// After a recovery-code sign-in: how many of the account's codes are left.
  final int? recoveryCodesRemaining;
}

/// Google proved who this is, but no PrintBot account has that Google account: the person fills in the normal sign-up
/// form (nothing comes from Google) and sends it with [token] (valid [expiresIn], 30 minutes).
class GoogleSignupRequired extends SignInResult {
  const GoogleSignupRequired({required this.token, required this.expiresIn});
  final String token;
  final Duration expiresIn;
}

class TwoFactorRequired extends SignInResult {
  const TwoFactorRequired({required this.challengeId, required this.method, this.emailHint});
  final String challengeId;

  /// `email_totp` (a code sent by mail), `authenticator` (an app), or `email_verification`: an account from before
  /// email verification confirming its address once (a code sent there; then its authenticator, if it has one).
  final String method;

  /// "co…@gmail.com": where an email_verification code went.
  final String? emailHint;
}

final tokenStoreProvider = Provider<TokenStore>((ref) => TokenStore());

/// Tests replace the HTTP layer here; the app leaves it null (Dio's own).
final httpAdapterProvider = Provider<HttpClientAdapter?>((ref) => null);

final sessionProvider = NotifierProvider<SessionController, SessionState>(SessionController.new);

/// The one API client. The session controller owns it (it is the client's [SessionHooks]), so the two providers don't
/// depend on each other: Riverpod refuses such a cycle at run time.
final apiClientProvider = Provider<ApiClient>(
  (ref) => ref.watch(sessionProvider.notifier).client,
);

class SessionController extends Notifier<SessionState> implements SessionHooks {
  @override
  SessionState build() {
    Future.microtask(restore);
    return const SessionState.restoring();
  }

  late final ApiClient client = ApiClient(tokens: ref.read(tokenStoreProvider), session: this, adapter: ref.read(httpAdapterProvider));
  ApiClient get _api => client;

  // ---- SessionHooks (called by the API client) ----
  @override
  String? get accessToken => state.accessToken;

  @override
  void onAccessToken(String token) {
    state = state.copyWith(accessToken: token, role: JwtClaims.tryParse(token)?.role);
  }

  @override
  void onSessionExpired() {
    state = const SessionState.signedOut();
  }

  /// At startup: the stored refresh cookie gets a new access token, then the profile. No cookie or a refused one means
  /// signed out; being offline also lands on sign-in, but keeps the cookie for the next try. With biometric unlock on,
  /// the session stays locked until it is passed (`unlock`).
  Future<void> restore() async {
    final refresh = await ref.read(tokenStoreProvider).readRefreshToken();
    if (refresh == null || refresh.isEmpty) {
      state = const SessionState.signedOut();
      return;
    }
    final biometrics = ref.read(biometricsProvider);
    if (biometrics.enabled) {
      state = SessionState.locked(biometrics.lockedName);
      return;
    }
    await _refreshStored();
  }

  Future<void> _refreshStored() async {
    try {
      await _api.refreshSession();
      await _loadProfile();
    } on ApiError {
      state = const SessionState.signedOut();
    }
  }

  Future<SignInResult> signIn(String usernameOrEmail, String password) async {
    final data = asJson(await _api.post('/auth/login', {'username': usernameOrEmail.trim(), 'password': password}));
    return _afterLogin(data);
  }

  Future<SignInResult> verifyTwoFactor(String challengeId, String code) async {
    final data = asJson(await _api.post('/auth/2fa/verify', {'challenge_id': challengeId, 'code': code.trim()}));
    return _afterLogin(data);
  }

  /// A passkey's answer to `POST /auth/passkeys/login/options` (docs/sign-in-methods.md): signs in, no second step.
  Future<SignInResult> signInWithPasskey(String ceremonyId, Json credential) async {
    final data = asJson(await _api.post('/auth/passkeys/login', {'ceremony_id': ceremonyId, 'credential': credential}));
    return _afterLogin(data);
  }

  /// The authenticator step with one of the account's recovery codes instead of the app's code.
  Future<SignInResult> verifyRecoveryCode(String challengeId, String code) async {
    final data = asJson(await _api.post('/auth/2fa/recovery', {'challenge_id': challengeId, 'code': code.trim()}));
    return _afterLogin(data);
  }

  /// A Google ID token made for this server's nonce: signed in, the account's second step, or a sign-up to fill in.
  Future<SignInResult> signInWithGoogle(String idToken) async {
    final data = asJson(await _api.post('/auth/google', {'id_token': idToken}));
    if (data['requires_signup'] == true) {
      final token = asString(data['google_signup_token']);
      if (token == null || token.isEmpty) throw const ApiError(code: 'UNKNOWN', message: "Couldn't sign you up with Google. Please try again.");
      return GoogleSignupRequired(token: token, expiresIn: Duration(seconds: asInt(data['expires_in']) ?? 1800));
    }
    return _afterLogin(data);
  }

  /// The sign-up form of a Google sign-up (`POST /auth/google/signup/user|vendor`): every field the person typed, no
  /// password, the Google sign-up token and the email's verification token. Signs the new account in.
  Future<SignInResult> signUpWithGoogle({required bool shop, required Map<String, Object> payload}) async {
    final data = asJson(await _api.post('/auth/google/signup/${shop ? 'vendor' : 'user'}', payload));
    return _afterLogin(data);
  }

  Future<SignInResult> _afterLogin(Json data) async {
    if (data['requires_2fa'] == true && data['challenge_id'] is String) {
      return TwoFactorRequired(
        challengeId: data['challenge_id'] as String,
        method: asString(data['method']) ?? asString(data['two_factor_method']) ?? 'email',
        emailHint: asString(data['email_hint']),
      );
    }
    final token = asString(data['access_token']);
    if (token == null) throw const ApiError(code: 'UNKNOWN', message: "Couldn't sign you in. Please try again.");
    onAccessToken(token);
    final me = asJson(await _api.get('/users/me'));
    // The biometric offer comes before the account's home opens (the Expo app keeps the sign-in screen up meanwhile).
    await ref.read(biometricsProvider.notifier).afterSignIn(account: asString(me['id']) ?? JwtClaims.tryParse(token)?.subject, firstName: asString(me['first_name']) ?? '');
    state = state.copyWith(status: SessionStatus.signedIn, user: me);
    return SignedIn(recoveryCodesRemaining: asInt(data['recovery_codes_remaining']));
  }

  Future<void> _loadProfile() async {
    final me = asJson(await _api.get('/users/me'));
    state = state.copyWith(status: SessionStatus.signedIn, user: me);
  }

  Future<void> refreshProfile() => _loadProfile();

  /// Updates the signed-in shop's profile here right away (the Open/Closed switch), before the server's copy reloads.
  void patchVendor(Json changes) {
    if (state.status != SessionStatus.signedIn) return;
    state = state.copyWith(user: {...state.user, 'vendor': {...state.vendor, ...changes}});
  }

  /// Biometric unlock (expoPrintbotApp `unlockWithBiometrics`): on success the refresh cookie is exchanged for a fresh
  /// access token. Returns null when unlocked, or the message to show; a refused refresh clears the session.
  Future<String?> unlock() async {
    if (state.status != SessionStatus.locked) return null;
    final ok = await ref.read(biometricsProvider.notifier).authenticate('Unlock PrintBot', cancelLabel: 'Use password');
    if (!ok) return '';
    try {
      await _api.refreshSession();
      await _loadProfile();
      return null;
    } on ApiError catch (error) {
      // A refused refresh (or one the client already ended) means the stored session is gone.
      if (error.status == 401 || error.status == 403 || state.status == SessionStatus.signedOut) {
        await clearLocal();
        return 'Your session has expired. Please sign in with your password.';
      }
      return error.message;
    }
  }

  /// "Sign in with password instead" (expoPrintbotApp `clearSession`): forgets the stored session on this phone.
  Future<void> clearLocal() async {
    await ref.read(tokenStoreProvider).clear();
    state = const SessionState.signedOut();
  }

  /// Ends the session on the server (best effort) and here.
  Future<void> signOut() async {
    try {
      await _api.ensureFreshAccessToken();
      await _api.post('/auth/logout');
    } on ApiError {
      // Signed out here anyway; the refresh token is cleared below.
    }
    await ref.read(tokenStoreProvider).clear();
    state = const SessionState.signedOut();
  }
}
