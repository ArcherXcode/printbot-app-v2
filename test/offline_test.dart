import 'dart:async';
import 'dart:convert';
import 'dart:io' show SocketException;
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:printbot/core/api/api_error.dart';
import 'package:printbot/core/api/json.dart';
import 'package:printbot/core/auth/jwt.dart';
import 'package:printbot/core/auth/session.dart';
import 'package:printbot/core/offline/cache_policy.dart';
import 'package:printbot/core/offline/network_status.dart';
import 'package:printbot/core/offline/offline_database.dart';
import 'package:printbot/core/offline/offline_store.dart';
import 'package:printbot/core/offline/read_through.dart';
import 'package:printbot/core/preferences.dart';
import 'package:printbot/core/theme/app_theme.dart';
import 'package:printbot/features/offline/offline.dart';
import 'package:printbot/features/orders/orders_data.dart';
import 'package:printbot/screens/customer/order_detail.dart';
import 'package:printbot/screens/vendor/board.dart';
import 'package:printbot/screens/vendor/data/vendor_api.dart';
import 'package:printbot/screens/vendor/vendor_order.dart';
import 'package:printbot/ui/ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The encrypted offline copy (docs/offline.md): the store's rules, the read-through, the pickup code, opening the app
/// offline, and the offline banner and refused actions on screen. The SQLCipher files themselves (encryption applied,
/// wrong keys refused) are checked on a phone: integration_test/offline_store_test.dart.

// ---- stand-ins: files that know their key, and the secure storage ----

class MemoryDb implements OfflineDatabase {
  MemoryDb(this.key);
  final String key;
  final rows = <String, OfflineRow>{};
  final metaValues = <String, String>{};
  bool open = true;

  static String _id(String kind, String key) => '$kind\u0000$key';

  @override
  Future<OfflineRow?> get(String kind, String key) async => rows[_id(kind, key)];

  @override
  Future<void> put(OfflineRow row) async => rows[_id(row.kind, row.key)] = row;

  @override
  Future<void> remove(String kind, [String? key]) async => rows.removeWhere((_, row) => row.kind == kind && (key == null || row.key == key));

  @override
  Future<int> removeOlderThan(String kind, DateTime before) async {
    final count = rows.length;
    rows.removeWhere((_, row) => row.kind == kind && row.savedAt.isBefore(before));
    return count - rows.length;
  }

  @override
  Future<int> keepNewest(String kind, int count) async {
    final ofKind = rows.values.where((row) => row.kind == kind).toList()..sort((a, b) => b.savedAt.compareTo(a.savedAt));
    final drop = ofKind.skip(count).map((row) => _id(row.kind, row.key)).toSet();
    rows.removeWhere((id, _) => drop.contains(id));
    return drop.length;
  }

  @override
  Future<String?> meta(String name) async => metaValues[name];

  @override
  Future<void> setMeta(String name, String value) async => metaValues[name] = value;

  @override
  Future<List<OfflineRow>> all() async => rows.values.toList();

  @override
  Future<void> close() async => open = false;
}

class MemoryFiles implements OfflineDatabaseFiles {
  final files = <String, MemoryDb>{};
  final opened = <String>[];

  @override
  Future<OfflineDatabase> open(String name, String key) async {
    opened.add(name);
    final existing = files[name];
    if (existing == null) return files[name] = MemoryDb(key);
    if (existing.key != key) throw const OfflineKeyRejected();
    existing.open = true;
    return existing;
  }

  @override
  Future<void> delete(String name) async => files.remove(name);

  @override
  Future<List<String>> existing() async => files.keys.toList();
}

class MapSecrets implements OfflineSecrets {
  final values = <String, String>{};
  bool failReads = false;

  @override
  Future<String?> read(String name) async {
    if (failReads) throw Exception('Keystore key invalidated');
    return values[name];
  }

  @override
  Future<void> write(String name, String value) async => values[name] = value;

  @override
  Future<void> delete(String name) async => values.remove(name);
}

// ---- the API, faked at the HTTP layer (nothing leaves the test), with a switch for "no network" ----

String _jwt(String sub, String role) {
  final exp = DateTime.now().add(const Duration(minutes: 15)).millisecondsSinceEpoch ~/ 1000;
  return 'x.${base64Url.encode(utf8.encode(jsonEncode({'sub': sub, 'role': role, 'exp': exp}))).replaceAll('=', '')}.y';
}

String _ago(Duration d) => DateTime.now().subtract(d).toUtc().toIso8601String();
String _ahead(Duration d) => DateTime.now().add(d).toUtc().toIso8601String();

class FakeServer implements HttpClientAdapter {
  FakeServer({this.role = 'USER'});
  final String role;
  bool offline = false;
  bool refuseRefresh = false;
  final requests = <String>[];
  final routes = <String, Object>{};

