// Unicode Normalization Form C, for layout.ts's `text.normalize('NFC')`. Dart has no built-in normalizer and the app
// adds no packages, so this is the UAX #15 algorithm over the canonical data in unicode_nfc_data.dart (generated, see
// its header): full canonical decomposition, canonical ordering, then canonical composition. Hangul is algorithmic.
library;

part 'unicode_nfc_data.dart';

const _sBase = 0xAC00, _lBase = 0x1100, _vBase = 0x1161, _tBase = 0x11A7;
const _lCount = 19, _vCount = 21, _tCount = 28;
const _nCount = _vCount * _tCount, _sCount = _lCount * _nCount;

final Map<int, int> _ccc = () {
  final map = <int, int>{};
  for (var i = 0; i < _cccRanges.length; i += 3) {
    for (var cp = _cccRanges[i]; cp <= _cccRanges[i + 1]; cp++) {
      map[cp] = _cccRanges[i + 2];
    }
  }
  return map;
}();

final Map<int, List<int>> _decomposition = () {
  final map = <int, List<int>>{};
  for (var i = 0; i < _decompositions.length;) {
    final cp = _decompositions[i];
    final n = _decompositions[i + 1];
    map[cp] = List.unmodifiable(_decompositions.sublist(i + 2, i + 2 + n));
    i += 2 + n;
  }
  return map;
}();

final Map<int, int> _composition = () {
  final map = <int, int>{};
  for (var i = 0; i < _compositions.length; i += 3) {
    map[(_compositions[i] << 21) | _compositions[i + 1]] = _compositions[i + 2];
  }
  return map;
}();

/// Canonical combining class (0 for starters).
int combiningClass(int cp) => _ccc[cp] ?? 0;

void _decompose(int cp, List<int> out) {
  final s = cp - _sBase;
  if (s >= 0 && s < _sCount) {
    out.add(_lBase + s ~/ _nCount);
    out.add(_vBase + (s % _nCount) ~/ _tCount);
    final t = s % _tCount;
    if (t != 0) out.add(_tBase + t);
    return;
  }
  final mapping = _decomposition[cp];
  if (mapping == null) {
    out.add(cp);
    return;
  }
  for (final part in mapping) {
    _decompose(part, out);
  }
}

int? _compose(int first, int second) {
  final l = first - _lBase;
  if (l >= 0 && l < _lCount) {
    final v = second - _vBase;
    if (v >= 0 && v < _vCount) return _sBase + (l * _vCount + v) * _tCount;
    return null;
  }
  final s = first - _sBase;
  if (s >= 0 && s < _sCount && s % _tCount == 0) {
    final t = second - _tBase;
    if (t > 0 && t < _tCount) return first + t;
    return null;
  }
  return _composition[(first << 21) | second];
}

/// [text] in NFC, by code points (a lone surrogate passes through unchanged, as in JavaScript).
String toNfc(String text) {
  // Fast path: ASCII and Latin-1 without combining marks are already NFC.
  var simple = true;
  for (var i = 0; i < text.length; i++) {
    if (text.codeUnitAt(i) >= 0x300) {
      simple = false;
      break;
    }
  }
  if (simple) return text;

  // Decompose and put combining marks in canonical order.
  final buffer = <int>[];
  final parts = <int>[];
  for (final rune in text.runes) {
    parts.clear();
    _decompose(rune, parts);
    for (final cp in parts) {
      final cc = combiningClass(cp);
      if (cc == 0) {
        buffer.add(cp);
        continue;
      }
      var at = buffer.length;
      while (at > 0) {
        final before = combiningClass(buffer[at - 1]);
        if (before == 0 || before <= cc) break;
        at--;
      }
      buffer.insert(at, cp);
    }
  }
  if (buffer.isEmpty) return text;

  // Compose.
  var starterPos = 0;
  var starter = buffer[0];
  var lastClass = combiningClass(starter);
  if (lastClass != 0) lastClass = 256; // nothing composes with a leading combining mark
  var write = 1;
  for (var read = 1; read < buffer.length; read++) {
    final ch = buffer[read];
    final chClass = combiningClass(ch);
    final composite = _compose(starter, ch);
    if (composite != null && (lastClass < chClass || lastClass == 0)) {
      buffer[starterPos] = composite;
      starter = composite;
      continue;
    }
    if (chClass == 0) {
      starterPos = write;
      starter = ch;
    }
    lastClass = chClass;
    buffer[write++] = ch;
  }
  return String.fromCharCodes(buffer, 0, write);
}
