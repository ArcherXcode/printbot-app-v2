// Page count of an uploaded PDF, the way layout.ts's `countPdfPages` gets it from pdf-lib 1.17.1:
// `PDFDocument.load(bytes, { ignoreEncryption: true })` then `getPageCount()`. The pdf package only writes PDFs, so
// this ports the part of pdf-lib's parser that the count depends on: a front-to-back scan of the indirect objects
// (later definitions win, object streams unpacked, damaged objects skipped up to `endobj`), trailer and xref-stream
// `Root`, the catalog recovery, then a walk of the page tree's `Kids` counting `/Type /Page` leaves.
// Differences: only FlateDecode object/xref streams are unpacked (pdf-lib also reads LZW, ASCII85, ASCIIHex and
// RunLength ones, which are very rare there), and a page tree that loops is refused instead of overflowing the stack.
import 'dart:io' show ZLibDecoder;
import 'dart:typed_data';

/// True when "%PDF-" appears in the first kilobyte.
bool looksLikePdf(Uint8List bytes) {
  final head = bytes.length > 1024 ? Uint8List.sublistView(bytes, 0, 1024) : bytes;
  for (var i = 0; i + 4 < head.length; i++) {
    if (head[i] == 0x25 && head[i + 1] == 0x50 && head[i + 2] == 0x44 && head[i + 3] == 0x46 && head[i + 4] == 0x2d) return true;
  }
  return false;
}

/// Page count of an uploaded PDF, or null if it isn't a readable PDF.
int? countPdfPagesSync(Uint8List bytes) {
  if (!looksLikePdf(bytes)) return null;
  try {
    final context = _PdfParser(bytes).parseDocument();
    final catalog = context.lookup(context.root);
    if (catalog is! _Dict || catalog.type != 'Catalog') return null;
    final pages = context.lookup(catalog.map['Pages']);
    if (pages is! _Dict || pages.type != 'Pages') return null;
    var count = 0;
    final path = <_Dict>{};
    void traverse(_Dict node) {
      if (!path.add(node)) throw const _ParseError('page tree loops');
      final kids = node.lookupIn(context, 'Kids');
      if (kids is! List<Object?>) throw const _ParseError('Kids is not an array');
      for (final kidRef in kids) {
        final kid = context.lookup(kidRef);
        if (kid is _Dict && kid.type == 'Pages') traverse(kid);
        if (kid is _Dict && kid.type == 'Page') count++;
      }
      path.remove(node);
    }

    traverse(pages);
    return count;
  } catch (_) {
    return null;
  }
}

// ---- objects ------------------------------------------------------------------------------------------------------

class _ParseError implements Exception {
  const _ParseError(this.message);
  final String message;
  @override
  String toString() => 'PDF parse error: $message';
}

class _Name {
  const _Name(this.value);
  final String value;
  @override
  bool operator ==(Object other) => other is _Name && other.value == value;
  @override
  int get hashCode => value.hashCode;
}

class _Ref {
  const _Ref(this.number, this.generation);
  final num number, generation;
  @override
  bool operator ==(Object other) => other is _Ref && other.number == number && other.generation == generation;
  @override
  int get hashCode => Object.hash(number, generation);
}

class _Str {
  const _Str();
}

class _Null {
  const _Null();
}

class _Invalid {
  const _Invalid();
}

class _Dict {
  _Dict(this.map) : type = map['Type'] is _Name ? (map['Type'] as _Name).value : null;
  final Map<String, Object?> map;

  /// The direct /Type name: pdf-lib makes a catalog, page tree node or page leaf from it while parsing.
  final String? type;

  Object? lookupIn(_Context context, String key) => context.lookup(map[key]);
}

class _Stream {
  _Stream(this.dict, this.contents);
  final _Dict dict;
  final Uint8List contents;
}

class _Context {
  final Map<_Ref, Object?> objects = {};
  Object? root, encrypt;

