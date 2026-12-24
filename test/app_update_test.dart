import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:printbot/core/config.dart';
import 'package:printbot/features/update/app_update.dart';

/// Answers latest.json and the APKs from memory.
class _Server implements HttpClientAdapter {
  final Map<String, List<int>> files = {};
  final List<String> asked = [];
  bool down = false;

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final name = options.uri.pathSegments.last;
    asked.add(name);
    if (down) throw const SocketException('no internet');
    final body = files[name];
    return body == null ? ResponseBody.fromString('', 404) : ResponseBody.fromBytes(body, 200);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const paths = MethodChannel('plugins.flutter.io/path_provider');
  final source = Uri.parse(AppConfig.updatesUrl);
  late _Server server;
  late Directory temp;
  late bool supported, allowed;
  late List<String> installed;

  void announce(int build, List<int> apk, {String? sum, String abi = 'arm64-v8a'}) {
    server.files['app-$build.apk'] = apk;
    server.files[source.pathSegments.last] = utf8.encode(jsonEncode({
      'version': '1.0.$build',
      'build': build,
      'notes': ['Better'],
      'files': {
        abi: {'url': '${source.resolve('app-$build.apk')}', 'size': apk.length, 'sha256': sum ?? '${sha256.convert(apk)}'},
      },
    }));
  }

  setUp(() {
    server = _Server();
    temp = Directory.systemTemp.createTempSync('printbot-update');
    supported = allowed = true;
    installed = [];
    messenger.setMockMethodCallHandler(paths, (_) async => temp.path);
    messenger.setMockMethodCallHandler(updateChannel, (call) async {
      switch (call.method) {
        case 'info':
          return {'supported': supported, 'abis': ['arm64-v8a', 'armeabi-v7a']};
        case 'canInstall':
          return allowed;
        case 'install':
          installed.add(File((call.arguments as Map)['path'] as String).readAsStringSync());
      }
      return null;
    });
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(paths, null);
    messenger.setMockMethodCallHandler(updateChannel, null);
    temp.deleteSync(recursive: true);
  });

  ProviderContainer app({int build = 9}) {
    final container = ProviderContainer(overrides: [
      updateHttpProvider.overrideWithValue(Dio()..httpClientAdapter = server),
      installedBuildProvider.overrideWithValue(build),
    ]);
    addTearDown(container.dispose);
    container.listen(appUpdateProvider, (_, _) {});
    return container;
  }

  UpdateState state(ProviderContainer c) => c.read(appUpdateProvider);
  AppUpdateController updates(ProviderContainer c) => c.read(appUpdateProvider.notifier);

  test('a newer build is offered, downloaded, checked and handed to Android', () async {
    announce(10, utf8.encode('new app'));
    final c = app();
    await updates(c).check();
    expect(state(c).phase, UpdatePhase.available);
    expect(state(c).update!.notes, ['Better']);
    await updates(c).install();
    expect(state(c).phase, UpdatePhase.installing);
    expect(installed, ['new app']);
    // Back without updating: it can be tried again, without a second download.
    await updates(c).resumed();
    expect(state(c).phase, UpdatePhase.available);
    await updates(c).install();
    expect(server.asked.where((name) => name == 'app-10.apk'), hasLength(1));
  });

  test('the same or an older build, or nothing announced, is up to date', () async {
    for (final build in [8, 9]) {
      announce(build, [1]);
      final c = app();
      await updates(c).check();
      expect(state(c).phase, UpdatePhase.current, reason: 'build $build');
    }
    server.files.clear();
    final c = app();
    await updates(c).check();
    expect(state(c).phase, UpdatePhase.current);
  });

  test('no file for this processor: nothing is offered', () async {
    announce(10, [1], abi: 'x86_64');
    final c = app();
    await updates(c).check();
    expect(state(c).phase, UpdatePhase.current);
  });

  test('a store build never asks the server', () async {
    supported = false;
    announce(10, [1]);
    final c = app();
    await updates(c).check();
    expect(state(c).phase, UpdatePhase.unsupported);
    expect(server.asked, isEmpty);
  });

  test('a download that is not the announced file is never installed', () async {
    announce(10, utf8.encode('tampered'), sum: 'a' * 64);
    final c = app();
    await updates(c).check();
    await updates(c).install();
    expect(state(c).phase, UpdatePhase.failed);
    expect(installed, isEmpty);
    expect(File('${temp.path}/updates/printbot.apk').existsSync(), isFalse);
  });

  test('without the install permission it waits, and goes on when the person comes back', () async {
    announce(10, utf8.encode('new app'));
    allowed = false;
    final c = app();
    await updates(c).check();
    await updates(c).install();
    expect(state(c).phase, UpdatePhase.permission);
    await updates(c).resumed();
    expect(installed, isEmpty);
    allowed = true;
    await updates(c).resumed();
    expect(installed, ['new app']);
  });

  test('a version announced after the download replaces it', () async {
    announce(10, utf8.encode('ten'));
    final c = app();
    await updates(c).check();
    await updates(c).install();
    await updates(c).resumed();
    announce(11, utf8.encode('eleven'));
    await updates(c).check(force: true);
    await updates(c).install();
    expect(installed, ['ten', 'eleven']);
  });

  test('offline: says so, and works on the next try', () async {
    announce(10, utf8.encode('new app'));
    server.down = true;
    final c = app();
    await updates(c).check();
    expect(state(c).phase, UpdatePhase.failed);
    server.down = false;
    await updates(c).check();
    expect(state(c).phase, UpdatePhase.available);
    server.down = true;
    await updates(c).install();
    expect(state(c).phase, UpdatePhase.failed);
    server.down = false;
    await updates(c).install();
    expect(installed, ['new app']);
  });

  test('latest.json with a file on another server, plain http or no checksum is refused', () {
    Map<String, Object?> json(String url, {String? sum}) => {
          'version': '1.0.10',
          'build': 10,
          'files': {'arm64-v8a': {'url': url, 'size': 1, 'sha256': sum ?? 'a' * 64}},
        };
    final from = Uri.parse('https://downloads.printbot.cloud/android/latest.json');
    expect(AppUpdate.tryParse(json('https://downloads.printbot.cloud/android/a.apk'), from), isNotNull);
    expect(AppUpdate.tryParse(json('https://example.com/a.apk'), from), isNull);
    expect(AppUpdate.tryParse(json('http://downloads.printbot.cloud/android/a.apk'), from), isNull);
    expect(AppUpdate.tryParse(json('https://downloads.printbot.cloud/android/a.apk', sum: 'x'), from), isNull);
    expect(AppUpdate.tryParse('nonsense', from), isNull);
  });
}
