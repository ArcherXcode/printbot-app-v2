// What goes inside a sealed document, before encryption (nestPrintbotBackend/client-libs/sealed/payload.ts):
//   "PBSD" + 0x01 + u32 big-endian header length + header JSON (UTF-8) + body bytes.
// Text documents keep everything in the header; PDFs carry their bytes in the body.
import 'dart:convert' show jsonDecode;
import 'dart:typed_data';

import 'encoding.dart';

enum BlockType {
  title('title'),
  heading('heading'),
  paragraph('paragraph'),
  numbered('numbered'),
  bullet('bullet'),
  signature('signature'),
  pageBreak('page_break');

  const BlockType(this.wire);

  /// The name in the document format ("page_break").
  final String wire;

  static BlockType? fromWire(Object? value) {
    for (final type in values) {
      if (type.wire == value) return type;
    }
    return null;
  }
}

/// `BLOCK_TYPES`, in the TypeScript order.
const blockTypes = BlockType.values;

class Block {
  const Block(this.type, this.text);
  final BlockType type;
  final String text;

  @override
  bool operator ==(Object other) => other is Block && other.type == type && other.text == text;
  @override
  int get hashCode => Object.hash(type, text);
  @override
  String toString() => 'Block(${type.wire}, $text)';
}

enum PaperSize {
  a4('A4'),
  legal('Legal');

  const PaperSize(this.wire);
  final String wire;
}

/// `PAPER_SIZES`.
const paperSizes = PaperSize.values;

/// `SealedKind`: "text" or "pdf".
enum SealedKind {
  text('text'),
  pdf('pdf');

  const SealedKind(this.wire);
  final String wire;

  static SealedKind? fromWire(Object? value) => value == 'text' ? text : (value == 'pdf' ? pdf : null);
}

sealed class SealedDocument {
  const SealedDocument();
  SealedKind get kind;
}

class TextDocument extends SealedDocument {
  const TextDocument({required this.title, this.paper = PaperSize.a4, this.stampSpace = false, required this.blocks});

  final String title;
  final PaperSize paper;

  /// Leave the top of page 1 blank for the stamp on stamp paper (`stamp_space`).
  final bool stampSpace;
  final List<Block> blocks;

  @override
  SealedKind get kind => SealedKind.text;

  TextDocument copyWith({String? title, PaperSize? paper, bool? stampSpace, List<Block>? blocks}) => TextDocument(
        title: title ?? this.title,
        paper: paper ?? this.paper,
        stampSpace: stampSpace ?? this.stampSpace,
        blocks: blocks ?? this.blocks,
      );

  /// The document as TypeScript's `JSON.stringify` writes it (same keys, same order).
  Map<String, Object?> toJson() => {
        'kind': 'text',
        'title': title,
        'paper': paper.wire,
        'stamp_space': stampSpace,
        'blocks': [
          for (final b in blocks) {'type': b.type.wire, 'text': b.text},
        ],
      };

  @override
  bool operator ==(Object other) =>
      other is TextDocument && other.title == title && other.paper == paper && other.stampSpace == stampSpace && _sameBlocks(other.blocks, blocks);
  @override
  int get hashCode => Object.hash(title, paper, stampSpace, Object.hashAll(blocks));
}

