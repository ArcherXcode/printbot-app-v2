import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../api/json.dart';
import '../auth/session.dart';
import '../../features/update/update_widgets.dart' show showUpdateSheet;
import '../navigation.dart' show rootNavigatorKey;
import '../order_link.dart';
import 'push.dart';
import 'push_payload.dart';
import 'push_platform.dart';
import 'push_refresh.dart';

/// The payload of a notification this app shows for a push that arrived while it was open: the push's id (so a tap
/// is handled once) and its `data`.
String localPushPayload(PushMessage message) => jsonEncode({'id': message.id, 'data': message.data});

/// Reads [localPushPayload] back. Null for anything else.
({String? id, Map<String, dynamic> data})? readLocalPushPayload(String? payload) {
  if (payload == null || payload.isEmpty) return null;
  try {
    final decoded = jsonDecode(payload);
    if (decoded is! Map) return null;
    final id = decoded['id'];
    return (id: id is String ? id : null, data: asJson(decoded['data']));
  } catch (_) {
    return null;
  }
}

/// The signed-in, unlocked person push registration is for (Expo `userKey`), or null.
String? pushUserKey(SessionState session) => session.status == SessionStatus.signedIn ? (session.userId ?? 'current-session') : null;

/// Push notifications for the whole app. Put once at the root (main.dart), inside `OrderLinkOpener`:
///
/// - at startup (Expo `installNotificationHandler`): both Android channels, local notifications, Firebase when this
///   build has it;
/// - after sign-in or unlock (Expo PushNotificationsBridge.tsx): asks for the permission and registers this phone,
///   once per person (`claimPushRegistration`), 2.6 s after the first screen (the sign-in greeting has played); keeps a rotated token registered;
/// - a push that arrives while the app is open is shown on its channel (Expo's handler shows banners in the
///   foreground) and refreshes what it makes out of date;
/// - a tap (app in the background, started by the tap, or one of the notifications shown here) marks the notification
///   read and opens what it is about: the order through `orderLinkProvider`, any other screen through [router].
///   Taps wait for sign-in or unlock, as the Expo bridge only exists in the signed-in area;
/// - notifications turned on in the phone's Settings register this phone when the app comes back (Expo
///   PermissionsGate.tsx).
class PushNotificationsBridge extends ConsumerStatefulWidget {
  const PushNotificationsBridge({super.key, required this.router, required this.child});
  final GoRouter router;
  final Widget child;

  @override
  ConsumerState<PushNotificationsBridge> createState() => _PushNotificationsBridgeState();
}

class _PushNotificationsBridgeState extends ConsumerState<PushNotificationsBridge> {
  final _handled = <String>{};
  final _subscriptions = <StreamSubscription<Object?>>[];
  late final AppLifecycleListener _lifecycle;
  StreamSubscription<DeviceRegistration>? _tokenWatch;
  bool _firebase = false;
  bool _disposed = false;

  /// The registration effect for the current person (Expo's `useEffect([userKey])`).
  String? _userKey;
  bool _claimed = false;
  bool _registerFired = false;
  Timer? _registerTimer;

  /// PermissionsGate's effect inputs (notifications on, signed in), last seen.
  (bool, bool)? _gateSeen;

  /// The latest tap, until someone is signed in (Expo reads the last notification response when the signed-in area
  /// mounts).
  ({String? id, Map<String, dynamic> data})? _pendingTap;
  Timer? _openTimer;

  /// Both outlive sessions (SessionCleanup keeps them), and dispose needs the controller after `ref` is gone.
  late final PushController _push;
  late final PushPlatform _platform;

  @override
  void initState() {
    super.initState();
    _push = ref.read(pushControllerProvider);
    _platform = ref.read(pushPlatformProvider);
    _lifecycle = AppLifecycleListener(onResume: _onResume);
    _userChanged(pushUserKey(ref.read(sessionProvider)));
    ref.read(pushPermissionProvider);
    _gate();
    unawaited(_start());
  }

  @override
  void dispose() {
    _disposed = true;
    _lifecycle.dispose();
    for (final subscription in _subscriptions) {
      subscription.cancel();
    }
    _tokenWatch?.cancel();
    _openTimer?.cancel();
    _endRegistrationEffect();
    super.dispose();
  }

  Future<void> _start() async {
    if (kIsWeb) return;
    unawaited(_push.ensureAndroidNotificationChannels());
    try {
      await _platform.initializeLocal(_onLocalTap);
      final payload = await _platform.launchPayload();
      if (payload != null) _onLocalTap(payload);
    } catch (error) {
      if (kDebugMode) debugPrint('[push] local notifications unavailable: $error');
    }
    final firebase = await _push.firebaseReady();
    if (_disposed || !firebase) return;
    _firebase = true;
    _subscriptions
      ..add(_platform.foregroundMessages.listen(_onForeground))
      ..add(_platform.openedMessages.listen((message) => _onTap(message.id, message.data)));
    try {
      final initial = await _platform.initialMessage();
      if (initial != null && !_disposed) _onTap(initial.id, initial.data);
    } catch (_) {
      // No launch message.
    }
    if (!_disposed) _syncTokenWatch();
  }

  // ---- Registration (Expo PushNotificationsBridge's effects) ----

  void _endRegistrationEffect() {
    if (!_claimed) return;
    _claimed = false;
    _registerTimer?.cancel();
    _registerTimer = null;
    if (!_registerFired) _push.resetPushRegistrationState();
  }

