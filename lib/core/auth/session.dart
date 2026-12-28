import 'dart:async';

import 'package:dio/dio.dart' show HttpClientAdapter;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/api_client.dart';
import '../api/api_error.dart';
import '../api/json.dart';
import '../offline/cache_policy.dart';
import '../offline/network_status.dart';
import '../offline/offline_store.dart';
import 'biometrics.dart';
import 'jwt.dart';
import 'token_store.dart';

/// `locked`: a stored session that waits for biometric unlock (expoPrintbotApp auth store `isLocked`); the app shows the
/// unlock screen and nothing else until it is passed.
enum SessionStatus { restoring, locked, signedOut, signedIn }

class SessionState {
  const SessionState({required this.status, this.accessToken, this.role, this.user = const {}, this.offline = false});

  const SessionState.restoring() : this(status: SessionStatus.restoring);
  const SessionState.signedOut() : this(status: SessionStatus.signedOut);
  SessionState.locked(String? firstName) : this(status: SessionStatus.locked, user: {'first_name': ?firstName});

  final SessionStatus status;
  final String? accessToken;
  final Role? role;

  /// `GET /users/me`: name, email, phone, and `vendor` for shop accounts.
  final Json user;

  /// Signed in from this phone's saved copy because PrintBot couldn't be reached when the app opened (docs/offline.md):
  /// no access token yet and [user] is the saved profile. Both come as soon as the connection is back.
  final bool offline;

  String get firstName => asString(user['first_name']) ?? '';
  Json get vendor => asJson(user['vendor']);
  String? get userId => asString(user['id']) ?? JwtClaims.tryParse(accessToken)?.subject;

