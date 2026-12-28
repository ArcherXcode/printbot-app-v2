import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';

import '../../core/auth/session.dart';
import '../../core/preferences.dart';
import '../checkout/checkout_state.dart' show lastShopProvider;
import 'places.dart';
import '../device/app_settings.dart';

// ---------------------------------------------------------------------------------------------------------------------
// The discovery store (expoPrintbotApp lib/store/discovery-store.ts): non-sensitive shop-discovery preferences, kept on
// the phone and, except the sorting, forgotten at sign-out. Its `lastShop` lives in the checkout (`lastShopProvider`,
// set when an order starts or is placed).
// ---------------------------------------------------------------------------------------------------------------------

/// A place picked in the location sheet (or searched, or a recent one).
class ManualLocation {
  const ManualLocation({required this.label, required this.lat, required this.lng, this.area, this.city, this.state});

  final String label;
  final double lat, lng;

  /// From the place search or reverse geocoding (places.dart), when known.
  final String? area, city, state;

  Coords get coords => Coords(lat, lng);

  Map<String, Object?> toJson() => {'label': label, 'lat': lat, 'lng': lng, 'area': area, 'city': city, 'state': state};

  static ManualLocation? fromJson(Object? value) {
    if (value is! Map) return null;
    final label = value['label'], lat = value['lat'], lng = value['lng'];
    if (label is! String || lat is! num || lng is! num) return null;
    String? str(Object? v) => v is String ? v : null;
    return ManualLocation(label: label, lat: lat.toDouble(), lng: lng.toDouble(), area: str(value['area']), city: str(value['city']), state: str(value['state']));
  }

  @override
  bool operator ==(Object other) =>
      other is ManualLocation && other.label == label && other.lat == lat && other.lng == lng && other.area == area && other.city == city && other.state == state;

  @override
  int get hashCode => Object.hash(label, lat, lng, area, city, state);
}

/// Home sort chips (§5): Recommended = open now first, then fastest, then nearest.
enum ShopSort { recommended, nearest, fastest, rating }

ShopSort? shopSortFrom(Object? value) => ShopSort.values.where((s) => s.name == value).firstOrNull;

class DiscoveryPrefs {
  const DiscoveryPrefs({this.manualLocation, this.deviceAreaLabel, this.recentPlaces = const [], this.sort = ShopSort.recommended});

  /// City / place the user picked when they don't share their location.
  final ManualLocation? manualLocation;

  /// Neighbourhood name from reverse geocoding the device location ("Indiranagar").
  final String? deviceAreaLabel;

  /// Places picked recently in the location sheet, newest first.
  final List<ManualLocation> recentPlaces;
  final ShopSort sort;

  static const _unset = Object();

  DiscoveryPrefs copyWith({
    Object? manualLocation = _unset,
    Object? deviceAreaLabel = _unset,
    List<ManualLocation>? recentPlaces,
    ShopSort? sort,
  }) =>
      DiscoveryPrefs(
        manualLocation: identical(manualLocation, _unset) ? this.manualLocation : manualLocation as ManualLocation?,
        deviceAreaLabel: identical(deviceAreaLabel, _unset) ? this.deviceAreaLabel : deviceAreaLabel as String?,
        recentPlaces: recentPlaces ?? this.recentPlaces,
        sort: sort ?? this.sort,
      );

  Map<String, Object?> toJson() => {
        'manualLocation': manualLocation?.toJson(),
        'deviceAreaLabel': deviceAreaLabel,
        'recentPlaces': [for (final place in recentPlaces) place.toJson()],
        'sort': sort.name,
      };

  /// The persisted state, with the Expo store's `migrate`: an unknown sort becomes "recommended", a broken list empty.
  static DiscoveryPrefs fromJson(Object? value) {
    final saved = value is Map ? value : const {};
    final recent = saved['recentPlaces'];
    return DiscoveryPrefs(
      manualLocation: ManualLocation.fromJson(saved['manualLocation']),
      deviceAreaLabel: saved['deviceAreaLabel'] is String ? saved['deviceAreaLabel'] as String : null,
      recentPlaces: recent is List ? recent.map(ManualLocation.fromJson).whereType<ManualLocation>().toList() : const [],
      sort: shopSortFrom(saved['sort']) ?? ShopSort.recommended,
    );
  }
}