  void _userChanged(String? userKey) {
    _endRegistrationEffect();
    _userKey = userKey;
    _syncTokenWatch();
    if (userKey == null || !_push.claimPushRegistration(userKey)) return;
    _claimed = true;
    _registerFired = false;
    // Let the sign-in greeting finish and the first screen settle before showing the system permission prompt.
    _registerTimer = Timer(const Duration(milliseconds: 2600), () {
      _registerFired = true;
      _push.registerForPushNotifications().then((result) {
        // Try again next time someone signs in.
        if (result is PushFailed) _push.resetPushRegistrationState();
      });
    });
  }

  /// The OS can rotate FCM tokens; keep the server in sync while someone is signed in.
  void _syncTokenWatch() {
    if (_userKey == null || !_firebase) {
      _tokenWatch?.cancel();
      _tokenWatch = null;
      return;
    }
    _tokenWatch ??= _platform.tokenRefresh.listen(_push.registerRefreshedToken, onError: (Object _) {});
  }

  /// Turned on in the phone's Settings (after saying no once, the only way): register this phone when they come back.
  void _gate() {
    final granted = ref.read(pushPermissionProvider).value?.granted ?? false;
    final signedIn = ref.read(sessionProvider).status == SessionStatus.signedIn;
    final seen = (granted, signedIn);
    if (seen == _gateSeen) return;
    _gateSeen = seen;
    if (granted && signedIn) unawaited(_push.registerIfAllowed());
  }

  void _onResume() => unawaited(ref.read(pushPermissionProvider.notifier).check());

  // ---- Arrivals and taps ----

  /// Shown as a banner and in the list, with the channel's sound (Expo's notification handler), and what it is about
  /// loads again (Expo's received listener).
  void _onForeground(PushMessage message) {
    if (_disposed) return;
    final payload = readPushPayload(message.data);
    final container = ProviderScope.containerOf(context, listen: false);
    refreshForPush(container, payload.type, pushOrderId(payload));
    if (opensSecureDevices(payload.type)) refreshSecureDevices(container);
    if (payload.type == 'document.edited') refreshSealedFiles(container);

    if (message.title == null && message.body == null) return;
    // Under the push's tag (`order-<id>`) and id 0, the key Android's FCM display uses, so an update replaces the one
    // before it whether the app was open or not. A push without a tag gets a key of its own.
    final tag = message.tag ?? message.id;
    final sharesFcmKey = message.tag != null && defaultTargetPlatform == TargetPlatform.android;
    _platform
        .show(LocalPush(
          id: sharesFcmKey ? 0 : (tag ?? message.hashCode.toString()).hashCode & 0x7fffffff,
          tag: tag,
          title: message.title,
          body: message.body,
          channel: pushChannelFor(message.channelId),
          payload: localPushPayload(message),
        ))
        .catchError((Object error) {
      if (kDebugMode) debugPrint('[push] could not show a notification: $error');
    });
  }

  void _onLocalTap(String? payload) {
    final tap = readLocalPushPayload(payload);
    if (tap != null) _onTap(tap.id, tap.data);
  }

  void _onTap(String? id, Map<String, dynamic> data) {
    if (_disposed) return;
    _pendingTap = (id: id, data: data);
    _openPendingTap();
  }

  void _openPendingTap() {
    final tap = _pendingTap;
    if (tap == null || ref.read(sessionProvider).status != SessionStatus.signedIn) return;
    _pendingTap = null;
    if (tap.id != null && !_handled.add(tap.id!)) return;

    final payload = readPushPayload(tap.data);
    final orderId = pushOrderId(payload);
    final notificationId = payload.notificationId;
    if (notificationId != null) {
      ref.read(apiClientProvider).patch('/notifications/${Uri.encodeComponent(notificationId)}/read').then((_) {}, onError: (Object _) {});
    }
    final container = ProviderScope.containerOf(context, listen: false);
    refreshForPush(container, payload.type, orderId);
    // A device was added to the account's secure devices: show the list so a stranger's device can be removed.
    if (opensSecureDevices(payload.type)) refreshSecureDevices(container);

    switch (pushTargetFor(payload, ref.read(sessionProvider).role)) {
      case PushOrderTarget(:final orderId):
        ref.read(orderLinkProvider.notifier).set(orderId);
      case PushPathTarget(:final path, :final tab):
        _openTimer?.cancel();
        // Let the redirect that led here (sign-in, unlock) settle before navigating on top of it.
        _openTimer = Timer(const Duration(milliseconds: 250), () {
          if (_disposed || ref.read(sessionProvider).status != SessionStatus.signedIn) return;
          if (tab) {
            widget.router.go(path);
            if (isAppUpdate(payload.type)) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                final root = rootNavigatorKey.currentContext;
                if (root != null) showUpdateSheet(root);
              });
            }
          } else if (widget.router.state.uri.path != path) {
            // Already on that screen (the chat, opened again by its own reply's notification): stay, don't stack it.
            widget.router.push(path);
          }
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(sessionProvider, (previous, next) {
      final userKey = pushUserKey(next);
      if (userKey != _userKey) _userChanged(userKey);
      _gate();
      _openPendingTap();
    });
    ref.listen(pushPermissionProvider, (_, _) => _gate());
    return widget.child;
  }
}
