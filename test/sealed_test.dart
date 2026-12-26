// The Dart port of the sealed-document library (lib/core/sealed) against the TypeScript one
// (reactPrintbotDashboard/src/lib/sealed): its vectors in test/fixtures/sealed_vectors.json must match exactly, the
// documents it sealed must open here, and what this port seals is written to test/fixtures/dart_sealed.json for
// tool/sealed_interop.ts (`bun --no-env-file tool/sealed_interop.ts`) to open with the TypeScript.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart' show Ed25519;
import 'package:flutter_test/flutter_test.dart';
import 'package:printbot/core/sealed/sealed.dart';

Uint8List _hex(String hex) => Uint8List.fromList([for (var i = 0; i < hex.length; i += 2) int.parse(hex.substring(i, i + 2), radix: 16)]);

Map<String, dynamic> _map(Object? value) => (value as Map).cast<String, dynamic>();

DeviceIdentity _device(Map<String, dynamic> vectors, String name, String id) {
  final secret = _map(_map(_map(vectors['devices'])[name])['secret']);
  return DeviceIdentity(id: id, boxSecretKey: secret['box_secret_key'] as String, signSecretKey: secret['sign_secret_key'] as String);
}

String _signPublic(Map<String, dynamic> vectors, String name) => _map(_map(_map(vectors['devices'])[name])['public'])['sign_public_key'] as String;
String _boxPublic(Map<String, dynamic> vectors, String name) => _map(_map(_map(vectors['devices'])[name])['public'])['box_public_key'] as String;

/// Opens a sealed version from the vectors (or written here) with one device's key.
Future<OpenedVersion> _open(String fileId, int version, Map<String, dynamic> sealed, String authorSignPublicKey, DeviceIdentity device, {WrappedKey? key}) {
  final keys = (sealed['keys'] as List).map((k) => WrappedKey.fromJson(_map(k)));
  return openDocument(
    fileId: fileId,
    version: version,
    kind: SealedKind.fromWire(sealed['kind'])!,
    pageCount: sealed['page_count'] as int,
    nonce: sealed['nonce'] as String,
    ciphertext: sealed['ciphertext'] as String,
    signature: sealed['signature'] as String,
    authorSignPublicKey: authorSignPublicKey,
    key: key ?? keys.firstWhere((k) => k.deviceId == device.id),
    device: device,
  );
}

TextDocument _textDoc(Map<String, dynamic> json) => normaliseTextDocument(json);

/// JSON with strings written by [jsonString] (lone surrogates escaped, as JavaScript does), keys in insertion order.
String _json(Object? value) => switch (value) {
      null => 'null',
      String() => jsonString(value),
      bool() || num() => '$value',
      Map() => '{${value.entries.map((e) => '${jsonString(e.key as String)}:${_json(e.value)}').join(',')}}',
      List() => '[${value.map(_json).join(',')}]',
      _ => throw ArgumentError(value),
    };

Future<void> _expectSealedError(Future<Object?> future, SealedErrorCode code, [String? message]) async {
  try {
    await future;
    fail('expected $code');
  } on SealedDocumentError catch (error) {
    expect(error.code, code);
    if (message != null) expect(error.message, message);
  }
}

String _flip(String b64, [int at = 0]) {
  final bytes = fromBase64Url(b64);
  bytes[at] ^= 0x01;
  return toBase64Url(bytes);
}

const _badSignature = "This document's signature doesn't match. It may have been changed outside PrintBot, so it wasn't opened.";
const _wrongKey = "This device's key doesn't open this document";

