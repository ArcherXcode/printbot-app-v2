// Legal documents on top of the sealed library (lib/screens/secure/legal, expoPrintbotApp lib/legal-docs): saving,
// opening and sharing against an in-memory server, device setup and the stored keys, error wording, the checkout
// draft, and the editor's pure helpers.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:printbot/core/theme/app_theme.dart';
import 'package:printbot/core/navigation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:printbot/core/api/api_error.dart';
import 'package:printbot/core/preferences.dart';
import 'package:printbot/core/sealed/sealed.dart';
import 'package:printbot/features/checkout/checkout_state.dart';
import 'package:printbot/screens/secure/legal/api.dart';
import 'package:printbot/screens/secure/legal/checkout.dart';
import 'package:printbot/screens/secure/legal/devices.dart';
import 'package:printbot/screens/secure/legal/known_devices.dart';
import 'package:printbot/screens/secure/legal/documents.dart';
import 'package:printbot/screens/secure/legal/memory.dart';
import 'package:printbot/screens/secure/legal/pdf.dart';
import 'package:printbot/screens/secure/widgets/document_editor_form.dart';
import 'package:printbot/screens/secure/widgets/legal_document_item.dart' show editedLine;
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _map(Object? value) => (value as Map).cast<String, dynamic>();

class _Device {
  _Device(this.id, this.secret, this.public);
  final String id;
  final DeviceSecretKeys secret;
  final DevicePublicKeys public;

  SecureDevice get listed => SecureDevice(
        id: id,
        label: 'Phone $id',
        boxPublicKey: public.boxPublicKey,
        signPublicKey: public.signPublicKey,
        fingerprint: '0000',
        createdAt: '2026-12-19T10:00:00Z',
      );
  StoredSecureDevice get stored => StoredSecureDevice(deviceId: id, boxSecretKey: secret.boxSecretKey, signSecretKey: secret.signSecretKey);
}

class _MemoryKeystore extends LegalKeystore {
  final Map<String, StoredSecureDevice> entries = {};
  @override
  Future<StoredSecureDevice?> read(String userId) async => entries[userId];
  @override
  Future<void> write(String userId, StoredSecureDevice device) async => entries[userId] = device;
  @override
  Future<void> delete(String userId) async => entries.remove(userId);
}

class _StoredFile {
  _StoredFile(this.vendorId, this.version, this.sealed, this.authorDeviceId);
  final String vendorId;
  int version;
  SealedVersion sealed;
  String authorDeviceId;
  final keys = <WrappedKey>[];
  int? paidPages;
  bool canEdit = true;
}

/// The API's legal-document endpoints, in memory.
class _FakeServer implements SealedApi {
  _FakeServer({required this.customer, required this.shop});
  final List<_Device> customer;
  final List<_Device> shop;
  final files = <String, _StoredFile>{};
  final deleted = <String>[];
  int recipientsChangedOnce = 0;

  _Device _device(String id) => [...customer, ...shop].firstWhere((d) => d.id == id);

  SealedRecipients get _recipients => SealedRecipients(customerDevices: [for (final d in customer) d.listed], shopDevices: [for (final d in shop) d.listed]);

  SealedFile _file(String fileId) {
    final f = files[fileId]!;
    final holders = f.keys.map((k) => k.deviceId).toSet();
    return SealedFile(
      fileId: fileId,
      kind: f.sealed.kind,
      version: f.version,
      pageCount: f.sealed.pageCount,
      size: fromBase64Url(f.sealed.ciphertext).length,
      vendorId: f.vendorId,
      vendorName: 'Sharma Xerox',
      createdAt: '2026-12-19T10:00:00Z',
      expiresAt: '2026-12-20T10:00:00Z',
      editedBy: 'customer',
      editedAt: '2026-12-19T10:00:00Z',
      authorDeviceId: f.authorDeviceId,
      canEdit: f.canEdit,
      paidPages: f.paidPages,
      missingKeyDeviceIds: [for (final d in [...customer, ...shop]) if (!holders.contains(d.id)) d.id],
    );
  }

  @override
  Future<List<SecureDevice>> listSecureDevices() async => [for (final d in customer) d.listed];

