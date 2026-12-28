import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_error.dart';
import '../../core/api/json.dart';
import '../../core/auth/session.dart';
import '../../core/format.dart' show joinAddress, toFiniteNumber;
import '../../core/offline/cache_policy.dart';
import '../../core/offline/network_status.dart';
import '../../core/offline/offline_store.dart';
import '../../core/offline/read_through.dart';
import '../checkout/rules.dart' show formatShopTime, formatTurnaround, isAllDayHours, toBool;
import 'location.dart';
import 'places.dart';

// Shared with checkout (expoPrintbotApp lib/checkout/vendorFormat.ts) and core formats.
export '../../core/format.dart' show joinAddress, toFiniteNumber;
export '../checkout/rules.dart' show formatShopHours, formatShopTime, formatTurnaround, isAllDayHours, toBool;
export '../device/contact.dart' show callPhone, openDirections;

// ---------------------------------------------------------------------------------------------------------------------
// expoPrintbotApp lib/checkout/vendorFormat.ts
// ---------------------------------------------------------------------------------------------------------------------



enum OpenTone { open, closed, closedNow }

class OpenState {
  const OpenState(this.label, this.tone);
  final String label;
  final OpenTone tone;
}

/// `is_open` is the vendor's manual switch; `is_open_now` also checks opening hours (IST).
OpenState vendorOpenState(Object? isOpen, Object? isOpenNow) {
  final manualOpen = isOpen == null ? true : toBool(isOpen);
  final openNow = isOpenNow == null ? manualOpen : toBool(isOpenNow);
  if (openNow) return const OpenState('Open now', OpenTone.open);
  if (manualOpen) return const OpenState('Closed now', OpenTone.closedNow);
  return const OpenState('Closed', OpenTone.closed);
}

/// Great-circle distance in km (haversine).
double distanceKmBetween(Coords from, Coords to) {
  const rad = math.pi / 180;
  final dLat = (to.lat - from.lat) * rad;
  final dLng = (to.lng - from.lng) * rad;
  final h = math.pow(math.sin(dLat / 2), 2) + math.cos(from.lat * rad) * math.cos(to.lat * rad) * math.pow(math.sin(dLng / 2), 2);
  return 6371.0088 * 2 * math.asin(math.min(1, math.sqrt(h)));
}

/// "450 m" / "2.4 km" / "12 km".
String? formatDistance(Object? distanceKm, [Object? distanceMeters]) {
  final km = toFiniteNumber(distanceKm);
  final meters = toFiniteNumber(distanceMeters);
  final value = km ?? (meters != null ? meters / 1000 : null);
  if (value == null) return null;
  if (value < 1) return '${math.max(10, ((value * 1000) / 10).round() * 10)} m';
  return '${value.toStringAsFixed(value < 10 ? 1 : 0)} km';
}




// ---------------------------------------------------------------------------------------------------------------------
// expoPrintbotApp components/home/ShopRow.tsx `ShopRowData` + lib/checkout/shops.ts
// ---------------------------------------------------------------------------------------------------------------------

class ShopRowData {
  const ShopRowData({
    required this.id,
    required this.name,
    required this.address,
    required this.openLabel,
    required this.isOpen,
    this.opensAt,
    this.rating,
    this.ratingCount = 0,
    this.distance,
    this.eta,
    this.queueLength,
    this.badge,
    this.offer,
    this.etaMinutes,
    this.distanceKm,
  });

  final String id, name, address, openLabel;
  final bool isOpen;

  /// "Opens 9:00 AM" for closed shops.
  final String? opensAt;
  final double? rating;
  final int ratingCount;
  final String? distance, eta;
  final int? queueLength;
  final String? badge;

  /// The shop's offer running now, in a sentence.
  final String? offer;
  final double? etaMinutes, distanceKm;

  ShopRowData withBadge(String? badge) => ShopRowData(
        id: id,
        name: name,
        address: address,
        openLabel: openLabel,
        isOpen: isOpen,
        opensAt: opensAt,
        rating: rating,
        ratingCount: ratingCount,
        distance: distance,
        eta: eta,
        queueLength: queueLength,
        badge: badge,
        offer: offer,
        etaMinutes: etaMinutes,
        distanceKm: distanceKm,
      );
}

