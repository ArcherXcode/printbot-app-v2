import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_error.dart';
import '../../../core/api/json.dart';
import '../../../core/auth/session.dart';
import '../../../core/sealed/sealed.dart';

/// Legal documents (end-to-end encrypted) and the devices that can open them (expoPrintbotApp
/// lib/assetHooksApis/sealed/api.ts; nestPrintbotBackend/docs/sealed-documents.md). Only ciphertext, public keys and
/// wrapped keys cross the wire.

/// A device set up for secure documents (public keys only).
class SecureDevice {
  const SecureDevice({
    required this.id,
    required this.label,
    required this.boxPublicKey,
    required this.signPublicKey,
    required this.fingerprint,
    required this.createdAt,
    this.lastUsedAt,
  });

  factory SecureDevice.fromJson(Json json) => SecureDevice(
        id: asString(json['id']) ?? '',
        label: asString(json['label']) ?? '',
        boxPublicKey: asString(json['box_public_key']) ?? '',
        signPublicKey: asString(json['sign_public_key']) ?? '',
        fingerprint: asString(json['fingerprint']) ?? '',
        createdAt: asString(json['created_at']) ?? '',
        lastUsedAt: asString(json['last_used_at']),
      );

  /// [fingerprint]: worked out here for the account's own devices ([SealedApi.listSecureDevices]); elsewhere the server's.
  final String id, label, boxPublicKey, signPublicKey, fingerprint, createdAt;
  final String? lastUsedAt;
}

class SealedRecipients {
  const SealedRecipients({this.vendorId, this.vendorName, required this.customerDevices, required this.shopDevices});

  factory SealedRecipients.fromJson(Json json) => SealedRecipients(
        vendorId: asString(json['vendor_id']),
        vendorName: asString(json['vendor_name']),
        customerDevices: asJsonList(json['customer_devices']).map(SecureDevice.fromJson).toList(),
        shopDevices: asJsonList(json['shop_devices']).map(SecureDevice.fromJson).toList(),
      );

  final String? vendorId, vendorName;
  final List<SecureDevice> customerDevices, shopDevices;
}

/// "customer" or "shop".
typedef SealedSide = String;

/// `SealedFile`: what the server knows about a legal document (never its title, name or content).
class SealedFile {
  const SealedFile({
    required this.fileId,
    required this.kind,
    required this.version,
    required this.pageCount,
    required this.size,
    required this.vendorId,
    this.vendorName,
    required this.createdAt,
    required this.expiresAt,
    this.editedBy,
    this.editedAt,
    this.authorDeviceId,
    required this.canEdit,
    this.lockReason,
    this.orderId,
    this.orderStatus,
    this.paidPages,
    this.missingKeyDeviceIds = const [],
  });

  factory SealedFile.fromJson(Json json) => SealedFile(
        fileId: asString(json['file_id']) ?? '',
        kind: SealedKind.fromWire(json['kind']) ?? SealedKind.text,
        version: asInt(json['version']) ?? 1,
        pageCount: asInt(json['page_count']) ?? 0,
        size: asInt(json['size']) ?? 0,
        vendorId: asString(json['vendor_id']) ?? '',
        vendorName: asString(json['vendor_name']),
        createdAt: asString(json['created_at']) ?? '',
        expiresAt: asString(json['expires_at']) ?? '',
        editedBy: asString(json['edited_by']),
        editedAt: asString(json['edited_at']),
        authorDeviceId: asString(json['author_device_id']),
        canEdit: json['can_edit'] == true,
        lockReason: asString(json['lock_reason']),
        orderId: asString(json['order_id']),
        orderStatus: asString(json['order_status']),
        paidPages: asInt(json['paid_pages']),
        missingKeyDeviceIds: (json['missing_key_device_ids'] is List ? json['missing_key_device_ids'] as List : const []).whereType<String>().toList(),
      );

  final String fileId, vendorId, createdAt, expiresAt;
  final SealedKind kind;
  final int version, pageCount, size;
  final String? vendorName, editedBy, editedAt, authorDeviceId, lockReason, orderId, orderStatus;
  final bool canEdit;
  final int? paidPages;
  final List<String> missingKeyDeviceIds;
}

class SealedAuthorDevice {
  const SealedAuthorDevice({required this.id, required this.label, required this.signPublicKey, required this.owner});
  final String id, label, signPublicKey;
  final SealedSide owner;
}

class SealedContent {
  const SealedContent({
    required this.fileId,
    required this.version,
    required this.kind,
    required this.pageCount,
    required this.nonce,
    required this.ciphertext,
    required this.signature,
    this.authorDevice,
    this.key,
    this.missingKeyDeviceIds,
  });

  factory SealedContent.fromJson(Json json) {
    final author = json['author_device'] is Map ? asJson(json['author_device']) : null;
    final key = json['key'] is Map ? asJson(json['key']) : null;
    final missing = json['missing_key_device_ids'];
    return SealedContent(
      fileId: asString(json['file_id']) ?? '',
      version: asInt(json['version']) ?? 1,
      kind: SealedKind.fromWire(json['kind']) ?? SealedKind.text,
      pageCount: asInt(json['page_count']) ?? 0,
      nonce: asString(json['nonce']) ?? '',
      ciphertext: asString(json['ciphertext']) ?? '',
      signature: asString(json['signature']) ?? '',
      authorDevice: author == null
          ? null
          : SealedAuthorDevice(
              id: asString(author['id']) ?? '',
              label: asString(author['label']) ?? '',
              signPublicKey: asString(author['sign_public_key']) ?? '',
              owner: asString(author['owner']) ?? 'customer',
            ),
      key: key == null ? null : WrappedKey.fromJson(key),
      missingKeyDeviceIds: missing is List ? missing.whereType<String>().toList() : null,
    );
  }

