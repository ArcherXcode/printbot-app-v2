import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/preferences.dart';

/// Places in India from public, keyless APIs (expoPrintbotApp lib/location/places.ts; no city list ships with the app):
/// - search as you type: Photon (OpenStreetMap; komoot's public server, made for autocomplete);
/// - every state and its cities: CountriesNow;
/// - "use my current location": Nominatim reverse geocoding (OpenStreetMap; one request per tap, identified by the
///   User-Agent as its usage policy asks), with BigDataCloud's client API as the fallback.
/// Everything goes through this module, so a provider can be swapped (e.g. for a paid one at scale) in one place.

class Coords {
  const Coords(this.lat, this.lng);
  final double lat, lng;

  @override
  bool operator ==(Object other) => other is Coords && other.lat == lat && other.lng == lng;

  @override
  int get hashCode => Object.hash(lat, lng);

  @override
  String toString() => 'Coords($lat, $lng)';
}

class Place {
  const Place({this.area, this.city, this.state, required this.coords});

  /// Neighbourhood or locality ("Jayanagar 4th Block"), when known.
  final String? area;

  /// City, town or village ("Bengaluru").
  final String? city;
  final String? state;
  final Coords coords;

  Place copyWith({String? city, String? state}) => Place(area: area, city: city ?? this.city, state: state ?? this.state, coords: coords);
}

enum PlaceKind { city, town, village, area }

/// `KIND_LABEL` in the picker sheet.
String placeKindLabel(PlaceKind kind) => switch (kind) {
      PlaceKind.city => 'City',
      PlaceKind.town => 'Town',
      PlaceKind.village => 'Village',
      PlaceKind.area => 'Area',
    };

class PlaceSuggestion extends Place {
  const PlaceSuggestion({
    required this.key,
    required this.name,
    required this.kind,
    required this.cityUnknown,
    super.area,
    super.city,
    super.state,
    required super.coords,
  });

  final String key;

  /// What the person searched for: the place's own name ("Jayanagar", "Mysuru").
  final String name;
  final PlaceKind kind;

  /// The search result had no city (only a county), so look it up when picked: see [PlacesService.resolveSuggestion].
  final bool cityUnknown;
}

/// Thrown by [PlacesService.reverseGeocode] for a position outside India.
class OutsideIndiaError implements Exception {
  const OutsideIndiaError();
  @override
  String toString() => 'PrintBot works in India only for now';
}

// India's bounding box (min lon, min lat, max lon, max lat): keeps search results in the country.
const _indiaBbox = '68.1,6.5,97.5,35.7';
const _photon = 'https://photon.komoot.io';
const _nominatim = 'https://nominatim.openstreetmap.org';
const _bigDataCloud = 'https://api.bigdatacloud.net/data/reverse-geocode-client';
const _countriesNow = 'https://countriesnow.space/api/v0.1/countries';
const placesUserAgent = 'PrintBot/1.0 (+https://www.printbot.cloud; support@printbot.cloud)';
const _listCache = Duration(days: 7);
const _searchCache = Duration(days: 1);
const _timeout = Duration(seconds: 10);

const _cityValues = {'city'};
const _townValues = {'town', 'municipality'};
const _villageValues = {'village', 'hamlet'};
const _areaValues = {'suburb', 'neighbourhood', 'quarter', 'locality', 'borough', 'city_block', 'district'};

