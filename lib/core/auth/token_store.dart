import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// What keeps this phone signed in, in the Keystore / Keychain: PrintBot's app token (`pba_…`, POST /auth/app-token),
/// which stays the same and is renewed each time it is used; or, just after a sign-in and with a server that has no app
/// tokens, the refresh token.
///
/// The API sets the refresh token as an HttpOnly cookie scoped to `/v1/api/auth` and never puts it in a response body. React Native's
/// networking keeps that cookie for the Expo app; Dart's HTTP stack has no cookie jar, so the API client hands every
/// `Set-Cookie: refresh_token=…` from an `/auth/*` response to this store and sends it back as a `Cookie` header on
/// `/auth/*` requests. The access token stays in memory only.
class TokenStore {
  TokenStore([FlutterSecureStorage? storage]) : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;
  static const _refreshKey = 'printbot.refresh_token';
  String? _cached;
  bool _loaded = false;

  static bool isAppToken(String? token) => token != null && token.startsWith('pba_');

  /// The app token or the refresh token.
  Future<String?> readRefreshToken() async {
    if (!_loaded) {
      _cached = await _storage.read(key: _refreshKey);
      _loaded = true;
    }
    return _cached;
  }

  Future<void> writeRefreshToken(String? token) async {
    _cached = token;
    _loaded = true;
    if (token == null || token.isEmpty) {
      await _storage.delete(key: _refreshKey);
    } else {
      await _storage.write(key: _refreshKey, value: token);
    }
  }

  Future<void> clear() => writeRefreshToken(null);

  /// The refresh token in a response's `Set-Cookie` headers: `null` if none is set, `''` if it is cleared.
  ///
  /// Sign-in first clears a legacy root-path cookie (`refresh_token=; Path=/; Max-Age=0`) and then sets the real one at
  /// `/v1/api/auth`; the last header that names `refresh_token` wins, and an empty or expired one means signed out.
  static String? refreshTokenFromSetCookie(List<String>? headers) {
    if (headers == null) return null;
    String? result;
    for (final header in headers) {
      for (final cookie in _splitCookies(header)) {
        final match = RegExp(r'^\s*refresh_token=([^;]*)', caseSensitive: false).firstMatch(cookie);
        if (match == null) continue;
        final value = Uri.decodeComponent(match.group(1)!.trim());
        final expired = RegExp(r';\s*max-age=0\b', caseSensitive: false).hasMatch(cookie) ||
            RegExp(r';\s*expires=Thu, 01 Jan 1970', caseSensitive: false).hasMatch(cookie);
        final rootPath = RegExp(r';\s*path=/\s*(;|$)', caseSensitive: false).hasMatch(cookie);
        // The clearing of the legacy root cookie is not about our token.
        if (rootPath && (expired || value.isEmpty)) continue;
        result = expired ? '' : value;
      }
    }
    return result;
  }

  /// Some HTTP stacks fold several Set-Cookie headers into one line; split on commas that start a new cookie.
  static Iterable<String> _splitCookies(String header) => header.split(RegExp(r',(?=\s*[A-Za-z0-9_\-]+=)'));
}
