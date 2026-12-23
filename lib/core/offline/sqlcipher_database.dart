import 'dart:io';

import 'package:sqflite_sqlcipher/sqflite.dart' as sql;

import 'offline_database.dart';

/// The offline databases on the phone: SQLite with SQLCipher 4 (AES-256 pages, HMAC-SHA512 per page), from the
/// `sqflite_sqlcipher` plugin (Android: Maven Central's net.zetetic:sqlcipher-android). The key is a raw 256-bit key
/// (`x'…'`), so SQLCipher uses it as is instead of deriving one from a passphrase. Files live in the app's private
/// databases folder, which is left out of backups and device transfers (android/app/src/main/res/xml/).
class SqlCipherFiles implements OfflineDatabaseFiles {
  SqlCipherFiles({Future<String> Function()? directory}) : _directory = directory ?? sql.getDatabasesPath;

  final Future<String> Function() _directory;

  Future<String> _path(String name) async => '${await _directory()}/$name';

  @override
  Future<OfflineDatabase> open(String name, String key) async {
    final path = await _path(name);
    final sql.Database db;
    try {
      db = await sql.openDatabase(
        path,
        password: key,
        version: 1,
        // Deleted rows (a collected order's pickup code) are overwritten, not just unlinked.
        onConfigure: (db) => db.rawQuery('PRAGMA secure_delete = ON'),
        onCreate: (db, _) async {
          await db.execute('CREATE TABLE entries (kind TEXT NOT NULL, key TEXT NOT NULL, body TEXT NOT NULL, saved_at INTEGER NOT NULL, PRIMARY KEY (kind, key)) WITHOUT ROWID');
          await db.execute('CREATE INDEX entries_by_age ON entries (kind, saved_at)');
          await db.execute('CREATE TABLE meta (name TEXT PRIMARY KEY, value TEXT NOT NULL) WITHOUT ROWID');
        },
      );
    } on sql.DatabaseException catch (error) {
      // A wrong key reads as "file is not a database".
      throw OfflineKeyRejected(error);
    }
    // Never a plain SQLite file: without SQLCipher linked in, `cipher_version` is empty and nothing is kept.
    final version = await db.rawQuery('PRAGMA cipher_version');
    if (version.isEmpty || '${version.first.values.first ?? ''}'.isEmpty) {
      await db.close();
      await delete(name);
      throw StateError('SQLCipher is not available');
    }
    return _SqlCipherDatabase(db);
  }

  @override
  Future<void> delete(String name) async {
    final path = await _path(name);
    await sql.deleteDatabase(path);
    for (final suffix in const ['', '-journal', '-wal', '-shm']) {
      final file = File('$path$suffix');
      if (file.existsSync()) file.deleteSync();
    }
  }

  @override
  Future<List<String>> existing() async {
    final dir = Directory(await _directory());
    if (!dir.existsSync()) return const [];
    return [
      for (final entry in dir.listSync())
        if (entry is File)
          if (RegExp(r'^offline-[0-9a-f]+\.db$').firstMatch(entry.uri.pathSegments.last) case final match?) match.group(0)!,
    ];
  }
}

class _SqlCipherDatabase implements OfflineDatabase {
  _SqlCipherDatabase(this._db);
  final sql.Database _db;

  static OfflineRow _row(Map<String, Object?> row) => OfflineRow(
        kind: row['kind'] as String,
        key: row['key'] as String,
        body: row['body'] as String,
        savedAt: DateTime.fromMillisecondsSinceEpoch(row['saved_at'] as int),
      );

  @override
  Future<OfflineRow?> get(String kind, String key) async {
    final rows = await _db.rawQuery('SELECT kind, key, body, saved_at FROM entries WHERE kind = ? AND key = ?', [kind, key]);
    return rows.isEmpty ? null : _row(rows.first);
  }

  @override
  Future<void> put(OfflineRow row) => _db.rawInsert(
        'INSERT OR REPLACE INTO entries (kind, key, body, saved_at) VALUES (?, ?, ?, ?)',
        [row.kind, row.key, row.body, row.savedAt.millisecondsSinceEpoch],
      );

  @override
  Future<void> remove(String kind, [String? key]) async {
    if (key == null) {
      await _db.rawDelete('DELETE FROM entries WHERE kind = ?', [kind]);
    } else {
      await _db.rawDelete('DELETE FROM entries WHERE kind = ? AND key = ?', [kind, key]);
    }
  }

  @override
  Future<int> removeOlderThan(String kind, DateTime before) =>
      _db.rawDelete('DELETE FROM entries WHERE kind = ? AND saved_at < ?', [kind, before.millisecondsSinceEpoch]);

  @override
  Future<int> keepNewest(String kind, int count) => _db.rawDelete(
        'DELETE FROM entries WHERE kind = ? AND key NOT IN (SELECT key FROM entries WHERE kind = ? ORDER BY saved_at DESC, key LIMIT ?)',
        [kind, kind, count],
      );

  @override
  Future<String?> meta(String name) async {
    final rows = await _db.rawQuery('SELECT value FROM meta WHERE name = ?', [name]);
    return rows.isEmpty ? null : rows.first['value'] as String?;
  }

  @override
  Future<void> setMeta(String name, String value) => _db.rawInsert('INSERT OR REPLACE INTO meta (name, value) VALUES (?, ?)', [name, value]);

  @override
  Future<List<OfflineRow>> all() async => [for (final row in await _db.rawQuery('SELECT kind, key, body, saved_at FROM entries ORDER BY kind, key')) _row(row)];

  @override
  Future<void> close() => _db.close();
}
