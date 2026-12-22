import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';
import '../../core/api/api_error.dart';
import '../../core/api/json.dart';
import '../../core/auth/session.dart';

/// The signed-out calls that aren't sign-in itself (expoPrintbotApp lib/assetHooksApis/publicPages/api.ts). Sign-in and
/// the two-step code go through [SessionController.signIn] / [SessionController.verifyTwoFactor], which keep the session.
class AuthApi {
  const AuthApi(this._client);
  final ApiClient _client;

  /// `POST /auth/signup/email-code`: emails a 6-digit code to an address that has no account yet (signup step 1).
  /// Refused for an address that already has one ("Email already exists") or too soon after the last code (429).
  Future<SignupEmailCode> sendSignupEmailCode(String email) async {
    final data = asJson(await _client.post('/auth/signup/email-code', {'email': email}));
    return SignupEmailCode(
      verificationId: asString(data['verification_id']) ?? '',
      resendAfter: Duration(seconds: asInt(data['resend_after']) ?? 60),
    );
  }

  /// `POST /auth/signup/email-verify`: the emailed code; returns the token the signup must carry (valid 30 minutes).
  Future<String> verifySignupEmailCode(String verificationId, String code) async {
    final data = asJson(await _client.post('/auth/signup/email-verify', {'verification_id': verificationId, 'code': code.trim()}));
    final token = asString(data['email_verification_token']);
    if (token == null) throw const ApiError(code: 'UNKNOWN', message: "Couldn't check the code. Please try again.");
    return token;
  }

  /// `POST /auth/signup/user`: a customer account. The screen signs in with the same details afterwards.
  Future<void> signupUser(Map<String, Object> payload) async => _client.post('/auth/signup/user', payload);

  /// `POST /auth/signup/vendor`: a shop account (owner, shop, location, payouts and tax).
  Future<void> signupVendor(Map<String, Object> payload) async => _client.post('/auth/signup/vendor', payload);

  /// `POST /auth/reset-password`: emails a reset code. Answers the same whether or not the account exists.
  Future<void> requestPasswordReset(String email) async => _client.post('/auth/reset-password', {'email': email});

  /// `POST /auth/confirm-password`: the emailed code and the new password.
  Future<void> confirmPasswordReset({required String email, required String code, required String password}) async =>
      _client.post('/auth/confirm-password', {'email': email, 'code': code, 'password': password, 'confirm_password': password});
}

/// A signup code on its way: the id to check it against, and when another may be asked for.
class SignupEmailCode {
  const SignupEmailCode({required this.verificationId, required this.resendAfter});
  final String verificationId;
  final Duration resendAfter;
}

final authApiProvider = Provider<AuthApi>((ref) => AuthApi(ref.watch(apiClientProvider)));
