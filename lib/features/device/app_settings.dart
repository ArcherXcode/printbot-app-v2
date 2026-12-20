import 'package:geolocator/geolocator.dart';

/// Opens PrintBot's page in the phone's Settings (Expo `Linking.openSettings()`): after location or camera access was
/// turned off for good. Geolocator (already a dependency) has the call; nothing about location is asked here.
Future<void> openAppSettings() async {
  await Geolocator.openAppSettings();
}
