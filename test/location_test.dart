import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:printbot/core/auth/session.dart';
import 'package:printbot/core/preferences.dart';
import 'package:printbot/features/checkout/checkout_state.dart';
import 'package:printbot/features/discovery/location.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'session_test.dart' show FakeApi;

ManualLocation _place(String label, [double lat = 12.97, double lng = 77.59]) => ManualLocation(label: label, lat: lat, lng: lng, city: label, state: 'Karnataka');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<ProviderContainer> start() async {
    final container = ProviderContainer(overrides: [
      preferencesProvider.overrideWithValue(await SharedPreferences.getInstance()),
      httpAdapterProvider.overrideWithValue(FakeApi()),
    ]);
    addTearDown(container.dispose);
    // Runs first (tear-downs run in reverse): the session's restore finishes before the container goes.
    addTearDown(() async {
      for (var i = 0; i < 5; i++) {
        await Future<void>.delayed(Duration.zero);
      }
    });
    return container;
  }

  test('the chosen place, recent places and sort are kept between launches; sign-out forgets all but the sort', () async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});

    final first = await start();
    final store = first.read(discoveryStoreProvider.notifier);
    expect(first.read(discoveryStoreProvider).manualLocation, isNull);
    for (final label in ['Mumbai', 'Bengaluru', 'Mumbai']) {
      store.setManualLocation(_place(label));
      store.addRecentPlace(_place(label));
    }
    store.setSort(ShopSort.fastest);
    store.setDeviceAreaLabel('Indiranagar, Bengaluru');
    first.read(lastShopProvider.notifier).set(const LastShop(id: 'v1', name: 'Sharma Xerox', serviceType: 'NORMAL_PRINT'));
    expect(first.read(discoveryStoreProvider).recentPlaces.map((p) => p.label), ['Mumbai', 'Bengaluru'], reason: 'newest first, no repeats');

    // A new launch reads the same phone storage.
    final second = await start();
    final saved = second.read(discoveryStoreProvider);
    expect(saved.manualLocation?.label, 'Mumbai');
    expect(saved.manualLocation?.state, 'Karnataka');
    expect(saved.recentPlaces.map((p) => p.label), ['Mumbai', 'Bengaluru']);
    expect(saved.sort, ShopSort.fastest);
    expect(saved.deviceAreaLabel, 'Indiranagar, Bengaluru');
    expect(second.read(lastShopProvider)?.name, 'Sharma Xerox');

    // Signing in, then out, forgets where they are, were and ordered (a shared phone shouldn't show the last person's).
    await Future<void>.delayed(Duration.zero);
    await second.read(sessionProvider.notifier).signIn('demo.customer', 'password123');
    await second.read(sessionProvider.notifier).signOut();
    final after = second.read(discoveryStoreProvider);
    expect(after.manualLocation, isNull);
    expect(after.recentPlaces, isEmpty);
    expect(after.deviceAreaLabel, isNull);
    expect(after.sort, ShopSort.fastest, reason: 'the sorting is not personal');
    expect(second.read(lastShopProvider), isNull);
    final stored = jsonDecode((await SharedPreferences.getInstance()).getString(DiscoveryStore.storageKey)!) as Map;
    expect(stored['version'], DiscoveryStore.version);
    expect(stored['state'], {'manualLocation': null, 'deviceAreaLabel': null, 'recentPlaces': <Object>[], 'sort': 'fastest'});
  });

  test('recent places hold five at most, by label', () async {
    SharedPreferences.setMockInitialValues({});
    final container = await start();
    final store = container.read(discoveryStoreProvider.notifier);
    for (final label in ['A', 'B', 'C', 'D', 'E', 'F', 'G']) {
      store.addRecentPlace(_place(label));
    }
    expect(container.read(discoveryStoreProvider).recentPlaces.map((p) => p.label), ['G', 'F', 'E', 'D', 'C']);
  });

  test('a saved sort the app no longer knows becomes Suggested; a broken save starts clean', () async {
    SharedPreferences.setMockInitialValues({
      DiscoveryStore.storageKey: jsonEncode({
        'state': {'sort': 'cheapest', 'recentPlaces': 'oops'},
        'version': 1,
      }),
    });
    final container = await start();
    expect(container.read(discoveryStoreProvider).sort, ShopSort.recommended);
    expect(container.read(discoveryStoreProvider).recentPlaces, isEmpty);
  });

  test('the first builds’ place and recent cities move into the store once', () async {
    SharedPreferences.setMockInitialValues({
      'printbot.location.place': jsonEncode({'name': 'Pune', 'lat': 18.52, 'lng': 73.85}),
      'printbot.location.recent': jsonEncode([
        {'name': 'Pune', 'lat': 18.52, 'lng': 73.85},
        {'name': 'Near you', 'lat': 1, 'lng': 2, 'device': true},
        {'name': 'Delhi', 'lat': 28.61, 'lng': 77.2},
      ]),
    });
    final container = await start();
    final prefs = container.read(discoveryStoreProvider);
    expect(prefs.manualLocation?.label, 'Pune');
    expect(prefs.recentPlaces.map((p) => p.label), ['Pune', 'Delhi']);
    final keys = (await SharedPreferences.getInstance()).getKeys();
    expect(keys, {DiscoveryStore.storageKey});
  });
}
