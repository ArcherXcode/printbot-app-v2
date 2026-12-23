/// An API failure in one shape, as in the Expo app's lib/api/error-map.ts.
///
/// [code] is `HTTP_<status>` or one of `NETWORK_ERROR`, `TIMEOUT`, `ABORTED`, `UNKNOWN`. A domain code the server
/// sends (`SHOP_CLOSED`, `PRICE_CHANGED`, `COUPON_EXPIRED`, …) is kept in [reason].
class ApiError implements Exception {
  const ApiError({required this.code, required this.message, this.status, this.retryAfterSeconds, this.reason});

  final String code;
  final String message;
  final int? status;
  final int? retryAfterSeconds;
  final String? reason;

  static const fallbackMessage = 'Something went wrong. Please try again.';
  static const networkMessage = "Can't reach PrintBot. Check your internet connection and try again.";

  static const network = ApiError(code: 'NETWORK_ERROR', message: networkMessage);
  static const timeout = ApiError(code: 'TIMEOUT', message: 'The request took too long. Check your connection and try again.');
  static const aborted = ApiError(code: 'ABORTED', message: 'The request was cancelled.');
  static const sessionExpired = ApiError(code: 'HTTP_401', message: 'Your session has expired. Please sign in again.', status: 401);

  bool get isAuthFailure => status == 401 || status == 403;

  /// No answer from PrintBot: no connection, or it took too long. Screens then show the phone's saved copy.
  bool get isOffline => code == 'NETWORK_ERROR' || code == 'TIMEOUT';

  /// Builds the error from a response's status and the envelope's `error` object (`{ code, message }`).
  factory ApiError.fromResponse({required int status, Object? envelopeError, String? statusText, int? retryAfterSeconds}) {
    final error = envelopeError is Map ? envelopeError : const {};
    final serverCode = error['code'];
    final message = messageFrom(error['message']) ?? defaultMessageForStatus(status, statusText, retryAfterSeconds);
    final code = serverCode is String && RegExp(r'^HTTP_\d{3}$').hasMatch(serverCode) ? serverCode : 'HTTP_$status';
    return ApiError(
      code: code,
      message: message,
      status: int.tryParse(code.substring(5)) ?? status,
      retryAfterSeconds: retryAfterSeconds,
      reason: domainReason(serverCode),
    );
  }

  /// A server message is a string or a list of validation messages.
  static String? messageFrom(Object? message) {
    if (message is String) return message.trim().isEmpty ? null : message.trim();
    if (message is List) {
      final parts = message.whereType<String>().map((part) => part.trim()).where((part) => part.isNotEmpty).toList();
      return parts.isEmpty ? null : parts.join('\n');
    }
    return null;
  }

  static String? domainReason(Object? code) {
    if (code is! String) return null;
    if (!RegExp(r'^[A-Z][A-Z0-9_]{1,40}$').hasMatch(code) || RegExp(r'^HTTP_\d{3}$').hasMatch(code)) return null;
    return const {'NETWORK_ERROR', 'TIMEOUT', 'ABORTED', 'UNKNOWN'}.contains(code) ? null : code;
  }

  static String defaultMessageForStatus(int status, String? statusText, int? retryAfterSeconds) {
    if (status == 429) {
      return retryAfterSeconds != null
          ? 'Too many requests. Please try again in $retryAfterSeconds seconds.'
          : 'Too many requests. Please wait a moment and try again.';
    }
    if (status == 401) return 'Your session has expired. Please sign in again.';
    if (status >= 500) return 'PrintBot is having trouble right now. Please try again shortly.';
    return statusText != null && statusText.trim().isNotEmpty ? statusText : fallbackMessage;
  }

  /// A short title for an error screen or sheet.
  String get title {
    switch (code) {
      case 'NETWORK_ERROR':
        return "You're offline";
      case 'TIMEOUT':
        return 'Request timed out';
      case 'HTTP_400':
      case 'HTTP_422':
        return 'Please check your details';
      case 'HTTP_401':
        return 'Session expired';
      case 'HTTP_403':
        return 'Not allowed';
      case 'HTTP_404':
        return 'Not found';
      case 'HTTP_409':
        return 'Already updated';
      case 'HTTP_413':
        return 'File too large';
      case 'HTTP_429':
        return 'Too many requests';
      default:
        return (status ?? 0) >= 500 ? 'Server error' : 'Something went wrong';
    }
  }

  @override
  String toString() => 'ApiError($code${reason != null ? '/$reason' : ''}: $message)';
}

/// Any thrown value as an [ApiError] (for screens that catch broadly).
ApiError asApiError(Object error) => error is ApiError ? error : const ApiError(code: 'UNKNOWN', message: ApiError.fallbackMessage);