/// `origin` is the device's exact position: the API measures from a point rounded to ~100 m (so nearby users share a
/// cache entry), which would disagree with the shop page by up to ~80 m.
ShopRowData toShopRow(Json item, [Coords? origin]) {
  final open = vendorOpenState(item['is_open'], item['is_open_now']);
  final opening = formatShopTime(asString(item['opening_time']));
  final lat = toFiniteNumber(item['latitude']), lng = toFiniteNumber(item['longitude']);
  final meters = toFiniteNumber(item['distance_meters']);
  final serverKm = toFiniteNumber(item['distance_km']) ?? (meters != null ? meters / 1000 : null);
  final distanceKm = origin != null && lat != null && lng != null ? distanceKmBetween(origin, Coords(lat, lng)) : serverKm;
  final name = asString(item['business_legal_name'])?.trim();
  final address = joinAddress([item['address_line_1'], item['city']]);
  return ShopRowData(
    id: '${item['id']}',
    name: name == null || name.isEmpty ? 'Print shop' : name,
    address: address.isEmpty ? 'Address not shared' : address,
    openLabel: open.label,
    isOpen: open.tone == OpenTone.open,
    opensAt: open.tone == OpenTone.open
        ? null
        : (open.tone == OpenTone.closedNow && opening != null && !isAllDayHours(asString(item['opening_time']), asString(item['closing_time'])) ? 'Opens $opening' : 'Closed'),
    rating: toFiniteNumber(item['rating']),
    ratingCount: toFiniteNumber(item['rating_count'])?.round() ?? 0,
    distance: formatDistance(distanceKm),
    eta: formatTurnaround(item['estimated_wait_minutes']),
    queueLength: toFiniteNumber(item['queue_length'])?.round(),
    offer: asString(asJson(item['offer'])['summary']),
    etaMinutes: toFiniteNumber(item['estimated_wait_minutes']),
    distanceKm: distanceKm,
  );
}

/// API sort for each Home chip; "recommended" is ordered on the client.
String apiSortFor(ShopSort sort) => sort == ShopSort.recommended ? 'nearest' : sort.name;

const _big = 9007199254740991.0;

/// Recommended = open now first, then fastest, then nearest (§5). Other sorts keep the API order but still sink closed
/// shops. The fastest open shop gets a "Fastest" badge.
List<ShopRowData> arrangeShops(List<ShopRowData> rows, ShopSort sort) {
  int cmpBool(ShopRowData a, ShopRowData b) => (b.isOpen ? 1 : 0) - (a.isOpen ? 1 : 0);
  final indexed = [for (var i = 0; i < rows.length; i++) (i, rows[i])];
  indexed.sort((x, y) {
    final a = x.$2, b = y.$2;
    var c = cmpBool(a, b);
    if (c == 0 && sort == ShopSort.recommended) {
      c = (a.etaMinutes ?? _big).compareTo(b.etaMinutes ?? _big);
      if (c == 0) c = (a.distanceKm ?? _big).compareTo(b.distanceKm ?? _big);
    }
    // Stable, like Array.prototype.sort.
    return c != 0 ? c : x.$1 - y.$1;
  });
  ShopRowData? fastest;
  for (final row in rows) {
    if (!row.isOpen || row.etaMinutes == null) continue;
    if (fastest == null || row.etaMinutes! < (fastest.etaMinutes ?? _big)) fastest = row;
  }
  return [for (final (_, row) in indexed) row.withBadge(fastest != null && rows.length > 1 && row.id == fastest.id ? 'Fastest' : null)];
}

// ---------------------------------------------------------------------------------------------------------------------
// The shop list (expoPrintbotApp lib/assetHooksApis/cataloge/hooks.ts `useVendorsInfinite`): pages of 20, the previous
// list kept on screen while only the service filter changes, a cache per query for a few minutes, one retry.
// ---------------------------------------------------------------------------------------------------------------------

@immutable
class ShopQuery {
  const ShopQuery({required this.lat, required this.lng, required this.sort, this.service, this.q, this.radiusKm = 10, this.limit = 20});

