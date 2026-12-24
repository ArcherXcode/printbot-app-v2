import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:printbot/core/api/api_error.dart';
import 'package:printbot/core/auth/session.dart';
import 'package:printbot/core/preferences.dart';
import 'package:printbot/core/theme/app_theme.dart';
import 'package:printbot/features/discovery/discovery_data.dart';
import 'package:printbot/features/discovery/location.dart';
import 'package:printbot/features/discovery/places.dart';
import 'package:printbot/features/discovery/shops.dart';
import 'package:printbot/core/format.dart';
import 'package:printbot/screens/customer/home.dart';
import 'package:printbot/screens/customer/shop.dart';
import 'package:printbot/ui/ui.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/design_fakes.dart';

/// Answers the place APIs and the PrintBot API from a table, and remembers what was asked (no network).
class _Http implements HttpClientAdapter {
  _Http(this.respond);
  final (int, Object?) Function(RequestOptions options) respond;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    requests.add(options);
    final (status, body) = respond(options);
    return ResponseBody.fromString(body is String ? body : jsonEncode(body), status, headers: {'content-type': ['application/json']});
  }

  @override
  void close({bool force = false}) {}
}

Object _ok(Object? data) => {'success': true, 'data': data};
Object _fail(int status) => {'success': false, 'error': {'code': 'HTTP_$status', 'message': 'No'}};

class _FakeDevice implements DeviceLocationSource {
  _FakeDevice({this.checked = DevicePermission.granted, this.requested = DevicePermission.granted, this.position = const Coords(12.9716, 77.5946)});
  DevicePermission checked, requested;
  Coords? position;
  var settingsOpened = false;

  @override
  Future<DevicePermission> check() async => checked;
  @override
  Future<DevicePermission> request() async => requested;
  @override
  Future<Coords?> lastKnown(Duration maxAge) async => null;
  @override
  Future<Coords> current() async => position ?? (throw StateError('no fix'));
  @override
  Future<void> openSettings() async => settingsOpened = true;
}

Map<String, Object?> _vendor(String id, {bool open = true, Object? eta, Object? km, Object? lat, Object? lng}) => {
      'id': id,
      'business_legal_name': ' Shop $id ',
      'address_line_1': '12 MG Road',
      'city': 'Bengaluru',
      'is_open': true,
      'is_open_now': open,
      'opening_time': '09:00:00',
      'estimated_wait_minutes': eta,
      'distance_km': km,
      'latitude': lat,
      'longitude': lng,
      'rating': '4.5',
      'rating_count': '12',
      'queue_length': 2,
      'offer': {'code': 'SAVE10', 'summary': '10% off'},
    };

