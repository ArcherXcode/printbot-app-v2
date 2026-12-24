import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../auth/jwt.dart';
import '../auth/token_store.dart';
import '../config.dart';
import 'api_error.dart';

/// What the client needs from the session: the current access token and a way to replace or drop it.
abstract interface class SessionHooks {
  String? get accessToken;
  void onAccessToken(String token);
  void onSessionExpired();
}

/// The PrintBot API over Dio, with the Expo client's rules (lib/api/client.ts):
///  - every answer is `{ success, data }` or `{ success: false, error: { code, message } }`; this returns `data`;
///  - a 401 from anything but `/auth/*` refreshes the access token once (one refresh at a time) and retries;
///  - a refresh that is refused (401/403) ends the session; a network failure doesn't (the user may be offline);
///  - what keeps the phone signed in is carried by [TokenStore]: the app token, sent only to renew the access token and to
///    sign out, or a sign-in's refresh cookie until it is swapped for one ([adoptAppToken]);
///  - every answer, and every request that got none, is reported to [onReachability] (the offline banner);
///  - while [awaitingToken] says so (signed in from the phone's saved copy, without an access token yet), a request
///    first gets one with the stored refresh cookie.
class ApiClient {
  ApiClient({required this.tokens, required this.session, Dio? dio, HttpClientAdapter? adapter, this.onReachability, this.awaitingToken})
      : _dio = dio ??
            Dio(BaseOptions(
              baseUrl: AppConfig.apiBaseUrl,
              connectTimeout: const Duration(seconds: 15),
              receiveTimeout: AppConfig.requestTimeout,
              sendTimeout: AppConfig.requestTimeout,
              validateStatus: (_) => true,
              responseType: ResponseType.plain,
            )) {
    if (adapter != null) _dio.httpClientAdapter = adapter;
  }

  final TokenStore tokens;
  final SessionHooks session;
  final void Function(bool reachable)? onReachability;
  final bool Function()? awaitingToken;
  final Dio _dio;
  Future<void>? _refreshing;

  static bool isAuthEndpoint(String path) {
    final pathname = path.split('?').first;
    return pathname == '/auth' || pathname.startsWith('/auth/');
  }

  Future<dynamic> get(String path, {Map<String, Object?>? query}) => send('GET', path, query: query);
  Future<dynamic> post(String path, [Object? body, Map<String, String>? headers]) => send('POST', path, body: body, headers: headers);
  Future<dynamic> put(String path, [Object? body]) => send('PUT', path, body: body);
  Future<dynamic> patch(String path, [Object? body]) => send('PATCH', path, body: body);
  Future<dynamic> delete(String path, [Object? body]) => send('DELETE', path, body: body);

  /// Multipart upload of one file (field `file`), with progress from 0 to 1.
  Future<dynamic> upload(
    String path,
    MultipartFile file, {
    Map<String, String>? fields,
    void Function(double progress)? onProgress,
    CancelToken? cancelToken,
  }) {
    FormData form() => FormData.fromMap({...?fields, 'file': file.clone()});
    return send(
      'POST',
      path,
      bodyBuilder: form,
      timeout: AppConfig.uploadTimeout,
      onSendProgress: onProgress == null ? null : (sent, total) => total > 0 ? onProgress(sent / total) : null,
      cancelToken: cancelToken,
    );
  }

  /// Binary download (invoice PDFs, files) with the same auth handling.
  Future<Uint8List> getBytes(String path) async {
    final result = await send('GET', path, binary: true);
    return result as Uint8List;
  }

