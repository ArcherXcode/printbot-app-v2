import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:math';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../auth/jwt.dart';
import 'cache_policy.dart';
import 'offline_database.dart';
import 'sqlcipher_database.dart';

/// Where the database key and the signed-in account's id are kept: the Keystore-backed secure storage on phones.
abstract interface class OfflineSecrets {
  Future<String?> read(String name);
  Future<void> write(String name, String value);
  Future<void> delete(String name);
}

class SecureOfflineSecrets implements OfflineSecrets {
  const SecureOfflineSecrets([this._storage = const FlutterSecureStorage()]);
  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String name) => _storage.read(key: name);

  @override
  Future<void> write(String name, String value) => _storage.write(key: name, value: value);

  @override
  Future<void> delete(String name) => _storage.delete(key: name);
}

/// A stored value and when it was saved.
class CachedValue {
  const CachedValue(this.json, this.savedAt);
  final Object? json;
  final DateTime savedAt;
}

/// The account whose copy is on the phone (for opening the app offline): its id and role.
class OfflineAccount {
  const OfflineAccount(this.id, this.role);
  final String id;
  final Role role;
}

/// The encrypted offline copy of what the app last showed (docs/offline.md).
///
/// - One SQLCipher database per signed-in account (`offline-<sha256 of the id>.db`), never more than one on the phone:
///   opening another account's deletes the previous one's. Admins get none.
/// - Its key is 32 random bytes made on first use and kept only in the secure storage (Android Keystore); it is never
///   logged. A key that can't be read, or a database it doesn't open, means starting again with an empty one.
/// - Sign-out, account switch, account deletion and an expired session delete the database, its key and the
///   account record ([wipe]).
/// - Entries older than [cacheMaxAge], and past each kind's [CacheKind.maxEntries], are pruned.
/// - What is written is scrubbed first ([scrubForCache]): no tokens, passwords, files or file links, legal-document
///   keys, bank or tax details, or payment secrets.
class OfflineStore {
  OfflineStore({required OfflineSecrets this.secrets, required OfflineDatabaseFiles this.files, DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  /// A store that never keeps anything (tests, platforms without SQLCipher).
  OfflineStore.disabled()
      : secrets = null,
        files = null,
        _clock = DateTime.now;

  static const keyName = 'printbot.offline.key';
  static const accountName = 'printbot.offline.account';

  final OfflineSecrets? secrets;
  final OfflineDatabaseFiles? files;
  final DateTime Function() _clock;

  OfflineDatabase? _db;
  String? _account;
  Role? _role;
  int _generation = 0;
  Future<void> _serial = Future.value();

  bool get enabled => files != null && secrets != null;

  /// A database is open: reads and writes go to it.
  bool get isOpen => _db != null;
  String? get account => _account;

  /// Changes whenever the open database changes (opened, wiped). A write made for an older generation is dropped, so
  /// an answer that arrives after sign-out is never stored for whoever signs in next.
  int get generation => _generation;

  /// The database file of [account].
  static String fileName(String account) => 'offline-${sha256.convert(utf8.encode(account)).toString().substring(0, 32)}.db';

  /// Opening, wiping and pruning one after the other. A store that keeps nothing has nothing to order (and never chains
  /// futures across zones: widget tests mix fake and real time).
  Future<T> _locked<T>(Future<T> Function() run) {
    if (!enabled) return run();
    final result = _serial.then((_) => run());
    _serial = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  static void _log(String what, Object? error) {
    // Only the kind of failure: messages may carry paths, never anything of the key.
    if (kDebugMode) debugPrint('[offline] $what${error != null ? ': ${error.runtimeType}' : ''}');
  }

  /// Opens [account]'s database (creating it and its key when needed). Another account's copy is deleted first;
  /// for an admin everything is deleted and nothing opens. False when the store can't be used.
  Future<bool> openFor(String account, Role? role) => _locked(() async {
        final secrets = this.secrets, files = this.files;
        if (secrets == null || files == null) return false;
        if (!cachesFor(role)) {
          await _wipeNow();
          return false;
        }
        if (_db != null && _account == account) {
          _role = role;
          return true;
        }
        try {
          final previous = await _readAccount(tolerant: true);
          if (previous == null || previous.id != account) {
            // Someone else's copy (or a leftover): gone before anything of this account is written.
            await _wipeNow();
          } else {
            await _closeNow();
          }
          final name = fileName(account);
          String? key;
          try {
            key = await secrets.read(keyName);
          } catch (error) {
            _log('key unreadable, starting again', error);
            key = null;
          }
          if (key == null || !RegExp(r'^[0-9a-f]{64}$').hasMatch(key)) {
            // A database without its key can't be read by anyone: start with a new one.
            await _deleteFiles();
            key = _newKey();
            await secrets.write(keyName, key);
          }
          OfflineDatabase db;
          try {
            db = await files.open(name, "x'$key'");
          } on OfflineKeyRejected catch (error) {
            _log('database not readable with its key, starting again', error);
            await files.delete(name);
            key = _newKey();
            await secrets.write(keyName, key);
            db = await files.open(name, "x'$key'");
          }
          final owner = await db.meta('account');
          if (owner != null && owner != account) {
            await db.close();
            await files.delete(name);
            db = await files.open(name, "x'$key'");
          }
          if (owner != account) await db.setMeta('account', account);
          await secrets.write(accountName, jsonEncode({'id': account, 'role': role!.name}));
          _db = db;
          _account = account;
          _role = role;
          _generation++;
          await _pruneNow();
          return true;
        } catch (error) {
          _log('store unavailable', error);
          await _closeNow();
          return false;
        }
      });

  /// The account whose copy is on the phone, if there is one and it can be opened.
  Future<OfflineAccount?> lastAccount() => _locked(() => _readAccount(tolerant: true));

  Future<OfflineAccount?> _readAccount({required bool tolerant}) async {
    final secrets = this.secrets;
    if (secrets == null) return null;
    try {
      final raw = await secrets.read(accountName);
      if (raw == null) return null;
      final json = jsonDecode(raw);
      if (json is! Map) return null;
      final id = json['id'], role = Role.values.where((r) => r.name == json['role']).firstOrNull;
      return id is String && id.isNotEmpty && role != null ? OfflineAccount(id, role) : null;
    } catch (error) {
      if (!tolerant) rethrow;
      _log('account record unreadable', error);
      return null;
    }
  }

  /// Deletes every offline database on the phone, its key and the account record.
  Future<void> wipe() => _locked(_wipeNow);

  Future<void> _wipeNow() async {
    _generation++;
    await _closeNow();
    final secrets = this.secrets;
    if (secrets == null || files == null) return;
    try {
      await _deleteFiles();
    } catch (error) {
      _log('delete failed', error);
    }
    for (final name in const [keyName, accountName]) {
      try {
        await secrets.delete(name);
      } catch (error) {
        _log('secret delete failed', error);
      }
    }
  }

  Future<void> _deleteFiles() async {
    final files = this.files;
    if (files == null) return;
    for (final name in await files.existing()) {
      await files.delete(name);
    }
  }

  Future<void> _closeNow() async {
    final db = _db;
    _db = null;
    _account = null;
    _role = null;
    if (db != null) {
      try {
        await db.close();
      } catch (error) {
        _log('close failed', error);
      }
    }
  }

  static String _newKey() {
    final random = Random.secure();
    return [for (var i = 0; i < 32; i++) random.nextInt(256).toRadixString(16).padLeft(2, '0')].join();
  }

  /// Whether [slot] is kept for the account that is open.
  bool keeps(CacheSlot slot) => _db != null && slot.kind.allows(_role);

  /// The saved copy of [slot], or null (nothing saved, too old, or no database open).
  Future<CachedValue?> read(CacheSlot slot) async {
    final db = _db;
    if (db == null || !slot.kind.allows(_role)) return null;
    try {
      final row = await db.get(slot.kind.name, slot.key);
      if (row == null) return null;
      if (_clock().difference(row.savedAt) > slot.kind.maxAge) {
        await db.remove(slot.kind.name, slot.key);
        return null;
      }
      return CachedValue(jsonDecode(row.body), row.savedAt);
    } catch (error) {
      _log('read failed', error);
      return null;
    }
  }

  /// Saves [value] (scrubbed) as [slot]'s copy. Dropped when no database is open, the kind isn't kept for this role,
  /// or [generation] (taken when the request started) is no longer current.
  Future<void> write(CacheSlot slot, Object? value, {int? generation}) async {
    final db = _db;
    if (db == null || !slot.kind.allows(_role) || (generation != null && generation != _generation)) return;
    try {
      await db.put(OfflineRow(kind: slot.kind.name, key: slot.key, body: jsonEncode(scrubForCache(value)), savedAt: _clock()));
      await db.keepNewest(slot.kind.name, slot.kind.maxEntries);
    } catch (error) {
      _log('write failed', error);
    }
  }

  /// Forgets [slot].
  Future<void> remove(CacheSlot slot) async {
    final db = _db;
    if (db == null) return;
    try {
      await db.remove(slot.kind.name, slot.key);
    } catch (error) {
      _log('remove failed', error);
    }
  }

  /// Drops entries older than [cacheMaxAge] and past each kind's limit.
  Future<void> prune() => _locked(_pruneNow);

  Future<void> _pruneNow() async {
    final db = _db;
    if (db == null) return;
    final now = _clock();
    try {
      for (final kind in CacheKind.values) {
        if (!kind.allows(_role)) {
          await db.remove(kind.name);
          continue;
        }
        await db.removeOlderThan(kind.name, now.subtract(kind.maxAge));
        await db.keepNewest(kind.name, kind.maxEntries);
      }
    } catch (error) {
      _log('prune failed', error);
    }
  }

  /// Every stored entry (tests and checks).
  @visibleForTesting
  Future<List<OfflineRow>> debugRows() async => await _db?.all() ?? const [];
}

/// The phone's offline store: SQLCipher on Android and iOS; elsewhere (unit tests on a computer) one that keeps nothing.
final offlineStoreProvider = Provider<OfflineStore>((ref) {
  if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) return OfflineStore(secrets: const SecureOfflineSecrets(), files: SqlCipherFiles());
  return OfflineStore.disabled();
});
