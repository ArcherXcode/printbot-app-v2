import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:printbot/core/auth/jwt.dart';
import 'package:printbot/core/auth/session.dart';
import 'package:printbot/core/format.dart' show appVersion;
import 'package:printbot/core/order_link.dart';
import 'package:printbot/core/preferences.dart';
import 'package:printbot/core/push/push.dart';
import 'package:printbot/core/push/push_bridge.dart';
import 'package:printbot/core/push/push_payload.dart';
import 'package:printbot/core/push/push_platform.dart';
import 'package:printbot/core/theme/app_theme.dart';
import 'package:printbot/features/orders/notifications_bell.dart' show notificationHistoryProvider;
import 'package:printbot/features/session_cleanup.dart';
import 'package:printbot/screens/customer/account.dart';
import 'package:printbot/screens/customer/account/notifications_row.dart';
import 'package:printbot/ui/ui.dart' show ListSection, PbSwitch, ToastHost;
import 'package:shared_preferences/shared_preferences.dart';

// ---------------------------------------------------------------------------------------------------------------
// Fakes: the phone's notification services and the API. Nothing here reaches Firebase, Google or a server.
// ---------------------------------------------------------------------------------------------------------------

class FakePushPlatform implements PushPlatform {
  FakePushPlatform({this.status = PushPermissionStatus.notDetermined, this.firebase = true});

  PushPermissionStatus status;

  /// What the person answers at the system prompt.
  PushPermissionStatus promptAnswer = PushPermissionStatus.granted;
  bool firebase;
  String token = 'fcm-token-1';
  Object? tokenError;
  Object? channelError;
  int prompts = 0;
  int tokenCalls = 0;
  int settingsOpened = 0;
  int firebaseInits = 0;
  int localInits = 0;
  final channelCalls = <List<PushChannel>>[];
  final shown = <LocalPush>[];
  void Function(String? payload)? onLocalTap;
  String? launch;
  PushMessage? initial;
  final foreground = StreamController<PushMessage>.broadcast();
  final opened = StreamController<PushMessage>.broadcast();
  final refreshed = StreamController<DeviceRegistration>.broadcast();

  @override
  Future<void> initializeLocal(void Function(String? payload) onTap) async {
    localInits++;
    onLocalTap = onTap;
  }

  @override
  Future<void> createChannels(List<PushChannel> channels) async {
    channelCalls.add(channels);
    if (channelError != null) throw channelError!;
  }

  @override
  Future<String?> launchPayload() async => launch;

  @override
  Future<void> show(LocalPush notice) async => shown.add(notice);

  @override
  Future<bool> initializeFirebase() async {
    firebaseInits++;
    return firebase;
  }

  @override
  Future<PushPermissionStatus> permissionStatus() async => status;

  @override
  Future<PushPermissionStatus> requestPermission() async {
    prompts++;
    if (status != PushPermissionStatus.granted && status != PushPermissionStatus.deniedPermanently) status = promptAnswer;
    return status;
  }

  @override
  Future<DeviceRegistration> deviceToken() async {
    tokenCalls++;
    if (tokenError != null) throw tokenError!;
    return DeviceRegistration(provider: 'fcm', deviceToken: token);
  }

  @override
  Stream<DeviceRegistration> get tokenRefresh => refreshed.stream;

  @override
  Stream<PushMessage> get foregroundMessages => foreground.stream;

  @override
  Stream<PushMessage> get openedMessages => opened.stream;

  @override
  Future<PushMessage?> initialMessage() async => initial;

  @override
  Future<void> openSettings() async => settingsOpened++;
}

class FakeHttp implements HttpClientAdapter {
  FakeHttp({this.role = 'USER'});
  final String role;
  final requests = <RequestOptions>[];
  bool failUnregister = false;
  bool failRegister = false;

  static String jwt(Map<String, Object> claims) => 'x.${base64Url.encode(utf8.encode(jsonEncode(claims))).replaceAll('=', '')}.y';

  List<RequestOptions> calls(String method, String path) => requests.where((r) => r.method == method && r.path == path).toList();
  List<RequestOptions> get registrations => calls('POST', '/notifications/devices');
  List<RequestOptions> get unregistrations => calls('POST', '/notifications/devices/unregister');

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    requests.add(options);
    ResponseBody ok(Object data, {Map<String, List<String>> headers = const {}}) =>
        ResponseBody.fromString(jsonEncode({'success': true, 'data': data}), 200, headers: {'content-type': ['application/json'], ...headers});
    ResponseBody fail(int status) => ResponseBody.fromString('{"success":false,"error":{"code":"HTTP_$status","message":"Nope"}}', status);
    final key = '${options.method} ${options.path}';
    if (options.method == 'PATCH' && options.path.startsWith('/notifications/') && options.path.endsWith('/read')) return ok({});
    switch (key) {
      case 'POST /auth/login':
        final exp = DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/ 1000;
        return ok({'access_token': jwt({'sub': 'u1', 'role': role, 'exp': exp})}, headers: {'set-cookie': ['refresh_token=r1; Path=/v1/api/auth; HttpOnly']});
      case 'GET /users/me':
        return ok({
          'id': 'u1',
          'username': 'demo',
          'first_name': 'Ananya',
          'last_name': 'Rao',
          'email': 'ananya@example.com',
          'is_2fa_enabled': false,
        });
      case 'POST /auth/logout':
        return ok({});
      case 'POST /notifications/devices':
        return failRegister ? fail(500) : ok({'id': 'd1', 'platform': 'android', 'provider': 'fcm'});
      case 'POST /notifications/devices/unregister':
        return failUnregister ? fail(500) : ok({});
      case 'GET /notifications/history':
        return ok({'items': [], 'page': 1, 'limit': 20, 'total': 0});
      case 'GET /secure-devices':
        return ok({'items': []});
    }
    return fail(404);
  }

  @override
  void close({bool force = false}) {}
}