  SessionState copyWith({SessionStatus? status, String? accessToken, Role? role, Json? user, bool? offline}) => SessionState(
        status: status ?? this.status,
        accessToken: accessToken ?? this.accessToken,
        role: role ?? this.role,
        user: user ?? this.user,
        offline: offline ?? this.offline,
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

/// [ApiError.reason] when a Google sign-up made the account but the connection dropped before it was signed in.
const accountCreated = 'ACCOUNT_CREATED';

/// Google proved who this is, but no PrintBot account has that Google account: the person fills in the normal sign-up
/// form and sends it with [token] (valid [expiresIn], 30 minutes). [email] is the Google account's address; with
/// [emailVerified] Google vouches for it, so it's neither asked for nor proven with a code.
class GoogleSignupRequired extends SignInResult {
  const GoogleSignupRequired({required this.token, required this.expiresIn, this.email, this.emailVerified = false});
  final String token;
  final String? email;
  final bool emailVerified;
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

/// The hello after someone signs in here themselves (not when a stored session opens with the app). SignInGreeting
/// sets [greet]; its future ends once the greeting covers the sign-in page, and only then does the home page open
/// underneath, so it never flashes by first.
final signInMomentProvider = Provider<SignInMoment>((ref) => SignInMoment());

class SignInMoment {
  Future<void> Function(String firstName)? greet;
}

final sessionProvider = NotifierProvider<SessionController, SessionState>(SessionController.new);

/// The one API client. The session controller owns it (it is the client's [SessionHooks]), so the two providers don't
/// depend on each other: Riverpod refuses such a cycle at run time.
final apiClientProvider = Provider<ApiClient>(
  (ref) => ref.watch(sessionProvider.notifier).client,
);

class SessionController extends Notifier<SessionState> implements SessionHooks {
  @override
  SessionState build() {
    // Signed in from the saved copy: the real session (token, fresh profile) as soon as PrintBot answers again.
    ref.listen(networkStatusProvider.select((network) => network.online), (was, online) {
      if (was != false || !online) return;
      if (state.offline && state.status == SessionStatus.signedIn) unawaited(_reconnect());
      // Opened with no connection and nothing saved to show: signed in as soon as PrintBot answers.
      if (_waiting && state.status == SessionStatus.signedOut) unawaited(restore());
    });
    Future.microtask(restore);
    return const SessionState.restoring();
  }

  late final ApiClient client = ApiClient(
    tokens: ref.read(tokenStoreProvider),
    session: this,
    adapter: ref.read(httpAdapterProvider),
    onReachability: (reachable) => ref.read(networkStatusProvider.notifier).report(reachable),
    awaitingToken: () => state.offline && state.status == SessionStatus.signedIn,
  );
  ApiClient get _api => client;
  OfflineStore get _offline => ref.read(offlineStoreProvider);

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
    unawaited(_offline.wipe());
  }

  /// A stored session that couldn't be renewed when the app opened, because PrintBot couldn't be reached.
  bool _waiting = false;

  /// Waits between tries when PrintBot answers with an error at startup (a restart, too many requests); tests shorten it.
  static List<Duration> retryAfter = const [Duration(seconds: 1), Duration(seconds: 3)];

  /// At startup: the stored app token gets a new access token, then the profile. Every renewal also starts the app
  /// token's time again (a year; an older server's refresh token: 30 days), so whoever keeps using PrintBot stays signed in; only signing out, or PrintBot
  /// refusing the token (it ran out, the password changed, signed out everywhere), ends it. No cookie or a refused one
  /// means signed out (and any saved copy is deleted). Offline, a customer or shop with a saved copy opens on it (`offline`);
  /// otherwise (an admin, nothing saved) it lands on sign-in, keeping the cookie for the next try. With biometric unlock
  /// on, the session stays locked until it is passed (`unlock`).
  Future<void> restore() async {
    _waiting = false;
    final refresh = await ref.read(tokenStoreProvider).readRefreshToken();
    if (refresh == null || refresh.isEmpty) {
      state = const SessionState.signedOut();
      // A copy left behind (the app stopped during a sign-out) goes too; a sign-in waits for this.
      unawaited(_offline.wipe());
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
    for (var attempt = 0; ; attempt++) {
      try {
        if (state.accessToken == null) await _api.refreshSession();
        await _loadProfile();
        return;
      } on ApiError catch (error) {
        if (!ref.mounted) return;
        // Refused: the client has ended the session.
        if (state.status == SessionStatus.signedOut) return;
        if (!error.isOffline && attempt < retryAfter.length) {
          await Future<void>.delayed(retryAfter[attempt]);
          if (!ref.mounted) return;
          continue;
        }
        if (await _openOffline()) return;
        if (!ref.mounted) return;
        _waiting = true;
        state = const SessionState.signedOut();
        return;
      }
    }
  }

  /// Opens the account whose copy is on the phone, from that copy (customers and shops; admins keep nothing).
  Future<bool> _openOffline() async {
    final account = await _offline.lastAccount();
    if (account == null || !cachesFor(account.role)) return false;
    if (!await _offline.openFor(account.id, account.role)) return false;
    final saved = await _offline.read(const CacheSlot(CacheKind.profile, 'me'));
    final profile = saved?.json;
    if (!ref.mounted || profile is! Map || asString(profile['id']) != account.id) return false;
    state = SessionState(status: SessionStatus.signedIn, role: account.role, user: asJson(profile), offline: true);
    return true;
  }

  /// Back online after opening from the saved copy: a token from the stored cookie, then the profile. A refused cookie
  /// signs out (the API client ends the session); no answer yet waits for the next time the connection comes back.
  Future<void> _reconnect() async {
    try {
      await _api.refreshSession();
      await _loadProfile();
    } on ApiError {
      // Still offline, or signed out by the client.
    }
  }

  /// This account's offline copy: opened (or created) for it, with its profile saved. Admins: none.
  Future<void> _keepOffline(Json me) async {
    final id = asString(me['id']) ?? JwtClaims.tryParse(state.accessToken)?.subject;
    if (id == null) return;
    if (await _offline.openFor(id, state.role)) await _offline.write(const CacheSlot(CacheKind.profile, 'me'), me);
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
      return GoogleSignupRequired(token: token, expiresIn: Duration(seconds: asInt(data['expires_in']) ?? 1800), email: asString(data['email']), emailVerified: data['email_verified'] == true);
    }
    return _afterLogin(data);
  }

  /// The sign-up form of a Google sign-up (`POST /auth/google/signup/user|vendor`): every field the person typed, no
  /// password, the Google sign-up token and the email's verification token. Signs the new account in.
  Future<SignInResult> signUpWithGoogle({required bool shop, required Map<String, Object> payload}) async {
    final data = asJson(await _api.post('/auth/google/signup/${shop ? 'vendor' : 'user'}', payload));
    try {
      return await _afterLogin(data);
    } on ApiError {
      // The account exists and its sign-up token is spent: only signing in is left to do.
      throw const ApiError(code: accountCreated, message: 'Your account is ready. Sign in with Google to continue.', status: 0, reason: accountCreated);
    }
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
    _waiting = false;
    onAccessToken(token);
    final me = await _profile();
    await _keepOffline(me);
    await _api.adoptAppToken();
    // The biometric offer comes before the account's home opens (the Expo app keeps the sign-in screen up meanwhile).
    await ref.read(biometricsProvider.notifier).afterSignIn(account: asString(me['id']) ?? JwtClaims.tryParse(token)?.subject, firstName: asString(me['first_name']) ?? '');
    await ref.read(signInMomentProvider).greet?.call(asString(me['first_name']) ?? '');
    state = state.copyWith(status: SessionStatus.signedIn, user: me);
    return SignedIn(recoveryCodesRemaining: asInt(data['recovery_codes_remaining']));
  }

  /// The account just signed in to. Asked again when the connection drops here: the sign-in (or a sign-up that can't be
  /// sent twice) has already gone through.
  Future<Json> _profile() async {
    for (final wait in const [Duration(milliseconds: 800), Duration(seconds: 2)]) {
      try {
        return asJson(await _api.get('/users/me'));
      } on ApiError catch (error) {
        if (!error.isOffline) rethrow;
        await Future<void>.delayed(wait);
      }
    }
    return asJson(await _api.get('/users/me'));
  }

  Future<void> _loadProfile() async {
    final me = asJson(await _api.get('/users/me'));
    await _keepOffline(me);
    state = state.copyWith(status: SessionStatus.signedIn, user: me, offline: false);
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
      if (error.status == 401 || state.status == SessionStatus.signedOut) {
        await clearLocal();
        return 'Your session has expired. Please sign in with your password.';
      }
      // Offline: the saved copy, behind the same biometric check.
      if (error.status != 401 && await _openOffline()) return null;
      return error.message;
    }
  }

  /// "Sign in with password instead" (expoPrintbotApp `clearSession`): forgets the stored session on this phone.
  Future<void> clearLocal() async {
    await ref.read(tokenStoreProvider).clear();
    await _offline.wipe();
    state = const SessionState.signedOut();
  }

  /// Ends the session on the server (best effort) and here.
  Future<void> signOut() async {
    try {
      await _api.logout();
    } on ApiError {
      // Signed out here anyway; the refresh token is cleared below.
    }
    await ref.read(tokenStoreProvider).clear();
    // This account's saved copy goes with the session.
    await _offline.wipe();
    state = const SessionState.signedOut();
  }
}
