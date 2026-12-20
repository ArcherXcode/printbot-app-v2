import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/device/app_settings.dart' as device;

/// An Android notification channel (expoPrintbotApp lib/notifications/push.ts `setNotificationChannelAsync`).
class PushChannel {
  const PushChannel({
    required this.id,
    required this.name,
    required this.description,
    required this.importance,
    required this.vibrationPattern,
    required this.lockscreenVisibility,
    this.showBadge = true,
  });

  final String id;
  final String name;
  final String description;
  final PushImportance importance;
  final List<int> vibrationPattern;
  final PushVisibility lockscreenVisibility;
  final bool showBadge;
}

/// Expo's `AndroidImportance` values the app uses.
enum PushImportance { high, max }

/// Expo's `AndroidNotificationVisibility` values the app uses.
enum PushVisibility { private, public }

/// The notification permission as the phone reports it. On Android 13+ (firebase_messaging, like expo-modules'
/// permission service): never asked, refused once (the prompt can come again), or refused for good (only Settings can
/// turn it on). Android 12 and older have no prompt: notifications are either on or off in Settings.
enum PushPermissionStatus { notDetermined, denied, deniedPermanently, granted }

/// `POST /notifications/devices` body fields that depend on the phone: the native token (FCM on Android, APNs hex on
/// iOS, contract §12).
class DeviceRegistration {
  const DeviceRegistration({required this.provider, required this.deviceToken, this.apnsEnvironment});
  final String provider;
  final String deviceToken;
  final String? apnsEnvironment;
}

/// A push as the app sees it: FCM's `RemoteMessage`, or a notification this app showed (its tap).
class PushMessage {
  const PushMessage({this.id, this.data = const {}, this.title, this.body, this.channelId, this.tag});
  final String? id;
  final Map<String, dynamic> data;
  final String? title;
  final String? body;

  /// FCM `android.notification.channel_id`: `orders` or `new-orders` (contract §12).
  final String? channelId;

  /// FCM `android.notification.tag`, `order-<id>`: each update replaces the previous one.
  final String? tag;
}

/// A notification shown by the app itself (a push that arrived while the app was open).
class LocalPush {
  const LocalPush({required this.id, required this.channel, required this.payload, this.tag, this.title, this.body});
  final int id;
  final String? tag;
  final String? title;
  final String? body;
  final PushChannel channel;
  final String payload;
}

/// What the app needs from the phone's notification services. The app uses [DevicePushPlatform]; tests put a fake in
/// `pushPlatformProvider`, so nothing talks to Firebase, Google or Apple in a test.
abstract class PushPlatform {
  /// Local notifications: [onTap] gets the payload of one of the app's own notifications when it is tapped while the
  /// app runs.
  Future<void> initializeLocal(void Function(String? payload) onTap);

  /// Creates (or leaves as they are: Android keeps a channel as first created) the channels.
  Future<void> createChannels(List<PushChannel> channels);

  /// The payload of the app's own notification whose tap started the app, if one did.
  Future<String?> launchPayload();

  Future<void> show(LocalPush notice);

  /// Firebase, for the FCM token and remote messages. False when the app has no Firebase config
  /// (no `google-services.json` at build time): push stays off, local notifications still work.
  Future<bool> initializeFirebase();

  Future<PushPermissionStatus> permissionStatus();

  /// Shows the system prompt where the phone has one (Android 13+, iOS); otherwise reports the current state.
  Future<PushPermissionStatus> requestPermission();

  /// The native token. Only after [initializeFirebase] returned true.
  Future<DeviceRegistration> deviceToken();

  /// A token the OS rotated. Only after [initializeFirebase] returned true.
  Stream<DeviceRegistration> get tokenRefresh;

  /// Pushes that arrive while the app is open (Android shows nothing for them by itself).
  Stream<PushMessage> get foregroundMessages;

  /// A push notification tapped while the app was in the background.
  Stream<PushMessage> get openedMessages;

  /// The push notification whose tap started the app, if one did.
  Future<PushMessage?> initialMessage();

  /// PrintBot's page in the phone's Settings (Expo `Linking.openSettings()`).
  Future<void> openSettings();
}