  Object? lookup(Object? value) => value is _Ref ? objects[value] : value;

  void assign(_Ref ref, Object? object) => objects[ref] = object;
}

// ---- character classes (pdf-lib core/syntax) ------------------------------------------------------------------------

bool _isWhitespace(int b) => b == 0x00 || b == 0x09 || b == 0x0a || b == 0x0c || b == 0x0d || b == 0x20;
bool _isDelimiter(int b) => b == 0x28 || b == 0x29 || b == 0x3c || b == 0x3e || b == 0x5b || b == 0x5d || b == 0x7b || b == 0x7d || b == 0x2f || b == 0x25;
bool _isDigit(int b) => b >= 0x30 && b <= 0x39;
bool _isNumeric(int b) => _isDigit(b) || b == 0x2e || b == 0x2b || b == 0x2d;

List<int> _kw(String s) => s.codeUnits;
final _kwHeader = _kw('%PDF-'), _kwEof = _kw('%%EOF'), _kwObj = _kw('obj'), _kwEndobj = _kw('endobj'), _kwXref = _kw('xref');
final _kwTrailer = _kw('trailer'), _kwStartxref = _kw('startxref'), _kwTrue = _kw('true'), _kwFalse = _kw('false'), _kwNull = _kw('null');
final _kwStream = _kw('stream'), _kwEndstream = _kw('endstream');
final _kwStreamEols = [_kw('stream \r\n'), _kw('stream\r\n'), _kw('stream\r'), _kw('stream\n'), _kwStream];
final _kwEolEndstream = [_kw('\r\nendstream'), _kw('\rendstream'), _kw('\nendstream'), _kwEndstream];

// ---- parser (pdf-lib core/parser) -----------------------------------------------------------------------------------

class _ObjectParser {
  _ObjectParser(this.bytes, this.context);
  final Uint8List bytes;
  final _Context context;
  int at = 0;

  bool get done => at >= bytes.length;
  int peek() => at < bytes.length && at >= 0 ? bytes[at] : -1;
  int peekAhead(int n) => at + n < bytes.length && at + n >= 0 ? bytes[at + n] : -1;
  int next() {
    final byte = peek();
    at++;
    return byte;
  }

  int assertNext(int expected) {
    if (peek() != expected) throw _ParseError('expected $expected at $at');
    return next();
  }

  num parseRawInt() {
    final value = StringBuffer();
    while (!done && _isDigit(peek())) {
      value.writeCharCode(next());
    }
    final text = value.toString();
    if (text.isEmpty) throw _ParseError('number expected at $at');
    return num.parse(text);
  }

  num parseRawNumber() {
    final value = StringBuffer();
    while (!done) {
      final byte = peek();
      if (!_isNumeric(byte)) break;
      value.writeCharCode(next());
      if (byte == 0x2e) break;
    }
    while (!done && _isDigit(peek())) {
      value.writeCharCode(next());
    }
    final number = _jsNumber(value.toString());
    if (number == null) throw _ParseError('bad number at $at');
    return number;
  }

  void skipWhitespace() {
    while (!done && _isWhitespace(peek())) {
      at++;
    }
  }

  bool skipComment() {
    if (peek() != 0x25) return false;
    while (!done) {
      final byte = peek();
      if (byte == 0x0a || byte == 0x0d) return true;
      at++;
    }
    return true;
  }

  void skipWhitespaceAndComments() {
    skipWhitespace();
    while (skipComment()) {
      skipWhitespace();
    }
  }

  bool matchKeyword(List<int> keyword) {
    final start = at;
    for (final b in keyword) {
      if (done || next() != b) {
        at = start;
        return false;
      }
    }
    return true;
  }

