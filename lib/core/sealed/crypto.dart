// End-to-end encryption for legal documents (nestPrintbotBackend/client-libs/sealed/crypto.ts; contract: "Legal
// documents" in docs/sealed-documents.md). Every device that a customer or shop sets up has its own X25519
// (encryption) and Ed25519 (signing) key pair; the secret halves never leave the device. A document version is
// encrypted once with a random AES-256-GCM key, and that key is wrapped separately for each device of the customer and
// the shop. PrintBot's servers only ever hold ciphertext, wrapped keys and public keys.
//
// Byte-compatible with the TypeScript (which uses @noble): same AAD and signed-message strings, HKDF salt and info,
// 12-byte nonces, ciphertext || 16-byte tag, base64url everywhere. The primitives come from package:cryptography.
import 'dart:math' show Random;
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import 'encoding.dart';
import 'payload.dart';

/// A device's secret keys, base64url. Stored only on that device.
class DeviceSecretKeys {
  const DeviceSecretKeys({required this.boxSecretKey, required this.signSecretKey});
  final String boxSecretKey, signSecretKey;

  Map<String, String> toJson() => {'box_secret_key': boxSecretKey, 'sign_secret_key': signSecretKey};
}

class DevicePublicKeys {
  const DevicePublicKeys({required this.boxPublicKey, required this.signPublicKey});
  final String boxPublicKey, signPublicKey;

  Map<String, String> toJson() => {'box_public_key': boxPublicKey, 'sign_public_key': signPublicKey};

  @override
  bool operator ==(Object other) => other is DevicePublicKeys && other.boxPublicKey == boxPublicKey && other.signPublicKey == signPublicKey;
  @override
  int get hashCode => Object.hash(boxPublicKey, signPublicKey);
}

/// This device: its id on the server and its secret keys (`{ id } & DeviceSecretKeys`).
class DeviceIdentity extends DeviceSecretKeys {
  const DeviceIdentity({required this.id, required super.boxSecretKey, required super.signSecretKey});
  final String id;

  @override
  Map<String, String> toJson() => {'id': id, ...super.toJson()};
}

/// A device that can receive a document key (from the server's recipient list).
class Recipient {
  const Recipient({required this.id, required this.boxPublicKey});
  final String id, boxPublicKey;
}

/// One device's copy of a version's content key.
class WrappedKey {
  const WrappedKey({required this.deviceId, required this.epk, required this.nonce, required this.wrappedKey});
  final String deviceId, epk, nonce, wrappedKey;

  factory WrappedKey.fromJson(Map<String, Object?> json) => WrappedKey(
        deviceId: '${json['device_id'] ?? ''}',
        epk: '${json['epk'] ?? ''}',
        nonce: '${json['nonce'] ?? ''}',
        wrappedKey: '${json['wrapped_key'] ?? ''}',
      );

  Map<String, String> toJson() => {'device_id': deviceId, 'epk': epk, 'nonce': nonce, 'wrapped_key': wrappedKey};
}

class SealedVersion {
  const SealedVersion({
    required this.kind,
    required this.pageCount,
    required this.nonce,
    required this.ciphertext,
    required this.signature,
    required this.authorDeviceId,
    required this.keys,
  });

  final SealedKind kind;
  final int pageCount;
  final String nonce, ciphertext, signature, authorDeviceId;
  final List<WrappedKey> keys;

  Map<String, Object?> toJson() => {
        'kind': kind.wire,
        'page_count': pageCount,
        'nonce': nonce,
        'ciphertext': ciphertext,
        'signature': signature,
        'author_device_id': authorDeviceId,
        'keys': [for (final k in keys) k.toJson()],
      };
}

enum SealedErrorCode { noKey, badSignature, cannotDecrypt, badInput }

class SealedDocumentError implements Exception {
  const SealedDocumentError(this.code, this.message);
  final SealedErrorCode code;
  final String message;

  /// The TypeScript code: NO_KEY, BAD_SIGNATURE, CANNOT_DECRYPT or BAD_INPUT.
  String get codeName => switch (code) {
        SealedErrorCode.noKey => 'NO_KEY',
        SealedErrorCode.badSignature => 'BAD_SIGNATURE',
        SealedErrorCode.cannotDecrypt => 'CANNOT_DECRYPT',
        SealedErrorCode.badInput => 'BAD_INPUT',
      };

  @override
  String toString() => 'SealedDocumentError($codeName): $message';
}

final Random _random = Random.secure();

/// Crypto-quality random bytes (the platform's CSPRNG).
Uint8List randomBytes(int length) {
  final out = Uint8List(length);
  for (var i = 0; i < length; i++) {
    out[i] = _random.nextInt(256);
  }
  return out;
}

final _x25519 = X25519();
final _ed25519 = Ed25519();
final _aesGcm = AesGcm.with256bits();
final _sha256 = Sha256();
final _hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);

String newDocumentId() => uuidV4(randomBytes);

Future<Uint8List> _x25519PublicKey(List<int> secret) async {
  final pair = await _x25519.newKeyPairFromSeed(secret);
  return Uint8List.fromList((await pair.extractPublicKey()).bytes);
}