/// The phone's notification services. Swapped for a fake in tests.
final pushPlatformProvider = Provider<PushPlatform>((ref) => DevicePushPlatform());

/// APNs environment for this build: `--dart-define=APNS_ENV=production|development`, else debug → development
/// (Expo `apnsEnvironment()` with `EXPO_PUBLIC_APNS_ENV`).
String apnsEnvironment() {
  const value = String.fromEnvironment('APNS_ENV');
  if (value == 'production' || value == 'development') return value;
  return kDebugMode ? 'development' : 'production';
}

/// firebase_messaging, flutter_local_notifications and firebase_core.
class DevicePushPlatform implements PushPlatform {
  final _local = FlutterLocalNotificationsPlugin();
  bool _firebase = false;

  /// firebase_messaging's own channel. `FirebaseMessaging.instance` needs a configured Firebase app, but the plugin's
  /// permission calls don't, so without Firebase they are made on its channel directly (the same calls and answers as
  /// `getNotificationSettings` / `requestPermission`).
  static const _messagingChannel = MethodChannel('plugins.flutter.io/firebase_messaging');

  /// The status-bar icon (res/drawable-*/ic_notification.png: Expo's white robot) and the brand accent, as Expo's
  /// expo-notifications plugin config (`icon`, `color: #2E5BDA`).
  static const _icon = 'ic_notification';
  static const _accent = Color(0xFF2E5BDA);

  AndroidFlutterLocalNotificationsPlugin? get _android =>
      _local.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();

  static Importance _importance(PushImportance importance) => switch (importance) {
        PushImportance.high => Importance.high,
        PushImportance.max => Importance.max,
      };

  static Priority _priority(PushImportance importance) => switch (importance) {
        PushImportance.high => Priority.high,
        PushImportance.max => Priority.max,
      };

  static NotificationVisibility _visibility(PushVisibility visibility) => switch (visibility) {
        PushVisibility.private => NotificationVisibility.private,
        PushVisibility.public => NotificationVisibility.public,
      };