class DiscoveryStore extends Notifier<DiscoveryPrefs> {
  /// The Expo store's persist name and version (`{ state, version }`).
  static const storageKey = 'printbot-discovery-prefs';
  static const version = 2;
  static const maxRecentPlaces = 5;

  // Keys of the first Flutter builds (the chosen place and recent cities): read once, then removed.
  static const _oldPlaceKey = 'printbot.location.place';
  static const _oldRecentKey = 'printbot.location.recent';

  @override
  DiscoveryPrefs build() {
    // Where someone is, was and ordered is theirs: the next user starts without it (lib/auth/session-cleanup.ts).
    ref.listen(sessionProvider.select((s) => s.status), (previous, next) {
      if ((previous == SessionStatus.signedIn || previous == SessionStatus.locked) && next == SessionStatus.signedOut) forgetPerson();
    });
    return _load();
  }

  DiscoveryPrefs _load() {
    final preferences = ref.read(preferencesProvider);
    final raw = preferences.getString(storageKey);
    if (raw != null) {
      try {
        final saved = jsonDecode(raw);
        return DiscoveryPrefs.fromJson(saved is Map ? saved['state'] : null);
      } catch (_) {
        return const DiscoveryPrefs();
      }
    }
    return _migrateOldKeys();
  }

  DiscoveryPrefs _migrateOldKeys() {
    final preferences = ref.read(preferencesProvider);
    ManualLocation? fromOld(Object? value) {
      if (value is! Map || value['device'] == true) return null;
      final name = value['name'], lat = value['lat'], lng = value['lng'];
      if (name is! String || lat is! num || lng is! num) return null;
      return ManualLocation(label: name, lat: lat.toDouble(), lng: lng.toDouble(), city: name);
    }

    final oldPlace = preferences.getString(_oldPlaceKey), oldRecent = preferences.getString(_oldRecentKey);
    if (oldPlace == null && oldRecent == null) return const DiscoveryPrefs();
    var prefs = const DiscoveryPrefs();
    try {
      prefs = DiscoveryPrefs(
        manualLocation: oldPlace == null ? null : fromOld(jsonDecode(oldPlace)),
        recentPlaces: oldRecent == null ? const [] : (jsonDecode(oldRecent) as List).map(fromOld).whereType<ManualLocation>().take(maxRecentPlaces).toList(),
      );
    } catch (_) {
      // Unreadable: start clean.
    }
    preferences.remove(_oldPlaceKey);
    preferences.remove(_oldRecentKey);
    _save(prefs);
    return prefs;
  }

  void _save(DiscoveryPrefs prefs) =>
      ref.read(preferencesProvider).setString(storageKey, jsonEncode({'state': prefs.toJson(), 'version': version}));

  void _set(DiscoveryPrefs next) {
    state = next;
    _save(next);
  }

  void setManualLocation(ManualLocation? location) => _set(state.copyWith(manualLocation: location));

  void addRecentPlace(ManualLocation place) => _set(state.copyWith(
        recentPlaces: [place, ...state.recentPlaces.where((p) => p.label != place.label)].take(maxRecentPlaces).toList(),
      ));

  void setDeviceAreaLabel(String? label) => _set(state.copyWith(deviceAreaLabel: label));

  void setSort(ShopSort sort) => _set(state.copyWith(sort: sort));

  /// Sign-out: everything but the sorting. The last shop ("Print at … again") is kept by the checkout
  /// (`lastShopProvider`); it is forgotten here too, as the Expo store's `forgetPerson` does.
  void forgetPerson() {
    _set(DiscoveryPrefs(sort: state.sort));
    ref.read(lastShopProvider.notifier).set(null);
  }
}

final discoveryStoreProvider = NotifierProvider<DiscoveryStore, DiscoveryPrefs>(DiscoveryStore.new);

// ---------------------------------------------------------------------------------------------------------------------
// Location for discovery (expoPrintbotApp lib/hooks/useDiscoveryLocation.ts): device GPS (asked in context, never at
// app start) or a place picked in the location sheet. A picked place always wins, wherever it was picked (Home or
// Account) and even while GPS is still searching.
// ---------------------------------------------------------------------------------------------------------------------

sealed class DiscoveryLocationState {
  const DiscoveryLocationState();
}

class LocationChecking extends DiscoveryLocationState {
  const LocationChecking();
}

