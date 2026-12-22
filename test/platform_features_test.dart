import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:local_auth/local_auth.dart';
import 'package:printbot/core/auth/biometrics.dart';
import 'package:printbot/core/auth/jwt.dart';
import 'package:printbot/core/auth/session.dart';
import 'package:printbot/core/preferences.dart';
import 'package:printbot/core/share/shared_files.dart';
import 'package:printbot/core/theme/app_theme.dart';
import 'package:printbot/ui/feedback.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The phone's biometric prompt, faked.
class FakeLocalAuth implements LocalAuthentication {
  bool succeed = true;
  int prompts = 0;
  List<BiometricType> types = [BiometricType.fingerprint];

  @override
  Future<bool> authenticate({required String localizedReason, Iterable<dynamic> authMessages = const [], bool biometricOnly = false, bool sensitiveTransaction = true, bool persistAcrossBackgrounding = false}) async {
    prompts++;
    return succeed;
  }

  @override
  Future<bool> get canCheckBiometrics async => true;
  @override
  Future<bool> isDeviceSupported() async => true;
  @override
  Future<List<BiometricType>> getAvailableBiometrics() async => types;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The API, faked: refresh and profile for unlock.
class FakeApi implements HttpClientAdapter {
  int refreshStatus = 200;

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final exp = DateTime.now().add(const Duration(minutes: 15)).millisecondsSinceEpoch ~/ 1000;
    final token = 'x.${base64Url.encode(utf8.encode(jsonEncode({'sub': 'u1', 'role': 'USER', 'exp': exp}))).replaceAll('=', '')}.y';
    ResponseBody ok(Object data) => ResponseBody.fromString(jsonEncode({'success': true, 'data': data}), 200, headers: {'content-type': ['application/json']});
    return switch ('${options.method} ${options.path}') {
      'POST /auth/refresh' when refreshStatus != 200 =>
        ResponseBody.fromString('{"success":false,"error":{"code":"HTTP_$refreshStatus","message":"Session expired"}}', refreshStatus),
      'POST /auth/refresh' => ok({'access_token': token}),
      'GET /users/me' => ok({'id': 'u1', 'first_name': 'Ananya', 'role': 'USER'}),
      _ => ResponseBody.fromString('{"success":false,"error":{"code":"HTTP_404","message":"Not found"}}', 404),
    };
  }

  @override
  void close({bool force = false}) {}
}

/// A session that stays as given (no restore from storage).
class _FixedSession extends SessionController {
  _FixedSession(this.fixed);
  final SessionState fixed;

  @override
  SessionState build() => fixed;
}

/// Android's side of a share, faked on the channels the app really uses: MainActivity's count of files the app wasn't
/// allowed to read (cloud.printbot.app/share) and receive_sharing_intent's initial share.
class _AndroidShare {
  _AndroidShare(this.tester, {this.unreadable = 0, this.initialMedia, this.initialError});
  final WidgetTester tester;
  int unreadable;
  final String? initialMedia;
  final PlatformException? initialError;

  static const _plugin = MethodChannel('receive_sharing_intent/messages');
  static const _pluginEvents = EventChannel('receive_sharing_intent/events-media');

  TestDefaultBinaryMessenger get _messenger => tester.binding.defaultBinaryMessenger;

  void install() {
    _messenger.setMockMethodCallHandler(unreadableSharesChannel, (call) async {
      if (call.method != 'takeUnreadable') return null;
      final files = unreadable;
      unreadable = 0;
      return files;
    });
    _messenger.setMockMethodCallHandler(_plugin, (call) async {
      if (call.method == 'getInitialMedia' && initialError != null) throw initialError!;
      return call.method == 'getInitialMedia' ? initialMedia : null;
    });
    _messenger.setMockStreamHandler(_pluginEvents, MockStreamHandler.inline(onListen: (_, _) {}));
    addTearDown(() {
      _messenger.setMockMethodCallHandler(unreadableSharesChannel, null);
      _messenger.setMockMethodCallHandler(_plugin, null);
      _messenger.setMockStreamHandler(_pluginEvents, null);
    });
  }

