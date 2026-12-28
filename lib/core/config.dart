import 'package:flutter/foundation.dart';

/// Build-time settings, passed with `--dart-define` (the Flutter equivalent of the Expo app's EXPO_PUBLIC_* variables).
///
///   flutter run --dart-define=PRINTBOT_API_URL=http://127.0.0.1:3100 \
///               --dart-define=PRINTBOT_RAZORPAY_CHECKOUT_JS=http://127.0.0.1:4010/checkout.js
abstract final class AppConfig {
  static const String _apiUrl = String.fromEnvironment('PRINTBOT_API_URL', defaultValue: 'https://api.printbot.cloud');
  static const String _checkoutJs = String.fromEnvironment('PRINTBOT_RAZORPAY_CHECKOUT_JS');
  static const String _checkoutPageOrigin = String.fromEnvironment('PRINTBOT_CHECKOUT_PAGE_ORIGIN');
  static const String websiteUrl = String.fromEnvironment('PRINTBOT_WEBSITE_URL', defaultValue: 'https://www.printbot.cloud');

  /// The newest version of the downloaded Android app (lib/features/update/).
  static const String updatesUrl = String.fromEnvironment('PRINTBOT_UPDATES_URL', defaultValue: 'https://downloads.printbot.cloud/android/latest.json');

  static const String apiPrefix = '/v1/api';

  /// `https://api.printbot.cloud` (scheme + host + optional port), with any trailing `/v1/api` removed.
  static String get apiOrigin {
    var value = _apiUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (value.endsWith(apiPrefix)) value = value.substring(0, value.length - apiPrefix.length);
    return value;
  }

  static String get apiBaseUrl => '$apiOrigin$apiPrefix';

  /// Razorpay's checkout script. A local stand-in (the backend's tests/flow/mock-razorpay.mjs) only in debug builds,
  /// so a release build can never take a fake payment.
  static String get checkoutScriptUrl =>
      kDebugMode && _checkoutJs.isNotEmpty ? _checkoutJs : 'https://checkout.razorpay.com/v1/checkout.js';

  /// Origin the checkout page runs under: never the API's (the third-party script must not run same-origin with it).
  static String get checkoutPageOrigin => _checkoutPageOrigin.isNotEmpty
      ? _checkoutPageOrigin
      : (kDebugMode ? 'http://localhost' : 'https://checkout.printbot.cloud');

  /// Turns an API-relative path such as `/v1/api/files/x` into an absolute URL.
  static String resolveApiUrl(String pathOrUrl) {
    if (RegExp(r'^https?://', caseSensitive: false).hasMatch(pathOrUrl)) return pathOrUrl;
    if (pathOrUrl.startsWith(apiPrefix)) return '$apiOrigin$pathOrUrl';
    return '$apiBaseUrl${pathOrUrl.startsWith('/') ? '' : '/'}$pathOrUrl';
  }

  static const Duration requestTimeout = Duration(seconds: 30);

  /// The largest file the server takes (its MAX_UPLOAD_MB).
  static const int maxUploadMb = 150;
  static const int maxUploadBytes = maxUploadMb * 1024 * 1024;

  /// For one whole file: 150 MB at about 1 Mbit/s.
  static const Duration uploadTimeout = Duration(minutes: 20);
}
