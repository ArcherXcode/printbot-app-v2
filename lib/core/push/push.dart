import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/api_client.dart';
import '../auth/session.dart';
import '../format.dart' show appVersion;
import '../preferences.dart';
import 'push_platform.dart';

export 'push_platform.dart' show DeviceRegistration, PushChannel, PushImportance, PushPermissionStatus, PushVisibility;

/// Push registration (expoPrintbotApp lib/notifications/push.ts): Android channels, the permission, this phone's token
/// with the server (`POST /notifications/devices`) and its removal on sign-out.

/// Where the token registered with the server is kept (Expo's AsyncStorage key), so sign-out can remove it.
const pushTokenStorageKey = 'printbot-push-device-token';

/// Set once the app has shown the system prompt (see [PushController.permission]).
const pushPermissionAskedKey = 'printbot.push_permission_asked';

/// Customer order updates: must match the channel the backend sends with (contract §12).
const androidOrdersChannelId = 'orders';

/// Vendor "New order #A1B2C3" alerts, with sound.
const androidNewOrdersChannelId = 'new-orders';

/// Replies and updates from PrintBot support: requests and live chat.
const androidSupportChannelId = 'support';

/// Account security, the shop's approval and payouts, and new versions of the app.
const androidAccountChannelId = 'account';

/// The channels: the first two as Expo created them. No sound of ours: the phone's own notification sound. Android keeps a channel
/// as it was first created, so a change only shows after reinstalling the app.
const pushChannels = [
  PushChannel(
    id: androidOrdersChannelId,
    name: 'Order updates',
    description: 'Accepted, printing, ready to collect and refunds for your orders.',
    importance: PushImportance.high,
    vibrationPattern: [0, 250, 250, 250],
    lockscreenVisibility: PushVisibility.private,
  ),
  PushChannel(
    id: androidNewOrdersChannelId,
    name: 'New orders',
    description: 'New orders for your shop and deadline reminders.',
    importance: PushImportance.max,
    vibrationPattern: [0, 400, 200, 400],
    lockscreenVisibility: PushVisibility.public,
  ),
  PushChannel(
    id: androidSupportChannelId,
    name: 'Support messages',
    description: 'Replies in your support requests and live chat.',
    importance: PushImportance.high,
    vibrationPattern: [0, 250, 250, 250],
    lockscreenVisibility: PushVisibility.private,
  ),
  PushChannel(
    id: androidAccountChannelId,
    name: 'Account and app',
    description: 'Sign-ins and security changes, payouts and app updates.',
    importance: PushImportance.high,
    vibrationPattern: [0, 250, 250, 250],
    lockscreenVisibility: PushVisibility.private,
  ),
];

/// The channel a push names, or `orders` (the default channel of the Expo app's notifications plugin).
PushChannel pushChannelFor(String? id) => pushChannels.firstWhere((channel) => channel.id == id, orElse: () => pushChannels.first);

/// Expo's `{ granted, canAskAgain }`.
class PushPermission {
  const PushPermission({required this.granted, required this.canAskAgain});

  /// Before the phone has answered (useAppPermissions' default).
  static const unknown = PushPermission(granted: false, canAskAgain: true);

  final bool granted;
  final bool canAskAgain;

  @override
  bool operator ==(Object other) => other is PushPermission && other.granted == granted && other.canAskAgain == canAskAgain;

  @override
  int get hashCode => Object.hash(granted, canAskAgain);

  @override
  String toString() => 'PushPermission(granted: $granted, canAskAgain: $canAskAgain)';
}

sealed class PushRegistrationResult {
  const PushRegistrationResult();
}

class PushRegistered extends PushRegistrationResult {
  const PushRegistered({required this.token, required this.provider});
  final String token;
  final String provider;
}

class PushSkipped extends PushRegistrationResult {
  const PushSkipped(this.reason);

  /// `permission-denied`, or `unsupported` (no Firebase in this build).
  final String reason;
}

class PushFailed extends PushRegistrationResult {
  const PushFailed(this.error);
  final Object error;
}

/// iOS never settles the token request when APNs is unreachable (no network, unsigned simulator build).
const _nativeTokenTimeout = Duration(seconds: 20);

final pushControllerProvider = Provider<PushController>((ref) => PushController(ref));

/// The module state and functions of push.ts. One per app (kept across sign-outs; `resetPushRegistrationState` is
/// what a sign-out resets).
class PushController {
  PushController(this._ref);
  final Ref _ref;

  PushPlatform get _platform => _ref.read(pushPlatformProvider);
  SharedPreferences get _prefs => _ref.read(preferencesProvider);
  ApiClient get _api => _ref.read(apiClientProvider);

  String? _registeredForUser;

  /// This phone's token is with the server for the signed-in user.
  bool _deviceRegistered = false;
  Future<PushRegistrationResult>? _registering;
  Future<void>? _channels;
  Future<bool>? _firebase;

  bool get deviceRegistered => _deviceRegistered;

  /// Returns true (and remembers the user) the first time it is called for a given signed-in user.
  bool claimPushRegistration(String userKey) {
    if (_registeredForUser == userKey) return false;
    _registeredForUser = userKey;
    return true;
  }

  /// Allows the next sign-in to register the device again (called on sign-out / failed registration).
  void resetPushRegistrationState() {
    _registeredForUser = null;
    _deviceRegistered = false;
  }

  /// Android only shows pushes once their channel exists, so the channels are created at startup (before any token
  /// registration). Creating a channel never prompts for permission.
  Future<void> ensureAndroidNotificationChannels() {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return Future.value();
    return _channels ??= _platform.createChannels(pushChannels).catchError((Object error) {
      _channels = null;
      if (kDebugMode) debugPrint('[push] failed to create the Android notification channels: $error');
    });
  }