Future<Uint8List> _ed25519PublicKey(List<int> seed) async {
  final pair = await _ed25519.newKeyPairFromSeed(seed);
  return Uint8List.fromList((await pair.extractPublicKey()).bytes);
}

/// RFC 7748 X25519, refusing an all-zero result (a low-order public key) as @noble does.
Future<Uint8List> _x25519SharedSecret(List<int> secret, List<int> publicKey) async {
  if (publicKey.length != 32) throw ArgumentError('invalid public key');
  final pair = await _x25519.newKeyPairFromSeed(secret);
  final shared = await _x25519.sharedSecretKey(keyPair: pair, remotePublicKey: SimplePublicKey(publicKey, type: KeyPairType.x25519));
  final bytes = Uint8List.fromList(await shared.extractBytes());
  if (bytes.every((b) => b == 0)) throw ArgumentError('invalid private or public key received');
  return bytes;
}

Future<Uint8List> sha256(List<int> bytes) async => Uint8List.fromList((await _sha256.hash(bytes)).bytes);

Future<Uint8List> _hkdfSha256(List<int> ikm, List<int> salt, List<int> info) async {
  final key = await _hkdf.deriveKey(secretKey: SecretKey(ikm), nonce: salt, info: info);
  return Uint8List.fromList(await key.extractBytes());
}

/// AES-256-GCM encryption, ciphertext || 16-byte tag (as @noble/ciphers' `gcm(...).encrypt`).
Future<Uint8List> _gcmEncrypt(List<int> key, List<int> nonce, List<int> plaintext, [List<int> aad = const []]) async {
  final box = await _aesGcm.encrypt(plaintext, secretKey: SecretKey(key), nonce: nonce, aad: aad);
  return concatBytes([box.cipherText, box.mac.bytes]);
}

Future<Uint8List> _gcmDecrypt(List<int> key, List<int> nonce, Uint8List sealed, [List<int> aad = const []]) async {
  if (sealed.length < 16) throw ArgumentError('ciphertext too short');
  final box = SecretBox(
    Uint8List.sublistView(sealed, 0, sealed.length - 16),
    nonce: nonce,
    mac: Mac(Uint8List.sublistView(sealed, sealed.length - 16)),
  );
  return Uint8List.fromList(await _aesGcm.decrypt(box, secretKey: SecretKey(key), aad: aad));
}

class DeviceKeys {
  const DeviceKeys({required this.secret, required this.public});
  final DeviceSecretKeys secret;
  final DevicePublicKeys public;
}

Future<DeviceKeys> generateDeviceKeys() async {
  final box = randomBytes(32);
  final sign = randomBytes(32);
  return DeviceKeys(
    secret: DeviceSecretKeys(boxSecretKey: toBase64Url(box), signSecretKey: toBase64Url(sign)),
    public: DevicePublicKeys(boxPublicKey: toBase64Url(await _x25519PublicKey(box)), signPublicKey: toBase64Url(await _ed25519PublicKey(sign))),
  );
}

/// Public keys for stored secret keys (to check a stored device still matches what the server knows).
Future<DevicePublicKeys> publicKeysOf(DeviceSecretKeys secret) async => DevicePublicKeys(
      boxPublicKey: toBase64Url(await _x25519PublicKey(fromBase64Url(secret.boxSecretKey))),
      signPublicKey: toBase64Url(await _ed25519PublicKey(fromBase64Url(secret.signSecretKey))),
    );

/// Short code people can compare to check a device's key, e.g. "3F9A 1C07 88B2 D415 6E0C".
Future<String> fingerprint(String publicKey) async {
  final digest = await sha256(fromBase64Url(publicKey));
  final hex = digest.sublist(0, 10).map((b) => b.toRadixString(16).padLeft(2, '0')).join().toUpperCase();
  return [for (var i = 0; i < hex.length; i += 4) hex.substring(i, i + 4)].join(' ');
}

Uint8List _contentAad(String fileId, int version) => utf8Encode('printbot-sealed-v1:$fileId:$version');

Future<Uint8List> _signedMessage(String fileId, int version, SealedKind kind, int pageCount, Uint8List nonce, Uint8List ciphertext) async =>
    concatBytes([utf8Encode('printbot-sealed-sig-v1:$fileId:$version:${kind.wire}:$pageCount:'), await sha256(concatBytes([nonce, ciphertext]))]);

Future<WrappedKey> _wrapKey(String fileId, int version, Uint8List contentKey, Recipient recipient) async {
  final devicePublic = fromBase64Url(recipient.boxPublicKey);
  if (devicePublic.length != 32) throw const SealedDocumentError(SealedErrorCode.badInput, 'Invalid device key');
  final ephemeral = randomBytes(32);
  final epk = await _x25519PublicKey(ephemeral);
  final shared = await _x25519SharedSecret(ephemeral, devicePublic);
  final kek = await _hkdfSha256(shared, concatBytes([epk, devicePublic]), utf8Encode('printbot-sealed-wrap-v1:$fileId:$version:${recipient.id}'));
  final nonce = randomBytes(12);
  final wrapped = await _gcmEncrypt(kek, nonce, contentKey);
  ephemeral.fillRange(0, ephemeral.length, 0);
  return WrappedKey(deviceId: recipient.id, epk: toBase64Url(epk), nonce: toBase64Url(nonce), wrappedKey: toBase64Url(wrapped));
}