class LocationNeedsPermission extends DiscoveryLocationState {
  const LocationNeedsPermission();
}

class LocationDenied extends DiscoveryLocationState {
  const LocationDenied({required this.canAskAgain});
  final bool canAskAgain;
}

class LocationUnavailable extends DiscoveryLocationState {
  const LocationUnavailable();
}

enum LocationSource { device, manual }

class LocationReady extends DiscoveryLocationState {
  const LocationReady({required this.coords, required this.source, required this.label});
  final Coords coords;
  final LocationSource source;
  final String label;

  LocationReady withLabel(String label) => LocationReady(coords: coords, source: source, label: label);
}

enum DevicePermission { granted, denied, blocked }

/// The phone's location service (tests replace it). Geolocator on the device.
abstract class DeviceLocationSource {
  Future<DevicePermission> check();
  Future<DevicePermission> request();

  /// A position no older than [maxAge], when the phone has one.
  Future<Coords?> lastKnown(Duration maxAge);
  Future<Coords> current();
  Future<void> openSettings();
}

class GeolocatorLocationSource implements DeviceLocationSource {
  const GeolocatorLocationSource();

  /// On Android, the platform's own location service: Google's fused provider shows its "Location Accuracy" consent
  /// screen first, which a "shops near you" lookup doesn't need.
  static bool get _android => defaultTargetPlatform == TargetPlatform.android;

  static DevicePermission _map(LocationPermission permission) => switch (permission) {
        LocationPermission.always || LocationPermission.whileInUse => DevicePermission.granted,
        LocationPermission.deniedForever => DevicePermission.blocked,
        _ => DevicePermission.denied,
      };

  @override
  Future<DevicePermission> check() async => _map(await Geolocator.checkPermission());

  @override
  Future<DevicePermission> request() async => _map(await Geolocator.requestPermission());

  @override
  Future<Coords?> lastKnown(Duration maxAge) async {
    final last = await Geolocator.getLastKnownPosition(forceAndroidLocationManager: _android);
    if (last == null || DateTime.now().difference(last.timestamp) > maxAge) return null;
    return Coords(last.latitude, last.longitude);
  }

  @override
  Future<Coords> current() async {
    // Balanced accuracy, as the Expo app asks for.
    final settings = _android
        ? AndroidSettings(accuracy: LocationAccuracy.medium, forceLocationManager: true, timeLimit: const Duration(seconds: 20))
        : const LocationSettings(accuracy: LocationAccuracy.medium, timeLimit: Duration(seconds: 20));
    final position = await Geolocator.getCurrentPosition(locationSettings: settings);
    return Coords(position.latitude, position.longitude);
  }

  @override
  Future<void> openSettings() => openAppSettings();
}

final deviceLocationSourceProvider = Provider<DeviceLocationSource>((ref) => const GeolocatorLocationSource());

/// The device side of the hook: its own state and whether it is finding the position now.
class DeviceLocation {
  const DeviceLocation({this.state = const LocationChecking(), this.locating = false});
  final DiscoveryLocationState state;
  final bool locating;

  DeviceLocation copyWith({DiscoveryLocationState? state, bool? locating}) => DeviceLocation(state: state ?? this.state, locating: locating ?? this.locating);
}

/// What "Turn on location" / "Use my current location" came to.
enum LocateOutcome {
  /// The position was read (or a picked place was dropped so it will be).
  located,

  /// Permission refused; it can be asked again.
  denied,

  /// Permission refused for good: only Settings can turn it on (the screen offers "Open Settings").
  blocked,

  /// Allowed, but no position came (location off, no fix).
  failed,
}

class DeviceLocationController extends Notifier<DeviceLocation> {
  int _generation = 0;

  DeviceLocationSource get _source => ref.read(deviceLocationSourceProvider);

  @override
  DeviceLocation build() {
    // Without a picked place (at the start, or after "Use my current location" in Account): GPS only if it's already
    // allowed; otherwise ask in context.
    ref.listen(discoveryStoreProvider.select((s) => s.manualLocation == null), (_, usesDevice) {
      _generation++;
      if (usesDevice) Future.microtask(() => _checkPermission(_generation));
    }, fireImmediately: true);
    ref.onDispose(() => _generation++);
    return const DeviceLocation();
  }

  void _setState(DiscoveryLocationState next) {
    if (ref.mounted) state = state.copyWith(state: next);
  }

