import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import '../theme/design.dart';

/// A design file as the API serves it (`GET /v1/api/app/design`, 200) and as the app keeps it: the signed payload (base64
/// of the canonical JSON), its Ed25519 signature, the signing key's id, the version, and the ETag it came with.
class DesignEnvelope {
  const DesignEnvelope({required this.version, required this.versionId, required this.schemaVersion, required this.keyId, required this.payload, required this.signature, this.etag});

  final int version;
  final String versionId;
  final int schemaVersion;
  final String keyId;

  /// base64 of the exact bytes that were signed.
  final String payload;

  /// base64 of the 64-byte signature.
  final String signature;
  final String? etag;

  /// The 200 answer's `data` (or a kept file); null when a field is missing or of the wrong type.
  static DesignEnvelope? tryParse(Object? json, {String? etag}) {
    if (json is! Map) return null;
    final version = json['version'], versionId = json['version_id'], schema = json['schema_version'], keyId = json['key_id'];
    final payload = json['payload'], signature = json['signature'];
    if (version is! int || versionId is! String || schema is! int || keyId is! String || payload is! String || signature is! String) return null;
    final kept = json['etag'];
    return DesignEnvelope(version: version, versionId: versionId, schemaVersion: schema, keyId: keyId, payload: payload, signature: signature, etag: etag ?? (kept is String ? kept : null));
  }

  /// What the app keeps (about 5 KB): never re-encoded, so the signature still checks at the next start.
  Map<String, Object?> toJson() => {
        'version': version,
        'version_id': versionId,
        'schema_version': schemaVersion,
        'key_id': keyId,
        'payload': payload,
        'signature': signature,
        if (etag != null) 'etag': etag,
      };

  DesignEnvelope withEtag(String? value) =>
      DesignEnvelope(version: version, versionId: versionId, schemaVersion: schemaVersion, keyId: keyId, payload: payload, signature: signature, etag: value);
}

/// Why a design file was discarded, in the order the checks run (docs/design-files.md, "Verifying").
enum DesignProblem {
  /// 1. Its key id isn't one this build trusts.
  unknownKey,

  /// 2. The payload or signature isn't base64 of the right length, or the trusted key isn't a 32-byte key.
  badEncoding,

  /// 2. The signature doesn't verify over the payload's bytes with the trusted key.
  badSignature,

  /// 3. The signed bytes aren't UTF-8 JSON (an object).
  badJson,

  /// 3. A schema version this build doesn't read.
  wrongSchema,

  /// 3. The signed version or version id isn't the envelope's.
  versionMismatch,

  /// 3. Not meant for this platform or app version.
  wrongTarget,

  /// 4. A value is missing, malformed or out of range.
  badValues,
}

/// The result of checking a file: the design, or why it was discarded.
class DesignCheck {
  const DesignCheck.ok(DesignEnvelope this.envelope, PbDesign this.design)
      : problem = null,
        detail = null;
  const DesignCheck.failed(DesignProblem this.problem, [this.detail])
      : envelope = null,
        design = null;

  final DesignEnvelope? envelope;
  final PbDesign? design;
  final DesignProblem? problem;
  final String? detail;
  bool get ok => design != null;

  @override
  String toString() => ok ? 'DesignCheck.ok(${design!.label})' : 'DesignCheck.failed(${problem!.name}${detail != null ? ': $detail' : ''})';
}

/// `MAJOR.MINOR.PATCH` with an optional `+build` (ignored); null when it isn't one.
(int, int, int)? parseAppVersion(String? text) {
  final match = RegExp(r'^(\d{1,4})\.(\d{1,4})\.(\d{1,4})(\+[0-9A-Za-z.-]*)?$').firstMatch(text?.trim() ?? '');
  if (match == null) return null;
  return (int.parse(match[1]!), int.parse(match[2]!), int.parse(match[3]!));
}

int _compareVersions((int, int, int) a, (int, int, int) b) {
  if (a.$1 != b.$1) return a.$1.compareTo(b.$1);
  if (a.$2 != b.$2) return a.$2.compareTo(b.$2);
  return a.$3.compareTo(b.$3);
}