void main() {
  final vectors = _map(jsonDecode(File('test/fixtures/sealed_vectors.json').readAsStringSync()));
  final fileId = vectors['file_id'] as String;
  final textJson = _map(_map(_map(vectors['payload'])['text'])['doc']);
  final pdfVector = _map(_map(vectors['payload'])['pdf']);
  final author = _device(vectors, 'author', 'dev-author');
  final second = _device(vectors, 'second', 'dev-second');
  final third = _device(vectors, 'third', 'dev-third');

  group('encoding', () {
    test('base64url matches the TypeScript both ways', () {
      for (final item in (vectors['base64url'] as List).map(_map)) {
        expect(toBase64Url(_hex(item['hex'] as String)), item['b64']);
        expect(fromBase64Url(item['b64'] as String), _hex(item['hex'] as String));
      }
    });

    test('decoding accepts standard base64 and padding, refuses the rest', () {
      expect(fromBase64Url('+/8='), Uint8List.fromList([0xfb, 0xff]));
      expect(() => fromBase64Url('A'), throwsA(isA<EncodingError>().having((e) => e.message, 'message', 'Invalid base64url length')));
      expect(() => fromBase64Url('AA*A'), throwsA(isA<EncodingError>().having((e) => e.message, 'message', 'Invalid base64url character')));
    });

    test('UTF-8 keeps a lone surrogate as three bytes, like encoding.ts', () {
      expect(utf8Encode('a\ud800b'), Uint8List.fromList([0x61, 0xed, 0xa0, 0x80, 0x62]));
      expect(utf8Decode(utf8Encode('a\ud800b 😀 ₹')), 'a\ud800b 😀 ₹');
      expect(utf8Encode('😀 ₹ é'), utf8.encode('😀 ₹ é'));
    });

    test('ids', () {
      expect(isUuid(fileId), isTrue);
      expect(isUuid(fileId.toUpperCase()), isFalse);
      final id = newDocumentId();
      expect(isUuid(id), isTrue);
      expect(id[14], '4');
    });
  });

  group('payload', () {
    test('a text document encodes to the same bytes', () {
      expect(toBase64Url(encodePayload(_textDoc(textJson))), _map(_map(vectors['payload'])['text'])['encoded']);
    });

    test('a PDF document encodes to the same bytes', () {
      final doc = PdfDocument(name: pdfVector['name'] as String, bytes: fromBase64Url(pdfVector['bytes_b64'] as String));
      expect(toBase64Url(encodePayload(doc)), pdfVector['encoded']);
    });

    test('decoding gives the documents back', () {
      final text = decodePayload(fromBase64Url(_map(_map(vectors['payload'])['text'])['encoded'] as String)) as TextDocument;
      expect(text, _textDoc(textJson));
      expect(text.toJson(), textJson);
      final pdf = decodePayload(fromBase64Url(pdfVector['encoded'] as String)) as PdfDocument;
      expect(pdf.name, 'lease.pdf');
      expect(toBase64Url(pdf.bytes), pdfVector['bytes_b64']);
      expect(() => decodePayload(Uint8List.fromList([1, 2, 3])), throwsA(isA<PayloadError>()));
    });

    test('JSON strings are written as JSON.stringify writes them', () {
      expect(jsonString('a"b\\c\n\t\b\f\r\u0001\u001f/é😀 '), '"a\\"b\\\\c\\n\\t\\b\\f\\r\\u0001\\u001f/é😀 "');
      expect(jsonString('x\ud800y\udc00'), r'"x\ud800y\udc00"');
    });

    test('untrusted JSON is normalised', () {
      final doc = normaliseTextDocument({
        'title': 'x' * 300,
        'paper': 'Letter',
        'stamp_space': 'yes',
        'blocks': [
          {'type': 'clause', 'text': 'a'},
          {'type': 'page_break'},
          null,
          7,
        ],
      });
      expect(doc.title.length, maxTitleChars);
      expect(doc.paper, PaperSize.a4);
      expect(doc.stampSpace, isFalse);
      expect(doc.blocks, const [Block(BlockType.paragraph, 'a'), Block(BlockType.pageBreak, ''), Block(BlockType.paragraph, ''), Block(BlockType.paragraph, '')]);
    });
  });

  group('layout', () {
    test('toPrintable matches the TypeScript', () {
      for (final item in (vectors['printable'] as List).map(_map)) {
        expect(toPrintable(item['in'] as String), item['out']);
      }
    });

    test('NFC first, as text.normalize("NFC")', () {
      expect(toPrintable('Café Å Å x̖́'), 'Café Å Å x??');
      expect(toNfc('각'), '각');
      expect(unsupportedCharacters(const TextDocument(title: '', blocks: [Block(BlockType.paragraph, 'é ₹ नमस्ते\r\n😀 😀')])), ['न', 'म', 'स', '्', 'त', 'े', '😀']);
    });

    test('the text document prints on the same number of pages', () async {
      expect(await countTextPages(_textDoc(textJson)), vectors['text_pages']);
    });

    test('line and page breaks match the TypeScript (kerning, stamp space, Legal, unicode)', () {
      final kerning = layoutTextDocument(TextDocument(title: 'Kerning', blocks: [Block(BlockType.paragraph, 'AVAILABLE WAVY Toward Yo, Ta We LT AY y. P. F. V. T. ' * 30)]));
      expect(kerning.pages.length, 1);
      expect(kerning.pages[0].length, 368);
      final lastKerning = kerning.pages[0].last as TextOp;
      expect(lastKerning.text, 'Yo, Ta We LT AY y. P. F. V. T. AVAILABLE WAVY Toward Yo, Ta We LT AY y. P. F. V. T.');
      expect(lastKerning.y, 415.89);

      final legal = layoutTextDocument(TextDocument(title: 'Legal', paper: PaperSize.legal, stampSpace: true, blocks: [
        const Block(BlockType.title, 'AFFIDAVIT'),
        const Block(BlockType.heading, 'Terms'),
        for (var i = 0; i < 40; i++)
          Block(i % 3 == 0 ? BlockType.numbered : (i % 3 == 1 ? BlockType.bullet : BlockType.paragraph),
              'Clause $i — the Tenant shall pay ₹$i,000 to the “Owner”.\nSecond line of clause $i.'),
        const Block(BlockType.signature, 'Signature of the Tenant\nName'),
        const Block(BlockType.pageBreak, ''),
      ]));
      expect(legal.pages.length, 3);
      expect(legal.pages[0].length, 34);
      final title = legal.pages[0].first as TextOp;
      expect([title.text, title.x, title.y, title.bold], ['AFFIDAVIT', 263, 636.5354330708661, true]);
      final name = legal.pages.last.last as TextOp;
      expect([name.text, name.x, name.y], ['Name', 425.672, 550]);

      final unicode = layoutTextDocument(TextDocument(title: 'Unicode', blocks: [Block(BlockType.paragraph, 'Café naïve Å नमस्ते 😀  x\ty\r\nz ${'W' * 200}')]));
      expect(unicode.pages[0].length, 8);
      expect((unicode.pages[0].first as TextOp).text, 'Café naïve Å ?????? ? x y');
      expect([(unicode.pages[0].last as TextOp).text, (unicode.pages[0].last as TextOp).y], ['WWWWW', 649.89]);
    });

    test('renders a PDF whose page count reads back', () async {
      final rendered = await renderTextPdf(_textDoc(textJson));
      expect(rendered.pageCount, 2);
      expect(looksLikePdf(rendered.bytes), isTrue);
      expect(await countPdfPages(rendered.bytes), 2);
      expect(await countPdfPages(fromBase64Url(pdfVector['bytes_b64'] as String)), isNull); // no catalog, as pdf-lib
      expect(await countPdfPages(Uint8List.fromList(utf8.encode('not a pdf'))), isNull);
    });

    test('counts the pages of a hand-written PDF with a nested page tree', () async {
      const body = '%PDF-1.4\n1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj\n'
          '2 0 obj << /Type /Pages /Kids [3 0 R 4 0 R] /Count 3 >> endobj\n'
          '3 0 obj << /Type /Page /Parent 2 0 R >> endobj\n'
          '4 0 obj << /Type /Pages /Kids [5 0 R 6 0 R] /Count 2 >> endobj\n'
          '5 0 obj << /Type /Page >> endobj\n6 0 obj << /Type /Page /Contents 7 0 R >> endobj\n'
          '7 0 obj << /Length 5 >>\nstream\nhello\nendstream\nendobj\n'
          'trailer << /Root 1 0 R >>\nstartxref\n0\n%%EOF\n';
      expect(await countPdfPages(Uint8List.fromList(latin1.encode(body))), 3);
    });
  });

  group('device keys', () {
    for (final name in ['author', 'second', 'third']) {
      test('$name: public keys and fingerprints match', () async {
        final device = _map(_map(vectors['devices'])[name]);
        final secret = _map(device['secret']);
        final keys = await publicKeysOf(DeviceSecretKeys(boxSecretKey: secret['box_secret_key'] as String, signSecretKey: secret['sign_secret_key'] as String));
        expect(keys.toJson(), device['public']);
        expect(keys.toJson(), device['public_from_secret']);
        expect(await fingerprint(keys.boxPublicKey), device['box_fingerprint']);
        expect(await fingerprint(keys.signPublicKey), device['sign_fingerprint']);
      });
    }

    test('new keys are 32 bytes and match their public halves', () async {
      final keys = await generateDeviceKeys();
      expect(fromBase64Url(keys.secret.boxSecretKey).length, 32);
      expect(fromBase64Url(keys.public.signPublicKey).length, 32);
      expect(await publicKeysOf(keys.secret), keys.public);
    });
  });

  group('documents sealed by the TypeScript', () {
    final sealedText = _map(_map(vectors['sealed_text'])['sealed']);
    final sealedPdf = _map(_map(vectors['sealed_pdf'])['sealed']);
    final textVersion = _map(vectors['sealed_text'])['version'] as int;
    final pdfVersion = _map(vectors['sealed_pdf'])['version'] as int;

    test('the text document opens on both reading devices', () async {
      for (final device in [author, second]) {
        final opened = await _open(fileId, textVersion, sealedText, _signPublic(vectors, 'author'), device);
        expect(opened.document, _textDoc(textJson));
        expect(opened.contentKey.length, 32);
      }
    });

    test('the PDF document opens', () async {
      final opened = await _open(fileId, pdfVersion, sealedPdf, _signPublic(vectors, 'second'), second);
      final doc = opened.document as PdfDocument;
      expect(doc.name, pdfVector['name']);
      expect(toBase64Url(doc.bytes), pdfVector['bytes_b64']);
    });

    test('the key shared with a third device opens the text document', () async {
      final key = WrappedKey.fromJson(_map((vectors['shared_with_third'] as List).single));
      final opened = await _open(fileId, textVersion, sealedText, _signPublic(vectors, 'author'), third, key: key);
      expect(opened.document, _textDoc(textJson));
    });

    test('the signed message and Ed25519 signature are the TypeScript ones, byte for byte', () async {
      // Ed25519 is deterministic: signing the same message with the author's key gives the vector's signature.
      final message = concatBytes([
        utf8Encode('printbot-sealed-sig-v1:$fileId:$textVersion:text:${sealedText['page_count']}:'),
        await sha256(concatBytes([fromBase64Url(sealedText['nonce'] as String), fromBase64Url(sealedText['ciphertext'] as String)])),
      ]);
      final pair = await Ed25519().newKeyPairFromSeed(fromBase64Url(author.signSecretKey));
      final signature = await Ed25519().sign(message, keyPair: pair);
      expect(toBase64Url(signature.bytes), sealedText['signature']);
      // And a key shared again from here opens it too.
      final opened = await _open(fileId, textVersion, sealedText, _signPublic(vectors, 'author'), author);
      final resealed = await shareWithDevices(fileId, textVersion, opened.contentKey, [Recipient(id: 'dev-third', boxPublicKey: _boxPublic(vectors, 'third'))]);
      final reopened = await _open(fileId, textVersion, sealedText, _signPublic(vectors, 'author'), third, key: resealed.single);
      expect(reopened.document, _textDoc(textJson));
    });

    test('a changed ciphertext, signature, kind or page count is refused', () async {
      final signer = _signPublic(vectors, 'author');
      await _expectSealedError(_open(fileId, textVersion, {...sealedText, 'ciphertext': _flip(sealedText['ciphertext'] as String, 40)}, signer, second), SealedErrorCode.badSignature, _badSignature);
      await _expectSealedError(_open(fileId, textVersion, {...sealedText, 'signature': _flip(sealedText['signature'] as String, 5)}, signer, second), SealedErrorCode.badSignature, _badSignature);
      await _expectSealedError(_open(fileId, textVersion, {...sealedText, 'nonce': _flip(sealedText['nonce'] as String)}, signer, second), SealedErrorCode.badSignature, _badSignature);
      await _expectSealedError(_open(fileId, textVersion, {...sealedText, 'page_count': 3}, signer, second), SealedErrorCode.badSignature, _badSignature);
      await _expectSealedError(_open(fileId, textVersion, {...sealedText, 'kind': 'pdf'}, signer, second), SealedErrorCode.badSignature, _badSignature);
      await _expectSealedError(_open(fileId, textVersion + 1, sealedText, signer, second), SealedErrorCode.badSignature, _badSignature);
      await _expectSealedError(_open(fileId, textVersion, sealedText, _signPublic(vectors, 'second'), second), SealedErrorCode.badSignature, _badSignature);
      await _expectSealedError(_open(fileId, textVersion, {...sealedText, 'signature': 'AAAA'}, signer, second), SealedErrorCode.badSignature, _badSignature);
    });

    test("a wrapped key that isn't this device's is refused", () async {
      final signer = _signPublic(vectors, 'author');
      final keys = (sealedText['keys'] as List).map((k) => WrappedKey.fromJson(_map(k))).toList();
      final authorsKey = keys.firstWhere((k) => k.deviceId == 'dev-author');
      final secondsKey = keys.firstWhere((k) => k.deviceId == 'dev-second');
      await _expectSealedError(_open(fileId, textVersion, sealedText, signer, second, key: authorsKey), SealedErrorCode.cannotDecrypt, _wrongKey);
      await _expectSealedError(_open(fileId, textVersion, sealedText, signer, third, key: secondsKey), SealedErrorCode.cannotDecrypt, _wrongKey);
      final damaged = WrappedKey(deviceId: secondsKey.deviceId, epk: secondsKey.epk, nonce: secondsKey.nonce, wrappedKey: _flip(secondsKey.wrappedKey, 3));
      await _expectSealedError(_open(fileId, textVersion, sealedText, signer, second, key: damaged), SealedErrorCode.cannotDecrypt, _wrongKey);
      final lowOrder = WrappedKey(deviceId: secondsKey.deviceId, epk: toBase64Url(Uint8List(32)), nonce: secondsKey.nonce, wrappedKey: secondsKey.wrappedKey);
      await _expectSealedError(_open(fileId, textVersion, sealedText, signer, second, key: lowOrder), SealedErrorCode.cannotDecrypt, _wrongKey);
    });
  });

  group('sealing in Dart', () {
    final recipients = [
      Recipient(id: 'dev-author', boxPublicKey: _boxPublic(vectors, 'author')),
      Recipient(id: 'dev-second', boxPublicKey: _boxPublic(vectors, 'second')),
    ];

    test('refuses bad input', () async {
      final doc = _textDoc(textJson);
      await _expectSealedError(sealDocument(fileId: 'not-a-uuid', version: 1, document: doc, pageCount: 1, author: author, recipients: recipients), SealedErrorCode.badInput, 'Invalid document id');
      await _expectSealedError(sealDocument(fileId: fileId, version: 0, document: doc, pageCount: 1, author: author, recipients: recipients), SealedErrorCode.badInput, 'Invalid version');
      await _expectSealedError(sealDocument(fileId: fileId, version: 1, document: doc, pageCount: 0, author: author, recipients: recipients), SealedErrorCode.badInput, 'Invalid page count');
      await _expectSealedError(sealDocument(fileId: fileId, version: 1, document: doc, pageCount: 1, author: author, recipients: const []), SealedErrorCode.badInput, 'No devices to seal the document for');
      await _expectSealedError(
        sealDocument(fileId: fileId, version: 1, document: doc, pageCount: 1, author: author, recipients: const [Recipient(id: 'x', boxPublicKey: 'AAAA')]),
        SealedErrorCode.badInput,
        'Invalid device key',
      );
    });

    test('seals documents that reopen here and writes them for the TypeScript check', () async {
      final tricky = TextDocument(
        title: 'Rental agreement – Flat 4B “Ü” \\ "quoted"',
        paper: PaperSize.legal,
        blocks: [
          const Block(BlockType.title, 'LEASE 😀'),
          const Block(BlockType.heading, 'Café ₹ नमस्ते'),
          const Block(BlockType.paragraph, 'Control \u0001 tab\t newline\n CR\r lone \ud800 surrogate, back\\slash, </script>  '),
          const Block(BlockType.numbered, ''),
          const Block(BlockType.bullet, '•'),
          const Block(BlockType.pageBreak, ''),
          const Block(BlockType.signature, 'Signature of the Tenant'),
        ],
      );
      final rendered = await renderTextPdf(_textDoc(textJson));
      final documents = <(int, SealedDocument, int)>[
        (1, _textDoc(textJson), await countTextPages(_textDoc(textJson))),
        (2, tricky, await countTextPages(tricky)),
        (3, PdfDocument(name: 'lease.pdf', bytes: fromBase64Url(pdfVector['bytes_b64'] as String)), 1),
        (4, PdfDocument(name: 'Rent agreement (printed).pdf', bytes: rendered.bytes), rendered.pageCount),
      ];

      final items = <Map<String, Object?>>[];
      for (final (version, document, pageCount) in documents) {
        final sealed = await sealDocument(fileId: fileId, version: version, document: document, pageCount: pageCount, author: author, recipients: recipients);
        expect(sealed.keys.map((k) => k.deviceId), ['dev-author', 'dev-second']);
        expect(fromBase64Url(sealed.nonce).length, 12);
        expect(fromBase64Url(sealed.keys.first.nonce).length, 12);
        expect(fromBase64Url(sealed.keys.first.wrappedKey).length, 48);
        expect(fromBase64Url(sealed.signature).length, 64);

        for (final device in [second, author]) {
          final opened = await _open(fileId, version, _map(sealed.toJson()), _signPublic(vectors, 'author'), device);
          switch ((opened.document, document)) {
            case (TextDocument a, TextDocument b):
              expect(a, b);
            case (PdfDocument a, PdfDocument b):
              expect(a.name, b.name);
              expect(a.bytes, b.bytes);
            default:
              fail('kind changed');
          }
          if (device == second && version == 2) {
            final shared = await shareWithDevices(fileId, version, opened.contentKey, [Recipient(id: 'dev-third', boxPublicKey: _boxPublic(vectors, 'third'))]);
            final byThird = await _open(fileId, version, _map(sealed.toJson()), _signPublic(vectors, 'author'), third, key: shared.single);
            expect(byThird.document, document);
          }
        }

        items.add({
          'version': version,
          'sealed': sealed.toJson(),
          'expected': switch (document) {
            TextDocument() => document.toJson(),
            PdfDocument() => {'kind': 'pdf', 'name': document.name, 'bytes': toBase64Url(document.bytes)},
          },
        });
      }

      final output = {
        'source': 'flutterPrintbotApp test/sealed_test.dart (Dart port of reactPrintbotDashboard/src/lib/sealed)',
        'file_id': fileId,
        'author_sign_public_key': _signPublic(vectors, 'author'),
        'reader': second.toJson(),
        'documents': items,
      };
      File('test/fixtures/dart_sealed.json').writeAsStringSync('${_json(output)}\n');
    });
  });
}
