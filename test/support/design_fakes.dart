import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' show sha256;
import 'package:cryptography/cryptography.dart';
import 'package:printbot/core/design/design_file.dart';
import 'package:printbot/core/design/design_runtime.dart';
import 'package:printbot/core/theme/design.dart';

/// Design files for tests (docs/design-files.md): the server's built-in design and a clearly different published one
/// (both from test/fixtures, the second checked by the server's own rules: no structure, range or contrast problem),
/// files signed the way the server signs them, and a fake endpoint.

Map<String, Object?> _fixture(String name) => (jsonDecode(File('test/fixtures/$name').readAsStringSync()) as Map).cast<String, Object?>();

/// The server's built-in design (`printbot` cPanel metadata `defaults`, pb-design `schema::defaults()`).
Map<String, Object?> builtInDesignJson() => _fixture('design_builtin.json');

/// A published design that changes every group: a teal palette in both themes, other radii and spacing, larger type,
/// pill buttons (28 dp small), outlined cards, 52 dp fields with a 3 dp ring, 48 dp rounded filled chips and rows (the
/// schema's floor), a 72 dp tab bar.
Map<String, Object?> tealDesignJson() => _fixture('design_teal.json');

PbDesign tealDesign({int version = 7, String versionId = '00000000-0000-4000-8000-000000000007'}) =>
    PbDesign.fromJson(tealDesignJson(), version: version, versionId: versionId);

/// A deep copy of [json] with [path] (dotted; `sections.` keys keep their dots) set to [value], or removed when
/// [remove] is true.
Map<String, Object?> withValue(Map<String, Object?> json, String path, Object? value, {bool remove = false}) {
  final copy = (jsonDecode(jsonEncode(json)) as Map).cast<String, Object?>();
  final parts = path.startsWith('sections.') ? ['sections', path.substring('sections.'.length)] : path.split('.');
  Map<String, Object?> map = copy;
  for (final part in parts.take(parts.length - 1)) {
    map = (map[part] as Map).cast<String, Object?>();
  }
  if (remove) {
    map.remove(parts.last);
  } else {
    map[parts.last] = value;
  }
  return copy;
}

/// JSON with object keys sorted (RFC 8785 for the values a design file holds), as the server signs it.
String canonicalJson(Object? value) {
  if (value is Map) {
    final keys = value.keys.cast<String>().toList()..sort();
    return '{${keys.map((k) => '${jsonEncode(k)}:${canonicalJson(value[k])}').join(',')}}';
  }
  if (value is List) return '[${value.map(canonicalJson).join(',')}]';
  return jsonEncode(value);
}

/// An Ed25519 key that signs design files as the server does; [keyId] is the first 8 bytes of SHA-256 of the public
/// key, in hex.
class TestSigner {
  TestSigner._(this._pair, this.publicKey, this.keyId);

  static Future<TestSigner> fromSeed(int seedByte) async {
    final pair = await Ed25519().newKeyPairFromSeed(List.filled(32, seedByte));
    final publicKey = (await pair.extractPublicKey()).bytes;
    final id = sha256.convert(publicKey).bytes.take(8).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return TestSigner._(pair, base64.encode(publicKey), id);
  }

  final SimpleKeyPair _pair;

  /// base64, as the app's trusted-key list holds it.
  final String publicKey;
  final String keyId;

  Map<String, String> get trusted => {keyId: publicKey};

  Future<String> signBytes(List<int> bytes) async => base64.encode((await Ed25519().sign(bytes, keyPair: _pair)).bytes);

  /// [design] published as [version]: the signed document is the design plus version, id, publication time and target
  /// (backend pb-design `signed_document`), as canonical JSON. [doc] edits the document before it is signed.
  Future<DesignEnvelope> publish(
    Map<String, Object?> design, {
    int version = 7,
    String? versionId,
    List<String> platforms = const ['android'],
    String? minAppVersion,
    String? maxAppVersion,
    String? etag,
    String? keyId,
    void Function(Map<String, Object?> doc)? doc,
  }) async {
    final id = versionId ?? '00000000-0000-4000-8000-${version.toString().padLeft(12, '0')}';
    final document = {
      ...design,
      'version': version,
      'version_id': id,
      'published_at': '2026-12-23T10:00:00.000Z',
      'target': {'platforms': platforms, 'min_app_version': minAppVersion, 'max_app_version': maxAppVersion},
    };
    doc?.call(document);
    final bytes = utf8.encode(canonicalJson(document));
    return DesignEnvelope(
      version: version,
      versionId: id,
      schemaVersion: 1,
      keyId: keyId ?? this.keyId,
      payload: base64.encode(bytes),
      signature: await signBytes(bytes),
      etag: etag ?? '"pbd-$version-${sha256.convert(bytes).toString().substring(0, 16)}-${this.keyId.substring(0, 8)}"',
    );
  }
}

/// A request the fake endpoint saw.
class DesignRequest {
  const DesignRequest(this.platform, this.appVersion, this.installId, this.schema, this.etag);
  final String platform, appVersion, installId;
  final int schema;
  final String? etag;
}

/// The design endpoint, answering from [answers] in order (then [fallback]).
class FakeDesignSource implements DesignSource {
  FakeDesignSource([List<DesignAnswer>? answers]) : answers = answers ?? [];
  final List<DesignAnswer> answers;
  DesignAnswer fallback = const DesignAnswer.failed('offline');
  final requests = <DesignRequest>[];

  void reply(DesignAnswer answer) => answers.add(answer);

  @override
  Future<DesignAnswer> fetch({required String platform, required String appVersion, required String installId, required int schema, String? etag}) async {
    requests.add(DesignRequest(platform, appVersion, installId, schema, etag));
    await Future<void>.delayed(Duration.zero);
    return answers.isEmpty ? fallback : answers.removeAt(0);
  }
}

DesignAnswer ok(DesignEnvelope file, {Duration maxAge = const Duration(seconds: 300)}) => DesignAnswer(DesignAnswerKind.file, file: file, maxAge: maxAge);
const notModified = DesignAnswer(DesignAnswerKind.notModified, maxAge: Duration(seconds: 300));
const noContent = DesignAnswer(DesignAnswerKind.noContent, maxAge: Duration(seconds: 300));

/// A clock tests move by hand.
class TestClock {
  TestClock([DateTime? start]) : now = start ?? DateTime(2026, 12, 23, 10);
  DateTime now;
  DateTime call() => now;
  void advance(Duration by) => now = now.add(by);
}