/// One Photon feature as a suggestion, or null when it isn't a city, town, village or neighbourhood in India.
PlaceSuggestion? suggestionFrom(Object? feature) {
  if (feature is! Map) return null;
  final p = feature['properties'];
  final geometry = feature['geometry'];
  if (p is! Map || geometry is! Map) return null;
  final name = p['name'];
  final countryCode = p['countrycode'];
  if (p['osm_key'] != 'place' || name is! String || name.isEmpty || (countryCode is String && countryCode.isNotEmpty && countryCode.toUpperCase() != 'IN')) {
    return null;
  }
  final value = '${p['osm_value'] ?? ''}';
  final kind = _cityValues.contains(value)
      ? PlaceKind.city
      : _townValues.contains(value)
          ? PlaceKind.town
          : _villageValues.contains(value)
              ? PlaceKind.village
              : _areaValues.contains(value)
                  ? PlaceKind.area
                  : null;
  if (kind == null) return null;
  final coordinates = geometry['coordinates'];
  if (coordinates is! List || coordinates.length < 2 || coordinates[0] is! num || coordinates[1] is! num) return null;
  final lng = (coordinates[0] as num).toDouble(), lat = (coordinates[1] as num).toDouble();
  final isArea = kind == PlaceKind.area;
  String? str(Object? v) => v is String && v.isNotEmpty ? v : null;
  // For an area, OSM's "district" is often a smaller neighbourhood; the county ("Bangalore South") reads better.
  final county = str(p['county'])?.replaceAll(RegExp(r'\s+(taluk|tehsil|tahsil|mandal)$', caseSensitive: false), '');
  final osmId = p['osm_id'];
  return PlaceSuggestion(
    key: '${p['osm_type'] ?? ''}${osmId ?? '$lat,$lng'}',
    name: name,
    kind: kind,
    area: isArea ? name : null,
    city: isArea ? (str(p['city']) ?? county ?? str(p['district'])) : name,
    state: str(p['state']),
    coords: Coords(lat, lng),
    cityUnknown: isArea && str(p['city']) == null,
  );
}

/// Photon's features as suggestions: deduplicated, cities first, then towns, areas and villages (Photon's own ranking
/// within each), ten at most.
List<PlaceSuggestion> rankSuggestions(Iterable<Object?> features) {
  final seen = <String>{};
  final results = <PlaceSuggestion>[];
  for (final feature in features) {
    final suggestion = suggestionFrom(feature);
    if (suggestion == null) continue;
    final dedupe = '${suggestion.name}|${suggestion.city}|${suggestion.state}'.toLowerCase();
    if (!seen.add(dedupe)) continue;
    results.add(suggestion);
  }
  const rank = {PlaceKind.city: 0, PlaceKind.town: 1, PlaceKind.area: 2, PlaceKind.village: 3};
  final indexed = [for (var i = 0; i < results.length; i++) (i, results[i])];
  indexed.sort((a, b) {
    final byKind = rank[a.$2.kind]! - rank[b.$2.kind]!;
    return byKind != 0 ? byKind : a.$1 - b.$1;
  });
  return indexed.map((e) => e.$2).take(10).toList();
}

/// Nominatim's `address` as a place, or null when it names neither a city nor an area. Throws [OutsideIndiaError].
Place? placeFromNominatim(Object? data, Coords coords) {
  final a = data is Map && data['address'] is Map ? data['address'] as Map : const {};
  String? str(Object? v) => v is String && v.isNotEmpty ? v : null;
  final country = str(a['country_code']);
  if (country != null && country.toLowerCase() != 'in') throw const OutsideIndiaError();
  final city = str(a['city']) ?? str(a['town']) ?? str(a['municipality']) ?? str(a['village']) ?? str(a['state_district']) ?? str(a['county']);
  final area = str(a['neighbourhood']) ?? str(a['quarter']) ?? str(a['suburb']);
  if (city == null && area == null) return null;
  return Place(area: area != null && area != city ? area : null, city: city, state: str(a['state']), coords: coords);
}

/// BigDataCloud's answer as a place. Throws [OutsideIndiaError].
Place placeFromBigDataCloud(Object? data, Coords coords) {
  final d = data is Map ? data : const {};
  String? str(Object? v) => v is String && v.isNotEmpty ? v : null;
  final country = str(d['countryCode']);
  if (country != null && country.toUpperCase() != 'IN') throw const OutsideIndiaError();
  final city = str(d['city']) ?? str(d['locality']);
  final locality = str(d['locality']);
  final area = locality != null && locality != city ? locality : null;
  return Place(area: area, city: city, state: str(d['principalSubdivision']), coords: coords);
}

/// "Jayanagar 4th Block, Bengaluru", "Bengaluru" or the state.
String placeLabel({String? area, String? city, String? state}) {
  if (area != null && city != null) return '$area, $city';
  return area ?? city ?? state ?? 'your location';
}

/// Shorter form for tight spaces ("Jayanagar 4th Block" or "Bengaluru").
String shortPlaceLabel({String? area, String? city, String? state}) => area ?? city ?? state ?? 'your location';