  @override
  Future<void> initializeLocal(void Function(String? payload) onTap) async {
    await _local.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings(_icon),
        // Asked for after sign-in like on Android, never when the app starts.
        iOS: DarwinInitializationSettings(requestAlertPermission: false, requestBadgePermission: false, requestSoundPermission: false),
      ),
      onDidReceiveNotificationResponse: (response) => onTap(response.payload),
    );
  }

  @override
  Future<void> createChannels(List<PushChannel> channels) async {
    final android = _android;
    if (android == null) return;
    for (final channel in channels) {
      await android.createNotificationChannel(AndroidNotificationChannel(
        channel.id,
        channel.name,
        description: channel.description,
        importance: _importance(channel.importance),
        // No sound of ours: the phone's own notification sound.
        playSound: true,
        enableVibration: true,
        vibrationPattern: Int64List.fromList(channel.vibrationPattern),
        showBadge: channel.showBadge,
      ));
    }
  }

  @override
  Future<String?> launchPayload() async {
    final details = await _local.getNotificationAppLaunchDetails();
    if (details == null || !details.didNotificationLaunchApp) return null;
    return details.notificationResponse?.payload;
  }

  @override
  Future<void> show(LocalPush notice) {
    final channel = notice.channel;
    return _local.show(
      id: notice.id,
      title: notice.title,
      body: notice.body,
      payload: notice.payload,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          channel.id,
          channel.name,
          channelDescription: channel.description,
          importance: _importance(channel.importance),
          priority: _priority(channel.importance),
          icon: _icon,
          color: _accent,
          tag: notice.tag,
          visibility: _visibility(channel.lockscreenVisibility),
          vibrationPattern: Int64List.fromList(channel.vibrationPattern),
          channelShowBadge: channel.showBadge,
        ),
        iOS: const DarwinNotificationDetails(presentAlert: true, presentBanner: true, presentList: true, presentSound: true),
      ),
    );
  }

  @override
  Future<bool> initializeFirebase() async {
    try {
      await Firebase.initializeApp();
      _firebase = true;
    } catch (_) {
      // No google-services.json in this build (the Expo app only enables Firebase when the file exists).
      _firebase = false;
    }
    return _firebase;
  }

  PushPermissionStatus _status(AuthorizationStatus status) => switch (status) {
        AuthorizationStatus.authorized || AuthorizationStatus.provisional => PushPermissionStatus.granted,
        AuthorizationStatus.notDetermined => PushPermissionStatus.notDetermined,
        AuthorizationStatus.deniedPermanently => PushPermissionStatus.deniedPermanently,
        // iOS asks once: a refusal can only be undone in Settings.
        AuthorizationStatus.denied =>
          defaultTargetPlatform == TargetPlatform.iOS ? PushPermissionStatus.deniedPermanently : PushPermissionStatus.denied,
      };

  static AuthorizationStatus _fromCode(int? code) => switch (code) {
        0 => AuthorizationStatus.denied,
        1 => AuthorizationStatus.authorized,
        2 => AuthorizationStatus.provisional,
        3 => AuthorizationStatus.deniedPermanently,
        _ => AuthorizationStatus.notDetermined,
      };

  Future<AuthorizationStatus> _viaChannel(String method, [Map<String, Object?> extra = const {}]) async {
    final response = await _messagingChannel.invokeMapMethod<String, int>(method, {'appName': defaultFirebaseAppName, ...extra});
    return _fromCode(response?['authorizationStatus']);
  }

  @override
  Future<PushPermissionStatus> permissionStatus() async {
    if (_firebase) return _status((await FirebaseMessaging.instance.getNotificationSettings()).authorizationStatus);
    return _status(await _viaChannel('Messaging#getNotificationSettings'));
  }

  @override
  Future<PushPermissionStatus> requestPermission() async {
    if (_firebase) return _status((await FirebaseMessaging.instance.requestPermission()).authorizationStatus);
    return _status(await _viaChannel('Messaging#requestPermission', {
      'permissions': {'alert': true, 'announcement': false, 'badge': true, 'carPlay': false, 'criticalAlert': false, 'provisional': false, 'sound': true, 'providesAppNotificationSettings': false},
    }));
  }

  @override
  Future<DeviceRegistration> deviceToken() async {
    final messaging = FirebaseMessaging.instance;
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      final token = await messaging.getAPNSToken();
      if (token == null || token.isEmpty) throw StateError('No APNs token');
      return DeviceRegistration(provider: 'apns', deviceToken: token, apnsEnvironment: apnsEnvironment());
    }
    // The FCM registration token the backend sends to (FCM HTTP v1 `message.token`, contract §12). firebase_messaging
    // 17.2 marks it deprecated in favour of opt-in "registration by installation ID", which the backend doesn't use.
    // ignore: deprecated_member_use
    final token = await messaging.getToken();
    if (token == null || token.isEmpty) throw StateError('No FCM token');
    return DeviceRegistration(provider: 'fcm', deviceToken: token);
  }

  @override
  Stream<DeviceRegistration> get tokenRefresh {
    // iOS registers the APNs token, which firebase_messaging doesn't report changes of.
    if (defaultTargetPlatform == TargetPlatform.iOS) return const Stream.empty();
    // ignore: deprecated_member_use
    return FirebaseMessaging.instance.onTokenRefresh
        .where((token) => token.isNotEmpty)
        .map((token) => DeviceRegistration(provider: 'fcm', deviceToken: token));
  }

  static PushMessage _message(RemoteMessage message) => PushMessage(
        id: message.messageId,
        data: message.data,
        title: message.notification?.title,
        body: message.notification?.body,
        channelId: message.notification?.android?.channelId,
        tag: message.notification?.android?.tag,
      );

  @override
  Stream<PushMessage> get foregroundMessages => FirebaseMessaging.onMessage.map(_message);

  @override
  Stream<PushMessage> get openedMessages => FirebaseMessaging.onMessageOpenedApp.map(_message);

  @override
  Future<PushMessage?> initialMessage() async {
    final message = await FirebaseMessaging.instance.getInitialMessage();
    return message == null ? null : _message(message);
  }

  @override
  Future<void> openSettings() => device.openAppSettings();
}
