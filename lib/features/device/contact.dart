import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/format.dart';

/// Calls, mail and directions through the phone's own apps (expoPrintbotApp lib/checkout/vendorFormat.ts), for the
/// customer's shop page and order, the shop and admin. Each says false when there's nothing to open or nothing can.

/// Opens the dialler with the number's digits (and a leading +).
Future<bool> callPhone(Object? phone) async {
  final cleaned = '${phone ?? ''}'.replaceAll(RegExp(r'[^\d+]'), '');
  if (cleaned.isEmpty) return false;
  try {
    return await launchUrl(Uri.parse('tel:$cleaned'));
  } catch (_) {
    return false;
  }
}

/// A new email to [address] in the mail app.
Future<bool> sendEmail(String? address) async {
  final cleaned = (address ?? '').trim();
  if (cleaned.isEmpty) return false;
  try {
    return await launchUrl(Uri(scheme: 'mailto', path: cleaned));
  } catch (_) {
    return false;
  }
}

/// The website's how-to video, with its steps, in a browser view over the app. False when nothing can open it.
Future<bool> openHowToVideo({required bool forShops}) async {
  final page = Uri.parse('https://www.printbot.cloud/videos/${forShops ? 'print-shops' : 'customers'}');
  try {
    return await launchUrl(page, mode: LaunchMode.inAppBrowserView) || await launchUrl(page, mode: LaunchMode.externalApplication);
  } catch (_) {
    return false;
  }
}

/// Turn-by-turn directions in the maps app (Android `geo:`, iOS `maps://`), else Google Maps in the browser.
Future<bool> openDirections(Object? latitude, Object? longitude, String label) async {
  final lat = toFiniteNumber(latitude), lng = toFiniteNumber(longitude);
  if (lat == null || lng == null || (lat == 0 && lng == 0)) return false;
  final at = '${jsNumber(lat)},${jsNumber(lng)}';
  final encodedLabel = Uri.encodeComponent(label);
  final native = defaultTargetPlatform == TargetPlatform.iOS ? 'maps://?daddr=$at&q=$encodedLabel' : 'geo:$at?q=$at($encodedLabel)';
  try {
    if (await launchUrl(Uri.parse(native), mode: LaunchMode.externalApplication)) return true;
  } catch (_) {
    // No maps app: the browser below.
  }
  try {
    return await launchUrl(Uri.parse('https://www.google.com/maps/dir/?api=1&destination=$at'), mode: LaunchMode.externalApplication);
  } catch (_) {
    return false;
  }
}