  Future<void> _checkPermission(int generation) async {
    try {
      final permission = await _source.check();
      if (!ref.mounted || generation != _generation) return;
      if (permission == DevicePermission.granted) {
        await _readDevicePosition();
        return;
      }
      _setState(permission == DevicePermission.denied ? const LocationNeedsPermission() : const LocationDenied(canAskAgain: false));
    } catch (_) {
      if (ref.mounted && generation == _generation) _setState(const LocationUnavailable());
    }
  }

  String _label() => ref.read(discoveryStoreProvider).deviceAreaLabel ?? 'your location';

  Future<bool> _readDevicePosition() async {
    if (ref.mounted) state = state.copyWith(locating: true);
    try {
      try {
        final last = await _source.lastKnown(const Duration(minutes: 5));
        if (last != null && ref.mounted) _setState(LocationReady(coords: last, source: LocationSource.device, label: _label()));
      } catch (_) {
        // No last position: wait for a fresh one.
      }
      final coords = await _source.current();
      if (!ref.mounted) return false;
      _setState(LocationReady(coords: coords, source: LocationSource.device, label: _label()));
      unawaited(_areaLabelFor(coords).then((label) {
        if (label == null || !ref.mounted) return;
        ref.read(discoveryStoreProvider.notifier).setDeviceAreaLabel(label);
        final current = state.state;
        if (current is LocationReady) _setState(current.withLabel(label));
      }));
      return true;
    } catch (_) {
      if (ref.mounted && state.state is! LocationReady) _setState(const LocationUnavailable());
      return false;
    } finally {
      if (ref.mounted) state = state.copyWith(locating: false);
    }
  }

  /// "Jayanagar 4th Block, Bengaluru" for the device position (public reverse geocoding, places.dart).
  Future<String?> _areaLabelFor(Coords coords) async {
    try {
      final place = await ref.read(placesServiceProvider).reverseGeocode(coords);
      return placeLabel(area: place.area, city: place.city, state: place.state);
    } on OutsideIndiaError {
      return 'outside India';
    } catch (_) {
      return null;
    }
  }

  /// Explicit user action ("Turn on location" / "Use my current location").
  Future<LocateOutcome> locateMe() async {
    final DevicePermission permission;
    try {
      permission = await _source.request();
    } catch (_) {
      _setState(const LocationUnavailable());
      return LocateOutcome.failed;
    }
    if (!ref.mounted) return LocateOutcome.failed;
    if (permission != DevicePermission.granted) {
      final canAskAgain = permission == DevicePermission.denied;
      if (state.state is! LocationReady) _setState(LocationDenied(canAskAgain: canAskAgain));
      return canAskAgain ? LocateOutcome.denied : LocateOutcome.blocked;
    }
    if (ref.read(discoveryStoreProvider).manualLocation != null) {
      // The listener above reads the position once the picked place is gone.
      ref.read(discoveryStoreProvider.notifier).setManualLocation(null);
      return LocateOutcome.located;
    }
    return await _readDevicePosition() ? LocateOutcome.located : LocateOutcome.failed;
  }

  Future<void> openSettings() => _source.openSettings();

  void chooseManual(String label, Coords coords, {String? area, String? city, String? state}) {
    final location = ManualLocation(label: label, lat: coords.lat, lng: coords.lng, area: area, city: city, state: state);
    final store = ref.read(discoveryStoreProvider.notifier);
    store.setManualLocation(location);
    store.addRecentPlace(location);
  }
}

/// Lives while a screen that shows shops is open (the Expo hook's state is per screen).
final deviceLocationProvider = NotifierProvider.autoDispose<DeviceLocationController, DeviceLocation>(DeviceLocationController.new);

/// Where shops are measured from: the picked place, else the device's state.
final discoveryLocationProvider = Provider.autoDispose<DiscoveryLocationState>((ref) {
  final manual = ref.watch(discoveryStoreProvider.select((s) => s.manualLocation));
  if (manual != null) return LocationReady(coords: manual.coords, source: LocationSource.manual, label: manual.label);
  return ref.watch(deviceLocationProvider.select((d) => d.state));
});

/// True while the position is being found ("Finding you…").
final locatingProvider = Provider.autoDispose<bool>((ref) => ref.watch(deviceLocationProvider.select((d) => d.locating)));