  String get _user => role == 'VENDOR' ? 'shop-1' : (role == 'ADMIN' ? 'admin-1' : 'cust-1');

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final call = '${options.method} ${options.path}';
    requests.add(call);
    if (offline) {
      throw DioException(requestOptions: options, type: DioExceptionType.connectionError, error: const SocketException('Network is unreachable'));
    }
    ResponseBody ok(Object data, [List<String> cookies = const []]) => ResponseBody.fromString(
          jsonEncode({'success': true, 'data': data}),
          200,
          headers: {'content-type': ['application/json'], if (cookies.isNotEmpty) 'set-cookie': cookies},
        );
    switch (call) {
      case 'POST /auth/login':
        return ok({'access_token': _jwt(_user, role)}, ['refresh_token=r-$_user; Max-Age=2592000; Path=/v1/api/auth; HttpOnly; Secure; SameSite=Strict']);
      case 'POST /auth/refresh':
        if (refuseRefresh) return ResponseBody.fromString('{"success":false,"error":{"code":"HTTP_401","message":"Session expired"}}', 401);
        return ok({'access_token': _jwt(_user, role)}, ['refresh_token=r-$_user-2; Max-Age=2592000; Path=/v1/api/auth; HttpOnly; Secure; SameSite=Strict']);
      case 'POST /auth/logout':
        return ok({}, ['refresh_token=; Max-Age=0; Path=/v1/api/auth']);
      case 'GET /health':
        return ok({'status': 'ok'});
    }
    final answer = routes[call] ?? routes['${options.method} ${options.uri.path.replaceFirst(RegExp(r'^.*/v1/api'), '')}'];
    if (answer is int) return ResponseBody.fromString('{"success":false,"error":{"code":"HTTP_$answer","message":"No"}}', answer);
    if (answer != null) return ok(answer);
    return ResponseBody.fromString('{"success":false,"error":{"code":"HTTP_404","message":"Not found"}}', 404);
  }

  @override
  void close({bool force = false}) {}
}

final _customerMe = {
  'id': 'cust-1',
  'first_name': 'Meera',
  'last_name': 'Rao',
  'email': 'meera@example.com',
  'phone': '+919811122233',
  'profile_image_url': '/v1/api/users/photo/cust-1.png',
  'two_factor_enabled': false,
};

final _shopMe = {
  'id': 'shop-1',
  'first_name': 'Ravi',
  'email': 'ravi@example.com',
  'vendor': {
    'id': 'v1',
    'business_legal_name': 'Ravi Print Hub',
    'status': 'approved',
    'is_open': true,
    'opening_time': '00:00:00',
    'closing_time': '23:59:00',
    'settlement_period': 7,
    'bank_account_number_masked': 'XXXXXXXX9012',
    'bank_ifsc_code': 'HDFC0001234',
    'gstin': '29ABCDE1234F1Z5',
    'pan_number': 'ABCDE1234F',
  },
};

Json _readyOrder({String status = 'READY', String? code = '482913', String? expires}) => {
      'id': 'order-0000-aaaaaa',
      'status': status,
      'total_price': 132,
      'created_at': _ago(const Duration(hours: 3)),
      'ready_at': _ago(const Duration(minutes: 20)),
      'service_type': 'NORMAL_PRINT',
      'vendor': {'id': 'v1', 'business_legal_name': 'Ravi Print Hub', 'address_line_1': '1 Church Street', 'city': 'Bengaluru', 'phone_contact': '+919822233344', 'latitude': 12.97, 'longitude': 77.59},
      'items': [
        {'id': 'i1', 'file_id': 'f1', 'type': 'document', 'original_name': 'Thesis.pdf', 'page_count': 12, 'file_available': true, 'file_url': '/v1/api/files/f1', 'preview_url': 'https://files.example/f1?sig=abc', 'settings': {'page_size': 'A4', 'color': 'bw', 'copies': 2}},
        {'id': 'i2', 'file_id': 'f2', 'type': 'document', 'original_name': 'Legal document', 'sealed': true, 'sealed_kind': 'agreement', 'settings': {}},
      ],
      'stationery_items': <Json>[],
      'payment': {'status': 'paid', 'amount': 132, 'razorpay_order_id': 'order_Rz123', 'razorpay_signature': 'deadbeef'},
      'refund': null,
      'pickup_otp': status == 'READY' ? code : null,
      'otp_expiry': status == 'READY' ? (expires ?? _ahead(const Duration(hours: 20))) : null,
      'pickup_closes_at': status == 'READY' ? _ahead(const Duration(hours: 70)) : null,
      'invoices': <Json>[],
    };

Json _shopOrder(String id, String status) => {
      'id': id,
      'status': status,
      'customer_name': 'Asha Rao',
      'item_count': 2,
      'total_price': 90,
      'service_type': 'NORMAL_PRINT',
      'created_at': _ago(const Duration(hours: 2)),
    };

Json _shopTicket() => {
      'id': 'order-0000-bbbbbb',
      'status': 'PAID',
      'total_price': 90,
      'created_at': _ago(const Duration(hours: 2)),
      'service_type': 'NORMAL_PRINT',
      'customer': {'id': 'c1', 'first_name': 'Asha', 'last_name': 'Rao', 'phone': '+919876543210'},
      'items': [
        {'id': 'i1', 'file_id': 'f1', 'type': 'document', 'original_name': 'Notes.pdf', 'page_count': 4, 'file_available': true, 'settings': {'page_size': 'A4', 'color': 'bw', 'copies': 1}},
      ],
      'stationery_items': <Json>[],
      'earnings': {'payout_cycle': 7, 'commission_percent': 4, 'vendor_earning': 80.1},
      'invoices': <Json>[],
    };

// ---- helpers ----

OfflineStore _store(MemoryFiles files, OfflineSecrets secrets, {DateTime Function()? clock}) => OfflineStore(secrets: secrets, files: files, clock: clock);