const _folds = {
  'a': 'àáâãäåāăąǎȁȃạảấầẩẫậắằẳẵặ',
  'c': 'çćĉċč',
  'd': 'ďđḍḏḓ',
  'e': 'èéêëēĕėęěẹẻẽếềểễệ',
  'g': 'ĝğġģ',
  'h': 'ĥħḥḫ',
  'i': 'ìíîïĩīĭįıǐịỉ',
  'j': 'ĵ',
  'k': 'ķḳ',
  'l': 'ĺļľŀłḷḹḻ',
  'm': 'ṁṃ',
  'n': 'ñńņňṅṇṉ',
  'o': 'òóôõöøōŏőǒọỏốồổỗộớờởỡợ',
  'r': 'ŕŗřṙṛṝṟ',
  's': 'śŝşšṡṣ',
  't': 'ţťŧṭṯ',
  'u': 'ùúûüũūŭůűųǔụủứừửữự',
  'w': 'ŵ',
  'y': 'ýÿŷỳỹ',
  'z': 'źżžẓẕ',
};

final Map<int, String> _foldTable = {
  for (final entry in _folds.entries)
    for (final rune in entry.value.runes) rune: entry.key,
};

/// Removes accents so "Alnavar" finds "Alnāvar" (the Expo app's `fold`: NFD, combining marks dropped, lower case).
String fold(String text) {
  final out = StringBuffer();
  for (final rune in text.toLowerCase().runes) {
    if (rune >= 0x0300 && rune <= 0x036F) continue;
    out.write(_foldTable[rune] ?? String.fromCharCode(rune));
  }
  return out.toString();
}

/// `localeCompare(a, b, "en", { sensitivity: "base" })`: case and accents don't count.
int compareByName(String a, String b) {
  final byBase = fold(a).compareTo(fold(b));
  return byBase != 0 ? byBase : a.compareTo(b);
}

/// The public place APIs, with the Expo app's headers, 10 s timeout and caches (lists for 7 days on the phone, searches
/// for a day in memory).
class PlacesService {
  PlacesService({Dio? dio, this.preferences, bool? web})
      : _dio = dio ?? Dio(BaseOptions(connectTimeout: _timeout, receiveTimeout: _timeout)),
        _web = web ?? kIsWeb;

  final Dio _dio;

  /// Where the state and city lists are cached (none: no cache).
  final SharedPreferences? preferences;
  final bool _web;
  final _searches = <String, (DateTime, List<PlaceSuggestion>)>{};

  /// Browsers don't allow setting User-Agent; native apps identify themselves with it.
  Map<String, String> get _headers => {'Accept': 'application/json', 'Accept-Language': 'en', if (!_web) 'User-Agent': placesUserAgent};

  Future<Object?> _getJson(String url, {CancelToken? cancelToken}) async {
    final response = await _dio.get<String>(
      url,
      cancelToken: cancelToken,
      options: Options(headers: _headers, responseType: ResponseType.plain, receiveTimeout: _timeout),
    );
    final body = response.data;
    return body == null || body.isEmpty ? null : jsonDecode(body);
  }

  // ---- Search ----

  /// Cities, towns, villages and neighbourhoods in India matching what was typed.
  Future<List<PlaceSuggestion>> searchPlaces(String query, {CancelToken? cancelToken}) async {
    final q = query.trim();
    if (q.length < 2) return const [];
    final hit = _searches[q];
    if (hit != null && DateTime.now().difference(hit.$1) < _searchCache) return hit.$2;
    final data = await _getJson('$_photon/api/?q=${Uri.encodeComponent(q)}&limit=15&lang=en&bbox=$_indiaBbox&osm_tag=place', cancelToken: cancelToken);
    final features = data is Map && data['features'] is List ? data['features'] as List : const [];
    final results = rankSuggestions(features);
    _searches[q] = (DateTime.now(), results);
    return results;
  }

  /// The place to save for a picked suggestion: an area without a known city gets it from reverse geocoding.
  Future<Place> resolveSuggestion(PlaceSuggestion suggestion) async {
    final place = Place(area: suggestion.area, city: suggestion.city, state: suggestion.state, coords: suggestion.coords);
    if (!suggestion.cityUnknown) return place;
    try {
      final found = await reverseGeocode(suggestion.coords);
      return place.copyWith(city: found.city, state: found.state);
    } catch (_) {
      return place;
    }
  }