  final String fileId, nonce, ciphertext, signature;
  final int version, pageCount;
  final SealedKind kind;
  final SealedAuthorDevice? authorDevice;

  /// Null when this device has no key for the current version (it was set up later).
  final WrappedKey? key;

  /// Devices (either side) without a key for this version; newer APIs send it here too.
  final List<String>? missingKeyDeviceIds;
}

const _sealedTimeout = Duration(minutes: 3);

String _id(String value) => Uri.encodeComponent(value);

class SealedApi {
  const SealedApi(this._client);
  final ApiClient _client;

  Future<List<SecureDevice>> listSecureDevices() async {
    final data = asJson(await _client.get('/secure-devices'));
    // This phone's keys are deleted when it isn't on the list, so a reply without one must never read as "no devices".
    final items = data['items'];
    if (items is! List) throw const ApiError(code: 'UNKNOWN', message: 'The device list is missing from the reply.');
    return [for (final json in asJsonList(items)) SecureDevice.fromJson({...json, 'fingerprint': await _code(json['box_public_key'])})];
  }

  /// Worked out from the key itself, so the code people compare can't be made up by the server.
  static Future<String> _code(Object? boxPublicKey) async {
    try {
      return await fingerprint(asString(boxPublicKey) ?? '');
    } catch (_) {
      return '';
    }
  }

  /// `POST /secure-devices`. A wrong password comes back as `WRONG_PASSWORD` (400, or 401 from older APIs): it is never
  /// treated as an expired session or retried. Only a 401 without that code refreshes the session and tries once more.
  Future<SecureDevice> registerSecureDevice({required String label, required String boxPublicKey, required String signPublicKey, required String password}) async {
    final body = {'label': label, 'box_public_key': boxPublicKey, 'sign_public_key': signPublicKey, 'password': password};
    try {
      return SecureDevice.fromJson(asJson(await _client.send('POST', '/secure-devices', body: body, retryOn401: false)));
    } on ApiError catch (error) {
      if (error.status == 401 && error.reason != 'WRONG_PASSWORD') {
        return SecureDevice.fromJson(asJson(await _client.post('/secure-devices', body)));
      }
      rethrow;
    }
  }

  Future<void> removeSecureDevice(String deviceId) => _client.delete('/secure-devices/${_id(deviceId)}');

  Future<SealedRecipients> getNewDocumentRecipients(String vendorId) async =>
      SealedRecipients.fromJson(asJson(await _client.get('/sealed-files/recipients', query: {'vendor_id': vendorId})));

  Future<SealedFile> createSealedFile(String fileId, String vendorId, SealedVersion version) async {
    final body = {
      'id': fileId,
      'vendor_id': vendorId,
      'kind': version.kind.wire,
      'page_count': version.pageCount,
      'nonce': version.nonce,
      'ciphertext': version.ciphertext,
      'signature': version.signature,
      'author_device_id': version.authorDeviceId,
      'keys': [for (final k in version.keys) k.toJson()],
    };
    return SealedFile.fromJson(asJson(await _client.send('POST', '/sealed-files', body: body, timeout: _sealedTimeout)));
  }

  Future<SealedFile> getSealedFile(String fileId) async => SealedFile.fromJson(asJson(await _client.get('/sealed-files/${_id(fileId)}')));

  Future<SealedRecipients> getSealedFileRecipients(String fileId) async =>
      SealedRecipients.fromJson(asJson(await _client.get('/sealed-files/${_id(fileId)}/recipients')));

  Future<SealedContent> getSealedContent(String fileId, String deviceId) async => SealedContent.fromJson(
        asJson(await _client.send('GET', '/sealed-files/${_id(fileId)}/content', query: {'device_id': deviceId}, timeout: _sealedTimeout)),
      );

  /// `PUT /sealed-files/:id`. The kind is fixed per document, so it isn't sent (the API rejects unknown fields).
  Future<SealedFile> updateSealedFile(String fileId, int baseVersion, SealedVersion version) async {
    final body = {
      'base_version': baseVersion,
      'page_count': version.pageCount,
      'nonce': version.nonce,
      'ciphertext': version.ciphertext,
      'signature': version.signature,
      'author_device_id': version.authorDeviceId,
      'keys': [for (final k in version.keys) k.toJson()],
    };
    return SealedFile.fromJson(asJson(await _client.send('PUT', '/sealed-files/${_id(fileId)}', body: body, timeout: _sealedTimeout)));
  }

  Future<void> addSealedKeys(String fileId, {required int version, required List<WrappedKey> keys}) =>
      _client.post('/sealed-files/${_id(fileId)}/keys', {'version': version, 'keys': [for (final k in keys) k.toJson()]});

  Future<void> deleteSealedFile(String fileId) => _client.delete('/sealed-files/${_id(fileId)}');
}

final sealedApiProvider = Provider<SealedApi>((ref) => SealedApi(ref.watch(apiClientProvider)));

/// What the server knows about a legal document (`useSealedFile`): version, pages, who edited it last, whether you
/// can edit it. Screens that show it while it can change refresh it every 20 s.
final legalFileProvider = FutureProvider.autoDispose.family<SealedFile, String>(
  (ref, fileId) => ref.watch(sealedApiProvider).getSealedFile(fileId),
  retry: (count, error) {
    final status = error is ApiError ? (error.status ?? 0) : 0;
    if (status >= 400 && status < 500) return null;
    return count < 1 ? const Duration(seconds: 1) : null;
  },
);