Future<void> _settleAsync([int rounds = 20]) async {
  for (var i = 0; i < rounds; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

/// A test query over [readThrough].
final _queryValue = <String, Object>{};
final _queryCalls = <String>[];
final _testQuery = FutureProvider.autoDispose.family<Json, String>((ref, id) {
  return readThrough<Json>(
    ref,
    CacheSlot(CacheKind.order, id),
    () async {
      _queryCalls.add(id);
      await Future<void>.delayed(const Duration(milliseconds: 5));
      final answer = _queryValue[id];
      if (answer is ApiError) throw answer;
      return asJson(answer);
    },
    encode: encodeJson,
    decode: decodeJson,
  );
}, retry: (_, _) => null);

/// A customer signed in already (no restore, which would clear a copy opened by hand).
class _SignedInCustomer extends SessionController {
  @override
  SessionState build() => const SessionState(status: SessionStatus.signedIn, accessToken: 'token', role: Role.user, user: {'id': 'cust-1'});
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('offline store', () {
    test('a key of 32 random bytes, only in the secure storage; one database per account, named by a hash', () async {
      final files = MemoryFiles();
      final secrets = MapSecrets();
      final store = _store(files, secrets);
      expect(await store.openFor('cust-1', Role.user), isTrue);
      final key = secrets.values[OfflineStore.keyName]!;
      expect(key, matches(RegExp(r'^[0-9a-f]{64}$')), reason: '32 random bytes as hex');
      final name = OfflineStore.fileName('cust-1');
      expect(name, matches(RegExp(r'^offline-[0-9a-f]{32}\.db$')));
      expect(name, isNot(contains('cust-1')));
      expect(files.files.keys, [name]);
      expect(files.files[name]!.key, "x'$key'", reason: 'a raw 256-bit key: SQLCipher uses it as is');
      expect(jsonDecode(secrets.values[OfflineStore.accountName]!), {'id': 'cust-1', 'role': 'user'});

      await store.write(const CacheSlot(CacheKind.profile, 'me'), {'id': 'cust-1', 'first_name': 'Meera'});
      // A new start of the app: the same key opens the same copy.
      final again = _store(files, secrets);
      expect(await again.openFor('cust-1', Role.user), isTrue);
      expect(secrets.values[OfflineStore.keyName], key);
      expect((await again.read(const CacheSlot(CacheKind.profile, 'me')))!.json, {'id': 'cust-1', 'first_name': 'Meera'});
      for (final row in await again.debugRows()) {
        expect(row.body, isNot(contains(key)));
      }
      final two = _store(MemoryFiles(), MapSecrets());
      await two.openFor('cust-1', Role.user);
      expect((two.secrets! as MapSecrets).values[OfflineStore.keyName], isNot(key), reason: 'every phone gets its own key');
    });

    test("another account's copy is deleted before anything of the new one is written", () async {
      final files = MemoryFiles();
      final secrets = MapSecrets();
      final store = _store(files, secrets);
      await store.openFor('cust-1', Role.user);
      await store.write(orderSlot('o1'), {'id': 'o1', 'status': 'PAID'});
      final firstKey = secrets.values[OfflineStore.keyName];

      await store.openFor('shop-1', Role.vendor);
      expect(files.files.keys, [OfflineStore.fileName('shop-1')], reason: "the customer's file is gone");
      expect(secrets.values[OfflineStore.keyName], isNot(firstKey), reason: 'and its key');
      expect(await store.read(orderSlot('o1')), isNull);
      expect(jsonDecode(secrets.values[OfflineStore.accountName]!), {'id': 'shop-1', 'role': 'vendor'});

      // Back to the customer: an empty copy, not the old one.
      await store.openFor('cust-1', Role.user);
      expect(await store.read(orderSlot('o1')), isNull);
    });

    test('wipe (sign-out, account deletion, expired session): files, key and account record go; late writes are dropped', () async {
      final files = MemoryFiles();
      final secrets = MapSecrets();
      final store = _store(files, secrets);
      await store.openFor('cust-1', Role.user);
      final generation = store.generation;
      await store.write(orderSlot('o1'), {'id': 'o1'});
      await store.wipe();
      expect(files.files, isEmpty);
      expect(secrets.values, isEmpty);
      expect(store.isOpen, isFalse);
      expect(await store.lastAccount(), isNull);
      await store.write(orderSlot('o2'), {'id': 'o2'});
      expect(files.files, isEmpty, reason: 'nothing is written after sign-out');

      // An answer that started before the sign-out and arrives after someone else signed in is not stored for them.
      await store.openFor('cust-2', Role.user);
      await store.write(orderSlot('o1'), {'id': 'o1'}, generation: generation);
      expect(await store.read(orderSlot('o1')), isNull);
    });

    test("a key that can't be read, or that doesn't open the file: start again with an empty copy", () async {
      final files = MemoryFiles();
      final secrets = MapSecrets();
      final store = _store(files, secrets);
      await store.openFor('cust-1', Role.user);
      await store.write(orderSlot('o1'), {'id': 'o1'});

      // The Keystore lost its key (a restored phone): the secure storage can't be read.
      secrets.failReads = true;
      final restarted = _store(files, secrets);
      final opened = await restarted.openFor('cust-1', Role.user);
      secrets.failReads = false;
      expect(opened, isTrue);
      expect(await restarted.read(orderSlot('o1')), isNull, reason: 'a fresh, empty copy');

      // A key that doesn't open the file (it was replaced): the file is deleted and made again.
      await restarted.write(orderSlot('o2'), {'id': 'o2'});
      secrets.values[OfflineStore.keyName] = 'a' * 64;
      final third = _store(files, secrets);
      expect(await third.openFor('cust-1', Role.user), isTrue);
      expect(await third.read(orderSlot('o2')), isNull);
      expect(secrets.values[OfflineStore.keyName], isNot('a' * 64));
    });

    test('admins: nothing opens, and a copy left on the phone is deleted', () async {
      final files = MemoryFiles();
      final secrets = MapSecrets();
      final store = _store(files, secrets);
      await store.openFor('cust-1', Role.user);
      expect(await store.openFor('admin-1', Role.admin), isFalse);
      expect(files.files, isEmpty);
      expect(secrets.values, isEmpty);
      await store.write(const CacheSlot(CacheKind.profile, 'me'), {'id': 'admin-1'});
      expect(files.files, isEmpty);
      expect(cachesFor(Role.admin), isFalse);
    });

    test('pruning: older than 30 days goes (on open and on read), and each kind keeps its newest entries', () async {
      var now = DateTime(2026, 12, 1, 10);
      final files = MemoryFiles();
      final secrets = MapSecrets();
      final store = _store(files, secrets, clock: () => now);
      await store.openFor('cust-1', Role.user);
      await store.write(orderSlot('old'), {'id': 'old'});
      now = now.add(const Duration(days: 20));
      await store.write(orderSlot('newer'), {'id': 'newer'});
      now = now.add(const Duration(days: 11));
      // 31 days after the first: gone on read.
      expect(await store.read(orderSlot('old')), isNull);
      expect(await store.read(orderSlot('newer')), isNotNull);
      // And on open.
      await store.write(orderSlot('old2'), {'id': 'old2'});
      now = now.add(const Duration(days: 31));
      final reopened = _store(files, secrets, clock: () => now);
      await reopened.openFor('cust-1', Role.user);
      expect(await reopened.debugRows(), isEmpty);

      // Each kind keeps its newest N (notifications: 3).
      for (var i = 0; i < 5; i++) {
        now = now.add(const Duration(minutes: 1));
        await reopened.write(CacheSlot(CacheKind.notifications, '$i'), {'items': <Json>[]});
      }
      final kept = [for (final row in await reopened.debugRows()) if (row.kind == 'notifications') row.key]..sort();
      expect(kept, ['2', '3', '4']);
      expect(CacheKind.values.every((kind) => kind.maxAge == const Duration(days: 30)), isTrue);
    });

    test('never stored: tokens, passwords, files and their links, legal-document keys, bank and tax details, payment secrets', () async {
      final store = _store(MemoryFiles(), MapSecrets());
      await store.openFor('shop-1', Role.vendor);
      final payload = {
        'id': 'shop-1',
        'first_name': 'Ravi',
        'access_token': 'eyJ.secret.token',
        'refresh_token': 'r-1',
        'password': 'Str0ng!Passw0rd',
        'profile_image_url': '/v1/api/users/photo/1.png',
        'vendor': {
          'business_legal_name': 'Ravi Print Hub',
          'bank_account_number': '123456789012',
          'bank_account_number_masked': 'XXXX9012',
          'bank_ifsc_code': 'HDFC0001234',
          'bank_account_holder_name': 'Ravi Print Hub',
          'gstin': '29ABCDE1234F1Z5',
          'pan_number': 'ABCDE1234F',
          'upi_id': 'ravi@upi',
          'aadhaar_number': '1234 5678 9012',
          'kyc_status': 'verified',
        },
        'items': [
          {'original_name': 'Thesis.pdf', 'file_url': '/v1/api/files/f1', 'preview_url': 'https://x/f1?sig=1', 'content': 'JVBERi0xLjQK', 'download_url': 'https://x/f1'},
          {'original_name': 'Legal document', 'sealed': true, 'nonce': 'bm9uY2U=', 'ciphertext': 'Y2lwaGVy', 'keys': [{'device_id': 'd1', 'wrapped_key': 'a2V5'}], 'signature': 'c2ln', 'sign_public_key': 'cHVi'},
        ],
        'payment': {'status': 'paid', 'razorpay_order_id': 'order_1', 'razorpay_payment_id': 'pay_1', 'razorpay_signature': 'abc123', 'key_secret': 'shh', 'card': {'last4': '4242'}},
        'pickup_otp': '482913',
        'otp_expiry': '2026-12-24T10:00:00Z',
        'otp_hash': 'hash',
        'idempotency_key': 'idem-1',
        'blob': 'x' * 20000,
      };
      await store.write(const CacheSlot(CacheKind.profile, 'me'), payload);
      final raw = (await store.debugRows()).map((row) => row.body).join('\n');
      for (final secret in [
        'eyJ.secret.token', 'r-1', 'Str0ng!Passw0rd', '/v1/api/users/photo', '123456789012', 'XXXX9012', 'HDFC0001234', '29ABCDE1234F1Z5',
        'ABCDE1234F', 'ravi@upi', '1234 5678 9012', 'verified', '/v1/api/files/f1', 'sig=1', 'JVBERi0xLjQK', 'bm9uY2U=', 'Y2lwaGVy', 'a2V5', 'c2ln',
        'cHVi', 'order_1', 'pay_1', 'abc123', 'shh', '4242', '482913', 'hash', 'idem-1', 'x' * 100,
      ]) {
        expect(raw, isNot(contains(secret)), reason: '"$secret" must not be stored');
      }
      for (final kept in ['Ravi Print Hub', 'Thesis.pdf', 'Legal document', '"status":"paid"', '"first_name":"Ravi"']) {
        expect(raw, contains(kept), reason: 'what the screens show stays');
      }
      expect(storableField('business_legal_name'), isTrue);
      expect(storableField('option_key'), isTrue, reason: 'price-list keys are not secrets');
      expect(storableField('photo_url'), isFalse);
    });

    test("kinds belong to roles: a customer's copy has no shop data and the other way round", () async {
      final store = _store(MemoryFiles(), MapSecrets());
      await store.openFor('cust-1', Role.user);
      await store.write(vendorBoardSlot, [_shopOrder('o', 'PAID')]);
      expect(await store.read(vendorBoardSlot), isNull);
      await store.openFor('shop-1', Role.vendor);
      await store.write(orderSlot('o'), {'id': 'o'});
      await store.write(pickupCodeSlot('o'), {'code': '1'});
      expect(await store.read(orderSlot('o')), isNull);
      expect(await store.read(pickupCodeSlot('o')), isNull);
      await store.write(vendorBoardSlot, [_shopOrder('o', 'PAID')]);
      expect(await store.read(vendorBoardSlot), isNotNull);
    });

    test('the store used outside phones keeps nothing', () async {
      final store = OfflineStore.disabled();
      expect(await store.openFor('cust-1', Role.user), isFalse);
      await store.write(orderSlot('o'), {'id': 'o'});
      expect(await store.read(orderSlot('o')), isNull);
      await store.wipe();
    });
  });

  group('read-through', () {
    late MemoryFiles files;
    late OfflineStore store;
    late ProviderContainer container;

    setUp(() async {
      files = MemoryFiles();
      store = _store(files, MapSecrets());
      await store.openFor('cust-1', Role.user);
      _queryValue.clear();
      _queryCalls.clear();
      container = ProviderContainer(overrides: [offlineStoreProvider.overrideWithValue(store)]);
    });

    tearDown(() => container.dispose());

    test('first load: the saved copy at once, then the network answer replaces it (and is saved)', () async {
      await store.write(orderSlot('o1'), {'id': 'o1', 'status': 'PAID'});
      final savedAt = (await store.read(orderSlot('o1')))!.savedAt;
      _queryValue['o1'] = {'id': 'o1', 'status': 'ACCEPTED'};
      final seen = <String?>[];
      container.listen(_testQuery('o1'), (_, next) => seen.add(next.value?['status'] as String?), fireImmediately: true);
      final first = await container.read(_testQuery('o1').future);
      expect(first['status'], 'PAID', reason: 'shown at once, before the network answers');
      expect(container.read(dataAsOfProvider)[orderSlot('o1')], savedAt);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      await _settleAsync();
      expect(container.read(_testQuery('o1')).value?['status'], 'ACCEPTED');
      expect(seen, containsAllInOrder(['PAID', 'ACCEPTED']));
      expect((await store.read(orderSlot('o1')))!.json, {'id': 'o1', 'status': 'ACCEPTED'});
    });

    test('later loads ask the network first; without an answer, the saved copy and its time', () async {
      _queryValue['o1'] = {'id': 'o1', 'status': 'PRINTING'};
      container.listen(_testQuery('o1'), (_, _) {});
      expect((await container.read(_testQuery('o1').future))['status'], 'PRINTING');
      final savedAt = (await store.read(orderSlot('o1')))!.savedAt;
      _queryValue['o1'] = ApiError.network;
      container.invalidate(_testQuery('o1'));
      expect((await container.read(_testQuery('o1').future))['status'], 'PRINTING');
      expect(container.read(dataAsOfProvider)[orderSlot('o1')], savedAt);
      expect(_queryCalls, ['o1', 'o1']);
    });

    test('nothing saved and no network: the error, as before', () async {
      _queryValue['o9'] = ApiError.network;
      container.listen(_testQuery('o9'), (_, _) {});
      await expectLater(container.read(_testQuery('o9').future), throwsA(isA<ApiError>().having((e) => e.code, 'code', 'NETWORK_ERROR')));
    });

    test('a 404 for something saved removes it and shows the error', () async {
      await store.write(orderSlot('o1'), {'id': 'o1', 'status': 'PAID'});
      _queryValue['o1'] = const ApiError(code: 'HTTP_404', message: 'Not found', status: 404);
      container.listen(_testQuery('o1'), (_, _) {});
      expect((await container.read(_testQuery('o1').future))['status'], 'PAID');
      await Future<void>.delayed(const Duration(milliseconds: 30));
      await _settleAsync();
      expect(container.read(_testQuery('o1')).error, isA<ApiError>());
      expect(await store.read(orderSlot('o1')), isNull);
    });

    test('back online: the saved copy is replaced by itself', () async {
      await store.write(orderSlot('o1'), {'id': 'o1', 'status': 'PAID'});
      _queryValue['o1'] = ApiError.network;
      container.listen(_testQuery('o1'), (_, _) {});
      container.read(networkStatusProvider.notifier).report(false);
      expect((await container.read(_testQuery('o1').future))['status'], 'PAID');
      await Future<void>.delayed(const Duration(milliseconds: 30));
      _queryValue['o1'] = {'id': 'o1', 'status': 'READY'};
      container.read(networkStatusProvider.notifier).report(true);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      await _settleAsync();
      expect(container.read(_testQuery('o1')).value?['status'], 'READY');
    });
  });

  group('the pickup code', () {
    test("kept apart from the order, only while it's ready and valid; gone once collected", () async {
      FlutterSecureStorage.setMockInitialValues({});
      final files = MemoryFiles();
      final store = _store(files, MapSecrets());
      await store.openFor('cust-1', Role.user);
      final server = FakeServer();
      server.routes['GET /orders/order-0000-aaaaaa'] = _readyOrder();
      final container = ProviderContainer(overrides: [
        httpAdapterProvider.overrideWithValue(server),
        offlineStoreProvider.overrideWithValue(store),
        sessionProvider.overrideWith(_SignedInCustomer.new),
      ]);
      addTearDown(container.dispose);
      container.listen(orderDetailProvider('order-0000-aaaaaa'), (_, _) {});
      expect((await container.read(orderDetailProvider('order-0000-aaaaaa').future))['pickup_otp'], '482913');

      final orderCopy = (await store.read(orderSlot('order-0000-aaaaaa')))!.json as Map;
      expect(orderCopy.containsKey('pickup_otp'), isFalse, reason: "the order's copy never holds the code");
      expect(jsonEncode(orderCopy), isNot(contains('/v1/api/files/f1')));
      expect(jsonEncode(orderCopy), isNot(contains('razorpay')));
      expect((await store.read(pickupCodeSlot('order-0000-aaaaaa')))!.json, containsPair('code', '482913'));

      // Offline: the order comes back with its code.
      server.offline = true;
      container.invalidate(orderDetailProvider('order-0000-aaaaaa'));
      final offline = await container.read(orderDetailProvider('order-0000-aaaaaa').future);
      expect(offline['status'], 'READY');
      expect(offline['pickup_otp'], '482913');

      // Collected: the code goes.
      server.offline = false;
      server.routes['GET /orders/order-0000-aaaaaa'] = _readyOrder(status: 'COMPLETED');
      container.invalidate(orderDetailProvider('order-0000-aaaaaa'));
      expect((await container.read(orderDetailProvider('order-0000-aaaaaa').future))['status'], 'COMPLETED');
      expect(await store.read(pickupCodeSlot('order-0000-aaaaaa')), isNull);
    });

    test('an expired saved code is not shown, and a list that shows the order refunded forgets it', () async {
      final store = _store(MemoryFiles(), MapSecrets());
      await store.openFor('cust-1', Role.user);
      final server = FakeServer();
      server.routes['GET /orders/order-0000-aaaaaa'] = _readyOrder(expires: _ago(const Duration(minutes: 1)));
      final container = ProviderContainer(overrides: [
        httpAdapterProvider.overrideWithValue(server),
        offlineStoreProvider.overrideWithValue(store),
        sessionProvider.overrideWith(_SignedInCustomer.new),
      ]);
      addTearDown(container.dispose);
      container.listen(orderDetailProvider('order-0000-aaaaaa'), (_, _) {});
      await container.read(orderDetailProvider('order-0000-aaaaaa').future);
      server.offline = true;
      container.invalidate(orderDetailProvider('order-0000-aaaaaa'));
      expect((await container.read(orderDetailProvider('order-0000-aaaaaa').future))['pickup_otp'], isNull);

      await keepPickupCode(store, 'o2', {'status': 'READY', 'pickup_otp': '111222', 'otp_expiry': _ahead(const Duration(hours: 1))});
      expect(await store.read(pickupCodeSlot('o2')), isNotNull);
      await forgetPickupCodes(store, [{'id': 'o2', 'status': 'REFUNDED'}]);
      expect(await store.read(pickupCodeSlot('o2')), isNull);
    });
  });

  group('opening the app offline', () {
    Future<ProviderContainer> start(FakeServer server, OfflineStore store) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(overrides: [
        httpAdapterProvider.overrideWithValue(server),
        preferencesProvider.overrideWithValue(prefs),
        offlineStoreProvider.overrideWithValue(store),
      ]);
      container.read(sessionProvider);
      await _settleAsync(60);
      return container;
    }

    test('signed in from the saved copy, then the real session once PrintBot answers; sign-out deletes the copy', () async {
      FlutterSecureStorage.setMockInitialValues({});
      final files = MemoryFiles();
      final secrets = MapSecrets();
      final server = FakeServer()..routes['GET /users/me'] = _customerMe;
      final first = await start(server, _store(files, secrets));
      await first.read(sessionProvider.notifier).signIn('meera', 'pw');
      expect(files.files.keys, [OfflineStore.fileName('cust-1')]);
      first.dispose();

      // The app starts again without a network.
      server.offline = true;
      final store = _store(files, secrets);
      final container = await start(server, store);
      addTearDown(container.dispose);
      final session = container.read(sessionProvider);
      expect(session.status, SessionStatus.signedIn);
      expect(session.offline, isTrue);
      expect(session.role, Role.user);
      expect(session.firstName, 'Meera');
      expect(session.accessToken, isNull);
      expect(session.user.containsKey('profile_image_url'), isFalse, reason: 'links are not kept');
      expect(container.read(networkStatusProvider).offline, isTrue);

      // A request meanwhile tries for a token first, and fails like any offline request.
      await expectLater(container.read(apiClientProvider).get('/orders/history'), throwsA(isA<ApiError>().having((e) => e.isOffline, 'offline', isTrue)));

      // Back: the /health check succeeds, the session gets its token and fresh profile.
      server.offline = false;
      server.routes['GET /users/me'] = {..._customerMe, 'first_name': 'Meera R'};
      expect(await container.read(apiClientProvider).ping(), isTrue);
      await _settleAsync(60);
      final back = container.read(sessionProvider);
      expect(back.offline, isFalse);
      expect(back.accessToken, isNotNull);
      expect(back.firstName, 'Meera R');

      await container.read(sessionProvider.notifier).signOut();
      expect(files.files, isEmpty);
      expect(secrets.values, isEmpty);
    });

    test("an admin, or nothing saved: the sign-in screen, as before (the cookie is kept)", () async {
      FlutterSecureStorage.setMockInitialValues({});
      final files = MemoryFiles();
      final secrets = MapSecrets();
      final server = FakeServer(role: 'ADMIN')..routes['GET /users/me'] = {'id': 'admin-1', 'first_name': 'Ada'};
      final first = await start(server, _store(files, secrets));
      await first.read(sessionProvider.notifier).signIn('ada', 'pw');
      expect(files.files, isEmpty, reason: 'admins keep nothing');
      first.dispose();
      server.offline = true;
      final container = await start(server, _store(files, secrets));
      addTearDown(container.dispose);
      expect(container.read(sessionProvider).status, SessionStatus.signedOut);
      expect(await container.read(tokenStoreProvider).readRefreshToken(), isNotEmpty);
    });

    test('a refused session (expired, signed out elsewhere) deletes the copy', () async {
      FlutterSecureStorage.setMockInitialValues({});
      final files = MemoryFiles();
      final secrets = MapSecrets();
      final server = FakeServer()..routes['GET /users/me'] = _customerMe;
      final first = await start(server, _store(files, secrets));
      await first.read(sessionProvider.notifier).signIn('meera', 'pw');
      first.dispose();
      server.refuseRefresh = true;
      final container = await start(server, _store(files, secrets));
      addTearDown(container.dispose);
      expect(container.read(sessionProvider).status, SessionStatus.signedOut);
      await _settleAsync(20);
      expect(files.files, isEmpty);
      expect(secrets.values, isEmpty);
    });

    test('a shop opens offline on its board; bank and tax details were never saved', () async {
      FlutterSecureStorage.setMockInitialValues({});
      final files = MemoryFiles();
      final secrets = MapSecrets();
      final server = FakeServer(role: 'VENDOR')..routes['GET /users/me'] = _shopMe;
      final first = await start(server, _store(files, secrets));
      await first.read(sessionProvider.notifier).signIn('ravi', 'pw');
      first.dispose();
      server.offline = true;
      final container = await start(server, _store(files, secrets));
      addTearDown(container.dispose);
      final session = container.read(sessionProvider);
      expect(session.offline, isTrue);
      expect(session.role, Role.vendor);
      expect(session.vendor['business_legal_name'], 'Ravi Print Hub');
      expect(session.vendor.keys, isNot(anyOf(contains('bank_ifsc_code'), contains('gstin'), contains('pan_number'), contains('bank_account_number_masked'))));
    });
  });

  group('the banner', () {
    test('when the copy was saved, in words', () {
      final now = DateTime(2026, 12, 23, 21, 0);
      expect(savedAtLabel(DateTime(2026, 12, 23, 19, 25), now: now), '7:25\u202Fpm');
      expect(savedAtLabel(DateTime(2026, 12, 22, 19, 25), now: now), 'yesterday, 7:25\u202Fpm');
      expect(savedAtLabel(DateTime(2026, 12, 10, 9, 5), now: now), '10 Dec, 9:05\u202Fam');
      expect(offlineHeadline(const NetworkStatus(reachable: false, deviceOffline: true), DateTime(2026, 12, 23, 19, 25), now: now), "You're offline · showing what was saved at 7:25\u202Fpm");
      expect(offlineHeadline(const NetworkStatus(reachable: false), DateTime(2026, 12, 23, 19, 25), now: now), "Can't reach PrintBot · showing what was saved at 7:25\u202Fpm");
    });

    test('the network state: answers, failures and the phone', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final network = container.read(networkStatusProvider.notifier);
      expect(container.read(networkStatusProvider).online, isTrue);
      network.report(false);
      expect(container.read(networkStatusProvider).offline, isTrue);
      expect(container.read(networkStatusProvider).deviceOffline, isFalse);
      network.device(false);
      expect(container.read(networkStatusProvider).deviceOffline, isTrue);
      network.device(true);
      expect(container.read(networkStatusProvider).offline, isTrue, reason: 'a network again, but no answer yet');
      network.report(true);
      expect(container.read(networkStatusProvider).online, isTrue);
    });
  });

  screens();
}

