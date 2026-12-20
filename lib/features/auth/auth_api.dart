import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/session.dart';

/// The signed-out calls that aren't sign-in itself (expoPrintbotApp lib/assetHooksApis/publicPages/api.ts). Sign-in and
/// the two-step code go through [SessionController.signIn] / [SessionController.verifyTwoFactor], which keep the session.
class AuthApi {
  const AuthApi(this._client);
  final ApiClient _client;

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

final authApiProvider = Provider<AuthApi>((ref) => AuthApi(ref.watch(apiClientProvider)));