Future<(ProviderContainer, FakeHttp, SharedPreferences)> _container(
  FakePushPlatform platform, {
  Map<String, Object> prefs = const {},
  String role = 'USER',
}) async {
  FlutterSecureStorage.setMockInitialValues({});
  SharedPreferences.setMockInitialValues(prefs);
  final preferences = await SharedPreferences.getInstance();
  final http = FakeHttp(role: role);
  final container = ProviderContainer(overrides: [
    httpAdapterProvider.overrideWithValue(http),
    preferencesProvider.overrideWithValue(preferences),
    pushPlatformProvider.overrideWithValue(platform),
  ]);
  return (container, http, preferences);
}

/// `POST /notifications/devices` as Expo sends it (`app_version` is the build name, when the build has one).
Map<String, Object> _registerBody(String token) => {
      'platform': 'android',
      if (appVersion.isNotEmpty) 'app_version': appVersion,
      'provider': 'fcm',
      'device_token': token,
    };

Future<void> _pumpFor(WidgetTester tester, Duration total, {Duration step = const Duration(milliseconds: 50)}) async {
  var elapsed = Duration.zero;
  while (elapsed < total) {
    await tester.pump(step);
    elapsed += step;
  }
}

void main() {
  // -------------------------------------------------------------------------------------------------------------
  group('Android channels (push.ts ensureAndroidNotificationChannels)', () {
    test('orders and new-orders as Expo created them, support messages, and the account', () {
      expect(pushChannels.map((c) => c.id), ['orders', 'new-orders', 'support', 'account']);
      expect(pushChannelFor('account').name, 'Account and app');
      final orders = pushChannels[0];
      expect(orders.name, 'Order updates');
      expect(orders.description, 'Accepted, printing, ready to collect and refunds for your orders.');
      expect(orders.importance, PushImportance.high);
      expect(orders.vibrationPattern, [0, 250, 250, 250]);
      expect(orders.lockscreenVisibility, PushVisibility.private);
      expect(orders.showBadge, isTrue);
      final newOrders = pushChannels[1];
      expect(newOrders.name, 'New orders');
      expect(newOrders.description, 'New orders for your shop and deadline reminders.');
      expect(newOrders.importance, PushImportance.max);
      expect(newOrders.vibrationPattern, [0, 400, 200, 400]);
      expect(newOrders.lockscreenVisibility, PushVisibility.public);
      expect(newOrders.showBadge, isTrue);
      expect(androidOrdersChannelId, 'orders');
      expect(androidNewOrdersChannelId, 'new-orders');
    });

    test('a push names its channel; anything else is shown on orders (the default channel)', () {
      expect(pushChannelFor('new-orders').id, 'new-orders');
      expect(pushChannelFor('orders').id, 'orders');
      expect(pushChannelFor(null).id, 'orders');
      expect(pushChannelFor('promo').id, 'orders');
    });

    test('created once; tried again after a failure', () async {
      final platform = FakePushPlatform()..channelError = StateError('no');
      final (container, _, _) = await _container(platform);
      addTearDown(container.dispose);
      final push = container.read(pushControllerProvider);
      await push.ensureAndroidNotificationChannels();
      platform.channelError = null;
      await push.ensureAndroidNotificationChannels();
      await push.ensureAndroidNotificationChannels();
      expect(platform.channelCalls, hasLength(2));
      expect(platform.channelCalls.last.map((c) => c.id), ['orders', 'new-orders', 'support', 'account']);
    });
  });

  // -------------------------------------------------------------------------------------------------------------
  group('push payload (push.ts readPushPayload, tabLinks.ts)', () {
    test('type, then event_type', () {
      expect(readPushPayload({'type': 'order.ready', 'event_type': 'x'}).type, 'order.ready');
      expect(readPushPayload({'event_type': 'order.new'}).type, 'order.new');
      expect(readPushPayload({'type': 5, 'event_type': 'order.new'}).type, 'order.new');
      expect(readPushPayload({'type': ''}).type, '', reason: 'a string, even empty, as `typeof === "string"`');
      expect(readPushPayload({}).type, isNull);
      expect(readPushPayload(null).type, isNull);
    });

    test('ids: non-empty strings and finite numbers', () {
      final payload = readPushPayload({'order_id': 'o1', 'ticket_id': 't1', 'notification_id': 'n1', 'url': '/app/orders/o1'});
      expect([payload.orderId, payload.ticketId, payload.notificationId, payload.url], ['o1', 't1', 'n1', '/app/orders/o1']);
      expect(readPushPayload({'order_id': 42}).orderId, '42');
      expect(readPushPayload({'order_id': 42.0}).orderId, '42', reason: "JavaScript's String(42)");
      expect(readPushPayload({'order_id': 4.5}).orderId, '4.5');
      expect(readPushPayload({'order_id': ''}).orderId, isNull);
      expect(readPushPayload({'order_id': double.nan}).orderId, isNull);
      expect(readPushPayload({'order_id': double.infinity}).orderId, isNull);
      expect(readPushPayload({'order_id': true}).orderId, isNull);
      expect(readPushPayload({'ticket_id': 7}).ticketId, '7');
      expect(readPushPayload({'notification_id': 9}).notificationId, '9');
      expect(readPushPayload({'url': 3}).url, isNull);
    });

    test('an order id from the web path', () {
      expect(orderIdFromUrl('/app/orders/abc-123'), 'abc-123');
      expect(orderIdFromUrl('/vendor/orders/ID9/files'), 'ID9');
      expect(orderIdFromUrl('/app/notifications'), isNull);
      expect(orderIdFromUrl(null), isNull);
      expect(orderIdFromUrl(12), isNull);
      expect(pushOrderId(readPushPayload({'order_id': 'o1', 'url': '/app/orders/o2'})), 'o1');
      expect(pushOrderId(readPushPayload({'url': '/vendor/orders/o2'})), 'o2');
    });

    test('kinds of notification', () {
      expect(opensSecureDevices('security.device_added'), isTrue);
      expect(opensSecureDevices('SECURITY.DEVICE_ADDED'), isTrue);
      expect(opensSecureDevices('security.other'), isFalse);
      expect(opensSecureDevices(null), isFalse);
      expect(isSupportUpdate('support.message'), isTrue);
      expect(isSupportUpdate('Support.Status'), isTrue);
      expect(isSupportUpdate('order.support'), isFalse);
      expect(isStockAlert('inventory.low_stock'), isTrue);
      expect(isStockAlert('order.ready'), isFalse);
    });

    PushTarget target(Map<String, dynamic> data, [Role? role = Role.user]) => pushTargetFor(readPushPayload(data), role);

    test('a tap opens what it is about, in the bridge\'s order', () {
      // A new secure device: the list, even when an order is named.
      expect(target({'type': 'security.device_added', 'order_id': 'o1'}), const PushPathTarget('/secure-devices'));
      expect(target({'type': 'inventory.low_stock'}, Role.vendor), const PushPathTarget('/stationery'));
      // Support: the conversation before the order it may be about.
      expect(target({'type': 'support.message', 'ticket_id': 't1', 'order_id': 'o1'}), const PushPathTarget('/support/ticket/t1'));
      expect(target({'type': 'support.status', 'ticket_id': 't1'}, Role.vendor), const PushPathTarget('/support/ticket/t1'));
      expect(target({'type': 'support.message'}), const PushPathTarget('/support'));
      expect(target({'type': 'support.message', 'ticket_id': 't1'}, Role.admin), const PushPathTarget('/admin-ticket/t1'));
      expect(target({'type': 'support.message'}, Role.admin), const PushPathTarget('/more/tickets', tab: true));
      // Orders (by id or by web path), for every role: orderLinkProvider opens the role's screen.
      expect(target({'type': 'order.ready', 'order_id': 'o1'}), const PushOrderTarget('o1'));
      expect(target({'event_type': 'order.new', 'url': '/vendor/orders/o2'}, Role.vendor), const PushOrderTarget('o2'));
      expect(target({'type': 'payment.flagged', 'order_id': 'o3'}, Role.admin), const PushOrderTarget('o3'));
      expect(target({'type': 'order.ready', 'order_id': 'o1'}, null), const PushOrderTarget('o1'));
      // Account notices, by role.
      expect(target({'type': 'security.sign_in'}), const PushPathTarget('/settings/account', tab: true));
      expect(target({'type': 'security.password_changed'}, Role.vendor), const PushPathTarget('/shop-settings/account', tab: true));
      expect(target({'type': 'security.passkey_added'}, Role.admin), const PushPathTarget('/more/settings/account', tab: true));
      expect(target({'type': 'app.update'}), const PushPathTarget('/settings', tab: true));
      expect(target({'type': 'payout.sent'}, Role.vendor), const PushPathTarget('/earnings', tab: true));
      expect(target({'type': 'vendor.applied'}, Role.admin), const PushPathTarget('/shops', tab: true));
      expect(target({'type': 'review.new', 'order_id': 'o4'}, Role.vendor), const PushOrderTarget('o4'));
      // Nothing to open: Notifications.
      expect(target({'type': 'vendor.approved'}, Role.vendor), const PushPathTarget('/notifications'));
      expect(target({}), const PushPathTarget('/notifications'));
    });

    test('the payload of a notification shown in the foreground reads back', () {
      final payload = localPushPayload(const PushMessage(id: 'm1', data: {'type': 'order.ready', 'order_id': 'o1'}));
      final read = readLocalPushPayload(payload)!;
      expect(read.id, 'm1');
      expect(read.data, {'type': 'order.ready', 'order_id': 'o1'});
      expect(readLocalPushPayload(null), isNull);
      expect(readLocalPushPayload('not json'), isNull);
      expect(readLocalPushPayload('[1]'), isNull);
    });
  });

  // -------------------------------------------------------------------------------------------------------------
  group('registration (push.ts)', () {
    test('a claim per signed-in person; reset lets the next sign-in register again', () async {
      final (container, _, _) = await _container(FakePushPlatform());
      addTearDown(container.dispose);
      final push = container.read(pushControllerProvider);
      expect(push.claimPushRegistration('u1'), isTrue);
      expect(push.claimPushRegistration('u1'), isFalse);
      expect(push.claimPushRegistration('u2'), isTrue);
      push.resetPushRegistrationState();
      expect(push.claimPushRegistration('u2'), isTrue);
    });

    test('asks, gets the FCM token, registers it with the server and remembers it', () async {
      final platform = FakePushPlatform();
      final (container, http, prefs) = await _container(platform);
      addTearDown(container.dispose);
      final push = container.read(pushControllerProvider);
      final result = await push.registerForPushNotifications();
      expect(result, isA<PushRegistered>().having((r) => r.token, 'token', 'fcm-token-1').having((r) => r.provider, 'provider', 'fcm'));
      expect(platform.channelCalls, hasLength(1), reason: 'channels exist before the permission request');
      expect(platform.prompts, 1);
      expect(http.registrations.single.data, _registerBody('fcm-token-1'));
      expect(prefs.getString(pushTokenStorageKey), 'fcm-token-1');
      expect(push.deviceRegistered, isTrue);
      expect(container.read(pushPermissionProvider).value, const PushPermission(granted: true, canAskAgain: true));

      // Allowed already: no prompt the second time (and the API takes the same token again).
      await push.registerForPushNotifications();
      expect(platform.prompts, 1);
      expect(http.registrations, hasLength(2));
    });

    test('calls at the same time share one registration', () async {
      final (container, http, _) = await _container(FakePushPlatform());
      addTearDown(container.dispose);
      final push = container.read(pushControllerProvider);
      await Future.wait([push.registerForPushNotifications(), push.registerForPushNotifications()]);
      expect(http.registrations, hasLength(1));
    });

    test('refused at the prompt, or for good: skipped, nothing sent', () async {
      final platform = FakePushPlatform()..promptAnswer = PushPermissionStatus.denied;
      final (container, http, _) = await _container(platform);
      addTearDown(container.dispose);
      final push = container.read(pushControllerProvider);
      expect(await push.registerForPushNotifications(), isA<PushSkipped>().having((r) => r.reason, 'reason', 'permission-denied'));
      platform.status = PushPermissionStatus.deniedPermanently;
      expect(await push.registerForPushNotifications(), isA<PushSkipped>());
      expect(platform.prompts, 1, reason: 'no prompt once the phone said no for good');
      expect(platform.tokenCalls, 0);
      expect(http.registrations, isEmpty);
    });

    test('no Firebase in this build: the permission is asked, the registration skipped', () async {
      final platform = FakePushPlatform(firebase: false);
      final (container, http, prefs) = await _container(platform);
      addTearDown(container.dispose);
      final result = await container.read(pushControllerProvider).registerForPushNotifications();
      expect(result, isA<PushSkipped>().having((r) => r.reason, 'reason', 'unsupported'));
      expect(platform.prompts, 1);
      expect(platform.tokenCalls, 0);
      expect(http.registrations, isEmpty);
      expect(prefs.getString(pushTokenStorageKey), isNull);
    });

    test('a token or server failure is reported as failed, nothing remembered', () async {
      final platform = FakePushPlatform(status: PushPermissionStatus.granted)..tokenError = StateError('no token');
      final (container, http, prefs) = await _container(platform);
      addTearDown(container.dispose);
      final push = container.read(pushControllerProvider);
      expect(await push.registerForPushNotifications(), isA<PushFailed>());
      platform.tokenError = null;
      http.failRegister = true;
      expect(await push.registerForPushNotifications(), isA<PushFailed>());
      expect(prefs.getString(pushTokenStorageKey), isNull);
      expect(push.deviceRegistered, isFalse);
    });

    test('registerIfAllowed never asks, and does nothing once registered', () async {
      final platform = FakePushPlatform();
      final (container, http, _) = await _container(platform);
      addTearDown(container.dispose);
      final push = container.read(pushControllerProvider);
      await push.registerIfAllowed();
      expect(platform.prompts, 0);
      expect(http.registrations, isEmpty);
      platform.status = PushPermissionStatus.granted;
      await push.registerIfAllowed();
      await push.registerIfAllowed();
      expect(http.registrations, hasLength(1));
    });

    test('a rotated token is registered and remembered', () async {
      final (container, http, prefs) = await _container(FakePushPlatform());
      addTearDown(container.dispose);
      await container.read(pushControllerProvider).registerRefreshedToken(const DeviceRegistration(provider: 'fcm', deviceToken: 'fcm-token-2'));
      expect(http.registrations.single.data, _registerBody('fcm-token-2'));
      expect(prefs.getString(pushTokenStorageKey), 'fcm-token-2');
    });

    test('unregister sends the remembered token and forgets it, even when the server fails', () async {
      final (container, http, prefs) = await _container(FakePushPlatform(), prefs: {pushTokenStorageKey: 'fcm-token-1'});
      addTearDown(container.dispose);
      final push = container.read(pushControllerProvider);
      await push.unregisterPushNotifications();
      expect(http.unregistrations.single.data, {'device_token': 'fcm-token-1'});
      expect(prefs.getString(pushTokenStorageKey), isNull);
      // Nothing remembered: nothing to send.
      await push.unregisterPushNotifications();
      expect(http.unregistrations, hasLength(1));

      await prefs.setString(pushTokenStorageKey, 'fcm-token-2');
      http.failUnregister = true;
      await push.unregisterPushNotifications();
      expect(http.unregistrations, hasLength(2));
      expect(prefs.getString(pushTokenStorageKey), isNull);
    });

    test('permission as Expo reports it: canAskAgain false only when the prompt can no longer show', () async {
      final platform = FakePushPlatform();
      final (container, _, _) = await _container(platform);
      addTearDown(container.dispose);
      final push = container.read(pushControllerProvider);
      expect(await push.permission(), PushPermission.unknown);
      platform.status = PushPermissionStatus.granted;
      expect(await push.permission(), const PushPermission(granted: true, canAskAgain: true));
      platform.status = PushPermissionStatus.deniedPermanently;
      expect(await push.permission(), const PushPermission(granted: false, canAskAgain: false));
      // Off without this app ever showing the prompt: Android 12 and older, turned off in Settings.
      platform.status = PushPermissionStatus.denied;
      expect(await push.permission(), const PushPermission(granted: false, canAskAgain: false));
      // Refused once at this app's prompt (Android 13+): it can come again.
      platform.promptAnswer = PushPermissionStatus.denied;
      expect(await push.requestPermission(), const PushPermission(granted: false, canAskAgain: true));
      expect(await push.permission(), const PushPermission(granted: false, canAskAgain: true));
    });
  });

  // -------------------------------------------------------------------------------------------------------------
  group('PushNotificationsBridge (PushNotificationsBridge.tsx, PermissionsGate.tsx)', () {
    Future<(ProviderContainer, FakeHttp, SharedPreferences, GoRouter)> pumpBridge(
      WidgetTester tester,
      FakePushPlatform platform, {
      String role = 'USER',
    }) async {
      final (container, http, prefs) = await _container(platform, role: role);
      addTearDown(container.dispose);
      Widget page(String name) => Text(name, textDirection: TextDirection.ltr);
      final router = GoRouter(initialLocation: '/home', routes: [
        for (final path in ['/home', '/notifications', '/support', '/secure-devices', '/stationery', '/more/tickets'])
          GoRoute(path: path, builder: (_, _) => page(path)),
        GoRoute(path: '/support/ticket/:id', builder: (_, s) => page('ticket ${s.pathParameters['id']}')),
        GoRoute(path: '/admin-ticket/:id', builder: (_, s) => page('admin ticket ${s.pathParameters['id']}')),
      ]);
      addTearDown(router.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          theme: buildTheme(Brightness.light),
          routerConfig: router,
          builder: (context, child) => SessionCleanup(child: PushNotificationsBridge(router: router, child: child!)),
        ),
      ));
      await _pumpFor(tester, const Duration(milliseconds: 200));
      expect(container.read(sessionProvider).status, SessionStatus.signedOut, reason: 'restored: nobody signed in');
      return (container, http, prefs, router);
    }

    /// Signs in the way a restored session does (a token, then the profile), without the biometric offer that the
    /// password sign-in adds (it needs the platform, which a fake-time test can't wait for).
    Future<void> signIn(WidgetTester tester, ProviderContainer container) async {
      final notifier = container.read(sessionProvider.notifier);
      final role = (container.read(httpAdapterProvider)! as FakeHttp).role;
      final exp = DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/ 1000;
      notifier.onAccessToken(FakeHttp.jwt({'sub': 'u1', 'role': role, 'exp': exp}));
      var done = false;
      notifier.refreshProfile().whenComplete(() => done = true);
      for (var i = 0; i < 100 && !done; i++) {
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(container.read(sessionProvider).status, SessionStatus.signedIn);
    }

    /// The session ends (Account's sign-out ends it the same way once the server has been told).
    Future<void> signOut(WidgetTester tester, ProviderContainer container) async {
      container.read(sessionProvider.notifier).onSessionExpired();
      await tester.pump();
      await tester.pump();
    }

    /// The screen on top (a pushed one included).
    String location(GoRouter router) => router.state.uri.toString();

    Future<void> finish(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 2));
    }

    testWidgets('at startup: channels and local notifications; registers 2.6 s after sign-in, once per person', (tester) async {
      final platform = FakePushPlatform();
      final (container, http, prefs, _) = await pumpBridge(tester, platform);
      expect(platform.channelCalls, hasLength(1));
      expect(platform.localInits, 1);
      expect(platform.firebaseInits, 1);
      expect(platform.prompts, 0, reason: 'never asked at app start');

      await signIn(tester, container);
      await _pumpFor(tester, const Duration(milliseconds: 2400));
      expect(platform.prompts, 0, reason: 'the first screen settles first');
      expect(http.registrations, isEmpty);
      await _pumpFor(tester, const Duration(milliseconds: 500));
      expect(platform.prompts, 1);
      expect(http.registrations.single.data, _registerBody('fcm-token-1'));
      expect(prefs.getString(pushTokenStorageKey), 'fcm-token-1');

      // The session changing again (a profile reload) doesn't register again.
      var reloaded = false;
      container.read(sessionProvider.notifier).refreshProfile().whenComplete(() => reloaded = true);
      for (var i = 0; i < 50 && !reloaded; i++) {
        await tester.pump(const Duration(milliseconds: 10));
      }
      await _pumpFor(tester, const Duration(seconds: 2));
      expect(http.registrations, hasLength(1));

      // Sign-out (Account removes the token first), then the next sign-in registers again.
      var unregistered = false;
      container.read(pushControllerProvider).unregisterPushNotifications().whenComplete(() => unregistered = true);
      for (var i = 0; i < 100 && !unregistered; i++) {
        await tester.pump(const Duration(milliseconds: 10));
      }
      await signOut(tester, container);
      expect(http.unregistrations.single.data, {'device_token': 'fcm-token-1'});
      expect(prefs.getString(pushTokenStorageKey), isNull);
      expect(container.read(pushControllerProvider).deviceRegistered, isFalse, reason: 'reset on sign-out');
      // Allowed already, so as in Expo: PermissionsGate registers at once, and the bridge again after 2.6 s (the API
      // takes the same token again).
      await signIn(tester, container);
      await _pumpFor(tester, const Duration(milliseconds: 200));
      expect(http.registrations, hasLength(2));
      await _pumpFor(tester, const Duration(milliseconds: 2500));
      expect(http.registrations, hasLength(3));
      expect(http.registrations.last.data, _registerBody('fcm-token-1'));
      expect(platform.prompts, 1, reason: 'already allowed');
      await _pumpFor(tester, const Duration(seconds: 2));
      expect(http.registrations, hasLength(3));
      await finish(tester);
    });

    testWidgets('signing out before the 2.6 s are up cancels and frees the claim', (tester) async {
      final platform = FakePushPlatform();
      final (container, http, _, _) = await pumpBridge(tester, platform);
      await signIn(tester, container);
      await _pumpFor(tester, const Duration(milliseconds: 500));
      await signOut(tester, container);
      await _pumpFor(tester, const Duration(seconds: 2));
      expect(platform.prompts, 0);
      expect(http.registrations, isEmpty);
      expect(container.read(pushControllerProvider).claimPushRegistration('u1'), isTrue);
      await finish(tester);
    });

    testWidgets('without Firebase: channels and local notifications still start; asked after sign-in, nothing registered', (tester) async {
      final platform = FakePushPlatform(firebase: false);
      final (container, http, _, _) = await pumpBridge(tester, platform);
      expect(platform.channelCalls, hasLength(1));
      expect(platform.localInits, 1);
      expect(platform.foreground.hasListener, isFalse);
      expect(platform.opened.hasListener, isFalse);
      await signIn(tester, container);
      await _pumpFor(tester, const Duration(milliseconds: 2700));
      expect(platform.prompts, 1);
      expect(platform.tokenCalls, 0);
      expect(http.registrations, isEmpty);
      await finish(tester);
    });

    testWidgets('a rotated token is registered while someone is signed in', (tester) async {
      final platform = FakePushPlatform(status: PushPermissionStatus.granted);
      final (container, http, prefs, _) = await pumpBridge(tester, platform);
      expect(platform.refreshed.hasListener, isFalse, reason: 'only while signed in');
      await signIn(tester, container);
      await _pumpFor(tester, const Duration(milliseconds: 2700));
      final before = http.registrations.length;
      platform.refreshed.add(const DeviceRegistration(provider: 'fcm', deviceToken: 'fcm-token-2'));
      await _pumpFor(tester, const Duration(milliseconds: 200));
      expect(http.registrations, hasLength(before + 1));
      expect(http.registrations.last.data, containsPair('device_token', 'fcm-token-2'));
      expect(prefs.getString(pushTokenStorageKey), 'fcm-token-2');
      await signOut(tester, container);
      expect(platform.refreshed.hasListener, isFalse);
      await finish(tester);
    });

    testWidgets('turned on in Settings: registered when the app comes back to the front (PermissionsGate)', (tester) async {
      final platform = FakePushPlatform(status: PushPermissionStatus.deniedPermanently);
      final (container, http, _, _) = await pumpBridge(tester, platform);
      await signIn(tester, container);
      await _pumpFor(tester, const Duration(milliseconds: 2700));
      expect(platform.prompts, 0);
      expect(http.registrations, isEmpty);

      platform.status = PushPermissionStatus.granted;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await _pumpFor(tester, const Duration(milliseconds: 300));
      expect(http.registrations, hasLength(1));
      expect(platform.prompts, 0, reason: 'never asks');
      await finish(tester);
    });

    testWidgets('a push while the app is open: shown on its channel, under its tag; its tap opens the order', (tester) async {
      final platform = FakePushPlatform(status: PushPermissionStatus.granted);
      final (container, http, _, _) = await pumpBridge(tester, platform, role: 'VENDOR');
      await signIn(tester, container);
      // The bell's list is on screen: a push makes it load again (Expo invalidates ["notifications"]).
      final bell = container.listen(notificationHistoryProvider(20), (_, _) {});
      addTearDown(bell.close);
      await _pumpFor(tester, const Duration(milliseconds: 100));
      final historyLoads = http.calls('GET', '/notifications/history').length;
      expect(historyLoads, 1);

      platform.foreground.add(const PushMessage(
        id: 'f1',
        title: 'New order #A1B2C3',
        body: '2 files · ₹40',
        channelId: 'new-orders',
        tag: 'order-o1',
        data: {'type': 'order.new', 'order_id': 'o1', 'notification_id': 'n1'},
      ));
      platform.foreground.add(const PushMessage(id: 'f2', title: 'Refund sent', data: {'type': 'refund.completed'}));
      platform.foreground.add(const PushMessage(id: 'f3', data: {'type': 'order.ready'}));
      await _pumpFor(tester, const Duration(milliseconds: 100));

      expect(platform.shown, hasLength(2), reason: 'a data-only push has nothing to show');
      expect(http.calls('GET', '/notifications/history').length, greaterThan(historyLoads));
      final first = platform.shown[0];
      expect(first.channel.id, 'new-orders');
      expect(first.tag, 'order-o1');
      expect(first.id, 0, reason: 'the (tag, id) Android shows an FCM notification under');
      expect(first.title, 'New order #A1B2C3');
      expect(first.body, '2 files · ₹40');
      expect(platform.shown[1].channel.id, 'orders');
      expect(platform.shown[1].tag, 'f2');
      expect(container.read(orderLinkProvider), isNull, reason: 'arriving opens nothing');

      platform.onLocalTap!(first.payload);
      await _pumpFor(tester, const Duration(milliseconds: 100));
      expect(container.read(orderLinkProvider), 'o1');
      expect(http.calls('PATCH', '/notifications/n1/read'), hasLength(1));
      await finish(tester);
    });

    testWidgets('taps wait for sign-in; an order goes to the order link, the rest to their screen; each tap once', (tester) async {
      final platform = FakePushPlatform(status: PushPermissionStatus.granted);
      final (container, http, _, router) = await pumpBridge(tester, platform);

      platform.opened.add(const PushMessage(id: 'm1', data: {'type': 'order.ready', 'order_id': 'o1', 'notification_id': 'n1'}));
      await _pumpFor(tester, const Duration(milliseconds: 100));
      expect(container.read(orderLinkProvider), isNull, reason: 'signed out: kept for later');
      expect(http.calls('PATCH', '/notifications/n1/read'), isEmpty);

      await signIn(tester, container);
      await tester.pump();
      expect(container.read(orderLinkProvider), 'o1');
      expect(http.calls('PATCH', '/notifications/n1/read'), hasLength(1));

      container.read(orderLinkProvider.notifier).set(null);
      platform.opened.add(const PushMessage(id: 'm1', data: {'type': 'order.ready', 'order_id': 'o1'}));
      await _pumpFor(tester, const Duration(milliseconds: 100));
      expect(container.read(orderLinkProvider), isNull, reason: 'the same notification is handled once');

      platform.opened.add(const PushMessage(id: 'm2', data: {'type': 'payment.refunded'}));
      await _pumpFor(tester, const Duration(milliseconds: 400));
      expect(location(router), '/notifications');

      platform.onLocalTap!(localPushPayload(const PushMessage(id: 'm3', data: {'type': 'support.message', 'ticket_id': 't1', 'order_id': 'o1'})));
      await _pumpFor(tester, const Duration(milliseconds: 400));
      expect(location(router), '/support/ticket/t1');
      expect(container.read(orderLinkProvider), isNull);

      platform.opened.add(const PushMessage(id: 'm4', data: {'type': 'security.device_added'}));
      await _pumpFor(tester, const Duration(milliseconds: 400));
      expect(location(router), '/secure-devices');
      await finish(tester);
    });

    testWidgets('admins: a support update without a ticket opens the Tickets tab', (tester) async {
      final platform = FakePushPlatform(status: PushPermissionStatus.granted);
      final (container, _, _, router) = await pumpBridge(tester, platform, role: 'ADMIN');
      await signIn(tester, container);
      platform.opened.add(const PushMessage(id: 'a1', data: {'type': 'support.message'}));
      await _pumpFor(tester, const Duration(milliseconds: 400));
      expect(location(router), '/more/tickets');
      platform.opened.add(const PushMessage(id: 'a2', data: {'type': 'support.message', 'ticket_id': 't9'}));
      await _pumpFor(tester, const Duration(milliseconds: 400));
      expect(location(router), '/admin-ticket/t9');
      await finish(tester);
    });

    testWidgets('started by a tap on a push: opened after sign-in', (tester) async {
      final platform = FakePushPlatform(status: PushPermissionStatus.granted)
        ..initial = const PushMessage(id: 'i1', data: {'type': 'order.ready', 'url': '/app/orders/o9'});
      final (container, _, _, _) = await pumpBridge(tester, platform);
      expect(container.read(orderLinkProvider), isNull);
      await signIn(tester, container);
      await tester.pump();
      expect(container.read(orderLinkProvider), 'o9');
      await finish(tester);
    });

    testWidgets('started by a tap on a notification shown in the foreground: opened after sign-in', (tester) async {
      final platform = FakePushPlatform(status: PushPermissionStatus.granted)
        ..launch = localPushPayload(const PushMessage(id: 'l1', data: {'type': 'inventory.low_stock'}));
      final (container, _, _, router) = await pumpBridge(tester, platform, role: 'VENDOR');
      await signIn(tester, container);
      await _pumpFor(tester, const Duration(milliseconds: 400));
      expect(location(router), '/stationery');
      await finish(tester);
    });
  });

  // -------------------------------------------------------------------------------------------------------------
  group('Account → Notifications (AccountScreen.tsx)', () {
    Future<(ProviderContainer, FakeHttp)> pumpRow(WidgetTester tester, FakePushPlatform platform, {Map<String, Object> prefs = const {}}) async {
      final (container, http, _) = await _container(platform, prefs: prefs);
      addTearDown(container.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: buildTheme(Brightness.light),
          home: const Scaffold(body: ListSection(header: 'Preferences', children: [NotificationsRow()])),
        ),
      ));
      await _pumpFor(tester, const Duration(milliseconds: 100));
      return (container, http);
    }

    bool switchOn(WidgetTester tester) => tester.widget<PbSwitch>(find.byType(PbSwitch)).value;

    testWidgets('allowed: on, no hint; turning it off opens Settings', (tester) async {
      final platform = FakePushPlatform(status: PushPermissionStatus.granted);
      await pumpRow(tester, platform);
      expect(find.text('Notifications'), findsOneWidget);
      expect(switchOn(tester), isTrue);
      expect(find.text('Turn on to hear when an order is ready.'), findsNothing);
      expect(find.text("Off in your phone's Settings."), findsNothing);
      await tester.tap(find.byType(PbSwitch));
      await _pumpFor(tester, const Duration(milliseconds: 100));
      expect(platform.settingsOpened, 1);
      expect(platform.prompts, 0);
    });

    testWidgets('not asked yet: the hint; turning it on asks and registers this phone', (tester) async {
      final platform = FakePushPlatform();
      final (_, http) = await pumpRow(tester, platform);
      expect(switchOn(tester), isFalse);
      expect(find.text('Turn on to hear when an order is ready.'), findsOneWidget);
      await tester.tap(find.byType(PbSwitch));
      await _pumpFor(tester, const Duration(milliseconds: 300));
      expect(platform.prompts, 1);
      expect(platform.settingsOpened, 0);
      expect(switchOn(tester), isTrue);
      expect(find.text('Turn on to hear when an order is ready.'), findsNothing);
      expect(http.registrations.single.data, containsPair('device_token', 'fcm-token-1'));
    });

    testWidgets('refused at the prompt: stays off, can be asked again', (tester) async {
      final platform = FakePushPlatform()..promptAnswer = PushPermissionStatus.denied;
      final (_, http) = await pumpRow(tester, platform);
      await tester.tap(find.byType(PbSwitch));
      await _pumpFor(tester, const Duration(milliseconds: 300));
      expect(switchOn(tester), isFalse);
      expect(find.text('Turn on to hear when an order is ready.'), findsOneWidget);
      expect(http.registrations, isEmpty);
    });

    testWidgets('decided for good: "Off in your phone\'s Settings." and the switch opens Settings', (tester) async {
      final platform = FakePushPlatform(status: PushPermissionStatus.deniedPermanently);
      await pumpRow(tester, platform);
      expect(switchOn(tester), isFalse);
      expect(find.text("Off in your phone's Settings."), findsOneWidget);
      await tester.tap(find.byType(PbSwitch));
      await _pumpFor(tester, const Duration(milliseconds: 100));
      expect(platform.settingsOpened, 1);
      expect(platform.prompts, 0);
    });

    testWidgets('off in Settings on a phone without the prompt (Android 12 and older): Settings too', (tester) async {
      final platform = FakePushPlatform(status: PushPermissionStatus.denied);
      await pumpRow(tester, platform);
      expect(find.text("Off in your phone's Settings."), findsOneWidget);
      await tester.tap(find.byType(PbSwitch));
      await _pumpFor(tester, const Duration(milliseconds: 100));
      expect(platform.settingsOpened, 1);
    });

    testWidgets('refused once at the prompt (Android 13+): the hint, and the switch asks again', (tester) async {
      final platform = FakePushPlatform(status: PushPermissionStatus.denied);
      await pumpRow(tester, platform, prefs: {pushPermissionAskedKey: true});
      expect(find.text('Turn on to hear when an order is ready.'), findsOneWidget);
      await tester.tap(find.byType(PbSwitch));
      await _pumpFor(tester, const Duration(milliseconds: 300));
      expect(platform.prompts, 1);
      expect(switchOn(tester), isTrue);
    });

    testWidgets('read again when the app comes back from Settings', (tester) async {
      final platform = FakePushPlatform(status: PushPermissionStatus.deniedPermanently);
      await pumpRow(tester, platform);
      expect(switchOn(tester), isFalse);
      platform.status = PushPermissionStatus.granted;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await _pumpFor(tester, const Duration(milliseconds: 100));
      expect(switchOn(tester), isTrue);
      expect(find.text("Off in your phone's Settings."), findsNothing);
    });

    testWidgets('on the Settings screen under Preferences; Sign out removes this phone before the session ends', (tester) async {
      final platform = FakePushPlatform(status: PushPermissionStatus.granted);
      final (container, http, _) = await _container(platform, prefs: {pushTokenStorageKey: 'fcm-token-1'});
      addTearDown(container.dispose);
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await container.read(sessionProvider.notifier).signIn('demo', 'password123');
      });
      final router = GoRouter(initialLocation: '/account', routes: [GoRoute(path: '/account', builder: (_, _) => const SettingsScreen())]);
      addTearDown(router.dispose);
      await tester.binding.setSurfaceSize(const Size(412, 915));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(theme: buildTheme(Brightness.light), routerConfig: router, builder: (context, child) => ToastHost(child: child!)),
      ));
      await _pumpFor(tester, const Duration(seconds: 1), step: const Duration(milliseconds: 100));
      final scrollable = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(find.text('Notifications'), 200, scrollable: scrollable);
      expect(find.byType(NotificationsRow), findsOneWidget);
      final notificationsTop = tester.getTopLeft(find.text('Notifications')).dy;
      expect(tester.getTopLeft(find.text('Appearance')).dy, greaterThan(notificationsTop), reason: 'just before Appearance, as in Expo');

      await tester.scrollUntilVisible(find.text('Sign out'), 200, scrollable: scrollable);
      await tester.tap(find.text('Sign out'));
      await _pumpFor(tester, const Duration(milliseconds: 600));
      await tester.tap(find.text('Sign out').last);
      await _pumpFor(tester, const Duration(milliseconds: 600));
      final paths = http.requests.map((r) => r.path).toList();
      expect(paths.indexOf('/notifications/devices/unregister'), greaterThanOrEqualTo(0));
      expect(paths.indexOf('/notifications/devices/unregister'), lessThan(paths.indexOf('/auth/logout')));
      expect(http.unregistrations.single.data, {'device_token': 'fcm-token-1'});
      expect(container.read(sessionProvider).status, SessionStatus.signedOut);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 6));
    });
  });
}