Future<Uint8List> _unwrapKey(String fileId, int version, WrappedKey key, DeviceIdentity device) async {
  try {
    final boxSecret = fromBase64Url(device.boxSecretKey);
    final devicePublic = await _x25519PublicKey(boxSecret);
    final epk = fromBase64Url(key.epk);
    final shared = await _x25519SharedSecret(boxSecret, epk);
    final kek = await _hkdfSha256(shared, concatBytes([epk, devicePublic]), utf8Encode('printbot-sealed-wrap-v1:$fileId:$version:${device.id}'));
    return await _gcmDecrypt(kek, fromBase64Url(key.nonce), fromBase64Url(key.wrappedKey));
  } catch (_) {
    throw const SealedDocumentError(SealedErrorCode.cannotDecrypt, "This device's key doesn't open this document");
  }
}

/// Encrypts a document version for the given devices and signs it with the author device.
/// [recipients] must be every active device of the customer and the shop (the server checks).
Future<SealedVersion> sealDocument({
  required String fileId,
  required int version,
  required SealedDocument document,
  required int pageCount,
  required DeviceIdentity author,
  required List<Recipient> recipients,
}) async {
  if (!isUuid(fileId)) throw const SealedDocumentError(SealedErrorCode.badInput, 'Invalid document id');
  if (version < 1) throw const SealedDocumentError(SealedErrorCode.badInput, 'Invalid version');
  if (pageCount < 1) throw const SealedDocumentError(SealedErrorCode.badInput, 'Invalid page count');
  if (recipients.isEmpty) throw const SealedDocumentError(SealedErrorCode.badInput, 'No devices to seal the document for');

  final contentKey = randomBytes(32);
  final nonce = randomBytes(12);
  final ciphertext = await _gcmEncrypt(contentKey, nonce, encodePayload(document), _contentAad(fileId, version));
  final signer = await _ed25519.newKeyPairFromSeed(fromBase64Url(author.signSecretKey));
  final signature = await _ed25519.sign(await _signedMessage(fileId, version, document.kind, pageCount, nonce, ciphertext), keyPair: signer);
  final keys = <WrappedKey>[];
  for (final recipient in recipients) {
    keys.add(await _wrapKey(fileId, version, contentKey, recipient));
  }
  contentKey.fillRange(0, contentKey.length, 0);
  return SealedVersion(
    kind: document.kind,
    pageCount: pageCount,
    nonce: toBase64Url(nonce),
    ciphertext: toBase64Url(ciphertext),
    signature: toBase64Url(signature.bytes),
    authorDeviceId: author.id,
    keys: keys,
  );
}

class OpenedVersion {
  const OpenedVersion({required this.document, required this.contentKey});
  final SealedDocument document;

  /// The version's content key, to share it with new devices. Zero it when done.
  final Uint8List contentKey;
}

/// Checks the author's signature, then decrypts. Returns the content key too, to share it with new devices.
Future<OpenedVersion> openDocument({
  required String fileId,
  required int version,
  required SealedKind kind,
  required int pageCount,
  required String nonce,
  required String ciphertext,
  required String signature,

  /// Signing key of the device that saved this version (from the server).
  required String authorSignPublicKey,
  required WrappedKey key,
  required DeviceIdentity device,
}) async {
  final nonceBytes = fromBase64Url(nonce);
  final ciphertextBytes = fromBase64Url(ciphertext);
  var valid = false;
  try {
    valid = await _ed25519.verify(
      await _signedMessage(fileId, version, kind, pageCount, nonceBytes, ciphertextBytes),
      signature: Signature(fromBase64Url(signature), publicKey: SimplePublicKey(fromBase64Url(authorSignPublicKey), type: KeyPairType.ed25519)),
    );
  } catch (_) {
    valid = false;
  }
  if (!valid) {
    throw const SealedDocumentError(
      SealedErrorCode.badSignature,
      "This document's signature doesn't match. It may have been changed outside PrintBot, so it wasn't opened.",
    );
  }

  final contentKey = await _unwrapKey(fileId, version, key, device);
  final Uint8List plaintext;
  try {
    plaintext = await _gcmDecrypt(contentKey, nonceBytes, ciphertextBytes, _contentAad(fileId, version));
  } catch (_) {
    throw const SealedDocumentError(SealedErrorCode.cannotDecrypt, "This document couldn't be decrypted");
  }
  final document = decodePayload(plaintext);
  if (document.kind != kind) throw const SealedDocumentError(SealedErrorCode.badInput, 'Document kind mismatch');
  return OpenedVersion(document: document, contentKey: contentKey);
}

/// Wraps an opened version's content key for devices that were set up after it was saved.
Future<List<WrappedKey>> shareWithDevices(String fileId, int version, Uint8List contentKey, List<Recipient> recipients) async => [
      for (final recipient in recipients) await _wrapKey(fileId, version, contentKey, recipient),
    ];