  Object? parseObject() {
    skipWhitespaceAndComments();
    if (matchKeyword(_kwTrue)) return true;
    if (matchKeyword(_kwFalse)) return false;
    if (matchKeyword(_kwNull)) return const _Null();
    final byte = peek();
    if (byte == 0x3c && peekAhead(1) == 0x3c) return parseDictOrStream();
    if (byte == 0x3c) return parseHexString();
    if (byte == 0x28) return parseString();
    if (byte == 0x2f) return parseName();
    if (byte == 0x5b) return parseArray();
    if (byte >= 0 && _isNumeric(byte)) return parseNumberOrRef();
    throw _ParseError('unexpected byte $byte at $at');
  }

  Object parseNumberOrRef() {
    final first = parseRawNumber();
    skipWhitespaceAndComments();
    final lookahead = at;
    if (_isDigit(peek())) {
      final second = parseRawNumber();
      skipWhitespaceAndComments();
      if (peek() == 0x52) {
        assertNext(0x52);
        return _Ref(first, second);
      }
    }
    at = lookahead;
    return first;
  }

  Object parseHexString() {
    assertNext(0x3c);
    while (!done && peek() != 0x3e) {
      at++;
    }
    assertNext(0x3e);
    return const _Str();
  }

  Object parseString() {
    var nesting = 0;
    var escaped = false;
    while (!done) {
      final byte = next();
      if (!escaped) {
        if (byte == 0x28) nesting++;
        if (byte == 0x29) nesting--;
      }
      if (byte == 0x5c) {
        escaped = !escaped;
      } else if (escaped) {
        escaped = false;
      }
      if (nesting == 0) return const _Str();
    }
    throw const _ParseError('unbalanced parenthesis');
  }

  _Name parseName() {
    assertNext(0x2f);
    final name = StringBuffer();
    while (!done) {
      final byte = peek();
      if (_isWhitespace(byte) || _isDelimiter(byte)) break;
      name.writeCharCode(byte);
      at++;
    }
    // PDFName.of decodes "#XX" (upper-case hex only, as pdf-lib does).
    return _Name(name.toString().replaceAllMapped(RegExp('#([0-9A-F]{2})'), (m) => String.fromCharCode(int.parse(m[1]!, radix: 16))));
  }

  List<Object?> parseArray() {
    assertNext(0x5b);
    skipWhitespaceAndComments();
    final out = <Object?>[];
    while (peek() != 0x5d) {
      out.add(parseObject());
      skipWhitespaceAndComments();
    }
    assertNext(0x5d);
    return out;
  }

  _Dict parseDict() {
    assertNext(0x3c);
    assertNext(0x3c);
    skipWhitespaceAndComments();
    final map = <String, Object?>{};
    while (!done && peek() != 0x3e && peekAhead(1) != 0x3e) {
      final key = parseName();
      map[key.value] = parseObject();
      skipWhitespaceAndComments();
    }
    skipWhitespaceAndComments();
    assertNext(0x3e);
    assertNext(0x3e);
    return _Dict(map);
  }

  Object parseDictOrStream() {
    final dict = parseDict();
    skipWhitespaceAndComments();
    if (!_kwStreamEols.any(matchKeyword)) return dict;
    final start = at;
    int end;
    final length = dict.map['Length'];
    if (length is num) {
      end = start + length.toInt();
      at = end;
      skipWhitespaceAndComments();
      if (!matchKeyword(_kwEndstream)) {
        at = start;
        end = findEndOfStreamFallback();
      }
    } else {
      end = findEndOfStreamFallback();
    }
    final from = start.clamp(0, bytes.length);
    return _Stream(dict, Uint8List.sublistView(bytes, from, end.clamp(from, bytes.length)));
  }

  int findEndOfStreamFallback() {
    var nesting = 1;
    var end = at;
    while (!done) {
      end = at;
      if (matchKeyword(_kwStream)) {
        nesting++;
      } else if (_kwEolEndstream.any(matchKeyword)) {
        nesting--;
      } else {
        at++;
      }
      if (nesting == 0) break;
    }
    if (nesting != 0) throw const _ParseError('stream without endstream');
    return end;
  }
}

