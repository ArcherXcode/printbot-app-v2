import 'package:flutter/foundation.dart';
import 'package:geocoding/geocoding.dart';
import 'package:geolocator/geolocator.dart';

/// "Use my current location" on the sign-up forms (expoPrintbotApp signupUser.tsx / signupVendor.tsx, expo-location).
/// Asked only when the button is tapped.

enum LocationAccess { granted, denied, deniedForever }

/// Asks for location while the app is in use (Expo `requestForegroundPermissionsAsync`); `deniedForever` is Expo's
/// `canAskAgain: false`, when only Settings can turn it on.
Future<LocationAccess> requestLocationAccess() => locationAccessRequest();

/// Swappable in tests.
@visibleForTesting
Future<LocationAccess> Function() locationAccessRequest = _requestLocationAccess;

Future<LocationAccess> _requestLocationAccess() async {
  var permission = await Geolocator.checkPermission();
  if (permission == LocationPermission.denied) permission = await Geolocator.requestPermission();
  return switch (permission) {
    LocationPermission.always || LocationPermission.whileInUse => LocationAccess.granted,
    LocationPermission.deniedForever => LocationAccess.deniedForever,
    _ => LocationAccess.denied,
  };
}

/// The phone's position. [high] for the shop's pin (Expo `Accuracy.High`), otherwise balanced. On Android it uses the
/// platform's own location service, as the shop search does, so Google's "Location Accuracy" consent screen doesn't
/// get in the way. Throws when location services are off or no fix comes in time.
Future<({double latitude, double longitude})> currentPosition({required bool high}) => positionRequest(high);

/// Swappable in tests.
@visibleForTesting
Future<({double latitude, double longitude})> Function(bool high) positionRequest = _currentPosition;

Future<({double latitude, double longitude})> _currentPosition(bool high) async {
  final accuracy = high ? LocationAccuracy.high : LocationAccuracy.medium;
  final settings = defaultTargetPlatform == TargetPlatform.android
      ? AndroidSettings(accuracy: accuracy, forceLocationManager: true, timeLimit: const Duration(seconds: 20))
      : LocationSettings(accuracy: accuracy, timeLimit: const Duration(seconds: 20));
  final position = await Geolocator.getCurrentPosition(locationSettings: settings);
  return (latitude: position.latitude, longitude: position.longitude);
}

/// An address read back from a position (Expo `reverseGeocodeAsync`'s fields).
class Place {
  const Place({this.name, this.street, this.district, this.city, this.subregion, this.region, this.postalCode});
  final String? name, street, district, city, subregion, region, postalCode;
}

/// The platform geocoder's answer for a position. Swappable in tests.
@visibleForTesting
Future<List<Placemark>> Function(double latitude, double longitude) placemarksAt =
    (latitude, longitude) => Geocoding().placemarkFromCoordinates(latitude, longitude);

/// The address at a position, or null when the geocoder has none. Throws when it fails.
///
/// The 15 s limit: on Android 13+ the geocoding package never answers when the phone's geocoder reports an error (no
/// network, no geocoder), where Expo's call fails; this makes it fail the same way.
Future<Place?> reverseGeocode(double latitude, double longitude) async {
  final placemarks = await placemarksAt(latitude, longitude).timeout(const Duration(seconds: 15));
  return placemarks.isEmpty ? null : placeFromPlacemark(placemarks.first);
}

/// Expo's field names from the platform's address (expo-location LocationResults.kt): name = feature name, street =
/// thoroughfare (not the package's `street`, which is the whole first address line), district = sub-locality, city =
/// locality, subregion = sub-admin area, region = admin area.
Place placeFromPlacemark(Placemark placemark) {
  String? value(String? text) => text == null || text.trim().isEmpty ? null : text.trim();
  return Place(
    name: value(placemark.name),
    street: value(placemark.thoroughfare),
    district: value(placemark.subLocality),
    city: value(placemark.locality),
    subregion: value(placemark.subAdministrativeArea),
    region: value(placemark.administrativeArea),
    postalCode: value(placemark.postalCode),
  );
}