  /// Firebase for FCM; false (once and for all) when this build has none.
  Future<bool> firebaseReady() => _firebase ??= _platform.initializeFirebase().catchError((Object _) => false);

  /// Android 13+ answers never asked / refused once / refused for good, as Expo's permission service does
  /// (`canAskAgain` false only for good). Android 12 and older only say on or off: off there means turned off in
  /// Settings, where Expo also says `canAskAgain: false`. A plain refusal is told apart by whether this app has shown
  /// the prompt before (it only can on Android 13+).
  PushPermission _toPermission(PushPermissionStatus status) => switch (status) {
        PushPermissionStatus.granted => const PushPermission(granted: true, canAskAgain: true),
        PushPermissionStatus.notDetermined => PushPermission.unknown,
        PushPermissionStatus.deniedPermanently => const PushPermission(granted: false, canAskAgain: false),
        PushPermissionStatus.denied => PushPermission(granted: false, canAskAgain: _prefs.getBool(pushPermissionAskedKey) ?? false),
      };

  /// Reads the permission (Expo `getPermissionsAsync`); never asks. [PushPermission.unknown] when the phone can't say.
  Future<PushPermission> permission() async {
    try {
      return _toPermission(await _platform.permissionStatus());
    } catch (_) {
      return PushPermission.unknown;
    }
  }

  /// Shows the system prompt where there is one (Expo `requestPermissionsAsync`).
  Future<PushPermission> requestPermission() async {
    final status = await _platform.requestPermission();
    await _prefs.setBool(pushPermissionAskedKey, true);
    return _toPermission(status);
  }

  /// Registers a (possibly refreshed) token with `POST /notifications/devices` and remembers it.
  Future<void> registerDeviceToken(DeviceRegistration registration) async {
    await _api.post('/notifications/devices', {
      'platform': defaultTargetPlatform == TargetPlatform.iOS ? 'ios' : 'android',
      if (appVersion.isNotEmpty) 'app_version': appVersion,
      'provider': registration.provider,
      'device_token': registration.deviceToken,
      'apns_environment': ?registration.apnsEnvironment,
    });
    await _prefs.setString(pushTokenStorageKey, registration.deviceToken);
  }

  /// Asks for notification permission (after sign-in, never at app start), obtains the device's push token and
  /// registers it. Safe to call repeatedly: the API is idempotent per token.
  Future<PushRegistrationResult> registerForPushNotifications() =>
      _registering ??= _register().whenComplete(() => _registering = null);

  Future<PushRegistrationResult> _register() async {
    if (kIsWeb) return const PushSkipped('unsupported');
    try {
      // Channels must exist before the token / permission request on Android 13+.
      await ensureAndroidNotificationChannels();

      var permission = _toPermission(await _platform.permissionStatus());
      if (!permission.granted && permission.canAskAgain) {
        permission = await requestPermission();
        _ref.read(pushPermissionProvider.notifier).set(permission);
      }
      if (!permission.granted) return const PushSkipped('permission-denied');

      // Expo falls back to an Expo push token here; this app has only the native one.
      if (!await firebaseReady()) return const PushSkipped('unsupported');

      final registration = await _platform.deviceToken().timeout(_nativeTokenTimeout);
      await registerDeviceToken(registration);
      _deviceRegistered = true;
      return PushRegistered(token: registration.deviceToken, provider: registration.provider);
    } catch (error) {
      if (kDebugMode) debugPrint('[push] registration failed: $error');
      return PushFailed(error);
    }
  }

  /// Registers this phone when notifications are allowed and it isn't registered yet. Never asks for permission.
  Future<void> registerIfAllowed() async {
    if (kIsWeb || _deviceRegistered) return;
    if ((await permission()).granted) await registerForPushNotifications();
  }

  /// The OS rotated the native token: register the new one.
  Future<void> registerRefreshedToken(DeviceRegistration registration) async {
    try {
      await registerDeviceToken(registration);
    } catch (error) {
      if (kDebugMode) debugPrint('[push] failed to register the refreshed token: $error');
    }
  }

  /// Removes this device from the account (`POST /notifications/devices/unregister`). Call before signing out, while
  /// the session still works.
  Future<void> unregisterPushNotifications() async {
    String? token;
    try {
      token = _prefs.getString(pushTokenStorageKey);
    } catch (_) {
      token = null;
    }
    if (token == null || token.isEmpty) return;

    try {
      await _api.post('/notifications/devices/unregister', {'device_token': token});
    } catch (error) {
      if (kDebugMode) debugPrint('[push] failed to unregister device token: $error');
    } finally {
      await _prefs.remove(pushTokenStorageKey).catchError((Object _) => false);
    }
  }
}

/// The notification permission, shared by Account → Notifications and the bridge (Expo `useAppPermissions`'
/// `notifications`). Read again when the app comes back to the front.
final pushPermissionProvider = AsyncNotifierProvider<PushPermissionController, PushPermission>(PushPermissionController.new);

class PushPermissionController extends AsyncNotifier<PushPermission> {
  @override
  Future<PushPermission> build() => ref.read(pushControllerProvider).permission();

  /// Reads it again (Expo `checkPermissions`).
  Future<void> check() async {
    final next = await ref.read(pushControllerProvider).permission();
    if (ref.mounted) state = AsyncData(next);
  }

  void set(PushPermission permission) {
    if (ref.mounted) state = AsyncData(permission);
  }

  /// Shows the system prompt (Expo `requestNotifications`).
  Future<PushPermission> request() async {
    try {
      final result = await ref.read(pushControllerProvider).requestPermission();
      if (ref.mounted) state = AsyncData(result);
      return result;
    } catch (_) {
      return state.value ?? PushPermission.unknown;
    }
  }
}