  Future<dynamic> send(
    String method,
    String path, {
    Object? body,
    Object? Function()? bodyBuilder,
    Map<String, Object?>? query,
    Map<String, String>? headers,
    Duration? timeout,
    bool binary = false,
    bool retryOn401 = true,
    void Function(int, int)? onSendProgress,
    CancelToken? cancelToken,
  }) async {
    final authPath = isAuthEndpoint(path);
    if (!authPath && session.accessToken == null && (awaitingToken?.call() ?? false)) await refreshSession();
    final token = session.accessToken;
    final requestHeaders = <String, Object>{...?headers};
    if (token != null) requestHeaders[HttpHeaders.authorizationHeader] = 'Bearer $token';
    if (authPath) {
      final refresh = await tokens.readRefreshToken();
      if (refresh != null && refresh.isNotEmpty && !TokenStore.isAppToken(refresh)) requestHeaders[HttpHeaders.cookieHeader] = 'refresh_token=$refresh';
    }
    final data = bodyBuilder != null ? bodyBuilder() : body;
    if (data != null && data is! FormData) requestHeaders[HttpHeaders.contentTypeHeader] = 'application/json';

    final Response<dynamic> response;
    try {
      response = await _dio.request<dynamic>(
        path,
        data: data,
        queryParameters: query == null ? null : {for (final e in query.entries) if (e.value != null && '${e.value}'.isNotEmpty) e.key: '${e.value}'},
        cancelToken: cancelToken,
        onSendProgress: onSendProgress,
        options: Options(
          method: method,
          headers: requestHeaders,
          responseType: binary ? ResponseType.bytes : ResponseType.plain,
          sendTimeout: timeout,
          receiveTimeout: timeout,
        ),
      );
    } on DioException catch (error) {
      final mapped = _transportError(error);
      if (mapped.isOffline) onReachability?.call(false);
      throw mapped;
    }
    onReachability?.call(true);

    if (authPath) {
      final refresh = TokenStore.refreshTokenFromSetCookie(response.headers.map['set-cookie']);
      if (refresh != null) await tokens.writeRefreshToken(refresh);
    }

    final status = response.statusCode ?? 0;
    if (status == 401 && retryOn401 && !authPath && token != null) {
      await refreshSession();
      return send(method, path,
          body: body,
          bodyBuilder: bodyBuilder,
          query: query,
          headers: headers,
          timeout: timeout,
          binary: binary,
          retryOn401: false,
          onSendProgress: onSendProgress,
          cancelToken: cancelToken);
    }

    if (binary && status >= 200 && status < 300) {
      final bytes = response.data;
      return bytes is Uint8List ? bytes : Uint8List.fromList((bytes as List).cast<int>());
    }
    return parseEnvelope(
      status: status,
      statusText: response.statusMessage,
      body: binary ? String.fromCharCodes(response.data as List<int>) : response.data as String?,
      retryAfter: response.headers.value('retry-after'),
    );
  }

  /// Whether PrintBot answers at all (`GET /health`, no token): for the offline banner's "back online".
  Future<bool> ping() async {
    try {
      await _dio.request<dynamic>('/health', options: Options(method: 'GET', sendTimeout: const Duration(seconds: 10), receiveTimeout: const Duration(seconds: 10)));
    } on DioException catch (error) {
      if (_transportError(error).isOffline) {
        onReachability?.call(false);
        return false;
      }
      return false;
    }
    onReachability?.call(true);
    return true;
  }

  /// Exchanges the stored refresh cookie for a new access token. Concurrent callers share one request.
  Future<void> refreshSession() {
    return _refreshing ??= _doRefresh().whenComplete(() => _refreshing = null);
  }

  /// For signed-in `/auth/*` calls (sign-out, password, two-step): refresh first when the token is about to run out,
  /// because a 401 from those may be about the password and is not retried.
  Future<void> ensureFreshAccessToken() async {
    final claims = JwtClaims.tryParse(session.accessToken);
    if (claims != null && claims.expiresWithin(const Duration(seconds: 10))) await refreshSession();
  }

  Future<void> _doRefresh() async {
    final startedWith = session.accessToken;
    final dynamic data;
    try {
      data = await _renew();
    } on ApiError catch (error) {
      if (session.accessToken != startedWith) throw ApiError.sessionExpired;
      // Only PrintBot saying the refresh token is no good ends the session. Anything else (a restart, too many requests, a
      // network's own 403 page) leaves it for the next try.
      if (error.status == 401) {
        await tokens.clear();
        session.onSessionExpired();
        throw ApiError.sessionExpired;
      }
      rethrow;
    }
    // Signed out (or into another account) meanwhile: this answer is nobody's.
    if (session.accessToken != startedWith) throw ApiError.sessionExpired;
    final accessToken = data is Map ? data['access_token'] as String? : null;
    // Not PrintBot's answer (a Wi-Fi sign-in page): the session stays.
    if (accessToken == null || accessToken.isEmpty) throw const ApiError(code: 'UNKNOWN', message: ApiError.fallbackMessage);
    session.onAccessToken(accessToken);
  }