  // ---- Every state and city ----

  Future<T> _cached<T>(String key, Future<T> Function() load, T Function(Object?) read, Object? Function(T) write) async {
    final preferences = this.preferences;
    try {
      final raw = preferences?.getString(key);
      if (raw != null) {
        final saved = jsonDecode(raw);
        if (saved is Map && saved['at'] is int && DateTime.now().millisecondsSinceEpoch - (saved['at'] as int) < _listCache.inMilliseconds) {
          return read(saved['value']);
        }
      }
    } catch (_) {
      // A broken cache entry is simply reloaded.
    }
    final value = await load();
    unawaited(preferences?.setString(key, jsonEncode({'at': DateTime.now().millisecondsSinceEpoch, 'value': write(value)})).catchError((_) => false));
    return value;
  }

  static List<String> _strings(Object? value) => value is List ? value.whereType<String>().toList() : const [];

  /// All states and union territories of India.
  Future<List<String>> fetchStates() => _cached('printbot-places:states:v1', () async {
        final data = await _getJson('$_countriesNow/states/q?country=India');
        final list = data is Map && data['data'] is Map && (data['data'] as Map)['states'] is List ? (data['data'] as Map)['states'] as List : const [];
        final states = [
          for (final s in list)
            if (s is Map && s['name'] is String && (s['name'] as String).isNotEmpty) s['name'] as String,
        ];
        if (states.isEmpty) throw StateError('No states');
        return states..sort(compareByName);
      }, _strings, (v) => v);

  /// Every city and town of a state.
  Future<List<String>> fetchCities(String state) => _cached('printbot-places:cities:v1:$state', () async {
        final data = await _getJson('$_countriesNow/state/cities/q?country=India&state=${Uri.encodeComponent(state)}');
        final cities = (data is Map ? _strings(data['data']) : const <String>[]).where((c) => c.isNotEmpty).toSet().toList();
        if (cities.isEmpty) throw StateError('No cities');
        return cities..sort(compareByName);
      }, _strings, (v) => v);

  /// Where a city from the list is, so shops can be sorted by distance from it.
  Future<Place> locateCity(String city, String state) async {
    final data = await _getJson('$_photon/api/?q=${Uri.encodeComponent('$city, $state')}&limit=5&lang=en&bbox=$_indiaBbox&osm_tag=place');
    final features = data is Map && data['features'] is List ? data['features'] as List : const [];
    final suggestions = features.map(suggestionFrom).whereType<PlaceSuggestion>().toList();
    final sameState = suggestions.where((s) => s.state == null || fold(s.state!) == fold(state)).toList();
    final match = sameState.where((s) => fold(s.name) == fold(city)).firstOrNull ?? sameState.firstOrNull ?? suggestions.firstOrNull;
    if (match == null) throw StateError("Couldn't find $city");
    return Place(city: city, state: state, coords: match.coords);
  }

  // ---- Reverse geocoding ----

  /// To about 100 m: enough for the neighbourhood's name, and the lookup services never learn the address.
  static String _about(double degrees) => degrees.toStringAsFixed(3);

  /// The neighbourhood, city and state at a position. Throws [OutsideIndiaError] outside India.
  Future<Place> reverseGeocode(Coords coords) async {
    try {
      final data = await _getJson('$_nominatim/reverse?lat=${_about(coords.lat)}&lon=${_about(coords.lng)}&format=jsonv2&zoom=16&addressdetails=1&accept-language=en');
      final place = placeFromNominatim(data, coords);
      if (place != null) return place;
    } on OutsideIndiaError {
      rethrow;
    } catch (_) {
      // Fall through to the second provider.
    }
    final data = await _getJson('$_bigDataCloud?latitude=${_about(coords.lat)}&longitude=${_about(coords.lng)}&localityLanguage=en');
    return placeFromBigDataCloud(data, coords);
  }
}

/// The app's place lookups (tests replace it).
final placesServiceProvider = Provider<PlacesService>((ref) => PlacesService(preferences: ref.watch(preferencesProvider)));