class _PdfParser extends _ObjectParser {
  _PdfParser(Uint8List bytes) : super(bytes, _Context());

  _Context parseDocument() {
    _parseHeader();
    int? previous;
    while (!done) {
      _parseDocumentSection();
      if (at == previous) throw const _ParseError('stalled');
      previous = at;
    }
    _maybeRecoverRoot();
    context.objects.remove(const _Ref(0, 0));
    return context;
  }

  void _maybeRecoverRoot() {
    bool isCatalog(Object? object) => object is _Dict && context.lookup(object.map['Type']) == const _Name('Catalog');
    if (isCatalog(context.lookup(context.root))) return;
    // The catalog with the highest object number (pdf-lib sorts stably by object number and keeps the last one).
    final entries = context.objects.entries.toList();
    final order = List<int>.generate(entries.length, (i) => i)
      ..sort((a, b) {
        final byNumber = entries[a].key.number.compareTo(entries[b].key.number);
        return byNumber != 0 ? byNumber : a.compareTo(b);
      });
    for (final i in order) {
      if (isCatalog(entries[i].value)) context.root = entries[i].key;
    }
  }

  void _parseHeader() {
    while (!done) {
      if (matchKeyword(_kwHeader)) {
        parseRawInt();
        assertNext(0x2e);
        parseRawInt();
        _skipBinaryHeaderComment();
        return;
      }
      at++;
    }
    throw const _ParseError('no PDF header');
  }

  void _skipBinaryHeaderComment() {
    skipWhitespaceAndComments();
    try {
      final start = at;
      _parseIndirectObjectHeader();
      at = start;
    } catch (_) {
      at++;
      skipWhitespaceAndComments();
    }
  }

  _Ref _parseIndirectObjectHeader() {
    skipWhitespaceAndComments();
    final number = parseRawInt();
    skipWhitespaceAndComments();
    final generation = parseRawInt();
    skipWhitespaceAndComments();
    if (!matchKeyword(_kwObj)) throw _ParseError('obj expected at $at');
    return _Ref(number, generation);
  }

  bool _matchIndirectObjectHeader() {
    final start = at;
    try {
      _parseIndirectObjectHeader();
      return true;
    } catch (_) {
      at = start;
      return false;
    }
  }

  void _parseIndirectObject() {
    final ref = _parseIndirectObjectHeader();
    skipWhitespaceAndComments();
    final object = parseObject();
    skipWhitespaceAndComments();
    matchKeyword(_kwEndobj);
    if (object is _Stream && context.lookup(object.dict.map['Type']) == const _Name('ObjStm')) {
      _parseObjectStream(object);
    } else if (object is _Stream && context.lookup(object.dict.map['Type']) == const _Name('XRef')) {
      _decode(object); // pdf-lib decodes the stream before it reads the trailer keys
      context.root = object.dict.map['Root'];
      context.encrypt = object.dict.map['Encrypt'];
    } else {
      context.assign(ref, object);
    }
  }

  void _parseObjectStream(_Stream stream) {
    final decoded = _decode(stream);
    final first = context.lookup(stream.dict.map['First']);
    final count = context.lookup(stream.dict.map['N']);
    if (first is! num || count is! num) throw const _ParseError('object stream without First or N');
    final parser = _ObjectParser(decoded, context);
    final entries = <(num, num)>[];
    for (var i = 0; i < count; i++) {
      parser.skipWhitespaceAndComments();
      final number = parser.parseRawInt();
      parser.skipWhitespaceAndComments();
      entries.add((number, parser.parseRawInt()));
    }
    for (final (number, offset) in entries) {
      parser.at = (first + offset).toInt();
      context.assign(_Ref(number, 0), parser.parseObject());
    }
  }