bool _sameBlocks(List<Block> a, List<Block> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

class PdfDocument extends SealedDocument {
  const PdfDocument({required this.name, required this.bytes});
  final String name;
  final Uint8List bytes;

  @override
  SealedKind get kind => SealedKind.pdf;
}

const maxBlocks = 2000;
const maxBlockChars = 20000;
const maxTitleChars = 200;

const _magic = [0x50, 0x42, 0x53, 0x44]; // "PBSD"
const _formatVersion = 1;

/// A payload that can't be read (plain `Error` in the TypeScript, same messages).
class PayloadError implements Exception {
  const PayloadError(this.message);
  final String message;
  @override
  String toString() => message;
}

TextDocument emptyTextDocument() => const TextDocument(title: '', blocks: [Block(BlockType.paragraph, '')]);

Uint8List encodePayload(SealedDocument doc) {
  final header = switch (doc) {
    TextDocument() => '{"kind":"text","title":${jsonString(doc.title)},"paper":${jsonString(doc.paper.wire)},'
        '"stamp_space":${doc.stampSpace},"blocks":[${doc.blocks.map((b) => '{"type":${jsonString(b.type.wire)},"text":${jsonString(b.text)}}').join(',')}]}',
    PdfDocument() => '{"kind":"pdf","name":${jsonString(doc.name)}}',
  };
  final headerBytes = utf8Encode(header);
  final prefix = Uint8List(9)..setAll(0, _magic);
  prefix[4] = _formatVersion;
  ByteData.sublistView(prefix).setUint32(5, headerBytes.length, Endian.big);
  return concatBytes([prefix, headerBytes, if (doc is PdfDocument) doc.bytes]);
}

SealedDocument decodePayload(Uint8List bytes) {
  var magicOk = bytes.length >= 9;
  for (var i = 0; magicOk && i < _magic.length; i++) {
    if (bytes[i] != _magic[i]) magicOk = false;
  }
  if (!magicOk || bytes[4] != _formatVersion) throw const PayloadError('Not a PrintBot sealed document');
  final headerLength = ByteData.sublistView(bytes).getUint32(5, Endian.big);
  if (9 + headerLength > bytes.length) throw const PayloadError('Damaged sealed document');
  final Object? header;
  try {
    header = jsonDecode(utf8Decode(Uint8List.sublistView(bytes, 9, 9 + headerLength)));
  } on FormatException catch (error) {
    throw PayloadError(error.message);
  }
  if (header is! Map) throw const PayloadError('Unknown sealed document kind');
  if (header['kind'] == 'pdf') {
    final name = header['name'];
    return PdfDocument(name: name is String ? name : 'document.pdf', bytes: Uint8List.fromList(Uint8List.sublistView(bytes, 9 + headerLength)));
  }
  if (header['kind'] != 'text') throw const PayloadError('Unknown sealed document kind');
  return normaliseTextDocument(header.cast<String, Object?>());
}

String _slice(String value, int max) => value.length <= max ? value : value.substring(0, max);

/// Coerces untrusted JSON into a valid text document (unknown block types become paragraphs).
TextDocument normaliseTextDocument(Map<String, Object?> value) {
  final raw = value['blocks'];
  final blocks = raw is List ? raw.take(maxBlocks) : const <Object?>[];
  final title = value['title'];
  return TextDocument(
    title: title is String ? _slice(title, maxTitleChars) : '',
    paper: value['paper'] == 'Legal' ? PaperSize.legal : PaperSize.a4,
    stampSpace: value['stamp_space'] == true,
    blocks: [
      for (final item in blocks)
        () {
          final block = item is Map ? item : const {};
          final text = block['text'];
          return Block(BlockType.fromWire(block['type']) ?? BlockType.paragraph, text is String ? _slice(text, maxBlockChars) : '');
        }(),
    ],
  );
}

/// A JSON string literal exactly as JavaScript's `JSON.stringify` writes it: `\b \t \n \f \r \" \\` short escapes,
/// other control characters and lone surrogates as lowercase `\uXXXX`, everything else as is.
String jsonString(String value) {
  final out = StringBuffer('"');
  for (var i = 0; i < value.length; i++) {
    final c = value.codeUnitAt(i);
    switch (c) {
      case 0x08:
        out.write(r'\b');
      case 0x09:
        out.write(r'\t');
      case 0x0a:
        out.write(r'\n');
      case 0x0c:
        out.write(r'\f');
      case 0x0d:
        out.write(r'\r');
      case 0x22:
        out.write(r'\"');
      case 0x5c:
        out.write(r'\\');
      default:
        if (c < 0x20) {
          out.write('\\u${c.toRadixString(16).padLeft(4, '0')}');
        } else if (c >= 0xd800 && c <= 0xdbff) {
          final next = i + 1 < value.length ? value.codeUnitAt(i + 1) : 0;
          if (next >= 0xdc00 && next <= 0xdfff) {
            out
              ..writeCharCode(c)
              ..writeCharCode(next);
            i++;
          } else {
            out.write('\\u${c.toRadixString(16)}');
          }
        } else if (c >= 0xdc00 && c <= 0xdfff) {
          out.write('\\u${c.toRadixString(16)}');
        } else {
          out.writeCharCode(c);
        }
    }
  }
  out.write('"');
  return out.toString();
}