  final double lat, lng;
  final String sort;
  final String? service, q;
  final int radiusKm, limit;

  ShopQuery withoutService() => ShopQuery(lat: lat, lng: lng, sort: sort, q: q, radiusKm: radiusKm, limit: limit);

  Map<String, Object?> params(int page) =>
      {'lat': lat, 'lng': lng, 'radius_km': radiusKm, 'sort': sort, 'limit': limit, 'service': service, 'q': q, 'page': page};

  @override
  bool operator ==(Object other) =>
      other is ShopQuery &&
      other.lat == lat &&
      other.lng == lng &&
      other.sort == sort &&
      other.service == service &&
      other.q == q &&
      other.radiusKm == radiusKm &&
      other.limit == limit;

  @override
  int get hashCode => Object.hash(lat, lng, sort, service, q, radiusKm, limit);
}

class ShopPage {
  const ShopPage({required this.items, required this.page, required this.limit, required this.total, this.serviceIgnored = false});
  final List<Json> items;
  final int page, limit, total;

  /// The API doesn't know the `service` filter yet (it answered 400), so this is every shop.
  final bool serviceIgnored;

  ShopPage ignoringService() => ShopPage(items: items, page: page, limit: limit, total: total, serviceIgnored: true);
}

/// The next page to ask for, or null when the last one came back short or everything is loaded.
int? nextShopPage(List<ShopPage> pages, int limit) {
  if (pages.isEmpty) return 1;
  final last = pages.last;
  final loaded = pages.fold<int>(0, (sum, page) => sum + page.items.length);
  if (last.items.length < limit) return null;
  if (last.total > 0 && loaded >= last.total) return null;
  return pages.length + 1;
}

typedef ShopFetcher = Future<Object?> Function(Map<String, Object?> params);

/// A page of shops. Without the `service` filter on the server (400), every shop, marked `serviceIgnored`; other
/// refusals (400, 403, 404) are an empty page.
Future<ShopPage> loadShopPage(ShopFetcher fetch, ShopQuery query, int page) async {
  try {
    final data = await fetch(query.params(page));
    final parsed = PageOf<Json>.fromJson(data, (j) => j);
    return ShopPage(items: parsed.items, page: parsed.page, limit: parsed.limit, total: parsed.total);
  } on ApiError catch (error) {
    if (error.code == 'HTTP_400' && query.service != null) {
      return (await loadShopPage(fetch, query.withoutService(), page)).ignoringService();
    }
    if (const {'HTTP_400', 'HTTP_403', 'HTTP_404'}.contains(error.code)) {
      return ShopPage(items: const [], page: page, limit: query.limit, total: 0);
    }
    rethrow;
  }
}

/// The app-wide query retry: client errors fail at once, anything else is tried once more after a second.
Future<T> withRetryOnce<T>(Future<T> Function() run, {Duration delay = const Duration(seconds: 1)}) async {
  try {
    return await run();
  } on ApiError catch (error) {
    final status = error.status ?? 0;
    if (status >= 400 && status < 500) rethrow;
    await Future<void>.delayed(delay);
    return run();
  }
}

/// Riverpod's retry in the same terms (one retry after a second, none for client errors).
Duration? retryOnce(int retryCount, Object error) {
  if (retryCount >= 1) return null;
  if (error is ApiError && (error.status ?? 0) >= 400 && (error.status ?? 0) < 500) return null;
  if (error is! ApiError) return null;
  return const Duration(seconds: 1);
}

class ShopListState {
  const ShopListState({this.query, this.pages = const [], this.loading = false, this.placeholder = false, this.error = false, this.fetchingNext = false});

  final ShopQuery? query;
  final List<ShopPage> pages;

  /// First load of this query, nothing to show yet (react-query `isLoading`).
  final bool loading;

  /// Showing the previous query's list while this one loads (`isPlaceholderData`).
  final bool placeholder;
  final bool error;
  final bool fetchingNext;

