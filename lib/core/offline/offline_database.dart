/// The offline copy's storage, behind two small interfaces: [SqlCipherFiles] (lib/core/offline/sqlcipher_database.dart)
/// on phones, an in-memory stand-in in the unit tests. The on-device tests (integration_test/offline_store_test.dart)
/// run the SQLCipher one.
library;

/// One stored entry: the kind and key it is filed under, the scrubbed JSON text, and when it was saved.
class OfflineRow {
  const OfflineRow({required this.kind, required this.key, required this.body, required this.savedAt});
  final String kind, key, body;
  final DateTime savedAt;
}

/// An open, keyed database of one account.
abstract interface class OfflineDatabase {
  Future<OfflineRow?> get(String kind, String key);

  /// Adds or replaces the entry.
  Future<void> put(OfflineRow row);

  /// One entry, or every entry of [kind] when [key] is null.
  Future<void> remove(String kind, [String? key]);

  /// Entries of [kind] saved before [before]; returns how many went.
  Future<int> removeOlderThan(String kind, DateTime before);

  /// Keeps the [count] newest entries of [kind]; returns how many went.
  Future<int> keepNewest(String kind, int count);

  Future<String?> meta(String name);
  Future<void> setMeta(String name, String value);

  /// Every entry (tests and the store's own checks).
  Future<List<OfflineRow>> all();

  Future<void> close();
}

/// Thrown by [OfflineDatabaseFiles.open] when the file exists but the key doesn't open it (or it isn't a database).
class OfflineKeyRejected implements Exception {
  const OfflineKeyRejected([this.cause]);
  final Object? cause;

  @override
  String toString() => 'OfflineKeyRejected';
}

/// Where the databases live, by file name (`offline-<hash>.db`).
abstract interface class OfflineDatabaseFiles {
  /// Opens [name] with [key] (`x'<64 hex digits>'`, a raw 256-bit key), creating it when it doesn't exist.
  Future<OfflineDatabase> open(String name, String key);

  /// Deletes [name] and its journal files; nothing happens when it doesn't exist.
  Future<void> delete(String name);

  /// The offline databases present (file names).
  Future<List<String>> existing();
}
