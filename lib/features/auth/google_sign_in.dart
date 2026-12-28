import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_error.dart';
import '../../core/auth/session.dart';
import 'google_dev_mock.dart';
import 'methods_api.dart';
import 'platform_credentials.dart';

/// Google sign-in and sign-up (owner decision 6, docs/cpanel-and-auth-plan.md): Google only proves who someone is.
/// PrintBot keeps the Google account's id; a new person's sign-up form takes the account's email address from it, and
/// nothing else.

/// A Google sign-up in progress: the token from `POST /auth/google` (valid 30 minutes on the server). Kept in memory
/// only, from the sign-in screen through the choice of account to the sign-up form.
class PendingGoogleSignup {
  const PendingGoogleSignup({required this.token, required this.expiresAt, this.email, this.emailVerified = false});
  final String token;

  /// The Google account's address.
  final String? email;
  final bool emailVerified;

  /// The address when Google vouches for it: the form doesn't ask for it, and no code is sent.
  String? get provenEmail => emailVerified ? email : null;
  final DateTime expiresAt;

  /// Still usable for long enough to send the form.
  bool get fresh => expiresAt.isAfter(DateTime.now().add(const Duration(seconds: 30)));
}

class GoogleSignupController extends Notifier<PendingGoogleSignup?> {
  @override
  PendingGoogleSignup? build() {
    // Signed in (by any way) or out: the sign-up is over.
    ref.listen(sessionProvider.select((session) => session.status), (_, status) {
      if (status == SessionStatus.signedIn) state = null;
    });
    return null;
  }

  void start(GoogleSignupRequired required) => state = PendingGoogleSignup(
        token: required.token,
        expiresAt: DateTime.now().add(required.expiresIn),
        email: required.email,
        emailVerified: required.emailVerified,
      );

  /// "Use a password instead", a finished sign-up, or a token the server no longer takes.
  void cancel() => state = null;
}

final googleSignupProvider = NotifierProvider<GoogleSignupController, PendingGoogleSignup?>(GoogleSignupController.new);

/// The sign-up in progress, if it's still fresh.
PendingGoogleSignup? freshGoogleSignup(WidgetRef ref) {
  final pending = ref.watch(googleSignupProvider);
  return pending != null && pending.fresh ? pending : null;
}

/// Google can be offered here: the server has it, and this phone can get its tokens (or, in a debug build, the
/// server's mock issuer stands in).
bool googleOffered(WidgetRef ref, SignInMethodsConfig config) =>
    config.google && (ref.watch(platformCredentialsProvider).googleSupported || (kDebugMode && config.mockIssuer != null));

/// A Google ID token for this server (its client id, a nonce it just issued), or null when the person closed Google's
/// sheet. Credential Manager failures come as [CredentialFailed], the API's as [ApiError].
Future<String?> requestGoogleIdToken(BuildContext context, WidgetRef ref, SignInMethodsConfig config) async {
  final clientId = config.googleClientId;
  if (!config.google || clientId == null) {
    throw const ApiError(code: 'HTTP_404', message: "Google sign-in isn't available right now.", status: 404, reason: 'GOOGLE_OFF');
  }
  // Debug builds talking to a local API whose Google issuer is the backend's mock: a stand-in picks a test account
  // and nothing contacts Google. `kDebugMode` is a constant, so profile and release builds contain neither this
  // branch nor the stand-in (proved by searching the release build's snapshot for its strings).
  if (kDebugMode && config.mockIssuer != null) {
    return showDevGoogleMock(context, ref, issuer: config.mockIssuer!, clientId: clientId);
  }
  final nonce = await ref.read(methodsApiProvider).googleNonce();
  try {
    return await ref.read(platformCredentialsProvider).googleIdToken(serverClientId: clientId, nonce: nonce);
  } on CredentialCancelled {
    return null;
  }
}
