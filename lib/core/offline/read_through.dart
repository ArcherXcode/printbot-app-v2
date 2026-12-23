import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/api_error.dart';
import '../api/json.dart';
import 'cache_policy.dart';
import 'network_status.dart';
import 'offline_store.dart';

/// When the data a screen shows was saved (the saved copy's time) or fetched (now), per [CacheSlot]: the offline
/// banner's "showing what was saved at 7:25 pm".
class DataAsOfController extends Notifier<Map<CacheSlot, DateTime>> {
  @override
  Map<CacheSlot, DateTime> build() => const {};

  void mark(CacheSlot slot, DateTime at) {
    if (state[slot] == at) return;
    state = {...state, slot: at};
  }
}

final dataAsOfProvider = NotifierProvider<DataAsOfController, Map<CacheSlot, DateTime>>(DataAsOfController.new);

/// What the read-through remembers between a provider's builds (dropped at sign-out with every other provider).
class _ReadThroughMemory {
  /// Slots the network answered in this run: their next load asks the network first.
  final warm = <CacheSlot>{};

  /// A newer answer (or a refusal) that arrived after the saved copy was shown, for the next build.
  final pending = <CacheSlot, ({Object? value, Object? error})>{};
}

final _memoryProvider = Provider<_ReadThroughMemory>((ref) => _ReadThroughMemory());

/// A query with the phone's saved copy behind it (docs/offline.md), for a FutureProvider's body:
///
/// - first load in this run: the saved copy at once when there is one, then the network's answer replaces it (saved
///   again); without a saved copy, the network as usual;
/// - later loads (pull to refresh, polling, invalidation): the network first; when it can't be reached, the saved copy;
/// - no answer and nothing saved: the error, as before;
/// - a 403/404 for something saved removes it (the account can't have it any more);
/// - when the connection comes back, the provider loads again.
///
/// [fetch] must not use `ref` (watch what it needs before calling this). [slot] null: not kept (a search).
Future<T> readThrough<T>(
  Ref ref,
  CacheSlot? slot,
  Future<T> Function() fetch, {
  required Object? Function(T value) encode,
  required T Function(Object? json) decode,
}) async {
  ref.listen(networkStatusProvider.select((network) => network.online), (was, online) {
    if (was == false && online) ref.invalidateSelf();
  });
  final store = ref.read(offlineStoreProvider);
  if (slot == null || !store.keeps(slot)) return fetch();
  final memory = ref.read(_memoryProvider);
  final asOf = ref.read(dataAsOfProvider.notifier);

  final pending = memory.pending.remove(slot);
  if (pending != null) {
    if (pending.error != null) throw pending.error!;
    return pending.value as T;
  }

  final generation = store.generation;
  Future<T> network() async {
    final value = await fetch();
    await store.write(slot, encode(value), generation: generation);
    memory.warm.add(slot);
    asOf.mark(slot, DateTime.now());
    return value;
  }

  Future<T> savedInstead(ApiError error) async {
    final saved = await store.read(slot);
    if (saved == null) throw error;
    asOf.mark(slot, saved.savedAt);
    return decode(saved.json);
  }

  if (memory.warm.contains(slot)) {
    try {
      return await network();
    } on ApiError catch (error) {
      if (!error.isOffline) rethrow;
      return savedInstead(error);
    }
  }

  final saved = await store.read(slot);
  if (saved == null) {
    try {
      return await network();
    } on ApiError catch (error) {
      // Saved meanwhile by another screen's load of the same slot.
      if (!error.isOffline) rethrow;
      return savedInstead(error);
    }
  }

  // The saved copy now, the network's answer as soon as it comes.
  final T value;
  try {
    value = decode(saved.json);
  } catch (_) {
    await store.remove(slot);
    return network();
  }
  asOf.mark(slot, saved.savedAt);
  unawaited(network().then((fresh) {
    if (!ref.mounted) return;
    memory.pending[slot] = (value: fresh, error: null);
    ref.invalidateSelf();
  }, onError: (Object error) {
    if (error is ApiError && (error.status == 403 || error.status == 404)) {
      unawaited(store.remove(slot));
      if (!ref.mounted) return;
      memory.pending[slot] = (value: null, error: error);
      ref.invalidateSelf();
    }
    // Offline: the saved copy stays (the provider loads again when the connection is back). Server errors: it stays too.
  }));
  return value;
}

/// The oldest time among [slots] that have data on screen, or null.
DateTime? oldestAsOf(Map<CacheSlot, DateTime> asOf, Iterable<CacheSlot> slots) {
  DateTime? oldest;
  for (final slot in slots) {
    final at = asOf[slot];
    if (at != null && (oldest == null || at.isBefore(oldest))) oldest = at;
  }
  return oldest;
}

// The usual shapes, to and from what is stored.
Object? encodeJson(Json value) => value;
Json decodeJson(Object? json) => asJson(json);
Object? encodeJsonList(List<Json> value) => value;
List<Json> decodeJsonList(Object? json) => asJsonList(json);
Object? encodeJsonPage(PageOf<Json> page) => {'items': page.items, 'page': page.page, 'limit': page.limit, 'total': page.total};
PageOf<Json> decodeJsonPage(Object? json) => PageOf.fromJson(json, (item) => item);