Future<void> _settle() async {
  for (var i = 0; i < 10; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('vendor format (lib/checkout/vendorFormat.ts)', () {
    test('distance, ready time, shop hours and the open state read like the Expo app', () {
      expect(formatDistance(0.004), '10 m');
      expect(formatDistance(0.456), '460 m');
      expect(formatDistance(2.345), '2.3 km');
      expect(formatDistance(12.6), '13 km');
      expect(formatDistance(null, '1500'), '1.5 km');
      expect(formatDistance(null), isNull);
      expect(formatTurnaround(14.6), '15 min');
      expect(formatTurnaround(90), '1.5 h');
      expect(formatTurnaround(120), '2 h');
      expect(formatTurnaround(0), isNull);
      expect(formatShopTime('09:00:00'), '9:00 AM');
      expect(formatShopTime('22:30:00'), '10:30 PM');
      expect(formatShopTime('00:15'), '12:15 AM');
      expect(formatShopHours('09:00:00', '22:30:00'), '9:00 am – 10:30 pm');
      expect(formatShopHours('00:00:00', '00:00'), 'All day', reason: 'the same time twice is open all day, as the server reads it');
      expect(formatShopHours('09:00:00', null), isNull);
      expect(vendorOpenState(null, null).tone, OpenTone.open);
      expect(vendorOpenState('1', '0').label, 'Closed now');
      expect(vendorOpenState(0, null).label, 'Closed');
      expect(toBool('true'), isTrue);
      expect(toBool('0'), isFalse);
      expect(joinAddress([' 12 MG Road ', null, '', 'Bengaluru']), '12 MG Road, Bengaluru');
    });

    test('a shop row measures from the device and names the closed state', () {
      final row = toShopRow({..._vendor('a', open: false, lat: 12.98, lng: 77.6), 'distance_km': 9}, const Coords(12.97, 77.59));
      expect(row.name, 'Shop a');
      expect(row.address, '12 MG Road, Bengaluru');
      expect(row.isOpen, isFalse);
      expect(row.opensAt, 'Opens 9:00 AM');
      final paused = toShopRow({..._vendor('c', open: false), 'opening_time': '00:00:00', 'closing_time': '00:00:00'});
      expect(paused.opensAt, 'Closed', reason: 'open all day but paused: there is no opening time to give');
      expect(row.distance, '1.6 km', reason: 'from the exact position, not the server’s rounded one');
      expect(row.offer, '10% off');
      expect(row.rating, 4.5);
      expect(row.ratingCount, 12);
      expect(toShopRow({'id': 'b'}).address, 'Address not shared');
      expect(toShopRow({'id': 'b'}).name, 'Print shop');
    });

    test('Suggested puts open shops first, then the fastest, then the nearest; the fastest open shop is badged', () {
      final rows = [
        toShopRow(_vendor('closed', open: false, eta: 1, km: 0.1)),
        toShopRow(_vendor('slow', eta: 40, km: 0.5)),
        toShopRow(_vendor('fast-far', eta: 10, km: 5)),
        toShopRow(_vendor('fast-near', eta: 10, km: 1)),
        toShopRow(_vendor('unknown', km: 0.2)),
      ];
      final suggested = arrangeShops(rows, ShopSort.recommended);
      expect(suggested.map((r) => r.id), ['fast-near', 'fast-far', 'slow', 'unknown', 'closed']);
      expect(suggested.where((r) => r.badge == 'Fastest').map((r) => r.id), ['fast-far'], reason: 'the first of the fastest in the API order');
      final nearest = arrangeShops(rows, ShopSort.nearest);
      expect(nearest.map((r) => r.id), ['slow', 'fast-far', 'fast-near', 'unknown', 'closed'], reason: 'API order, closed shops last');
      expect(arrangeShops([rows[1]], ShopSort.recommended).single.badge, isNull, reason: 'no badge for a lone shop');
      expect(apiSortFor(ShopSort.recommended), 'nearest');
      expect(apiSortFor(ShopSort.rating), 'rating');
    });
  });

  group('shop pages', () {
    const query = ShopQuery(lat: 1, lng: 2, sort: 'nearest', service: 'PASSPORT_PHOTOS', limit: 2);

    test('the next page is asked for until one comes back short or everything is loaded', () {
      ShopPage page(int n, int count, int total) => ShopPage(items: List.generate(count, (i) => {'id': '$n-$i'}), page: n, limit: 2, total: total);
      expect(nextShopPage(const [], 2), 1);
      expect(nextShopPage([page(1, 2, 0)], 2), 2);
      expect(nextShopPage([page(1, 1, 0)], 2), isNull);
      expect(nextShopPage([page(1, 2, 4), page(2, 2, 4)], 2), isNull);
      expect(nextShopPage([page(1, 2, 5), page(2, 2, 5)], 2), 3);
    });

    test('a server without the service filter answers every shop, marked; other refusals are an empty page', () async {
      final asked = <Map<String, Object?>>[];
      Future<Object?> fetch(Map<String, Object?> params) async {
        asked.add(params);
        if (params['service'] != null) throw const ApiError(code: 'HTTP_400', message: 'service', status: 400);
        return {'items': [_vendor('a')], 'page': 1, 'limit': 2, 'total': 1};
      }

      final page = await loadShopPage(fetch, query, 1);
      expect(page.serviceIgnored, isTrue);
      expect(page.items.single['id'], 'a');
      expect(asked.map((p) => p['service']), ['PASSPORT_PHOTOS', null]);
      expect(asked.first, containsPair('radius_km', 10));

      final empty = await loadShopPage((_) async => throw const ApiError(code: 'HTTP_404', message: 'x', status: 404), query.withoutService(), 3);
      expect(empty.items, isEmpty);
      expect(empty.page, 3);
      await expectLater(loadShopPage((_) async => throw ApiError.network, query, 1), throwsA(isA<ApiError>()));
    });

    test('one retry for network failures, none for client errors', () async {
      var calls = 0;
      final value = await withRetryOnce(() async {
        if (calls++ == 0) throw ApiError.network;
        return 'ok';
      }, delay: Duration.zero);
      expect(value, 'ok');
      calls = 0;
      await expectLater(
        withRetryOnce(() async {
          calls++;
          throw const ApiError(code: 'HTTP_403', message: 'no', status: 403);
        }, delay: Duration.zero),
        throwsA(isA<ApiError>()),
      );
      expect(calls, 1);
      expect(retryOnce(0, ApiError.network), const Duration(seconds: 1));
      expect(retryOnce(1, ApiError.network), isNull);
      expect(retryOnce(0, const ApiError(code: 'HTTP_404', message: 'x', status: 404)), isNull);
    });
  });

  group('the Home list', () {
    test('loads for the picked place, keeps the list while a service narrows it, pages on, and caches', () async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final http = _Http((o) {
        if (o.path != '/vendors') return (404, _fail(404));
        final page = int.parse('${o.queryParameters['page']}');
        if (o.queryParameters['service'] == 'PASSPORT_PHOTOS') return (200, _ok({'items': [_vendor('photo')], 'page': 1, 'limit': 20, 'total': 1}));
        return (200, _ok({'items': List.generate(page == 1 ? 20 : 3, (i) => _vendor('p$page-$i', eta: i)), 'page': page, 'limit': 20, 'total': 23}));
      });
      final container = ProviderContainer(overrides: [
        preferencesProvider.overrideWithValue(await SharedPreferences.getInstance()),
        httpAdapterProvider.overrideWithValue(http),
        deviceLocationSourceProvider.overrideWithValue(_FakeDevice(checked: DevicePermission.denied)),
      ]);
      addTearDown(container.dispose);
      addTearDown(_settle);
      container.listen(shopListProvider, (_, _) {});
      await _settle();
      expect(container.read(shopListProvider).query, isNull, reason: 'no place yet: nothing asked');
      expect(container.read(discoveryLocationProvider), isA<LocationNeedsPermission>());

      container.read(discoveryStoreProvider.notifier).setManualLocation(const ManualLocation(label: 'Bengaluru', lat: 12.97, lng: 77.59));
      await _settle();
      var list = container.read(shopListProvider);
      expect(list.loading, isFalse);
      expect(list.items, hasLength(20));
      expect(list.hasNext, isTrue);
      expect(http.requests.last.queryParameters, containsPair('sort', 'nearest'));
      expect(http.requests.last.queryParameters, containsPair('radius_km', '10'));

      await container.read(shopListProvider.notifier).fetchNextPage();
      list = container.read(shopListProvider);
      expect(list.items, hasLength(23));
      expect(list.hasNext, isFalse);

      container.read(homeFilterProvider.notifier).setService('PASSPORT_PHOTOS');
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      list = container.read(shopListProvider);
      expect(list.placeholder || list.items.length == 1, isTrue, reason: 'the previous list stays up while the narrower one loads');
      await _settle();
      list = container.read(shopListProvider);
      expect(list.placeholder, isFalse);
      expect(list.items.single['id'], 'photo');

      final before = http.requests.length;
      container.read(homeFilterProvider.notifier).setService(null);
      await _settle();
      expect(container.read(shopListProvider).items, hasLength(23), reason: 'back to the cached list');
      expect(http.requests.length, before, reason: 'fresh for a minute: not asked again');
    });
  });

  group('places (lib/location/places.ts)', () {
    Map<String, Object?> feature(String name, String value, {String? city, String? county, String? state = 'Karnataka', String country = 'IN', int id = 1}) => {
          'geometry': {
            'coordinates': [77.5, 12.9],
          },
          'properties': {
            'osm_id': id,
            'osm_type': 'N',
            'osm_key': 'place',
            'osm_value': value,
            'name': name,
            'city': ?city,
            'county': ?county,
            'state': ?state,
            'countrycode': country,
          },
        };

    test('search keeps places in India, cities first, without repeats; an area without a city is resolved later', () {
      final results = rankSuggestions([
        feature('Jayanagar', 'suburb', county: 'Bangalore South taluk', id: 1),
        feature('Mysuru', 'city', id: 2),
        feature('Mysuru', 'city', id: 3),
        feature('Kanakapura', 'town', id: 4),
        feature('Lahore', 'city', country: 'PK', id: 5),
        feature('A road', 'street', id: 6),
        feature('Hosahalli', 'village', id: 7),
      ]);
      expect(results.map((r) => r.name), ['Mysuru', 'Kanakapura', 'Jayanagar', 'Hosahalli']);
      final area = results[2];
      expect(area.kind, PlaceKind.area);
      expect(area.area, 'Jayanagar');
      expect(area.city, 'Bangalore South');
      expect(area.cityUnknown, isTrue);
      expect(area.key, 'N1');
      expect(results.first.city, 'Mysuru');
      expect(results.first.coords, const Coords(12.9, 77.5));
    });

    test('reverse geocoding: neighbourhood and city, nothing outside India', () {
      const at = Coords(12.97, 77.64);
      final place = placeFromNominatim({
        'address': {'suburb': 'Indiranagar', 'city': 'Bengaluru', 'state': 'Karnataka', 'country_code': 'in'},
      }, at)!;
      expect(placeLabel(area: place.area, city: place.city, state: place.state), 'Indiranagar, Bengaluru');
      expect(placeFromNominatim({'address': {'suburb': 'Pune', 'city': 'Pune'}}, at)!.area, isNull);
      expect(placeFromNominatim({'address': {}}, at), isNull);
      expect(() => placeFromNominatim({'address': {'country_code': 'gb', 'city': 'London'}}, at), throwsA(isA<OutsideIndiaError>()));
      final fallback = placeFromBigDataCloud({'locality': 'Koramangala', 'city': 'Bengaluru', 'principalSubdivision': 'Karnataka', 'countryCode': 'IN'}, at);
      expect(fallback.area, 'Koramangala');
      expect(() => placeFromBigDataCloud({'countryCode': 'US'}, at), throwsA(isA<OutsideIndiaError>()));
      expect(placeLabel(state: 'Goa'), 'Goa');
      expect(placeLabel(), 'your location');
      expect(shortPlaceLabel(area: 'Jayanagar', city: 'Bengaluru'), 'Jayanagar');
    });

    test('accents and case don’t count when matching or sorting names', () {
      expect(fold('Alnāvar'), 'alnavar');
      expect(fold('ṬHĀṆE'), 'thane');
      expect(fold('Bengaluru'), 'bengaluru');
      expect((['bīdar', 'Belagavi', 'Āgra']..sort(compareByName)), ['Āgra', 'Belagavi', 'bīdar']);
    });

    test('the service identifies itself, falls back to the second provider and caches the state list', () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final http = _Http((o) {
        final url = o.uri.toString();
        if (url.startsWith('https://nominatim.openstreetmap.org/')) return (503, 'busy');
        if (url.startsWith('https://api.bigdatacloud.net/')) return (200, {'locality': 'Indiranagar', 'city': 'Bengaluru', 'principalSubdivision': 'Karnataka', 'countryCode': 'IN'});
        if (url.contains('/states/q')) {
          return (200, {
            'data': {
              'states': [
                {'name': 'Karnataka'},
                {'name': 'Andhra Pradesh'},
              ],
            },
          });
        }
        if (url.startsWith('https://photon.komoot.io/')) return (200, {'features': [feature('Mysuru', 'city')]});
        return (404, '');
      });
      final service = PlacesService(dio: Dio()..httpClientAdapter = http, preferences: preferences, web: false);

      final place = await service.reverseGeocode(const Coords(12.97, 77.64));
      expect(place.area, 'Indiranagar');
      expect(http.requests.first.uri.queryParameters, containsPair('zoom', '16'));
      expect(http.requests.first.headers['User-Agent'], placesUserAgent);
      expect(http.requests.first.headers['Accept-Language'], 'en');

      expect(await service.fetchStates(), ['Andhra Pradesh', 'Karnataka']);
      final asked = http.requests.length;
      expect(await service.fetchStates(), ['Andhra Pradesh', 'Karnataka']);
      expect(http.requests.length, asked, reason: 'kept on the phone for a week');
      expect(preferences.getString('printbot-places:states:v1'), isNotNull);

      final found = await service.searchPlaces('Mysu');
      expect(found.single.name, 'Mysuru');
      final search = http.requests.last.uri;
      expect(search.queryParameters, containsPair('bbox', '68.1,6.5,97.5,35.7'));
      expect(search.queryParameters, containsPair('osm_tag', 'place'));
      await service.searchPlaces('Mysu');
      expect(http.requests.last.uri, search, reason: 'the same search isn’t asked twice in a day');
      expect(await service.searchPlaces('M'), isEmpty);
    });
  });

  group('device location (lib/hooks/useDiscoveryLocation.ts)', () {
    Future<(ProviderContainer, _FakeDevice)> start(_FakeDevice device) async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final http = _Http((o) => o.uri.host == 'nominatim.openstreetmap.org'
          ? (200, {'address': {'neighbourhood': 'Jayanagar 4th Block', 'city': 'Bengaluru', 'state': 'Karnataka', 'country_code': 'in'}})
          : (404, ''));
      final container = ProviderContainer(overrides: [
        preferencesProvider.overrideWithValue(await SharedPreferences.getInstance()),
        deviceLocationSourceProvider.overrideWithValue(device),
        placesServiceProvider.overrideWithValue(PlacesService(dio: Dio()..httpClientAdapter = http, web: false)),
      ]);
      addTearDown(container.dispose);
      addTearDown(_settle);
      container.listen(discoveryLocationProvider, (_, _) {});
      await _settle();
      return (container, device);
    }

    test('already allowed: the position, then the neighbourhood and city as its label', () async {
      final (container, _) = await start(_FakeDevice());
      final state = container.read(discoveryLocationProvider) as LocationReady;
      expect(state.source, LocationSource.device);
      expect(state.coords, const Coords(12.9716, 77.5946));
      expect(state.label, 'Jayanagar 4th Block, Bengaluru');
      expect(container.read(discoveryStoreProvider).deviceAreaLabel, 'Jayanagar 4th Block, Bengaluru');
    });

    test('never asked: it waits to be asked; refused for good: only Settings', () async {
      final (container, device) = await start(_FakeDevice(checked: DevicePermission.denied, requested: DevicePermission.blocked));
      expect(container.read(discoveryLocationProvider), isA<LocationNeedsPermission>());
      expect(await container.read(deviceLocationProvider.notifier).locateMe(), LocateOutcome.blocked);
      expect((container.read(discoveryLocationProvider) as LocationDenied).canAskAgain, isFalse);
      await container.read(deviceLocationProvider.notifier).openSettings();
      expect(device.settingsOpened, isTrue);
    });

    test('allowed but no fix: unavailable', () async {
      final (container, _) = await start(_FakeDevice(position: null));
      expect(container.read(discoveryLocationProvider), isA<LocationUnavailable>());
    });

    test('a picked place wins, and "Use my current location" drops it for the device position', () async {
      final (container, _) = await start(_FakeDevice());
      container.read(deviceLocationProvider.notifier).chooseManual('Mysuru', const Coords(12.3, 76.6), city: 'Mysuru', state: 'Karnataka');
      final picked = container.read(discoveryLocationProvider) as LocationReady;
      expect(picked.source, LocationSource.manual);
      expect(picked.label, 'Mysuru');
      expect(container.read(discoveryStoreProvider).recentPlaces.single.label, 'Mysuru');

      expect(await container.read(deviceLocationProvider.notifier).locateMe(), LocateOutcome.located);
      await _settle();
      final device = container.read(discoveryLocationProvider) as LocationReady;
      expect(device.source, LocationSource.device);
      expect(container.read(discoveryStoreProvider).manualLocation, isNull);
    });
  });

  group('Home cards and shop prices', () {
    test('the ready order comes first, two orders at most; its code has no expiry once pickup closed', () {
      final orders = homeActiveOrders([
        {'id': '1', 'status': 'PAID'},
        {'id': '2', 'status': 'PRINTING'},
        {'id': '3', 'status': 'ready'},
      ]);
      expect(orders.map((o) => o['id']), ['3', '1']);
      expect(pickupCodeExpiry({'otp_expiry': '2026-12-19T10:00:00Z'}), DateTime.parse('2026-12-19T10:00:00Z').toLocal());
      expect(pickupCodeExpiry({'otp_expiry': '2026-12-19T10:00:00Z', 'pickup_closes_at': null}), isNull);
      expect(pickupCodeExpiry(null), isNull);
    });

    test('starting prices come from the shop’s own price list', () {
      final catalog = {
        'options': {
          'paper_sizes': [
            {'key': 'A4', 'bw_price': 2, 'color_price': 10},
            {'key': 'A3', 'bw_price': 1.5, 'color_price': null},
          ],
          'photo_sizes': [
            {'key': 'passport', 'price_per_copy': 40},
            {'key': 'stamp', 'price_per_copy': 0},
          ],
          'hard_binding_covers': [
            {'key': 'black', 'price_per_copy': 150},
          ],
        },
        'stationery_items': [
          {'id': 'a', 'unit_price': 5, 'stock_qty': 0},
          {'id': 'b', 'unit_price': 12.5, 'stock_qty': 3},
        ],
      };
      expect(startingPrice(catalog, {'service_type': 'NORMAL_PRINT', 'paper_sizes': ['A4']}), 'from ₹2/page');
      expect(startingPrice(catalog, {'service_type': 'ARCHITECTURAL_DESIGN_PRINT', 'paper_sizes': ['A3', 'A4']}), 'from ₹1.50/page');
      expect(startingPrice(catalog, {'service_type': 'PASSPORT_PHOTOS'}), 'from ₹40');
      expect(startingPrice(catalog, {'service_type': 'HARD_BINDING'}), 'Cover from ₹150');
      expect(startingPrice(catalog, {'service_type': 'STATIONERY_ITEMS'}), 'from ₹12.50');
      expect(startingPrice(catalog, {'service_type': 'NORMAL_PRINT', 'paper_sizes': ['A0']}), isNull);
      expect(startingPrice(null, {'service_type': 'NORMAL_PRINT'}), isNull);
    });

    test('times and names read like the Expo app', () {
      final now = DateTime(2026, 12, 19, 12);
      expect(relativeTime(now.subtract(const Duration(seconds: 20)), now: now), 'Just now');
      expect(relativeTime(now.subtract(const Duration(minutes: 12)), now: now), '12 min ago');
      expect(relativeTime(now.subtract(const Duration(minutes: 150)), now: now), '3 h ago');
      expect(relativeTime(DateTime(2026, 10, 24, 15, 42), now: now), '24 Oct, 3:42\u202Fpm');
      expect(formatDate(DateTime(2026, 12, 31)), '31 Dec 2026');
      expect(firstName('  Ananya Rao '), 'Ananya');
      expect(firstName(null), '');
    });
  });

  group('screens', () {
    final api = _Http((o) {
      switch (o.path) {
        case '/vendors':
          return (200, _ok({'items': [_vendor('a', eta: 12, km: 0.8), _vendor('b', open: false, km: 2.4)], 'page': 1, 'limit': 20, 'total': 2}));
        case '/orders/history':
          return (200, _ok({'items': [
            {'id': 'order-0000-ready1', 'status': 'READY', 'vendor_name': 'Shop a', 'item_count': 2, 'total_price': '24.00', 'service_type': 'NORMAL_PRINT'},
            {'id': 'order-0000-paid01', 'status': 'PAID', 'vendor_name': 'Shop b', 'item_count': 1, 'total_price': 10, 'service_type': 'PASSPORT_PHOTOS', 'created_at': DateTime.now().subtract(const Duration(minutes: 5)).toIso8601String()},
          ], 'page': 1, 'limit': 5, 'total': 2}));
        case '/orders/order-0000-ready1':
          return (200, _ok({'id': 'order-0000-ready1', 'status': 'READY', 'pickup_otp': '482913', 'otp_expiry': '2026-12-19T18:00:00Z'}));
        case '/notifications/history':
          return (200, _ok({'items': [{'id': 'n1', 'read_at': null}], 'page': 1, 'limit': 20, 'total': 1}));
        case '/vendors/a':
          return (200, _ok({..._vendor('a', eta: 12, km: 0.8, lat: 12.98, lng: 77.6), 'address_line_2': 'Indiranagar', 'closing_time': '21:00:00', 'phone_contact': '+91 98765 43210'}));
        case '/vendors/a/catalog':
          return (200, _ok({
            'services': [
              {'service_type': 'PASSPORT_PHOTOS', 'label': 'Photos', 'accepts': ['image'], 'paper_sizes': []},
              {'service_type': 'NORMAL_PRINT', 'label': 'Docs', 'accepts': ['document'], 'paper_sizes': ['A4']},
              {'service_type': 'HARD_BINDING', 'label': 'Binding', 'accepts': ['document'], 'paper_sizes': ['A4']},
            ],
            'options': {
              'paper_sizes': [{'key': 'A4', 'label': 'A4', 'bw_price': 2, 'color_price': 10}],
              'photo_sizes': [{'key': 'passport', 'label': 'Passport', 'photos_per_copy': 8, 'price_per_copy': 40}],
              'hard_binding_covers': [],
            },
            'stationery_items': [],
          }));
        case '/vendors/a/coupons':
          return (200, _ok([{'code': 'FIRST20', 'summary': '20% off your first order', 'ends_at': '2026-12-31T18:29:59Z'}]));
      }
      return (404, _fail(404));
    });

    Future<void> pump(WidgetTester tester, String location, {PlacesService? places, Brightness brightness = Brightness.light, double textScale = 1, PbDesign? design, bool hideHeader = false}) async {
      tester.platformDispatcher.textScaleFactorTestValue = textScale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      SharedPreferences.setMockInitialValues({
        DiscoveryStore.storageKey: jsonEncode({
          'state': {'manualLocation': {'label': 'Indiranagar, Bengaluru', 'lat': 12.97, 'lng': 77.64}, 'recentPlaces': [], 'sort': 'recommended'},
          'version': 2,
        }),
      });
      FlutterSecureStorage.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final router = GoRouter(initialLocation: location, routes: [
        GoRoute(path: '/home', builder: (_, _) => const CustomerHomeScreen(), routes: [GoRoute(path: 'orders/:id', builder: (_, s) => Text('order ${s.pathParameters['id']}'))]),
        GoRoute(path: '/shop/:id', builder: (_, s) => ShopScreen(vendorId: s.pathParameters['id']!)),
        GoRoute(path: '/checkout/files', builder: (_, _) => const Text('route files')),
        GoRoute(path: '/checkout/your-document', builder: (_, _) => const Text('route document')),
        GoRoute(path: '/notifications', builder: (_, _) => const Text('route notifications')),
      ]);
      addTearDown(router.dispose);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          preferencesProvider.overrideWithValue(preferences),
          httpAdapterProvider.overrideWithValue(api),
          deviceLocationSourceProvider.overrideWithValue(_FakeDevice(checked: DevicePermission.denied)),
          if (places != null) placesServiceProvider.overrideWithValue(places),
        ],
        child: MaterialApp.router(theme: buildTheme(brightness, design), routerConfig: router, builder: (context, child) => HideBarsSettings(header: hideHeader, tabBar: false, child: ToastHost(child: child!))),
      ));
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 300));
      }
    }

    Future<void> finish(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 2));
    }

    // Store review checks (see vendor_test.dart storeChecks): contrast, 48 dp / 44 pt tap targets and labels in light
    // and dark, and 200% text, for the Shops home and a shop's page; with the built-in design and with a published
    // design file (test/fixtures/design_teal.json), whose touch targets must still be 48 dp.
    for (final (designName, design) in [('', null), (' with a published design', tealDesign())]) {
      for (final location in ['/home', '/shop/a']) {
        for (final brightness in Brightness.values) {
          testWidgets('store checks$designName: $location in ${brightness.name}', (tester) async {
            final semantics = tester.ensureSemantics();
            await pump(tester, location, brightness: brightness, design: design);
            await expectLater(tester, meetsGuideline(textContrastGuideline));
            await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
            await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
            await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
            semantics.dispose();
            await finish(tester);
          });
        }
        testWidgets('store checks$designName: $location at 200% text, nothing overflows', (tester) async {
          await pump(tester, location, textScale: 2, design: design);
          expect(tester.takeException(), isNull);
          await finish(tester);
        });
      }
    }

    testWidgets('a design file can hide "Print something" on the home and the offers on a shop\'s page', (tester) async {
      PbDesign hiding(String section) => PbDesign.fromJson(withValue(builtInDesignJson(), 'sections.$section', false), version: 2, versionId: 'v2');
      await pump(tester, '/home', design: hiding('home.print_something'));
      expect(find.text('What are we printing today?'), findsOneWidget);
      expect(find.text('Print something'), findsNothing);
      expect(find.text('Shops near you'), findsOneWidget, reason: 'only the listed section goes');
      await finish(tester);
      await pump(tester, '/shop/a', design: hiding('shop.offers'));
      expect(find.text('20% off your first order'), findsNothing);
      expect(find.text('Offers'), findsNothing);
      await finish(tester);
      await pump(tester, '/shop/a', design: hiding('home.print_something'));
      expect(find.text('20% off your first order'), findsOneWidget, reason: 'another section hidden: the offers stay');
      expect(find.text('Offers'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('Shops: header, the pickup ticket and an order card over it, services, sorted shops', (tester) async {
      await pump(tester, '/home');
      expect(tester.takeException(), isNull);
      expect(find.text('What are we printing today?'), findsOneWidget);
      expect(find.text('Near Indiranagar, Bengaluru'), findsOneWidget);
      expect(find.bySemanticsLabel('Notifications, unread updates'), findsOneWidget);
      expect(find.text('482913'), findsOneWidget, reason: 'the ready order’s pickup code');
      expect(find.text('Waiting for the shop'), findsOneWidget);
      expect(find.text('Print something'), findsOneWidget);
      expect(find.text('Shops near you'), findsOneWidget);
      expect(find.text('2 within 10 km'), findsOneWidget);
      expect(find.text('Suggested'), findsOneWidget);
      final shopB = find.widgetWithText(ShopCard, 'Shop b');
      await tester.scrollUntilVisible(shopB, 300, scrollable: find.byType(Scrollable).first);
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.widgetWithText(ShopCard, 'Shop a'), findsOneWidget);
      expect(find.text('Opens 9:00 AM'), findsOneWidget, reason: 'the closed shop’s pill');
      expect(find.widgetWithText(Pill, 'Fastest'), findsOneWidget, reason: 'the open shop with a ready time, out of two');

      // A closed shop opens its page; this one can't be loaded, so the page says so.
      await tester.tap(shopB);
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 300));
      }
      expect(find.text("Couldn't open this shop."), findsOneWidget);
      expect(api.requests.where((r) => r.path == '/vendors/b').last.queryParameters, containsPair('lat', '12.97'));
      await finish(tester);
    });

    testWidgets('Shops: header, search and location are one block: away together, back together, never half way (short pages too)', (tester) async {
      addTearDown(tester.view.reset);
      for (final height in [780.0, 1340.0, 1420.0, 1700.0]) {
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = Size(400, height)
          ..padding = const FakeViewPadding(top: 30)
          ..viewPadding = const FakeViewPadding(top: 30);
        await pump(tester, '/home', hideHeader: true);
        double title() => tester.getTopLeft(find.text('Shops')).dy;
        double chip() => tester.getBottomLeft(find.text('Near Indiranagar, Bengaluru')).dy;
        final position = tester.state<ScrollableState>(find.descendant(of: find.byType(CustomScrollView), matching: find.byType(Scrollable)).first).position;
        final (titleAt, chipAt) = (title(), chip());
        Future<void> drag(double by) async {
          await tester.timedDragFrom(Offset(200, height / 2), Offset(0, by), const Duration(milliseconds: 500));
          for (var i = 0; i < 8; i++) {
            await tester.pump(const Duration(milliseconds: 100));
          }
        }

        // Even a small pull takes all of it away, moving with the page: nothing opens between them.
        await drag(-70);
        final moved = titleAt - title();
        expect(chip(), lessThan(30), reason: '$height: behind the blue of the clock');
        expect(chipAt - chip(), moved, reason: 'one block');
        expect(position.pixels, closeTo(moved, 0.6));
        await drag(-300);
        expect(chip(), lessThan(30));
        await drag(90);
        expect((title(), chip()), (titleAt, chipAt), reason: '$height: all of it back');
        await drag(-90);
        expect(chip(), lessThan(30));
        await drag(2000);
        expect((position.pixels, title(), chip()), (0, titleAt, chipAt));
        await finish(tester);
      }
    });

    testWidgets('Shops: picking a service goes to its shops, the header out of the way', (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(400, 780)
        ..padding = const FakeViewPadding(top: 30)
        ..viewPadding = const FakeViewPadding(top: 30);
      addTearDown(tester.view.reset);
      await pump(tester, '/home', hideHeader: true);
      await tester.timedDragFrom(const Offset(200, 600), const Offset(0, -300), const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.tap(find.text('Legal docs'));
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(tester.getBottomLeft(find.text('Near Indiranagar, Bengaluru')).dy, lessThan(30));
      expect(tester.getTopLeft(find.text('Shops for legal documents')).dy, inInclusiveRange(30, 300), reason: 'as far up as this short page goes');
      await finish(tester);
    });

    testWidgets('Shop page: summary, offers, service tiles with prices; a tile starts the order', (tester) async {
      await pump(tester, '/shop/a?service=PASSPORT_PHOTOS');
      expect(tester.takeException(), isNull);
      expect(find.text('Choose what to print'), findsOneWidget);
      expect(find.text('Shop'), findsOneWidget, reason: 'step tracker');
      expect(find.text('12 MG Road, Indiranagar, Bengaluru'), findsOneWidget);
      expect(find.text('9:00 am – 9:00 pm'), findsOneWidget);
      expect(find.text('4.5'), findsOneWidget);
      expect(find.text('20% off your first order'), findsOneWidget);
      expect(find.text('What do you want to print?'), findsOneWidget);
      expect(find.text('Documents'), findsOneWidget);
      expect(find.text('from ₹2/page'), findsOneWidget);
      expect(find.text('from ₹40'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Hard binding'), 300, scrollable: find.byType(Scrollable).first);
      await tester.tap(find.text('Documents'));
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 300));
      }
      expect(find.text('route files'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('Location sheet: browse a state, filter its cities, pick one', (tester) async {
      final placesHttp = _Http((o) {
        final url = o.uri.toString();
        if (url.contains('/states/q')) {
          return (200, {
            'data': {
              'states': [
                {'name': 'Karnataka'},
                {'name': 'Goa'},
              ],
            },
          });
        }
        if (url.contains('/state/cities/q')) return (200, {'data': ['Mysuru', 'Mangaluru', 'Bīdar']});
        if (o.uri.host == 'photon.komoot.io') {
          return (200, {
            'features': [
              {
                'geometry': {'coordinates': [76.64, 12.3]},
                'properties': {'osm_id': 9, 'osm_type': 'N', 'osm_key': 'place', 'osm_value': 'city', 'name': 'Mysuru', 'state': 'Karnataka', 'countrycode': 'IN'},
              },
            ],
          });
        }
        return (404, '');
      });
      await pump(tester, '/home', places: PlacesService(dio: Dio()..httpClientAdapter = placesHttp, web: false));
      await tester.tap(find.text('Near Indiranagar, Bengaluru'));
      for (var i = 0; i < 4; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 300));
      }
      expect(tester.takeException(), isNull);
      expect(find.text('Location'), findsOneWidget);
      expect(find.text('Now: Indiranagar, Bengaluru'), findsOneWidget);
      expect(find.text('Browse cities by state'), findsOneWidget);
      expect(placesHttp.requests.first.headers['User-Agent'], placesUserAgent);

      await tester.tap(find.text('Karnataka'));
      for (var i = 0; i < 4; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 300));
      }
      expect(find.text('Karnataka'), findsOneWidget, reason: 'the sheet is titled with the state');
      expect(find.text('All states'), findsOneWidget);
      expect(find.text('3 cities'), findsOneWidget);
      await tester.enterText(find.byType(TextField).last, 'bid');
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('1 city'), findsOneWidget);
      expect(find.text('Bīdar'), findsOneWidget, reason: 'accents don’t count');
      await tester.enterText(find.byType(TextField).last, '');
      await tester.pump(const Duration(milliseconds: 400));

      await tester.tap(find.text('Mysuru'));
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 300));
      }
      expect(find.text('All states'), findsNothing, reason: 'the sheet closed');
      expect(find.text('Near Mysuru'), findsOneWidget);
      expect(api.requests.last.queryParameters, containsPair('lat', '12.3'));
      await finish(tester);
    });
  });
}