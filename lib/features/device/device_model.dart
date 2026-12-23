import 'package:flutter/services.dart';

/// The phone's maker and model ("Google Pixel 8"), from Android's Build (MainActivity's device channel); the default
/// name of a passkey made on this phone, which the person can change.
const deviceChannel = MethodChannel('cloud.printbot.app/device');

Future<String> deviceModelName() async {
  try {
    final name = (await deviceChannel.invokeMethod<String>('model'))?.trim();
    if (name != null && name.isNotEmpty) return name;
  } catch (_) {
    // No channel (iOS for now, tests): the plain fallback below.
  }
  return 'My phone';
}