  bool get hasNext => query != null && !placeholder && pages.isNotEmpty && nextShopPage(pages, query!.limit) != null;
  bool get serviceIgnored => pages.firstOrNull?.serviceIgnored ?? false;
  bool get hasData => pages.isNotEmpty;
  List<Json> get items => [for (final page in pages) ...page.items];

  ShopListState copyWith({List<ShopPage>? pages, bool? loading, bool? placeholder, bool? error, bool? fetchingNext}) => ShopListState(
        query: query,
        pages: pages ?? this.pages,
        loading: loading ?? this.loading,
        placeholder: placeholder ?? this.placeholder,
        error: error ?? this.error,
        fetchingNext: fetchingNext ?? this.fetchingNext,
      );
}

class _CachedShops {
  _CachedShops(this.pages) : at = DateTime.now();
  final List<ShopPage> pages;
  final DateTime at;
}

/// Where the first page of a shop list is kept offline (one per service filter; searches aren't kept).
CacheSlot? shopListSlot(ShopQuery? query) => query == null || (query.q ?? '').isNotEmpty ? null : CacheSlot(CacheKind.shopList, query.service ?? 'all');

/// Pages of shops for the query in [shopQueryProvider]. Screens read [ShopListState] and call [fetchNextPage] /
/// [refetch]. The first page is kept offline: without a connection the last one shown comes back (docs/offline.md).
class ShopListController extends Notifier<ShopListState> {
  static const staleAfter = Duration(seconds: 60);
  static const keepFor = Duration(minutes: 5);

  final _cache = <ShopQuery, _CachedShops>{};
  int _token = 0;

  ShopFetcher get _fetch => (params) => ref.read(apiClientProvider).get('/vendors', query: params);

  @override
  ShopListState build() {
    ref.listen(shopQueryProvider, (_, next) => Future.microtask(() => _onQuery(next)), fireImmediately: true);
    // Back online: the list again (it may be the saved one, or none).
    ref.listen(networkStatusProvider.select((network) => network.online), (was, online) {
      if (was == false && online) unawaited(refetch());
    });
    ref.onDispose(() => _token++);
    return const ShopListState();
  }

  void _keep(ShopQuery query, ShopPage first) {
    final slot = shopListSlot(query);
    if (slot == null) return;
    unawaited(ref.read(offlineStoreProvider).write(slot, {'items': first.items, 'page': first.page, 'limit': first.limit, 'total': first.total}));
    ref.read(dataAsOfProvider.notifier).mark(slot, DateTime.now());
  }

  /// The saved first page for [query] when the network can't be reached, or null.
  Future<ShopPage?> _saved(ShopQuery query, Object error) async {
    final slot = shopListSlot(query);
    if (slot == null || error is! ApiError || !error.isOffline) return null;
    final saved = await ref.read(offlineStoreProvider).read(slot);
    if (saved == null || !ref.mounted) return null;
    final page = PageOf<Json>.fromJson(saved.json, (j) => j);
    ref.read(dataAsOfProvider.notifier).mark(slot, saved.savedAt);
    return ShopPage(items: page.items, page: 1, limit: page.limit, total: page.total);
  }

  void _remember(ShopQuery query, List<ShopPage> pages) {
    _cache[query] = _CachedShops(pages);
    _cache.removeWhere((_, entry) => DateTime.now().difference(entry.at) > keepFor);
  }

  void _onQuery(ShopQuery? query) {
    if (!ref.mounted || query == state.query) return;
    _token++;
    if (query == null) {
      state = const ShopListState();
      return;
    }
    final cached = _cache[query];
    if (cached != null && DateTime.now().difference(cached.at) < keepFor) {
      state = ShopListState(query: query, pages: cached.pages);
      if (DateTime.now().difference(cached.at) > staleAfter) unawaited(refetch());
      return;
    }
    final previous = state;
    // Choosing a service narrows the same list: keep it on screen meanwhile, so the page doesn't jump.
    final keep = previous.query != null && previous.hasData && previous.query!.withoutService() == query.withoutService();
    state = ShopListState(query: query, pages: keep ? previous.pages : const [], placeholder: keep, loading: !keep);
    unawaited(_loadFirst(query, _token));
  }

