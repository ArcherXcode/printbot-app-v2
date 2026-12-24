import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:printbot/core/auth/session.dart';
import 'package:printbot/core/preferences.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/sign_in_fakes.dart' show fakeJwt;

/// Signed in once, signed in for good: the app token (POST /auth/app-token), and what may and may not end a session.
class _Server implements HttpClientAdapter {
  final calls = <String>[];
  final bodies = <Object?>[];
  final answers = <String, ResponseBody Function(int call)>{};

  static ResponseBody ok(Object data, {String? cookie}) => ResponseBody.fromString(jsonEncode({'success': true, 'data': data}), 200, headers: {
        'content-type': ['application/json'],
        if (cookie != null) 'set-cookie': ['refresh_token=$cookie; Max-Age=2592000; Path=/v1/api/auth; HttpOnly'],
      });
  static ResponseBody fail(int status) => ResponseBody.fromString('{"success":false,"error":{"message":"No"}}', status);
  static String access([Duration left = const Duration(minutes: 15)]) =>
      fakeJwt({'sub': 'u1', 'role': 'USER', 'exp': DateTime.now().add(left).millisecondsSinceEpoch ~/ 1000});

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final key = '${options.method} ${options.path}';
    calls.add(key);
    bodies.add(options.data);
    final answer = answers[key];
    if (answer != null) return answer(calls.where((call) => call == key).length);
    return switch (key) {
      'POST /auth/login' => ok({'access_token': access()}, cookie: 'r1'),
      'POST /auth/app-token' => ok({'app_token': 'pba_u1_new', 'access_token': access()}),
      'POST /auth/refresh' => ok({'access_token': access()}),
      'POST /auth/logout' => ok({'logged_out': true}),
      'GET /users/me' => ok({'id': 'u1', 'first_name': 'Ananya', 'role': 'USER'}),
      _ => fail(404),
    };
  }

  @override
  void close({bool force = false}) {}
}

Future<ProviderContainer> _open(_Server server, {String? stored}) async {
  FlutterSecureStorage.setMockInitialValues({'printbot.refresh_token': ?stored});
  SharedPreferences.setMockInitialValues({});
  final container = ProviderContainer(overrides: [httpAdapterProvider.overrideWithValue(server), preferencesProvider.overrideWithValue(await SharedPreferences.getInstance())]);
  addTearDown(container.dispose);
  container.read(sessionProvider);
  for (var i = 0; i < 40 && container.read(sessionProvider).status == SessionStatus.restoring; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  return container;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Server server;
  setUp(() {
    server = _Server();
    final waits = SessionController.retryAfter;
    SessionController.retryAfter = const [Duration.zero, Duration.zero];
    addTearDown(() => SessionController.retryAfter = waits);
  });
  Future<String?> stored(ProviderContainer c) => c.read(tokenStoreProvider).readRefreshToken();
  SessionStatus status(ProviderContainer c) => c.read(sessionProvider).status;

  test('a sign-in ends with an app token; signing out ends that token', () async {
    final c = await _open(server);
    await c.read(sessionProvider.notifier).signIn('demo', 'password123');
    expect(await stored(c), 'pba_u1_new');
    await c.read(sessionProvider.notifier).signOut();
    expect(server.calls.last, 'POST /auth/logout');
    expect(server.bodies.last, {'app_token': 'pba_u1_new'});
    expect(await stored(c), anyOf(isNull, isEmpty));
  });

  test('opening the app renews with the same app token, no sign-in', () async {
    final c = await _open(server, stored: 'pba_u1_old');
    expect(status(c), SessionStatus.signedIn);
    expect(server.calls, ['POST /auth/refresh', 'GET /users/me']);
    expect(server.bodies.first, {'app_token': 'pba_u1_old'});
    expect(await stored(c), 'pba_u1_old');
  });

  test('a phone signed in before app tokens gets one on its next start', () async {
    final c = await _open(server, stored: 'cookie-token');
    expect(status(c), SessionStatus.signedIn);
    expect(server.calls, ['POST /auth/app-token', 'GET /users/me']);
    expect(await stored(c), 'pba_u1_new');
  });

  test('an older server without app tokens still works with its cookie', () async {
    server.answers['POST /auth/app-token'] = (_) => _Server.fail(404);
    server.answers['POST /auth/refresh'] = (_) => _Server.ok({'access_token': _Server.access()}, cookie: 'r2');
    final c = await _open(server, stored: 'cookie-token');
    expect(status(c), SessionStatus.signedIn);
    expect(await stored(c), 'r2');
  });

  test('a server restart or too many requests at startup never signs anyone out', () async {
    for (final code in [429, 500, 502, 403]) {
      server = _Server()..answers['POST /auth/refresh'] = (call) => call < 3 ? _Server.fail(code) : _Server.ok({'access_token': _Server.access()});
      final c = await _open(server, stored: 'pba_u1_old');
      expect(status(c), SessionStatus.signedIn, reason: '$code');
    }
    // Still failing: the token is kept for the next start.
    server = _Server()..answers['POST /auth/refresh'] = (_) => _Server.fail(503);
    final c = await _open(server, stored: 'pba_u1_old');
    expect(await stored(c), 'pba_u1_old');
  });

  test('only PrintBot refusing the token ends the session', () async {
    server.answers['POST /auth/refresh'] = (_) => _Server.fail(401);
    final c = await _open(server, stored: 'pba_u1_old');
    expect(status(c), SessionStatus.signedOut);
    expect(await stored(c), anyOf(isNull, isEmpty));
  });
}
