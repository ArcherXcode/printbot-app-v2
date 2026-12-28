import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../../core/auth/session.dart';
import '../../../core/sealed/sealed.dart';
import 'api.dart';
import 'known_devices.dart';

// expoPrintbotApp lib/legal-docs/keystore.ts + devices.ts + the device hooks in lib/assetHooksApis/sealed/hooks.ts.

/// This device's secret keys for legal documents, one entry per signed-in account (user id). They never leave the
/// device: the Keychain item is this-device-only and readable only while the phone is unlocked (Android: the
/// Keystore-backed secure storage), so it isn't in backups and isn't restored to a new phone. Signing out keeps them,
/// so the next sign-in on this phone can still open the account's documents; removing the device (Account → Secure
/// devices) deletes them.
class StoredSecureDevice {
  const StoredSecureDevice({required this.deviceId, required this.boxSecretKey, required this.signSecretKey});
  final String deviceId, boxSecretKey, signSecretKey;

  DeviceIdentity get identity => DeviceIdentity(id: deviceId, boxSecretKey: boxSecretKey, signSecretKey: signSecretKey);

  String toJson() => jsonEncode({'device_id': deviceId, 'box_secret_key': boxSecretKey, 'sign_secret_key': signSecretKey});

  static StoredSecureDevice? parse(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final value = jsonDecode(raw);
      if (value is Map && value['device_id'] is String && value['box_secret_key'] is String && value['sign_secret_key'] is String) {
        return StoredSecureDevice(deviceId: value['device_id'] as String, boxSecretKey: value['box_secret_key'] as String, signSecretKey: value['sign_secret_key'] as String);
      }
    } catch (_) {
      // A damaged entry is treated as no entry.
    }
    return null;
  }
}

class LegalKeystore {
  LegalKeystore([FlutterSecureStorage? storage])
      : _storage = storage ?? const FlutterSecureStorage(iOptions: IOSOptions(accessibility: KeychainAccessibility.unlocked_this_device));

  final FlutterSecureStorage _storage;

  /// SecureStore keys allow letters, digits, ".", "-" and "_" (kept the same here).
  static String storageKey(String userId) => 'printbot.secure-device.${userId.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_')}';

  Future<StoredSecureDevice?> read(String userId) async => StoredSecureDevice.parse(await _storage.read(key: storageKey(userId)));

  Future<void> write(String userId, StoredSecureDevice device) => _storage.write(key: storageKey(userId), value: device.toJson());

  Future<void> delete(String userId) async {
    try {
      await _storage.delete(key: storageKey(userId));
    } catch (_) {
      // Already gone, or the keystore is unavailable: nothing left to delete.
    }
  }
}

final legalKeystoreProvider = Provider<LegalKeystore>((ref) => LegalKeystore());

/// The signed-in account's id (keys are stored per account): the session user, else the token's subject.
final currentAccountIdProvider = Provider<String?>((ref) => ref.watch(sessionProvider.select((s) => s.status == SessionStatus.signedIn ? s.userId : null)));

String? currentAccountId(Ref ref) => ref.read(currentAccountIdProvider);

/// A name for this device in Secure devices. The person can change it before saving.
/// The Expo app reads the model ("Pixel 8") from React Native; Flutter has no such API without a plugin, so Android
/// uses the Expo app's own fallback.
String defaultDeviceLabel() {
  if (Platform.isAndroid) return 'Android phone';
  if (Platform.isIOS) return 'iPhone';
  return 'Android phone';
}

class DeviceOverview {
  const DeviceOverview({required this.devices, this.thisDevice});

  /// Every active device of the account (this one included).
  final List<SecureDevice> devices;

  /// This device, when it's set up and its keys are still here.
  final SecureDevice? thisDevice;
}

