import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:printbot/core/auth/jwt.dart';
import 'package:printbot/core/auth/session.dart';
import 'package:printbot/core/preferences.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The API, faked at the HTTP layer: nothing leaves the test.
class FakeApi implements HttpClientAdapter {
  final requests = <RequestOptions>[];

  static String jwt(Map<String, Object> claims) => 'x.${base64Url.encode(utf8.encode(jsonEncode(claims))).replaceAll('=', '')}.y';

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    requests.add(options);
    final exp = DateTime.now().add(const Duration(minutes: 15)).millisecondsSinceEpoch ~/ 1000;
    ResponseBody ok(Object data, [List<String> cookies = const []]) => ResponseBody.fromString(
          jsonEncode({'success': true, 'data': data}),
          200,
          headers: {'content-type': ['application/json'], if (cookies.isNotEmpty) 'set-cookie': cookies},
        );
    return switch ('${options.method} ${options.path}') {
      'POST /auth/login' => ok(
          {'access_token': jwt({'sub': 'u1', 'role': 'USER', 'exp': exp})},
          ['refresh_token=r1; Max-Age=2592000; Path=/v1/api/auth; HttpOnly; Secure; SameSite=Strict'],
        ),
      'GET /users/me' => ok({'id': 'u1', 'first_name': 'Ananya', 'role': 'USER'}),
      'POST /auth/logout' => ok({}, ['refresh_token=; Max-Age=0; Path=/v1/api/auth']),
      _ => ResponseBody.fromString('{"success":false,"error":{"code":"HTTP_404","message":"Not found"}}', 404),
    };
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('sign in, keep the refresh cookie, sign out: the session uses the shared client', () async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    final api = FakeApi();
    final container = ProviderContainer(overrides: [
      httpAdapterProvider.overrideWithValue(api),
      preferencesProvider.overrideWithValue(await SharedPreferences.getInstance()),
    ]);
    addTearDown(container.dispose);

    expect(container.read(sessionProvider).status, SessionStatus.restoring);
    expect(identical(container.read(apiClientProvider), container.read(sessionProvider.notifier).client), isTrue);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(container.read(sessionProvider).status, SessionStatus.signedOut, reason: 'nothing stored, no network');
    expect(api.requests, isEmpty);

    // This call threw "circular dependency" on the emulator before the session owned the client.
    final result = await container.read(sessionProvider.notifier).signIn(' demo.customer ', 'password123');
    expect(result, isA<SignedIn>());
    final session = container.read(sessionProvider);
    expect(session.status, SessionStatus.signedIn);
    expect(session.role, Role.user);
    expect(session.firstName, 'Ananya');
    expect(api.requests.first.data, {'username': 'demo.customer', 'password': 'password123'});
    expect(await container.read(tokenStoreProvider).readRefreshToken(), 'r1');
    expect(api.requests[1].headers['Authorization'], startsWith('Bearer '));

    await container.read(sessionProvider.notifier).signOut();
    expect(container.read(sessionProvider).status, SessionStatus.signedOut);
    expect(api.requests.last.path, '/auth/logout');
    expect(api.requests.last.headers['Cookie'], 'refresh_token=r1');
    expect(await container.read(tokenStoreProvider).readRefreshToken(), anyOf(isNull, isEmpty));
  });
}