// ---- screens offline: the banner, the saved data, and actions that need the network ----

class _Harness {
  _Harness(this.container, this.server, this.store);
  final ProviderContainer container;
  final FakeServer server;
  final OfflineStore store;
}

/// Signs in through the fake API, opens [path] once online (so it is saved), then starts the app again with no
/// network and opens [path] from the saved copy.
Future<_Harness> _pumpOffline(
  WidgetTester tester,
  String path, {
  required String role,
  Brightness brightness = Brightness.light,
  double textScale = 1,
  void Function(FakeServer server)? routes,
}) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.625;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  addTearDown(tester.view.reset);
  FlutterSecureStorage.setMockInitialValues({});
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final files = MemoryFiles();
  final secrets = MapSecrets();
  final server = FakeServer(role: role);
  routes?.call(server);

  // Online: sign in and load what the screen shows. The stores are made in real time, where they are used (their
  // open/wipe queue must not chain futures across the test's fake and real zones).
  late ProviderContainer online;
  await tester.runAsync(() async {
    online = ProviderContainer(overrides: [
      httpAdapterProvider.overrideWithValue(server),
      preferencesProvider.overrideWithValue(prefs),
      offlineStoreProvider.overrideWithValue(_store(files, secrets)),
    ]);
    online.read(sessionProvider);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await online.read(sessionProvider.notifier).signIn('someone', 'pw');
    if (role == 'USER') {
      online.listen(orderDetailProvider('order-0000-aaaaaa'), (_, _) {});
      await online.read(orderDetailProvider('order-0000-aaaaaa').future);
    } else {
      online.listen(openVendorOrdersProvider, (_, _) {});
      online.listen(vendorOrderProvider('order-0000-bbbbbb'), (_, _) {});
      await online.read(openVendorOrdersProvider.future);
      await online.read(vendorOrderProvider('order-0000-bbbbbb').future);
    }
    online.dispose();
  });

  // The app again, without a network (Wi-Fi and data off).
  server.offline = true;
  late OfflineStore store;
  late ProviderContainer container;
  await tester.runAsync(() async {
    store = _store(files, secrets);
    container = ProviderContainer(overrides: [
      httpAdapterProvider.overrideWithValue(server),
      preferencesProvider.overrideWithValue(prefs),
      offlineStoreProvider.overrideWithValue(store),
    ]);
    container.read(sessionProvider);
    for (var i = 0; i < 40 && container.read(sessionProvider).status == SessionStatus.restoring; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  });
  addTearDown(container.dispose);
  container.read(networkStatusProvider.notifier).device(false);
  final router = GoRouter(initialLocation: path, routes: [
    GoRoute(path: '/orders/:id', builder: (_, s) => OrderDetailScreen(orderId: s.pathParameters['id']!)),
    GoRoute(path: '/board', builder: (_, _) => const VendorBoardScreen()),
    GoRoute(path: '/vendor-order/:id', builder: (_, s) => VendorOrderScreen(orderId: s.pathParameters['id']!)),
    for (final other in ['/notifications', '/past-orders', '/support/create', '/prices'])
      GoRoute(path: other, builder: (_, s) => Scaffold(body: Text('route ${s.uri}'))),
  ]);
  addTearDown(router.dispose);
  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: MaterialApp.router(theme: buildTheme(brightness), routerConfig: router, builder: (context, child) => ToastHost(child: child!)),
  ));
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 100));
  }
  return _Harness(container, server, store);
}