  /// MainActivity.onNewIntent with the app running: it counted [files] more and tells Flutter.
  Future<void> shareWhileRunning(int files) async {
    unreadable += files;
    await _messenger.handlePlatformMessage(
        unreadableSharesChannel.name, unreadableSharesChannel.codec.encodeMethodCall(const MethodCall('unreadable')), (_) {});
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('files shared from other apps (expoPrintbotApp lib/share/sharedFiles.ts)', () {
    test('keeps PDFs, Word and photos; says why the rest stayed out', () {
      final result = classifySharedFiles([
        (path: '/cache/Notes%20week%201.pdf', mimeType: 'application/pdf'),
        (path: '/cache/lease.docx', mimeType: null),
        (path: '/cache/IMG_2041.jpg', mimeType: 'image/jpeg'),
        (path: '/cache/logo.svg', mimeType: 'image/svg+xml'),
        (path: '/cache/readme.txt', mimeType: 'text/plain'),
        (path: '/cache/huge.pdf', mimeType: 'application/pdf'),
      ], sizeOf: (path) => path.endsWith('huge.pdf') ? 60 * 1024 * 1024 : 1000);
      expect(result.files.map((f) => (f.name, f.isImage, f.mimeType)), [
        ('Notes week 1.pdf', false, 'application/pdf'),
        ('lease.docx', false, 'application/vnd.openxmlformats-officedocument.wordprocessingml.document'),
        ('IMG_2041.jpg', true, 'image/jpeg'),
      ]);
      expect(result.skipped, [
        'logo.svg: PrintBot prints PDF, Word (.docx) and photos',
        'readme.txt: PrintBot prints PDF, Word (.docx) and photos',
        'huge.pdf: larger than 50 MB',
      ]);
    });

    test('a name that is not URL encoding is kept as it is', () {
      final result = classifySharedFiles([(path: '/cache/Notes #1 100%.pdf', mimeType: 'application/pdf'), (path: '/cache/50%off.txt', mimeType: 'text/plain')]);
      expect(result.files.single.name, 'Notes #1 100%.pdf');
      expect(result.skipped, ['50%off.txt: PrintBot prints PDF, Word (.docx) and photos']);
    });

    test('a shared .txt file counts as a file (and is turned down); shared text and links do not', () {
      final items = sharedFileItems([
        SharedMediaFile(path: '/cache/lease.pdf', type: SharedMediaType.file, mimeType: 'application/pdf'),
        SharedMediaFile(path: '/cache/notes.txt', type: SharedMediaType.text, mimeType: 'text/plain'),
        SharedMediaFile(path: 'Meet at 5', type: SharedMediaType.text, mimeType: 'text/plain'),
        SharedMediaFile(path: 'https://example.com', type: SharedMediaType.url),
      ], isFile: (path) => path.startsWith('/cache/'));
      expect(items.map((i) => i.path), ['/cache/lease.pdf', '/cache/notes.txt']);
      expect(classifySharedFiles(items).skipped, ['notes.txt: PrintBot prints PDF, Word (.docx) and photos']);
    });

    test('at most ten files from one share', () {
      final result = classifySharedFiles([for (var i = 1; i <= 12; i++) (path: '/c/p$i.png', mimeType: 'image/png')]);
      expect(result.files.length, 10);
      expect(result.skipped, ['p11.png: 10 files at a time', 'p12.png: 10 files at a time']);
    });
  });

  group('a shared file the app may not read (Android SecurityException) does not crash it', () {
    late ProviderContainer container;

    Future<void> pumpBridge(WidgetTester tester, {SessionState session = const SessionState.signedOut()}) async {
      Toasts.queue.value = const [];
      final router = GoRouter(routes: [
        GoRoute(path: '/', builder: (_, _) => const Text('Home')),
        GoRoute(path: '/share', builder: (_, _) => const Text('Print shared files')),
      ]);
      addTearDown(router.dispose);
      container = ProviderContainer(overrides: [sessionProvider.overrideWith(() => _FixedSession(session))]);
      addTearDown(container.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          theme: buildTheme(Brightness.light),
          routerConfig: router,
          builder: (context, child) => ShareIntentBridge(router: router, listen: true, child: ToastHost(child: child!)),
        ),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
    }

    List<(String, String?)> toasts() => [for (final t in Toasts.queue.value) (t.title, t.description)];

    testWidgets('shared at start: a friendly error, nothing waiting to print', (tester) async {
      _AndroidShare(tester, unreadable: 1).install();
      await pumpBridge(tester);
      expect(toasts(), [("Couldn't open that file", 'Try sharing it again, or add it from inside PrintBot.')]);
      expect(find.text("Couldn't open that file"), findsOne);
      expect(container.read(sharedFilesProvider).pending, isFalse);
      // Taken once: the count isn't shown again.
      await tester.pump(const Duration(seconds: 6));
      expect(toasts(), isEmpty);
    });

    testWidgets('shared while the app is open: the same error, the app keeps running', (tester) async {
      final android = _AndroidShare(tester)..install();
      await pumpBridge(tester);
      expect(toasts(), isEmpty);
      await android.shareWhileRunning(2);
      await tester.pump();
      expect(toasts(), [("Couldn't open 2 files", 'Try sharing them again, or add them from inside PrintBot.')]);
      expect(find.text('Home'), findsOne);
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('the readable files of the share still open; the error names the one left out', (tester) async {
      _AndroidShare(tester,
              unreadable: 1,
              initialMedia: '[{"path":"/data/cache/shared/1/lease.pdf","type":"file","mimeType":"application/pdf"}]')
          .install();
      await pumpBridge(tester, session: const SessionState(status: SessionStatus.signedIn, accessToken: 't', role: Role.user));
      await tester.pump();
      expect(container.read(sharedFilesProvider).files.map((f) => f.name), ['lease.pdf']);
      expect(find.text('Print shared files'), findsOne);
      expect(toasts(), [("Couldn't open that file", 'Try sharing it again, or add it from inside PrintBot.')]);
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('the share plugin itself failing: a friendly error too', (tester) async {
      _AndroidShare(tester, initialError: PlatformException(code: 'SecurityException', message: 'Permission Denial')).install();
      await pumpBridge(tester);
      expect(toasts(), [("Couldn't open what you shared", 'Try sharing it again, or add it from inside PrintBot.')]);
      expect(container.read(sharedFilesProvider).pending, isFalse);
      await tester.pump(const Duration(seconds: 6));
    });
  });

  group('biometric unlock', () {
    late FakeLocalAuth auth;
    late FakeApi api;

    Future<ProviderContainer> start({Map<String, Object> prefs = const {}, Map<String, String> secure = const {}}) async {
      SharedPreferences.setMockInitialValues(Map.of(prefs));
      FlutterSecureStorage.setMockInitialValues(Map.of(secure));
      auth = FakeLocalAuth();
      api = FakeApi();
      BiometricsController.auth = auth;
      final container = ProviderContainer(overrides: [
        preferencesProvider.overrideWithValue(await SharedPreferences.getInstance()),
        httpAdapterProvider.overrideWithValue(api),
      ]);
      addTearDown(container.dispose);
      container.read(sessionProvider);
      for (var i = 0; i < 100 && container.read(sessionProvider).status == SessionStatus.restoring; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      return container;
    }

    const stored = {'printbot.refresh_token': 'r1'};
    const enabled = {'printbot.biometrics_enabled': true, 'printbot.biometrics_account': 'u1', 'printbot.biometrics_name': 'Ananya'};

    test('a stored session with unlock on opens locked, with the name, and nothing is refreshed yet', () async {
      final c = await start(prefs: enabled, secure: stored);
      expect(c.read(sessionProvider).status, SessionStatus.locked);
      expect(c.read(sessionProvider).firstName, 'Ananya');
      expect(auth.prompts, 0);
    });

    test('unlock asks for the fingerprint, then refreshes the session', () async {
      final c = await start(prefs: enabled, secure: stored);
      expect(await c.read(sessionProvider.notifier).unlock(), isNull);
      expect(auth.prompts, 1);
      expect(c.read(sessionProvider).status, SessionStatus.signedIn);
    });

    test('a cancelled prompt stays locked without a message', () async {
      final c = await start(prefs: enabled, secure: stored);
      auth.succeed = false;
      expect(await c.read(sessionProvider.notifier).unlock(), '');
      expect(c.read(sessionProvider).status, SessionStatus.locked);
    });

    test('a refused refresh ends the session and says to use the password', () async {
      final c = await start(prefs: enabled, secure: stored);
      api.refreshStatus = 401;
      expect(await c.read(sessionProvider.notifier).unlock(), 'Your session has expired. Please sign in with your password.');
      expect(c.read(sessionProvider).status, SessionStatus.signedOut);
    });

    test('clearLocal forgets the stored session', () async {
      final c = await start(prefs: enabled, secure: stored);
      await c.read(sessionProvider.notifier).clearLocal();
      expect(c.read(sessionProvider).status, SessionStatus.signedOut);
      expect(await c.read(tokenStoreProvider).readRefreshToken(), anyOf(isNull, isEmpty));
    });

    test('without unlock on, a stored session restores straight away', () async {
      final c = await start(secure: stored);
      expect(c.read(sessionProvider).status, SessionStatus.signedIn);
    });

    test('another account signing in never inherits unlock', () async {
      final c = await start(prefs: enabled);
      await c.read(biometricsProvider.notifier).afterSignIn(account: 'someone-else', firstName: 'Rohan');
      expect(c.read(biometricsProvider).enabled, isFalse);
    });

    test('turning it on in Account asks first; cancelling leaves it off', () async {
      final c = await start();
      auth.succeed = false;
      expect(await c.read(biometricsProvider.notifier).setEnabled(true, account: 'u1', name: 'Ananya'), isFalse);
      expect(c.read(biometricsProvider).enabled, isFalse);
      auth.succeed = true;
      expect(await c.read(biometricsProvider.notifier).setEnabled(true, account: 'u1', name: 'Ananya'), isTrue);
      expect(c.read(biometricsProvider).enabled, isTrue);
      expect((await SharedPreferences.getInstance()).getBool('printbot.biometrics_enabled'), isTrue);
      expect((await c.read(biometricsProvider.notifier).kind()).name, 'your fingerprint');
    });
  });
}
