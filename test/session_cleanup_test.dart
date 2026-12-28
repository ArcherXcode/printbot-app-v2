import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:printbot/core/auth/session.dart';
import 'package:printbot/core/preferences.dart';
import 'package:printbot/core/share/shared_files.dart';
import 'package:printbot/features/checkout/checkout_state.dart';
import 'package:printbot/features/session_cleanup.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeApi implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final exp = DateTime.now().add(const Duration(minutes: 15)).millisecondsSinceEpoch ~/ 1000;
    final token = 'x.${base64Url.encode(utf8.encode(jsonEncode({'sub': 'u1', 'role': 'USER', 'exp': exp}))).replaceAll('=', '')}.y';
    ResponseBody ok(Object data) => ResponseBody.fromString(jsonEncode({'success': true, 'data': data}), 200, headers: {'content-type': ['application/json']});
    return switch ('${options.method} ${options.path}') {
      'POST /auth/login' => ok({'access_token': token}),
      'GET /users/me' => ok({'id': 'u1', 'first_name': 'Ananya', 'role': 'USER'}),
      'POST /auth/logout' => ok({}),
      _ => ResponseBody.fromString('{"success":false,"error":{"code":"HTTP_404","message":"Not found"}}', 404),
    };
  }

  @override
  void close({bool force = false}) {}
}

/// Stands in for a cached query (orders, payouts…): kept alive, counts how often it loads.
var loads = 0;
final cachedQuery = Provider<int>((ref) => ++loads);

void main() {
  testWidgets('signing out drops cached data; a share batch that was never opened waits for the next person', (tester) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    late WidgetRef ref;
    await tester.pumpWidget(ProviderScope(
      overrides: [preferencesProvider.overrideWithValue(prefs), httpAdapterProvider.overrideWithValue(FakeApi())],
      observers: [liveProviders],
      child: SessionCleanup(
        child: Consumer(builder: (context, r, _) {
          ref = r;
          return const SizedBox();
        }),
      ),
    ));
    await tester.runAsync(() => ref.read(sessionProvider.notifier).signIn('demo.customer', 'pw'));
    await tester.pump();
    expect(ref.read(sessionProvider).status, SessionStatus.signedIn);

    expect(ref.read(cachedQuery), 1);
    expect(ref.read(cachedQuery), 1, reason: 'cached while signed in');
    // A batch that arrived but was never opened (behind the sign-in screen, say).
    ref.read(sharedFilesProvider.notifier).receive(
      [const SharedFile(path: '/c/a.pdf', name: 'a.pdf', mimeType: 'application/pdf', size: 10, isImage: false)],
      const [],
    );

    await tester.runAsync(() => ref.read(sessionProvider.notifier).signOut());
    await tester.pump();
    // Still cached while the signed-in screens close; dropped once they have.
    expect(ref.read(cachedQuery), 1);
    // Sign-out ran in real time (runAsync), so the cleanup's timer does too.
    await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 1)));
    await tester.pump();
    expect(ref.read(sessionProvider).status, SessionStatus.signedOut);
    expect(ref.read(cachedQuery), 2, reason: 'the cache was dropped, so it loads again');
    expect(ref.read(sharedFilesProvider).files, hasLength(1), reason: 'an unopened batch waits for whoever signs in');
  });

  testWidgets("an order left behind when a session ended by itself isn't shown to another account", (tester) async {
    Future<int> filesAfterSignIn({required String? owner}) async {
      const draft = CheckoutState(draftId: '1', vendor: DraftVendor(id: 'v1', name: 'S'), serviceType: 'NORMAL_PRINT', stationery: {'s1': 2});
      SharedPreferences.setMockInitialValues({CheckoutController.storageKey: jsonEncode(draft.toJson()), 'printbot.data_owner': ?owner});
      FlutterSecureStorage.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      late WidgetRef ref;
      await tester.pumpWidget(ProviderScope(
        key: UniqueKey(),
        overrides: [preferencesProvider.overrideWithValue(prefs), httpAdapterProvider.overrideWithValue(FakeApi())],
        observers: [liveProviders],
        child: SessionCleanup(
          child: Consumer(builder: (context, r, _) {
            ref = r;
            return const SizedBox();
          }),
        ),
      ));
      expect(ref.read(checkoutProvider).hasContent, isTrue);
      await tester.runAsync(() => ref.read(sessionProvider.notifier).signIn('demo.customer', 'pw'));
      await tester.pump();
      expect(prefs.getString('printbot.data_owner'), 'u1');
      return ref.read(checkoutProvider).stationery.length;
    }

    expect(await filesAfterSignIn(owner: 'somebody-else'), 0);
    expect(await filesAfterSignIn(owner: 'u1'), 1, reason: 'the same person carries on');
  });
}