/// Lists the account's devices and works out whether this one is set up. A stored entry the server no longer lists
/// (removed on another device), or whose keys don't match what the server has, is dropped: it can't open anything.
Future<DeviceOverview> loadDeviceOverview(SealedApi api, LegalKeystore keystore, String accountId) async {
  final reading = keystore.read(accountId);
  final devices = await api.listSecureDevices();
  final stored = await reading;
  if (stored == null) return DeviceOverview(devices: devices);
  final listed = devices.where((device) => device.id == stored.deviceId).firstOrNull;
  var matches = false;
  if (listed != null) {
    try {
      final keys = await publicKeysOf(DeviceSecretKeys(boxSecretKey: stored.boxSecretKey, signSecretKey: stored.signSecretKey));
      matches = keys.boxPublicKey == listed.boxPublicKey && keys.signPublicKey == listed.signPublicKey;
    } catch (_) {
      matches = false;
    }
  }
  if (listed == null || !matches) {
    await keystore.delete(accountId);
    return DeviceOverview(devices: devices);
  }
  return DeviceOverview(devices: devices, thisDevice: listed);
}

/// Sets this device up: new key pairs, the public halves registered with the account password, the secret halves
/// kept in the Keychain/Keystore. Throws the API error (`WRONG_PASSWORD`, `TOO_MANY_DEVICES`) unchanged.
Future<SecureDevice> setUpThisDevice(SealedApi api, LegalKeystore keystore, String accountId, {required String password, required String label}) async {
  final keys = await generateDeviceKeys();
  final trimmed = label.trim();
  final device = await api.registerSecureDevice(
    label: trimmed.isEmpty ? defaultDeviceLabel() : (trimmed.length > 80 ? trimmed.substring(0, 80) : trimmed),
    boxPublicKey: keys.public.boxPublicKey,
    signPublicKey: keys.public.signPublicKey,
    password: password,
  );
  try {
    await keystore.write(accountId, StoredSecureDevice(deviceId: device.id, boxSecretKey: keys.secret.boxSecretKey, signSecretKey: keys.secret.signSecretKey));
  } catch (_) {
    // Without its keys the device is useless; don't leave it registered (and counting towards the limit).
    try {
      await api.removeSecureDevice(device.id);
    } catch (_) {}
    rethrow;
  }
  return device;
}

/// Removes a device from the account; removing this one also deletes its keys here.
Future<void> removeDevice(SealedApi api, LegalKeystore keystore, String accountId, String deviceId) async {
  await api.removeSecureDevice(deviceId);
  final stored = await keystore.read(accountId);
  if (stored?.deviceId == deviceId) await keystore.delete(accountId);
}

/// Deletes the signed-in account's keys, and the devices it knows, from this phone, for a deleted account. Call it before the session is cleared:
/// `forgetThisDevice(ref.read(legalKeystoreProvider), ref.read(sessionProvider), ref.read(knownDeviceStoreProvider))`.
Future<void> forgetThisDevice(LegalKeystore keystore, SessionState session, KnownDeviceStore known) async {
  final accountId = session.userId;
  if (accountId == null) return;
  await keystore.delete(accountId);
  await known.delete(accountId);
}

/// The account's secure devices and whether this phone is one of them (`useDeviceOverview`), for Account → Secure
/// devices, checkout and the document screens. Null while signed out.
final deviceOverviewProvider = FutureProvider<DeviceOverview?>((ref) async {
  final accountId = ref.watch(currentAccountIdProvider);
  if (accountId == null) return null;
  return loadDeviceOverview(ref.watch(sealedApiProvider), ref.watch(legalKeystoreProvider), accountId);
});

/// Whether this phone is set up for secure documents, for screens outside this folder (Account, the shop's Legal
/// documents switch). `isSetUp` is false while loading; `loading` tells the two apart.
class SecureDeviceStatus {
  const SecureDeviceStatus({required this.loading, required this.isSetUp, this.thisDevice, this.deviceCount = 0, this.error});
  final bool loading, isSetUp;
  final SecureDevice? thisDevice;

  /// Devices the account has set up (this one included).
  final int deviceCount;
  final Object? error;
}

final secureDeviceProvider = Provider<SecureDeviceStatus>((ref) {
  final overview = ref.watch(deviceOverviewProvider);
  final data = overview.value;
  return SecureDeviceStatus(
    loading: overview.isLoading && data == null,
    isSetUp: data?.thisDevice != null,
    thisDevice: data?.thisDevice,
    deviceCount: data?.devices.length ?? 0,
    error: overview.hasError ? overview.error : null,
  );
});