/// Checks design files before anything of them is used: all must pass, in this order, or the file is discarded whole.
///  1. `key_id` is one of [trustedKeys];
///  2. Ed25519 over the base64-decoded payload bytes (never re-encoded JSON) with that key;
///  3. the bytes are UTF-8 JSON; `schema_version` is one this build reads; `version` and `version_id` are the
///     envelope's; `target.platforms` lists [platform] and [appVersion] is within `target.min_app_version` /
///     `max_app_version` when they are set;
///  4. every value the app uses is present and within its range ([PbDesign.fromJson]).
class DesignVerifier {
  DesignVerifier({required this.trustedKeys, required this.platform, required this.appVersion});

  /// key id → base64 Ed25519 public key (lib/core/design/trusted_keys.dart).
  final Map<String, String> trustedKeys;

  /// `android` or `ios`.
  final String platform;
  final String appVersion;

  static final _ed25519 = Ed25519();

  Future<DesignCheck> verify(DesignEnvelope file) async {
    // 1. A key this build trusts.
    final publicKeyText = trustedKeys[file.keyId];
    if (publicKeyText == null) return DesignCheck.failed(DesignProblem.unknownKey, file.keyId);

    // 2. The signature over the exact bytes that were signed.
    final Uint8List payload, signature, publicKey;
    try {
      payload = base64.decode(file.payload);
      signature = base64.decode(file.signature);
      publicKey = base64.decode(publicKeyText);
    } on FormatException {
      return const DesignCheck.failed(DesignProblem.badEncoding);
    }
    if (signature.length != 64 || publicKey.length != 32) return const DesignCheck.failed(DesignProblem.badEncoding);
    final bool signed;
    try {
      signed = await _ed25519.verify(payload, signature: Signature(signature, publicKey: SimplePublicKey(publicKey, type: KeyPairType.ed25519)));
    } catch (_) {
      return const DesignCheck.failed(DesignProblem.badSignature);
    }
    if (!signed) return const DesignCheck.failed(DesignProblem.badSignature);

    // 3. Parse, then: a schema this build reads, the envelope's version, this app.
    final Map<String, Object?> doc;
    try {
      final decoded = jsonDecode(utf8.decode(payload));
      if (decoded is! Map<String, Object?>) return const DesignCheck.failed(DesignProblem.badJson);
      doc = decoded;
    } on FormatException {
      return const DesignCheck.failed(DesignProblem.badJson);
    }
    final schema = doc['schema_version'];
    if (schema is! int || !designSchemaVersions.contains(schema) || schema != file.schemaVersion) {
      return DesignCheck.failed(DesignProblem.wrongSchema, '$schema');
    }
    if (doc['version'] != file.version || doc['version_id'] != file.versionId) return const DesignCheck.failed(DesignProblem.versionMismatch);
    final targetProblem = _targetProblem(doc['target']);
    if (targetProblem != null) return DesignCheck.failed(DesignProblem.wrongTarget, targetProblem);

    // 4. Every value present and in range; the file is applied whole or not at all.
    try {
      return DesignCheck.ok(file, PbDesign.fromJson(doc, version: file.version, versionId: file.versionId));
    } on DesignFormatException catch (e) {
      return DesignCheck.failed(DesignProblem.badValues, '${e.path}: ${e.message}');
    }
  }

  String? _targetProblem(Object? target) {
    if (target is! Map) return 'no target';
    final platforms = target['platforms'];
    if (platforms is! List || !platforms.contains(platform)) return 'not for $platform';
    final app = parseAppVersion(appVersion);
    for (final (key, sign) in [('min_app_version', 1), ('max_app_version', -1)]) {
      final bound = target[key];
      if (bound == null) continue;
      final limit = bound is String ? parseAppVersion(bound) : null;
      if (limit == null) return '$key is not a version';
      // An app that doesn't know its own version can't be inside a range.
      if (app == null) return 'the app version is unknown';
      if (_compareVersions(app, limit) * sign < 0) return '$appVersion is outside $key $bound';
    }
    return null;
  }
}