  /// This server has no app tokens (an older one answers 404): the refresh cookie stays in use.
  bool _noAppTokens = false;

  /// A new access token from what the phone holds. A refresh cookie is swapped for an app token on the way.
  Future<dynamic> _renew() async {
    final stored = await tokens.readRefreshToken();
    if (TokenStore.isAppToken(stored)) return send('POST', '/auth/refresh', body: {'app_token': stored}, retryOn401: false);
    return await _swapForAppToken() ?? await send('POST', '/auth/refresh', retryOn401: false);
  }

  /// `POST /auth/app-token`: swaps the refresh cookie for this phone's app token. Null when the server has none.
  Future<dynamic> _swapForAppToken() async {
    if (_noAppTokens) return null;
    for (var attempt = 0; ; attempt++) {
      try {
        final data = await send('POST', '/auth/app-token', retryOn401: false);
        final token = data is Map ? data['app_token'] : null;
        if (token is String && TokenStore.isAppToken(token)) await tokens.writeRefreshToken(token);
        return data;
      } on ApiError catch (error) {
        if (error.status == 404) {
          _noAppTokens = true;
          return null;
        }
        // The answer may have been lost on the way: PrintBot takes the same cookie again for a few seconds.
        if (!error.isOffline || attempt > 0) rethrow;
      }
    }
  }

  /// Right after a sign-in: this phone's app token instead of the refresh cookie. A failure changes nothing (the next
  /// renewal does it).
  Future<void> adoptAppToken() {
    return _refreshing ??= _adopt().whenComplete(() => _refreshing = null);
  }

  Future<void> _adopt() async {
    final stored = await tokens.readRefreshToken();
    if (stored == null || stored.isEmpty || TokenStore.isAppToken(stored)) return;
    try {
      await _swapForAppToken();
    } on ApiError {
      // Still signed in with the cookie.
    }
  }

  /// `POST /auth/logout`: ends this phone's sign-in on the server.
  Future<void> logout() async {
    final stored = await tokens.readRefreshToken();
    await send('POST', '/auth/logout', body: TokenStore.isAppToken(stored) ? {'app_token': stored} : null, retryOn401: false);
  }

  static dynamic parseEnvelope({required int status, String? statusText, String? body, String? retryAfter}) {
    Object? parsed;
    if (body != null && body.trim().isNotEmpty) {
      try {
        parsed = jsonDecode(body);
      } catch (_) {
        parsed = null;
      }
    }
    final envelope = parsed is Map && parsed['success'] is bool ? parsed : null;
    final ok = status >= 200 && status < 300;
    if (!ok || (envelope != null && envelope['success'] == false)) {
      throw ApiError.fromResponse(
        status: ok ? 400 : status,
        envelopeError: envelope?['error'],
        statusText: statusText,
        retryAfterSeconds: parseRetryAfter(retryAfter),
      );
    }
    if (envelope != null) return envelope['data'];
    return parsed ?? <String, dynamic>{};
  }

  static int? parseRetryAfter(String? header) {
    if (header == null) return null;
    final seconds = num.tryParse(header.trim());
    if (seconds != null && seconds >= 0) return seconds.ceil();
    try {
      final diff = HttpDate.parse(header).difference(DateTime.now()).inMilliseconds / 1000;
      return diff < 0 ? 0 : diff.ceil();
    } on FormatException {
      return null;
    }
  }

  static ApiError _transportError(DioException error) {
    switch (error.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        return ApiError.timeout;
      case DioExceptionType.cancel:
        return ApiError.aborted;
      default:
        return ApiError.network;
    }
  }
}