Future<void> _finish(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 6));
}

void _customerRoutes(FakeServer server) {
  server.routes['GET /users/me'] = _customerMe;
  server.routes['GET /orders/order-0000-aaaaaa'] = _readyOrder();
}

void _shopRoutes(FakeServer server) {
  server.routes['GET /users/me'] = _shopMe;
  server.routes['GET /vendor/orders'] = {'items': [_shopOrder('order-0000-bbbbbb', 'PAID'), _shopOrder('order-0000-cccccc', 'PRINTING')], 'page': 1, 'limit': 100, 'total': 2};
  server.routes['GET /orders/order-0000-bbbbbb'] = _shopTicket();
  server.routes['GET /notifications/history'] = {'items': <Json>[], 'page': 1, 'limit': 20, 'total': 0};
  server.routes['GET /vendors/v1/catalog'] = {'services': [{'service_type': 'NORMAL_PRINT'}]};
}

void screens() {
  group('screens offline', () {
    testWidgets('order: the saved order and pickup code under the banner; a new code is refused with why', (tester) async {
      final harness = await _pumpOffline(tester, '/orders/order-0000-aaaaaa', role: 'USER', routes: _customerRoutes);
      expect(harness.container.read(sessionProvider).offline, isTrue);
      expect(find.textContaining("You're offline · showing what was saved at"), findsOneWidget);
      expect(find.text('Show this code at the shop. Getting a new one needs the internet.'), findsOneWidget);
      expect(find.text('482913'), findsOneWidget);
      expect(find.text('Thesis.pdf'), findsOneWidget);
      await tester.tap(find.text('New code'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text("You're offline"), findsOneWidget, reason: 'the toast');
      expect(find.textContaining('A new pickup code needs an internet connection.'), findsOneWidget);
      expect(harness.server.requests.where((r) => r.contains('regenerate-otp')), isEmpty, reason: 'nothing is queued');
      await _finish(tester);
    });

    testWidgets('board: saved orders, the banner says what waits; actions are off and refused', (tester) async {
      final harness = await _pumpOffline(tester, '/board', role: 'VENDOR', routes: _shopRoutes);
      expect(harness.container.read(sessionProvider).offline, isTrue);
      expect(find.textContaining("You're offline · showing what was saved at"), findsOneWidget);
      expect(find.text(shopOfflineNote), findsOneWidget);
      expect(find.text('Asha'), findsOneWidget);
      final accept = tester.widget<PbButton>(find.ancestor(of: find.text('Accept'), matching: find.byType(PbButton)).first);
      expect(accept.onPressed, isNull, reason: 'accepting needs the internet');
      await tester.tap(find.text('Verify code'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('Checking a pickup code needs an internet connection.'), findsOneWidget);
      expect(harness.server.requests.where((r) => r.startsWith('POST /vendor')), isEmpty);
      await _finish(tester);
    });

    testWidgets('print ticket: the saved order; its actions wait, with a hint', (tester) async {
      final harness = await _pumpOffline(tester, '/vendor-order/order-0000-bbbbbb', role: 'VENDOR', routes: _shopRoutes);
      expect(find.textContaining("You're offline · showing what was saved at"), findsOneWidget);
      expect(find.text('Notes.pdf'), findsOneWidget);
      expect(find.textContaining('needs the internet.'), findsWidgets);
      for (final label in ['Reject', 'Accept order']) {
        final button = find.ancestor(of: find.text(label), matching: find.byType(PbButton));
        if (button.evaluate().isNotEmpty) expect(tester.widget<PbButton>(button.first).onPressed, isNull, reason: '$label waits for the connection');
      }
      expect(harness.server.requests.where((r) => r.startsWith('POST /vendor/orders')), isEmpty);
      await _finish(tester);
    });

    for (final brightness in Brightness.values) {
      for (final (path, role, routes) in [('/orders/order-0000-aaaaaa', 'USER', _customerRoutes), ('/board', 'VENDOR', _shopRoutes)]) {
        testWidgets('$path offline in ${brightness.name}: contrast, tap targets, labels', (tester) async {
          final semantics = tester.ensureSemantics();
          await _pumpOffline(tester, path, role: role, brightness: brightness, routes: routes);
          expect(find.textContaining('showing what was saved at'), findsOneWidget);
          await expectLater(tester, meetsGuideline(textContrastGuideline));
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
          semantics.dispose();
          await _finish(tester);
        });
      }
    }

    for (final (path, role, routes) in [('/orders/order-0000-aaaaaa', 'USER', _customerRoutes), ('/board', 'VENDOR', _shopRoutes), ('/vendor-order/order-0000-bbbbbb', 'VENDOR', _shopRoutes)]) {
      testWidgets('$path offline at 200% text: the banner wraps, nothing overflows', (tester) async {
        await _pumpOffline(tester, path, role: role, textScale: 2, routes: routes);
        expect(find.textContaining('showing what was saved at'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await _finish(tester);
      });
    }
  });
}
