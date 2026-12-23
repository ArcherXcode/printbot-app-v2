import 'package:dio/dio.dart' show FormData;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/json.dart';
import '../../../core/auth/session.dart';
import '../../../core/offline/cache_policy.dart';
import '../../../core/offline/offline_store.dart';
import '../../../core/offline/read_through.dart';
import '../../../features/auth/methods_api.dart' show signInMethodsProvider;
import '../../../features/orders/common.dart';

export '../../../features/checkout/rules.dart' show formatShopTime, isWithinShopHours, shopOpensAt;

/// What the Account screen reads and changes (expoPrintbotApp lib/assetHooksApis/account, publicPages, sealed, fees,
/// coupons and cataloge: only the calls Account uses).

/// `GET /users/me`: name, contact, address, two-step state, GST details, and `vendor` for shop accounts.
final meProvider = FutureProvider.autoDispose<Json>((ref) {
  final api = ref.watch(apiClientProvider);
  return readThrough(ref, profileSlot, () async => asJson(await api.get('/users/me')), encode: encodeJson, decode: decodeJson);
}, retry: queryRetry);

/// The profile's saved copy (the session saves it too, at every sign-in and refresh).
const profileSlot = CacheSlot(CacheKind.profile, 'me');

/// `PUT /users/me` (multipart, like the Expo app): name, phone and address.
Future<void> updateMe(ApiClient api, Map<String, String> fields) => api.put('/users/me', FormData.fromMap(fields));


/// `DELETE /users/me`: deletes (anonymises) the account; asks for the password.
Future<void> deleteMe(ApiClient api, String password) => api.delete('/users/me', {'password': password});

/// `PUT /vendor`: the shop's open switch, hours or payout cycle.
Future<void> updateMyVendorBusiness(ApiClient api, Json payload) => api.put('/vendor', payload);

// Signed-in `/auth/*` calls refresh the token first: a 401 from them may be about the password and isn't retried.

Future<void> changePassword(ApiClient api, {required String current, required String next, required String confirm}) async {
  await api.ensureFreshAccessToken();
  await api.post('/auth/change-password', {'current_password': current, 'new_password': next, 'confirm_password': confirm});
}

Future<void> logoutAll(ApiClient api) async {
  await api.ensureFreshAccessToken();
  await api.post('/auth/logout-all');
}

Future<void> enableEmailTwoFactor(ApiClient api, String password) async {
  await api.ensureFreshAccessToken();
  await api.post('/auth/2fa/email/enable', {'password': password});
}

Future<Json> setupAuthenticatorTwoFactor(ApiClient api) async {
  await api.ensureFreshAccessToken();
  return asJson(await api.post('/auth/2fa/authenticator/setup'));
}

Future<void> enableAuthenticatorTwoFactor(ApiClient api, {required String code, required String password}) async {
  await api.ensureFreshAccessToken();
  await api.post('/auth/2fa/authenticator/enable', {'code': code, 'password': password});
}

Future<void> disableTwoFactor(ApiClient api, String password) async {
  await api.ensureFreshAccessToken();
  await api.post('/auth/2fa/disable', {'password': password});
}

/// The session ended on the server (password changed, every device signed out, account deleted): forget it here
/// too. The router then shows sign-in.
Future<void> endLocalSession(WidgetRef ref) async {
  await ref.read(tokenStoreProvider).clear();
  // The account's saved copy is gone before the next screen shows.
  await ref.read(offlineStoreProvider).wipe();
  ref.read(sessionProvider.notifier).onSessionExpired();
}

/// After a profile change: this screen and the session's copy (greetings elsewhere) load it again, with the account's
/// sign-in methods (two-step and recovery codes change together).
Future<void> reloadProfile(WidgetRef ref) async {
  ref.invalidate(meProvider);
  ref.invalidate(signInMethodsProvider);
  try {
    await ref.read(sessionProvider.notifier).refreshProfile();
  } catch (_) {
    // The Account screen shows the fresh copy anyway.
  }
}

// ---------------------------------------------------------------------------------------------------------------
// Shop hours (expoPrintbotApp lib/checkout/vendorFormat.ts)
// ---------------------------------------------------------------------------------------------------------------


/// "09:00–21:00", "All day" (the same time twice), or "Not set".
String shopHoursLabel(Json vendor) {
  final opening = asString(vendor['opening_time']), closing = asString(vendor['closing_time']);
  if (opening == null || closing == null) return 'Not set';
  String five(String value) => value.length < 5 ? value : value.substring(0, 5);
  if (five(opening) == five(closing)) return 'All day';
  return '${five(opening)}–${five(closing)}';
}
