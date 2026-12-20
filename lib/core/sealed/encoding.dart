// Byte helpers shared by the sealed-document code (nestPrintbotBackend/client-libs/sealed/encoding.ts). Written out by
// hand, like the TypeScript, so the bytes match it exactly: base64url without padding (standard base64 accepted when
// decoding), and UTF-8 that keeps a lone surrogate as its own three bytes (dart:convert would replace it).
import 'dart:typed_data';

const _alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';

final Int16List _lookup = () {
  final table = Int16List(128)..fillRange(0, 128, -1);
  for (var i = 0; i < _alphabet.length; i++) {
    table[_alphabet.codeUnitAt(i)] = i;
  }
  // Accept standard base64 too, so a value copied through another tool still decodes.
  table['+'.codeUnitAt(0)] = 62;
  table['/'.codeUnitAt(0)] = 63;
  return table;
}();

/// Base64url without padding (RFC 4648 §5).
String toBase64Url(List<int> bytes) {
  int at(int i) => i < bytes.length ? bytes[i] & 0xff : 0;
  final out = StringBuffer();
  void char(int n) => out.writeCharCode(_alphabet.codeUnitAt(n & 63));
  var i = 0;
  for (; i + 2 < bytes.length; i += 3) {
    final n = (at(i) << 16) | (at(i + 1) << 8) | at(i + 2);
    char(n >> 18);
    char(n >> 12);
    char(n >> 6);
    char(n);
  }
  final rest = bytes.length - i;
  if (rest == 1) {
    final n = at(i) << 16;
    char(n >> 18);
    char(n >> 12);
  } else if (rest == 2) {
    final n = (at(i) << 16) | (at(i + 1) << 8);
    char(n >> 18);
    char(n >> 12);
    char(n >> 6);
  }
  return out.toString();
}

/// Thrown for a value that isn't base64url (the TypeScript throws a plain `Error` with the same message).
class EncodingError implements Exception {
  const EncodingError(this.message);
  final String message;
  @override
  String toString() => message;
}

Uint8List fromBase64Url(String value) {
  final clean = value.replaceFirst(RegExp(r'=+$'), '');
  if (clean.length % 4 == 1) throw const EncodingError('Invalid base64url length');
  final out = Uint8List((clean.length * 3) ~/ 4);
  var buffer = 0;
  var bits = 0;
  var o = 0;
  for (var i = 0; i < clean.length; i++) {
    final code = clean.codeUnitAt(i);
    final v = code < 128 ? _lookup[code] : -1;
    if (v < 0) throw const EncodingError('Invalid base64url character');
    buffer = ((buffer << 6) | v) & 0xffffff;
    bits += 6;
    if (bits >= 8) {
      bits -= 8;
      out[o++] = (buffer >> bits) & 0xff;
    }
  }
  return out;
}

Uint8List utf8Encode(String text) {
  final out = BytesBuilder(copy: false);
  for (var i = 0; i < text.length; i++) {
    var code = text.codeUnitAt(i);
    if (code >= 0xd800 && code <= 0xdbff && i + 1 < text.length) {
      final next = text.codeUnitAt(i + 1);
      if (next >= 0xdc00 && next <= 0xdfff) {
        code = 0x10000 + ((code - 0xd800) << 10) + (next - 0xdc00);
        i++;
      }
    }
    if (code < 0x80) {
      out.addByte(code);
    } else if (code < 0x800) {
      out
        ..addByte(0xc0 | (code >> 6))
        ..addByte(0x80 | (code & 63));
    } else if (code < 0x10000) {
      out
        ..addByte(0xe0 | (code >> 12))
        ..addByte(0x80 | ((code >> 6) & 63))
        ..addByte(0x80 | (code & 63));
    } else {
      out
        ..addByte(0xf0 | (code >> 18))
        ..addByte(0x80 | ((code >> 12) & 63))
        ..addByte(0x80 | ((code >> 6) & 63))
        ..addByte(0x80 | (code & 63));
    }
  }
  return out.toBytes();
}

/// Lenient UTF-8 decoding, exactly as encoding.ts does it (never throws; damaged bytes give odd characters).
String utf8Decode(List<int> bytes) {
  final out = StringBuffer();
  var i = 0;
  int next() => i < bytes.length ? bytes[i++] & 63 : (i++ & 0);
  while (i < bytes.length) {
    final b = bytes[i++];
    int code;
    if (b < 0x80) {
      code = b;
    } else if (b >= 0xc0 && b < 0xe0) {
      code = ((b & 31) << 6) | next();
    } else if (b >= 0xe0 && b < 0xf0) {
      code = ((b & 15) << 12) | (next() << 6) | next();
    } else {
      code = ((b & 7) << 18) | (next() << 12) | (next() << 6) | next();
    }
    if (code > 0xffff) {
      code -= 0x10000;
      out
        ..writeCharCode(0xd800 + (code >> 10))
        ..writeCharCode(0xdc00 + (code & 1023));
    } else {
      out.writeCharCode(code);
    }
  }
  return out.toString();
}

Uint8List concatBytes(List<List<int>> parts) {
  final out = Uint8List(parts.fold<int>(0, (sum, part) => sum + part.length));
  var offset = 0;
  for (final part in parts) {
    out.setRange(offset, offset + part.length, part);
    offset += part.length;
  }
  return out;
}

final _uuid = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$');

bool isUuid(String value) => _uuid.hasMatch(value);

/// Random UUID v4 from the given random bytes source (crypto-quality).
String uuidV4(Uint8List Function(int length) random) {
  final b = random(16);
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final hex = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}