  @override
  Future<SecureDevice> registerSecureDevice({required String label, required String boxPublicKey, required String signPublicKey, required String password}) async {
    if (password != 'right password') throw const ApiError(code: 'HTTP_400', message: 'Wrong password', status: 400, reason: 'WRONG_PASSWORD');
    final device = _Device('dev-new', const DeviceSecretKeys(boxSecretKey: '', signSecretKey: ''), DevicePublicKeys(boxPublicKey: boxPublicKey, signPublicKey: signPublicKey));
    customer.add(device);
    return SecureDevice(id: device.id, label: label, boxPublicKey: boxPublicKey, signPublicKey: signPublicKey, fingerprint: '0000', createdAt: '2026-12-19T10:00:00Z');
  }

  @override
  Future<void> removeSecureDevice(String deviceId) async => customer.removeWhere((d) => d.id == deviceId);

  @override
  Future<SealedRecipients> getNewDocumentRecipients(String vendorId) async => _recipients;

  @override
  Future<SealedRecipients> getSealedFileRecipients(String fileId) async => _recipients;

  void _checkKeys(SealedVersion version) {
    final expected = {for (final d in [...customer, ...shop]) d.id};
    if (version.keys.map((k) => k.deviceId).toSet().length != expected.length || !version.keys.every((k) => expected.contains(k.deviceId))) {
      throw const ApiError(code: 'HTTP_409', message: 'Devices changed', status: 409, reason: 'RECIPIENTS_CHANGED');
    }
  }

  @override
  Future<SealedFile> createSealedFile(String fileId, String vendorId, SealedVersion version) async {
    if (recipientsChangedOnce > 0) {
      recipientsChangedOnce--;
      throw const ApiError(code: 'HTTP_409', message: 'Devices changed', status: 409, reason: 'RECIPIENTS_CHANGED');
    }
    _checkKeys(version);
    files[fileId] = _StoredFile(vendorId, 1, version, version.authorDeviceId)..keys.addAll(version.keys);
    return _file(fileId);
  }

  @override
  Future<SealedFile> getSealedFile(String fileId) async {
    if (!files.containsKey(fileId)) throw const ApiError(code: 'HTTP_404', message: 'Not found', status: 404);
    return _file(fileId);
  }

  @override
  Future<SealedContent> getSealedContent(String fileId, String deviceId) async {
    final f = files[fileId];
    if (f == null) throw const ApiError(code: 'HTTP_404', message: 'Not found', status: 404);
    final author = _device(f.authorDeviceId);
    return SealedContent(
      fileId: fileId,
      version: f.version,
      kind: f.sealed.kind,
      pageCount: f.sealed.pageCount,
      nonce: f.sealed.nonce,
      ciphertext: f.sealed.ciphertext,
      signature: f.sealed.signature,
      authorDevice: SealedAuthorDevice(id: author.id, label: author.listed.label, signPublicKey: author.public.signPublicKey, owner: customer.contains(author) ? 'customer' : 'shop'),
      key: f.keys.where((k) => k.deviceId == deviceId).firstOrNull,
    );
  }

  @override
  Future<SealedFile> updateSealedFile(String fileId, int baseVersion, SealedVersion version) async {
    final f = files[fileId]!;
    if (f.version != baseVersion) throw const ApiError(code: 'HTTP_409', message: 'Someone else saved a newer version.', status: 409, reason: 'VERSION_CONFLICT');
    _checkKeys(version);
    f
      ..version = baseVersion + 1
      ..sealed = version
      ..authorDeviceId = version.authorDeviceId
      ..keys.clear()
      ..keys.addAll(version.keys);
    return _file(fileId);
  }

  @override
  Future<void> addSealedKeys(String fileId, {required int version, required List<WrappedKey> keys}) async => files[fileId]!.keys.addAll(keys);

  @override
  Future<void> deleteSealedFile(String fileId) async {
    deleted.add(fileId);
    files.remove(fileId);
  }
}

