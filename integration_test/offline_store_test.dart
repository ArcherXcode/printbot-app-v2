import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:printbot/core/auth/jwt.dart';
import 'package:printbot/core/offline/cache_policy.dart';
import 'package:printbot/core/offline/offline_store.dart';
import 'package:printbot/core/offline/sqlcipher_database.dart';
import 'package:sqflite_sqlcipher/sqflite.dart' as sql;

/// The offline copy's database on a phone (docs/offline.md): SQLCipher really encrypts it, a file opens only with its
/// key, accounts are kept apart, sign-out deletes everything, pruning and scrubbing work on the real tables.
///
///   flutter test integration_test/offline_store_test.dart -d emulator-5554
///
/// Uses its own folder and an in-memory stand-in for the secure storage: the app's own copy and key are not touched.
class _Secrets implements OfflineSecrets {
  final values = <String, String>{};

  @override
  Future<String?> read(String name) async => values[name];

  @override
  Future<void> write(String name, String value) async => values[name] = value;

  @override
  Future<void> delete(String name) async => values.remove(name);
}

const _marker = 'Ravi Print Hub plaintext marker';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  late SqlCipherFiles files;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('offline-test');
    files = SqlCipherFiles(directory: () async => dir.path);
  });

  tearDown(() async {
    if (dir.existsSync()) await dir.delete(recursive: true);
  });

  File fileOf(String account) => File('${dir.path}/${OfflineStore.fileName(account)}');

  Future<void> expectUnreadable(String path, String? password) async {
    Object? failure;
    try {
      final db = await sql.openDatabase(path, password: password, singleInstance: false);
      try {
        await db.rawQuery('SELECT count(*) FROM entries');
      } finally {
        await db.close();
      }
    } catch (error) {
      failure = error;
    }
    expect(failure, isNotNull, reason: 'opening without the right key must fail (${password == null ? 'no key' : 'another key'})');
  }

  test('encryption is applied: not an SQLite file, no plain text in it, and it opens only with its key', () async {
    final secrets = _Secrets();
    final store = OfflineStore(secrets: secrets, files: files);
    expect(await store.openFor('cust-1', Role.user), isTrue);
    await store.write(const CacheSlot(CacheKind.order, 'o1'), {'id': 'o1', 'status': 'READY', 'vendor': {'business_legal_name': _marker}});
    await store.write(const CacheSlot(CacheKind.pickupCode, 'o1'), {'code': '482913', 'valid_until': '2026-12-31T10:00:00Z'});

    final bytes = fileOf('cust-1').readAsBytesSync();
    expect(bytes.length, greaterThan(1024));
    expect(ascii.decode(bytes.sublist(0, 15), allowInvalid: true), isNot('SQLite format 3'), reason: 'a plain SQLite file starts with this header');
    final text = latin1.decode(bytes);
    expect(text, isNot(contains(_marker)));
    expect(text, isNot(contains('482913')));
    expect(text, isNot(contains('business_legal_name')));

    // Copies of the file (opening with a wrong key may delete the file it tries).
    final key = secrets.values[OfflineStore.keyName]!;
    for (final (name, password) in [('nokey', null), ('empty', ''), ('wrong', "x'${'0' * 64}'"), ('passphrase', key)]) {
      final copy = '${dir.path}/copy-$name.db';
      fileOf('cust-1').copySync(copy);
      await expectUnreadable(copy, password);
    }
    final good = '${dir.path}/copy-good.db';
    fileOf('cust-1').copySync(good);
    final db = await sql.openDatabase(good, password: "x'$key'", singleInstance: false);
    expect((await db.rawQuery('SELECT count(*) AS n FROM entries')).first['n'], 2, reason: 'the right key opens it');
    final version = await db.rawQuery('PRAGMA cipher_version');
    expect('${version.first.values.first}', startsWith('4.'), reason: 'SQLCipher 4');
    await db.close();
  });

  test('one database per account; switching deletes the previous one; wipe deletes the file and the key', () async {
    final secrets = _Secrets();
    final store = OfflineStore(secrets: secrets, files: files);
    await store.openFor('cust-1', Role.user);
    await store.write(const CacheSlot(CacheKind.order, 'o1'), {'id': 'o1'});
    expect(fileOf('cust-1').existsSync(), isTrue);

    await store.openFor('shop-1', Role.vendor);
    expect(fileOf('cust-1').existsSync(), isFalse, reason: "the customer's copy is gone");
    expect(fileOf('shop-1').existsSync(), isTrue);
    expect(await store.read(const CacheSlot(CacheKind.order, 'o1')), isNull);
    await store.write(const CacheSlot(CacheKind.vendorBoard, 'open'), [
      {'id': 'o9', 'status': 'PAID'},
    ]);
    expect(await store.read(const CacheSlot(CacheKind.vendorBoard, 'open')), isNotNull);

    await store.wipe();
    expect(await files.existing(), isEmpty);
    expect(dir.listSync().whereType<File>().where((f) => f.path.contains('offline-')), isEmpty, reason: 'no journal left either');
    expect(secrets.values, isEmpty);

    // A file left without its key (key lost): replaced by an empty one.
    await store.openFor('cust-1', Role.user);
    await store.write(const CacheSlot(CacheKind.order, 'o2'), {'id': 'o2'});
    secrets.values.remove(OfflineStore.keyName);
    final again = OfflineStore(secrets: secrets, files: SqlCipherFiles(directory: () async => dir.path));
    expect(await again.openFor('cust-1', Role.user), isTrue);
    expect(await again.read(const CacheSlot(CacheKind.order, 'o2')), isNull);
  });

  test('pruning and scrubbing on the real tables', () async {
    var now = DateTime(2026, 12, 1);
    final store = OfflineStore(secrets: _Secrets(), files: files, clock: () => now);
    await store.openFor('cust-1', Role.user);
    await store.write(const CacheSlot(CacheKind.order, 'old'), {'id': 'old'});
    now = now.add(const Duration(days: 29));
    for (var i = 0; i < 5; i++) {
      now = now.add(const Duration(minutes: 1));
      await store.write(CacheSlot(CacheKind.notifications, '$i'), {'items': <Object>[]});
    }
    await store.write(const CacheSlot(CacheKind.profile, 'me'), {
      'id': 'cust-1',
      'first_name': 'Meera',
      'password': 'Str0ng!Passw0rd',
      'access_token': 'eyJ.secret',
      'profile_image_url': '/v1/api/users/photo.png',
      'vendor': {'bank_account_number': '123456789012', 'gstin': '29ABCDE1234F1Z5'},
    });
    now = now.add(const Duration(days: 2));
    await store.prune();
    final rows = await store.debugRows();
    expect(rows.where((row) => row.key == 'old'), isEmpty, reason: 'older than 30 days');
    expect([for (final row in rows) if (row.kind == 'notifications') row.key]..sort(), ['2', '3', '4']);
    final profile = rows.firstWhere((row) => row.kind == 'profile').body;
    expect(profile, contains('Meera'));
    for (final secret in ['Str0ng!Passw0rd', 'eyJ.secret', 'photo.png', '123456789012', '29ABCDE1234F1Z5']) {
      expect(profile, isNot(contains(secret)));
    }
  });

  test('the key in the real secure storage round-trips (a test name, deleted after)', () async {
    const secrets = SecureOfflineSecrets();
    const name = 'printbot.offline.integration-test';
    await secrets.write(name, 'a' * 64);
    expect(await secrets.read(name), 'a' * 64);
    await secrets.delete(name);
    expect(await secrets.read(name), isNull);
  });
}