  Uint8List _decode(_Stream stream) {
    final filter = context.lookup(stream.dict.map['Filter']);
    final filters = filter is _Name ? [filter] : (filter is List ? filter.map(context.lookup).toList() : const []);
    var data = stream.contents;
    for (final f in filters) {
      if (f is! _Name) continue;
      if (f.value != 'FlateDecode') throw _ParseError('unsupported filter ${f.value}');
      data = Uint8List.fromList(ZLibDecoder().convert(data));
    }
    return data;
  }

  void _tryToParseInvalidIndirectObject() {
    final ref = _parseIndirectObjectHeader();
    skipWhitespaceAndComments();
    var failed = true;
    while (!done) {
      if (matchKeyword(_kwEndobj)) failed = false;
      if (!failed) break;
      at++;
    }
    if (failed) throw const _ParseError('invalid object without endobj');
    context.assign(ref, const _Invalid());
  }

  void _parseIndirectObjects() {
    skipWhitespaceAndComments();
    while (!done && _isDigit(peek())) {
      final start = at;
      try {
        _parseIndirectObject();
      } catch (_) {
        at = start;
        _tryToParseInvalidIndirectObject();
      }
      skipWhitespaceAndComments();
      _skipJibberish();
    }
  }

  void _maybeParseCrossRefSection() {
    skipWhitespaceAndComments();
    if (!matchKeyword(_kwXref)) return;
    skipWhitespaceAndComments();
    while (!done && _isDigit(peek())) {
      parseRawInt();
      skipWhitespaceAndComments();
      parseRawInt();
      skipWhitespaceAndComments();
      final byte = peek();
      if (byte == 0x6e || byte == 0x66) at++;
      skipWhitespaceAndComments();
    }
  }

  void _maybeParseTrailerDict() {
    skipWhitespaceAndComments();
    if (!matchKeyword(_kwTrailer)) return;
    skipWhitespaceAndComments();
    final dict = parseDict();
    context.root = _orElse(dict.map['Root'], context.root);
    context.encrypt = _orElse(dict.map['Encrypt'], context.encrypt);
  }

  void _maybeParseTrailer() {
    skipWhitespaceAndComments();
    if (!matchKeyword(_kwStartxref)) return;
    skipWhitespaceAndComments();
    parseRawInt();
    skipWhitespace();
    matchKeyword(_kwEof);
    skipWhitespaceAndComments();
    matchKeyword(_kwEof);
    skipWhitespaceAndComments();
  }

  void _parseDocumentSection() {
    _parseIndirectObjects();
    _maybeParseCrossRefSection();
    _maybeParseTrailerDict();
    _maybeParseTrailer();
    _skipJibberish();
  }

  void _skipJibberish() {
    skipWhitespaceAndComments();
    while (!done) {
      final start = at;
      final byte = peek();
      if (byte >= 0x20 && byte <= 0x7e) {
        if (matchKeyword(_kwXref) || matchKeyword(_kwTrailer) || matchKeyword(_kwStartxref) || _matchIndirectObjectHeader()) {
          at = start;
          break;
        }
      }
      at++;
    }
  }
}

/// `a || b` for parsed values: JavaScript keeps [fallback] when [value] is missing (no PDF object is falsy).
Object? _orElse(Object? value, Object? fallback) => value ?? fallback;

/// JavaScript's `Number(text)` for what pdf-lib's number scanner collects (digits, one ".", signs): null for NaN.
num? _jsNumber(String text) {
  if (text.isEmpty) return null;
  final match = RegExp(r'^[+-]?(\d+\.?\d*|\.\d+)$').firstMatch(text);
  if (match == null) return null;
  var clean = text.startsWith('+') ? text.substring(1) : text;
  if (clean.endsWith('.')) clean = '${clean}0';
  if (clean.startsWith('.') || clean.startsWith('-.')) clean = clean.replaceFirst('.', '0.');
  return num.tryParse(clean);
}