void main() {
  final vectors = _map(jsonDecode(File('test/fixtures/sealed_vectors.json').readAsStringSync()));
  _Device device(String name, String id) {
    final d = _map(_map(vectors['devices'])[name]);
    final s = _map(d['secret']), p = _map(d['public']);
    return _Device(
      id,
      DeviceSecretKeys(boxSecretKey: s['box_secret_key'] as String, signSecretKey: s['sign_secret_key'] as String),
      DevicePublicKeys(boxPublicKey: p['box_public_key'] as String, signPublicKey: p['sign_public_key'] as String),
    );
  }

  final textDoc = normaliseTextDocument(_map(_map(_map(vectors['payload'])['text'])['doc']));

  late _FakeServer server;
  late _MemoryKeystore keystore;
  late ProviderContainer container;
  late _Device author, second, shopDevice;

  /// What the person was asked, and how they answer.
  late List<NewDevices> asked;
  late bool allow;

  setUp(() async {
    author = device('author', 'dev-author');
    second = device('second', 'dev-second');
    shopDevice = device('third', 'dev-third');
    server = _FakeServer(customer: [author, second], shop: [shopDevice]);
    asked = [];
    allow = true;
    keystore = _MemoryKeystore()..entries['user-1'] = author.stored;
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    container = ProviderContainer(overrides: [
      preferencesProvider.overrideWithValue(prefs),
      sealedApiProvider.overrideWithValue(server),
      legalKeystoreProvider.overrideWithValue(keystore),
      currentAccountIdProvider.overrideWithValue('user-1'),
      askAboutDevicesProvider.overrideWithValue((waiting) async {
        asked.add(waiting);
        return allow;
      }),
    ]);
  });

  tearDown(() => container.dispose());

  LegalDocs docs() => container.read(legalDocsProvider);

  group('saving and opening', () {
    test('a document saved on one device opens on another, and on the shop\'s', () async {
      final saved = await docs().saveNewDocument(vendorId: 'vendor-1', document: textDoc, pageCount: 2);
      expect(saved.version, 1);
      expect(server.files[saved.fileId]!.keys.map((k) => k.deviceId), ['dev-author', 'dev-second', 'dev-third']);

      keystore.entries['user-1'] = second.stored;
      final opened = await docs().openLegalDocument(saved.fileId);
      expect(opened.document, textDoc);
      expect(opened.pageCount, 2);
      expect(opened.savedBy, (side: 'customer', deviceLabel: 'Phone dev-author', thisDevice: false, newDevice: false));

      keystore.entries['user-1'] = shopDevice.stored;
      expect((await docs().openLegalDocument(saved.fileId)).document, textDoc);
    });

    test('a device set up later gets the key when a device with one opens it', () async {
      server.shop.clear();
      final saved = await docs().saveNewDocument(vendorId: 'vendor-1', document: PdfDocument(name: 'lease.pdf', bytes: _pdf), pageCount: 1);
      server.shop.add(shopDevice);
      keystore.entries['user-1'] = shopDevice.stored;
      await expectLater(docs().openLegalDocument(saved.fileId), throwsA(isA<LegalDocError>().having((e) => e.code, 'code', LegalDocErrorCode.noKey).having((e) => e.message, 'message', LegalCopy.noKey)));

      keystore.entries['user-1'] = author.stored;
      await docs().openLegalDocument(saved.fileId);
      for (var i = 0; i < 50 && !server.files[saved.fileId]!.keys.any((k) => k.deviceId == 'dev-third'); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      keystore.entries['user-1'] = shopDevice.stored;
      final opened = await docs().openLegalDocument(saved.fileId);
      expect((opened.document as PdfDocument).bytes, _pdf);
    });

    test('a new version saves on the current one and refuses a stale one', () async {
      final saved = await docs().saveNewDocument(vendorId: 'vendor-1', document: textDoc, pageCount: 2);
      final edited = textDoc.copyWith(title: 'Rent agreement v2');
      final v2 = await docs().saveNewVersion(fileId: saved.fileId, baseVersion: 1, document: edited, pageCount: 2);
      expect(v2.version, 2);
      expect((await docs().openLegalDocument(saved.fileId)).document, edited);
      await expectLater(
        docs().saveNewVersion(fileId: saved.fileId, baseVersion: 1, document: textDoc, pageCount: 2),
        throwsA(isA<LegalDocError>().having((e) => e.code, 'code', LegalDocErrorCode.versionConflict).having((e) => e.message, 'message', 'Someone else saved a newer version.')),
      );
    });

    test('devices changing while saving are listed again once', () async {
      server.recipientsChangedOnce = 1;
      final saved = await docs().saveNewDocument(vendorId: 'vendor-1', document: textDoc, pageCount: 2);
      expect(server.files.containsKey(saved.fileId), isTrue);
      server.recipientsChangedOnce = 2;
      await expectLater(
        docs().saveNewDocument(vendorId: 'vendor-1', document: textDoc, pageCount: 2),
        throwsA(isA<LegalDocError>().having((e) => e.code, 'code', LegalDocErrorCode.recipientsChanged).having((e) => e.message, 'message', LegalCopy.recipientsChanged)),
      );
    });

    test('without keys on this phone it asks to set it up', () async {
      keystore.entries.clear();
      await expectLater(
        docs().saveNewDocument(vendorId: 'vendor-1', document: textDoc, pageCount: 2),
        throwsA(isA<LegalDocError>().having((e) => e.code, 'code', LegalDocErrorCode.deviceNotSetUp).having((e) => e.message, 'message', LegalCopy.notSetUp)),
      );
    });

    test('a tampered document is not opened', () async {
      final saved = await docs().saveNewDocument(vendorId: 'vendor-1', document: textDoc, pageCount: 2);
      final stored = server.files[saved.fileId]!;
      final bytes = fromBase64Url(stored.sealed.ciphertext)..[0] ^= 1;
      stored.sealed = SealedVersion(
        kind: stored.sealed.kind,
        pageCount: stored.sealed.pageCount,
        nonce: stored.sealed.nonce,
        ciphertext: toBase64Url(bytes),
        signature: stored.sealed.signature,
        authorDeviceId: stored.sealed.authorDeviceId,
        keys: stored.sealed.keys,
      );
      await expectLater(docs().openLegalDocument(saved.fileId), throwsA(isA<LegalDocError>().having((e) => e.message, 'message', LegalCopy.badSignature)));
      await expectLater(docs().openLegalDocument('missing'), throwsA(isA<LegalDocError>().having((e) => e.code, 'code', LegalDocErrorCode.notFound)));
    });

    test('a PDF is replaced within the pages paid for', () async {
      final saved = await docs().saveNewDocument(vendorId: 'vendor-1', document: PdfDocument(name: 'a.pdf', bytes: _pdf), pageCount: 1);
      server.files[saved.fileId]!.paidPages = 1;
      await expectLater(
        docs().replaceLegalPdf(saved.fileId, (name: 'b.pdf', bytes: _pdf, pageCount: 3)),
        throwsA(isA<LegalDocError>()
            .having((e) => e.code, 'code', LegalDocErrorCode.tooManyPages)
            .having((e) => e.message, 'message', 'The order was paid for 1 page, and this PDF has 3. Pick a PDF with 1 or fewer.')),
      );
      final replaced = await docs().replaceLegalPdf(saved.fileId, (name: 'b.pdf', bytes: _pdf, pageCount: 1));
      expect(replaced.version, 2);
      final written = await docs().saveNewDocument(vendorId: 'vendor-1', document: textDoc, pageCount: 2);
      await expectLater(
        docs().replaceLegalPdf(written.fileId, (name: 'b.pdf', bytes: _pdf, pageCount: 1)),
        throwsA(isA<LegalDocError>().having((e) => e.message, 'message', 'This is a written document. Edit it instead of replacing it.')),
      );
      server.files[saved.fileId]!.canEdit = false;
      await expectLater(docs().replaceLegalPdf(saved.fileId, (name: 'b.pdf', bytes: _pdf, pageCount: 1)), throwsA(isA<LegalDocError>().having((e) => e.code, 'code', LegalDocErrorCode.locked)));
    });
  });

  group('devices this phone has not seen', () {
    Set<String> holders(String fileId) => server.files[fileId]!.keys.map((k) => k.deviceId).toSet();
    Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 400));

    test('the first time a shop is met nothing is asked, and nothing for the same devices later', () async {
      await docs().saveNewDocument(vendorId: 'vendor-1', document: textDoc, pageCount: 2);
      await docs().saveNewDocument(vendorId: 'vendor-1', document: textDoc, pageCount: 2);
      await docs().saveNewDocument(vendorId: 'vendor-2', document: textDoc, pageCount: 2);
      expect(asked, isEmpty);
    });

    test('a new device of the shop: not allowed, nothing is saved or encrypted for it; allowed, it is asked once', () async {
      server.shop.clear();
      server.shop.add(second);
      server.customer.remove(second);
      await docs().saveNewDocument(vendorId: 'vendor-1', document: textDoc, pageCount: 2);
      server.shop.add(shopDevice);
      allow = false;
      final before = server.files.length;
      await expectLater(
        docs().saveNewDocument(vendorId: 'vendor-1', document: textDoc, pageCount: 2),
        throwsA(isA<LegalDocError>().having((e) => e.code, 'code', LegalDocErrorCode.notAllowed)),
      );
      expect(server.files, hasLength(before));
      expect(asked.single.owner, DeviceOwner.shop);
      expect(asked.single.devices.single.id, 'dev-third');
      allow = true;
      final saved = await docs().saveNewDocument(vendorId: 'vendor-1', document: textDoc, pageCount: 2);
      await docs().saveNewVersion(fileId: saved.fileId, baseVersion: 1, document: textDoc, pageCount: 2);
      expect(asked, hasLength(2), reason: 'allowed once is enough');
      expect(holders(saved.fileId), contains('dev-third'));
    });

    test('opening shares only with a new device that was allowed, and does not nag about one turned down', () async {
      server.customer.remove(second);
      final saved = await docs().saveNewDocument(vendorId: 'vendor-1', document: textDoc, pageCount: 2);
      server.customer.add(second);
      allow = false;
      await docs().openLegalDocument(saved.fileId);
      await settle();
      await docs().openLegalDocument(saved.fileId);
      await settle();
      expect(asked.single.owner, DeviceOwner.you);
      expect(holders(saved.fileId), isNot(contains('dev-second')));

      container.invalidate(legalDocsProvider);
      allow = true;
      await docs().openLegalDocument(saved.fileId);
      await settle();
      expect(holders(saved.fileId), contains('dev-second'));
    });

    test('a known device whose keys were swapped is a new one', () async {
      await docs().saveNewDocument(vendorId: 'vendor-1', document: textDoc, pageCount: 2);
      final fresh = await generateDeviceKeys();
      server.shop
        ..clear()
        ..add(_Device('dev-third', fresh.secret, fresh.public));
      allow = false;
      await expectLater(docs().saveNewDocument(vendorId: 'vendor-1', document: textDoc, pageCount: 2), throwsA(isA<LegalDocError>().having((e) => e.code, 'code', LegalDocErrorCode.notAllowed)));
    });

    test('a version saved by a device not seen before says so', () async {
      server.shop.clear();
      server.shop.add(second);
      server.customer.remove(second);
      final saved = await docs().saveNewDocument(vendorId: 'vendor-1', document: textDoc, pageCount: 2);
      expect((await docs().openLegalDocument(saved.fileId)).savedBy!.newDevice, isFalse);
      // The shop's new device saves the next version, for everyone.
      server.shop.add(shopDevice);
      final stranger = ProviderContainer(overrides: [
        sealedApiProvider.overrideWithValue(server),
        legalKeystoreProvider.overrideWithValue(_MemoryKeystore()..entries['shop-1'] = shopDevice.stored),
        currentAccountIdProvider.overrideWithValue('shop-1'),
        askAboutDevicesProvider.overrideWithValue((_) async => true),
      ]);
      addTearDown(stranger.dispose);
      await stranger.read(legalDocsProvider).saveNewVersion(fileId: saved.fileId, baseVersion: 1, document: textDoc, pageCount: 2);
      expect((await docs().openLegalDocument(saved.fileId)).savedBy!.newDevice, isTrue);
    });

    test('the question names the device, its own code and what to do; the server\'s code is not used', () async {
      final code = await fingerprint(shopDevice.public.boxPublicKey);
      final shop = await newDevicesQuestion(NewDevices(owner: DeviceOwner.shop, shopName: 'Sharma Xerox', devices: [shopDevice.listed]));
      expect(shop.title, 'Sharma Xerox has a new device');
      expect(shop.message, allOf(contains('“Phone dev-third”'), contains(code), isNot(contains('0000')), contains('call the shop')));
      final mine = await newDevicesQuestion(NewDevices(owner: DeviceOwner.you, devices: [second.listed, shopDevice.listed]));
      expect(mine.title, 'Allow your new devices?');
      expect(mine.message, contains('change your password'));
    });

    for (final (size, scale) in [(const Size(320, 568), 2.0), (const Size(412, 915), 1.0)]) {
      testWidgets('the question fits ${size.width}×${size.height} at ${scale}x text, and only Allow allows', (tester) async {
        tester.view
          ..physicalSize = size
          ..devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final real = ProviderContainer();
        addTearDown(real.dispose);
        await tester.pumpWidget(MaterialApp(navigatorKey: rootNavigatorKey, theme: buildTheme(Brightness.light), home: const Scaffold()));
        final waiting = NewDevices(owner: DeviceOwner.shop, shopName: 'Sharma Xerox & Prints', devices: [for (var i = 0; i < 5; i++) shopDevice.listed]);
        for (final (button, answer) in [("Don't allow", false), ('Allow', true)]) {
          bool? said;
          await tester.runAsync(() async {
            real.read(askAboutDevicesProvider)(waiting).then((value) => said = value).ignore();
            await Future<void>.delayed(const Duration(milliseconds: 100));
          });
          await tester.pumpAndSettle();
          expect(find.text('Sharma Xerox & Prints has new devices'), findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.tap(find.text(button).hitTestable());
          await tester.pumpAndSettle();
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
          expect(said, answer);
        }
      });
    }

    test('what is remembered stays bounded, and always keeps the own devices', () {
      final known = KnownDevices()..remember(DeviceParty.own, [author.listed]);
      for (var i = 0; i < 400; i++) {
        known.remember(DeviceParty.customerOf('$i'), [second.listed]);
      }
      final again = KnownDevices.parse(known.toJson());
      expect(again.hasMet(DeviceParty.own), isTrue);
      expect(again.hasMet(DeviceParty.customerOf('0')), isFalse);
      expect(again.hasMet(DeviceParty.customerOf('399')), isTrue);
    });

    test('damaged memory asks about everyone instead of letting everyone in', () async {
      FlutterSecureStorage.setMockInitialValues({KnownDeviceStore.storageKey('user-1'): 'damaged'});
      await docs().saveNewDocument(vendorId: 'vendor-1', document: textDoc, pageCount: 2);
      expect(asked.map((a) => a.owner), [DeviceOwner.you, DeviceOwner.shop]);
      await docs().saveNewDocument(vendorId: 'vendor-1', document: textDoc, pageCount: 2);
      expect(asked, hasLength(2), reason: 'the answers are remembered');
    });
  });

  group('this device', () {
    test('the overview keeps matching keys and drops stale ones', () async {
      final overview = await loadDeviceOverview(server, keystore, 'user-1');
      expect(overview.thisDevice?.id, 'dev-author');
      expect(overview.devices.length, 2);

      keystore.entries['user-1'] = StoredSecureDevice(deviceId: 'dev-author', boxSecretKey: second.secret.boxSecretKey, signSecretKey: second.secret.signSecretKey);
      expect((await loadDeviceOverview(server, keystore, 'user-1')).thisDevice, isNull);
      expect(keystore.entries, isEmpty);

      keystore.entries['user-1'] = StoredSecureDevice(deviceId: 'dev-gone', boxSecretKey: author.secret.boxSecretKey, signSecretKey: author.secret.signSecretKey);
      expect((await loadDeviceOverview(server, keystore, 'user-1')).thisDevice, isNull);
      expect(keystore.entries, isEmpty);
    });

    test('setting up keeps the secret keys here and registers the public ones', () async {
      keystore.entries.clear();
      await expectLater(
        setUpThisDevice(server, keystore, 'user-1', password: 'wrong', label: 'Pixel'),
        throwsA(isA<ApiError>().having((e) => e.reason, 'reason', 'WRONG_PASSWORD')),
      );
      expect(keystore.entries, isEmpty);
      final device = await setUpThisDevice(server, keystore, 'user-1', password: 'right password', label: '  ');
      expect(device.label, defaultDeviceLabel());
      final stored = keystore.entries['user-1']!;
      expect(stored.deviceId, 'dev-new');
      final keys = await publicKeysOf(DeviceSecretKeys(boxSecretKey: stored.boxSecretKey, signSecretKey: stored.signSecretKey));
      expect(keys.boxPublicKey, device.boxPublicKey);
      expect((await loadDeviceOverview(server, keystore, 'user-1')).thisDevice?.id, 'dev-new');

      await removeDevice(server, keystore, 'user-1', 'dev-new');
      expect(keystore.entries, isEmpty);
    });

    test('stored entries and storage keys', () {
      expect(LegalKeystore.storageKey('a1b2-c3@x'), 'printbot.secure-device.a1b2-c3_x');
      expect(StoredSecureDevice.parse('not json'), isNull);
      expect(StoredSecureDevice.parse('{"device_id":1}'), isNull);
      expect(StoredSecureDevice.parse(author.stored.toJson())!.boxSecretKey, author.secret.boxSecretKey);
    });

    test('secureDeviceProvider says whether this phone is set up', () async {
      await container.read(deviceOverviewProvider.future);
      final status = container.read(secureDeviceProvider);
      expect(status.isSetUp, isTrue);
      expect(status.thisDevice?.id, 'dev-author');
      expect(status.deviceCount, 2);
    });
  });

  group('checkout draft', () {
    test('a saved document goes into the draft, is updated in place and replaced by another', () async {
      container.read(checkoutProvider.notifier).begin(const DraftVendor(id: 'vendor-1', name: 'Sharma Xerox'), 'LEGAL_DOCUMENTS');
      final first = await docs().saveNewDocument(vendorId: 'vendor-1', document: textDoc, pageCount: 2);
      container.read(legalCheckoutProvider).attach(first, fallbackLegalSettings.copyWith(pageSize: 'A4'));
      var files = container.read(checkoutProvider).files;
      expect(files.length, 1);
      expect(files.single.name, legalDocumentName);
      expect(files.single.status, UploadStatus.uploaded);
      expect(files.single.uploaded!.fileId, first.fileId);
      expect(files.single.uploaded!.pageCount, 2);
      expect(files.single.settings.pageSize, 'A4');
      final draft = container.read(legalCheckoutProvider).draftFile!;
      expect(container.read(legalCheckoutProvider).sealedOf(draft)!.kind, SealedKind.text);

      final v2 = await docs().saveNewVersion(fileId: first.fileId, baseVersion: 1, document: textDoc, pageCount: 3);
      container.read(legalCheckoutProvider).attach(v2, fallbackLegalSettings);
      files = container.read(checkoutProvider).files;
      expect(files.single.key, draft.key);
      expect(files.single.uploaded!.pageCount, 3);
      expect(container.read(legalDraftProvider)[draft.key]!.version, 2);

      // Edited onto another paper: it prints on that one. The other choices stay.
      container.read(checkoutProvider.notifier).updateSettings(draft.key, const PrintSettings(copies: 3));
      container.read(legalCheckoutProvider).attach(v2, fallbackLegalSettings.copyWith(pageSize: 'Legal'));
      var settings = container.read(checkoutProvider).files.single.settings;
      expect((settings.pageSize, settings.copies), ('Legal', 3));
      container.read(legalCheckoutProvider).attach(v2, fallbackLegalSettings.copyWith(pageSize: 'A4'));

      final pdf = await docs().saveNewDocument(vendorId: 'vendor-1', document: PdfDocument(name: 'a.pdf', bytes: _pdf), pageCount: 1);
      container.read(legalCheckoutProvider).attach(pdf, fallbackLegalSettings);
      files = container.read(checkoutProvider).files;
      expect(files.single.uploaded!.fileId, pdf.fileId);
      expect(files.single.settings.pageSize, 'A4'); // the replaced document's settings stay
      await Future<void>.delayed(Duration.zero);
      expect(server.deleted, [first.fileId]);

      // Saved for this shop after the customer moved on to another order: deleted, not put in that one.
      final late = await docs().saveNewDocument(vendorId: 'vendor-1', document: textDoc, pageCount: 1);
      container.read(legalCheckoutProvider).attach(late, fallbackLegalSettings, vendorId: 'vendor-2');
      await Future<void>.delayed(Duration.zero);
      expect(container.read(checkoutProvider).files.single.uploaded!.fileId, pdf.fileId);
      expect(server.deleted, [first.fileId, late.fileId]);
      server.deleted.remove(late.fileId);

      await container.read(legalCheckoutProvider).discard(container.read(legalCheckoutProvider).draftFile!);
      expect(container.read(checkoutProvider).files, isEmpty);
      expect(container.read(legalDraftProvider), isEmpty);
      expect(server.deleted, [first.fileId, pdf.fileId]);
    });
  });

  group('wording and helpers', () {
    test('API and crypto failures become plain sentences', () {
      LegalDocError map(Object e) => toLegalDocError(e);
      expect(map(const SealedDocumentError(SealedErrorCode.badSignature, 'x')).message, LegalCopy.badSignature);
      expect(map(const SealedDocumentError(SealedErrorCode.cannotDecrypt, 'x')).message, LegalCopy.cannotDecrypt);
      expect(map(const SealedDocumentError(SealedErrorCode.badInput, 'x')).message, "This document couldn't be opened.");
      var notified = false;
      expect(toLegalDocError(const ApiError(code: 'HTTP_403', message: 'x', status: 403, reason: 'DEVICE_NOT_SET_UP'), onDeviceNotSetUp: () => notified = true).code, LegalDocErrorCode.deviceNotSetUp);
      expect(notified, isTrue);
      expect(map(const ApiError(code: 'HTTP_400', message: 'x', status: 400, reason: 'BAD_SIGNATURE')).message, "The document couldn't be signed by this phone. Set up this phone again and retry.");
      expect(map(const ApiError(code: 'HTTP_409', message: 'Locked now', status: 409, reason: 'LOCKED')).message, 'Locked now');
      expect(map(const ApiError(code: 'HTTP_404', message: 'x', status: 404)).message, LegalCopy.notFound);
      expect(map(const ApiError(code: 'HTTP_413', message: 'x', status: 413)).message, LegalCopy.tooLarge);
      expect(map(StateError('boom')).message, ApiError.fallbackMessage);
    });

    test('display names', () {
      expect(documentDisplayName(textDoc), 'Rent agreement');
      expect(documentDisplayName(textDoc.copyWith(title: ' ')), 'RENT AGREEMENT');
      expect(documentDisplayName(const TextDocument(title: '', blocks: [Block(BlockType.paragraph, 'x')])), 'Legal document');
      expect(documentDisplayName(PdfDocument(name: ' ', bytes: _pdf)), 'Legal document');
      expect(documentDisplayName(TextDocument(title: 'x' * 150, blocks: const [])).length, 120);
    });

    test('names are remembered for this run only', () {
      container.read(legalDocNamesProvider.notifier).remember('f1', '  Lease  ');
      container.read(legalDocNamesProvider.notifier).remember('f2', '   ');
      expect(container.read(legalDocNamesProvider), {'f1': 'Lease'});
    });

    test('editor state round-trips and numbers clauses as printed', () {
      final state = toEditorState(textDoc);
      expect(toTextDocument(state), textDoc);
      final starter = starterEditorState();
      expect(starter.blocks.map((b) => b.type), [BlockType.title, BlockType.paragraph]);
      final blocks = [
        const EditorBlock(id: 'a', type: BlockType.numbered, text: ''),
        const EditorBlock(id: 'b', type: BlockType.numbered, text: ''),
        const EditorBlock(id: 'c', type: BlockType.heading, text: ''),
        const EditorBlock(id: 'd', type: BlockType.numbered, text: ''),
      ];
      expect(clauseNumbers(blocks), {'a': 1, 'b': 2, 'd': 1});
      expect(toTextDocument(EditorState(title: ' t ', paper: PaperSize.legal, stampSpace: true, blocks: [const EditorBlock(id: 'x', type: BlockType.pageBreak, text: 'gone')])).blocks.single.text, '');
    });

    test('last edited line from either side', () {
      expect(editedLine('shop', null, 'customer'), isNull);
      expect(editedLine('customer', '2026-12-19T10:12:00Z', 'customer'), startsWith('Last edited by you '));
      expect(editedLine('shop', '2026-12-19T10:12:00Z', 'customer'), startsWith('Last edited by the shop '));
      expect(editedLine('customer', '2026-12-19T10:12:00Z', 'shop'), startsWith('Last edited by the customer '));
    });

    test('PDF data URLs are standard padded base64', () {
      expect(pdfDataUrl(Uint8List.fromList([0xfb, 0xff])), 'data:application/pdf;base64,+/8=');
      expect(pdfDataUrl(Uint8List.fromList(utf8.encode('%PDF-1.4'))), 'data:application/pdf;base64,${base64.encode(utf8.encode('%PDF-1.4'))}');
    });
  });
}

final _pdf = Uint8List.fromList(const [0x25, 0x50, 0x44, 0x46, 0x2d, 0x31, 0x2e, 0x34]);