  Future<void> _loadFirst(ShopQuery query, int token) async {
    try {
      final page = await withRetryOnce(() => loadShopPage(_fetch, query, 1));
      if (!ref.mounted || token != _token) return;
      _remember(query, [page]);
      _keep(query, page);
      state = ShopListState(query: query, pages: [page]);
    } catch (error) {
      if (!ref.mounted || token != _token) return;
      final saved = await _saved(query, error);
      if (!ref.mounted || token != _token) return;
      state = saved != null ? ShopListState(query: query, pages: [saved]) : ShopListState(query: query, error: true);
    }
  }

  /// `onEndReached`: the next page, when there is one and nothing is loading.
  Future<void> fetchNextPage() async {
    final query = state.query;
    if (query == null || !state.hasNext || state.fetchingNext || state.loading) return;
    final token = _token;
    final next = nextShopPage(state.pages, query.limit)!;
    state = state.copyWith(fetchingNext: true);
    try {
      final page = await withRetryOnce(() => loadShopPage(_fetch, query, next));
      if (!ref.mounted || token != _token) return;
      final pages = [...state.pages, page];
      _remember(query, pages);
      state = state.copyWith(pages: pages, fetchingNext: false);
    } catch (_) {
      if (ref.mounted && token == _token) state = state.copyWith(fetchingNext: false);
    }
  }

  /// Pull to refresh (and coming back after a minute): every loaded page again, one after the other.
  Future<void> refetch() async {
    final query = state.query;
    if (query == null) return;
    final token = _token;
    final count = state.placeholder || state.pages.isEmpty ? 1 : state.pages.length;
    try {
      final pages = <ShopPage>[];
      for (var page = 1; page <= count; page++) {
        pages.add(await withRetryOnce(() => loadShopPage(_fetch, query, page)));
        if (nextShopPage(pages, query.limit) == null) break;
      }
      if (!ref.mounted || token != _token) return;
      _remember(query, pages);
      if (pages.isNotEmpty) _keep(query, pages.first);
      state = ShopListState(query: query, pages: pages);
    } catch (error) {
      if (!ref.mounted || token != _token) return;
      // Shops already on screen stay; with none, the saved ones or the error state show.
      if (state.hasData && !state.placeholder) {
        state = state.copyWith(error: true, loading: false);
        return;
      }
      final saved = await _saved(query, error);
      if (!ref.mounted || token != _token) return;
      state = saved != null ? ShopListState(query: query, pages: [saved]) : ShopListState(query: query, error: true);
    }
  }

  /// True when the list on screen is older than a minute (refreshed when the app comes back).
  bool get isStale {
    final query = state.query;
    final cached = query == null ? null : _cache[query];
    return cached != null && DateTime.now().difference(cached.at) > staleAfter;
  }
}

/// The Home list's service filter ("Print something" tile) and debounced search text, held for the query.
class HomeFilter {
  const HomeFilter({this.service, this.search = ''});
  final String? service;
  final String search;
}

class HomeFilterController extends Notifier<HomeFilter> {
  @override
  HomeFilter build() => const HomeFilter();

  void setService(String? service) => state = HomeFilter(service: service, search: state.search);
  void setSearch(String search) => state = HomeFilter(service: state.service, search: search);
}

final homeFilterProvider = NotifierProvider.autoDispose<HomeFilterController, HomeFilter>(HomeFilterController.new);

const shopRadiusKm = 10;

/// What the Home list asks the server for; null until there is a location.
final shopQueryProvider = Provider.autoDispose<ShopQuery?>((ref) {
  final location = ref.watch(discoveryLocationProvider);
  if (location is! LocationReady) return null;
  final sort = ref.watch(discoveryStoreProvider.select((s) => s.sort));
  final filter = ref.watch(homeFilterProvider);
  return ShopQuery(
    lat: location.coords.lat,
    lng: location.coords.lng,
    radiusKm: shopRadiusKm,
    sort: apiSortFor(sort),
    service: filter.service,
    q: filter.search.isEmpty ? null : filter.search,
  );
});

final shopListProvider = NotifierProvider.autoDispose<ShopListController, ShopListState>(ShopListController.new);
