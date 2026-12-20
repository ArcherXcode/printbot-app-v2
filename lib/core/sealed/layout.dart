// Lays out a written legal document for printing and renders it as a PDF (nestPrintbotBackend/client-libs/sealed/
// layout.ts). The layout is deterministic (built-in Times fonts, fixed sizes), so the customer's device, the shop's
// device and the price all agree on the page count. Measuring uses pdf-lib's own Times metrics, kerning included
// (times_metrics.dart), and the same floating-point steps in the same order as the TypeScript, so line breaks and
// page breaks come out identical. Rendering uses the pdf package with the same fonts, positions and sizes.
library;

import 'dart:typed_data';

import 'package:pdf/pdf.dart' as pdf;

import 'payload.dart';
import 'pdf_pages.dart';
import 'unicode_nfc.dart';

export 'pdf_pages.dart' show looksLikePdf;

part 'times_metrics.dart';

const _paperWidth = {PaperSize.a4: 595.28, PaperSize.legal: 612.0};
const _paperHeight = {PaperSize.a4: 841.89, PaperSize.legal: 1008.0};
const _margin = 72.0; // 1 inch on every side
const _stampSpace = (100 / 25.4) * 72; // 100 mm left blank at the top of page 1 for the stamp
const _footerSize = 9.0;
const _footerY = 36.0;

class _Style {
  const _Style({required this.bold, required this.size, required this.lineHeight, required this.before, required this.after});
  final bool bold;
  final double size, lineHeight, before, after;
}

const _styles = {
  BlockType.title: _Style(bold: true, size: 16, lineHeight: 22, before: 0, after: 14),
  BlockType.heading: _Style(bold: true, size: 13, lineHeight: 19, before: 10, after: 6),
  BlockType.paragraph: _Style(bold: false, size: 12, lineHeight: 18, before: 0, after: 8),
  BlockType.numbered: _Style(bold: false, size: 12, lineHeight: 18, before: 0, after: 6),
  BlockType.bullet: _Style(bold: false, size: 12, lineHeight: 18, before: 0, after: 4),
  BlockType.signature: _Style(bold: false, size: 12, lineHeight: 18, before: 30, after: 10),
};
const _numberIndent = 28.0;
const _bulletIndent = 22.0;
const _signatureWidth = 200.0;

sealed class DrawOp {
  const DrawOp();
}

class TextOp extends DrawOp {
  const TextOp({required this.text, required this.x, required this.y, required this.size, required this.bold});
  final String text;
  final double x, y, size;
  final bool bold;
}

class LineOp extends DrawOp {
  const LineOp({required this.x1, required this.y1, required this.x2, required this.y2});
  final double x1, y1, x2, y2;
}

class Layout {
  const Layout({required this.paper, required this.width, required this.height, required this.pages});
  final PaperSize paper;
  final double width, height;
  final List<List<DrawOp>> pages;
}

// ---- Printable characters -------------------------------------------------------------------------------------
// The built-in PDF fonts cover Windows-1252 ("WinAnsi") only.
const _winAnsiExtra = {
  0x20ac, 0x201a, 0x0192, 0x201e, 0x2026, 0x2020, 0x2021, 0x02c6, 0x2030, 0x0160, 0x2039, 0x0152, 0x017d, 0x2018, 0x2019, //
  0x201c, 0x201d, 0x2022, 0x2013, 0x2014, 0x02dc, 0x2122, 0x0161, 0x203a, 0x0153, 0x017e, 0x0178,
};
const _replacements = {0x20b9: 'Rs.', 0x09: '    ', 0xa0: ' ', 0x2212: '-', 0x2010: '-', 0x2011: '-'};

bool _printable(int code) => (code >= 0x20 && code <= 0x7e) || (code >= 0xa0 && code <= 0xff) || _winAnsiExtra.contains(code);

/// Text as it will print: ₹ becomes "Rs.", unsupported characters become "?". Newlines are kept.
String toPrintable(String text) {
  final out = StringBuffer();
  for (final code in toNfc(text).runes) {
    if (code == 0x0a) {
      out.writeCharCode(code);
    } else if (_replacements[code] != null) {
      out.write(_replacements[code]);
    } else if (code == 0x0d) {
      continue;
    } else {
      out.writeCharCode(_printable(code) ? code : 0x3f);
    }
  }
  return out.toString();
}

/// Characters in the document that can't be printed (they print as "?"), for a warning in the editor.
List<String> unsupportedCharacters(TextDocument doc) {
  final found = <String>{};
  for (final block in doc.blocks) {
    for (final code in toNfc(block.text).runes) {
      if (code == 0x0a || code == 0x0d || _replacements.containsKey(code)) continue;
      if (!_printable(code)) found.add(String.fromCharCode(code));
    }
  }
  return found.toList();
}

// ---- Fonts ----------------------------------------------------------------------------------------------------

/// pdf-lib's `StandardFontEmbedder.widthOfTextAtSize` for one Times face: glyph widths plus the kerning of each
/// neighbouring pair, summed in 1/1000 em, times `size / 1000`.
class _Measure {
  _Measure(this.widths, this.kerning);
  final Map<int, int> widths;
  final Map<int, int> kerning;

  double widthOfTextAtSize(String text, double size) {
    final codes = text.runes.toList();
    var total = 0;
    for (var i = 0; i < codes.length; i++) {
      final width = widths[codes[i]];
      if (width == null) throw StateError('WinAnsi cannot encode "${String.fromCharCode(codes[i])}"');
      final kern = i + 1 < codes.length ? (kerning[(codes[i] << 21) | codes[i + 1]] ?? 0) : 0;
      total += width + kern;
    }
    final scale = size / 1000;
    return total * scale;
  }
}

Map<int, int> _kerningMap(List<int> flat) => {for (var i = 0; i < flat.length; i += 3) (flat[i] << 21) | flat[i + 1]: flat[i + 2]};

final _regular = _Measure({for (var i = 0; i < _timesChars.length; i += 4) _timesChars[i]: _timesChars[i + 2]}, _kerningMap(_timesRomanKerning));
final _bold = _Measure({for (var i = 0; i < _timesChars.length; i += 4) _timesChars[i]: _timesChars[i + 3]}, _kerningMap(_timesBoldKerning));
final _winAnsiCode = {for (var i = 0; i < _timesChars.length; i += 4) _timesChars[i]: _timesChars[i + 1]};

/// Width of printable [text] in Times (bold or not) at [size] points, as pdf-lib measures it.
double widthOfText(String text, double size, {bool bold = false}) => (bold ? _bold : _regular).widthOfTextAtSize(text, size);

// ---- Layout ---------------------------------------------------------------------------------------------------

Layout layoutTextDocument(TextDocument doc) {
  final width = _paperWidth[doc.paper]!;
  final height = _paperHeight[doc.paper]!;
  const left = _margin;
  final right = width - _margin;
  var current = <DrawOp>[];
  final pages = <List<DrawOp>>[current];
  var y = height - _margin - (doc.stampSpace ? _stampSpace : 0);
  var atPageTop = true;
  var number = 0;

  void newPage() {
    current = <DrawOp>[];
    pages.add(current);
    y = height - _margin;
    atPageTop = true;
  }

  bool room(double needed) => y - needed >= _margin;
  void draw(DrawOp op) => current.add(op);
  double widthOf(String text, _Style style) => (style.bold ? _bold : _regular).widthOfTextAtSize(text, style.size);

  /// Greedy line breaking; words wider than the line are split. Returns lines of words.
  List<List<String>> wrap(String text, double maxWidth, _Style style) {
    final lines = <List<String>>[];
    var line = <String>[];
    final space = widthOf(' ', style);
    double currentWidth = 0;
    for (final word in text.split(' ').where((w) => w.isNotEmpty)) {
      var pieces = [word];
      if (widthOf(word, style) > maxWidth) {
        pieces = [];
        var piece = '';
        for (final code in word.runes) {
          final char = String.fromCharCode(code);
          if (piece.isNotEmpty && widthOf(piece + char, style) > maxWidth) {
            pieces.add(piece);
            piece = '';
          }
          piece += char;
        }
        if (piece.isNotEmpty) pieces.add(piece);
      }
      for (final piece in pieces) {
        final pieceWidth = widthOf(piece, style);
        if (line.isNotEmpty && currentWidth + space + pieceWidth > maxWidth) {
          lines.add(line);
          line = <String>[];
          currentWidth = 0;
        }
        currentWidth += (line.isNotEmpty ? space : 0) + pieceWidth;
        line.add(piece);
      }
    }
    if (line.isNotEmpty) lines.add(line);
    return lines;
  }

  /// Draws one line of words: justified (spreading the gaps), left, right or centred.
  void drawLine(List<String> words, double x, double maxWidth, _Style style, String align) {
    final baseline = y - style.size;
    final joined = words.join(' ');
    if (align == 'justify' && words.length > 1) {
      final wordsWidth = words.fold<double>(0, (sum, word) => sum + widthOf(word, style));
      final gap = (maxWidth - wordsWidth) / (words.length - 1);
      var cursor = x;
      for (final word in words) {
        draw(TextOp(text: word, x: cursor, y: baseline, size: style.size, bold: style.bold));
        cursor += widthOf(word, style) + gap;
      }
    } else {
      final lineWidth = widthOf(joined, style);
      final startX = align == 'center' ? x + (maxWidth - lineWidth) / 2 : (align == 'right' ? x + maxWidth - lineWidth : x);
      draw(TextOp(text: joined, x: startX, y: baseline, size: style.size, bold: style.bold));
    }
    y -= style.lineHeight;
    atPageTop = false;
  }

  /// Lays out text (newlines start new lines) inside [x, x + maxWidth].
  void flow(String text, double x, double maxWidth, _Style style, String align, [({String text, double x})? label]) {
    var first = true;
    for (final segment in text.split('\n')) {
      final lines = wrap(segment, maxWidth, style);
      if (lines.isEmpty) {
        if (!room(style.lineHeight)) newPage();
        if (first && label != null) draw(TextOp(text: label.text, x: label.x, y: y - style.size, size: style.size, bold: style.bold));
        y -= style.lineHeight;
        atPageTop = false;
        first = false;
        continue;
      }
      for (var index = 0; index < lines.length; index++) {
        if (!room(style.lineHeight)) newPage();
        if (first && label != null) draw(TextOp(text: label.text, x: label.x, y: y - style.size, size: style.size, bold: style.bold));
        first = false;
        final last = index == lines.length - 1;
        drawLine(lines[index], x, maxWidth, style, align == 'justify' && last ? 'left' : align);
      }
    }
  }

  for (final block in doc.blocks) {
    if (block.type == BlockType.pageBreak) {
      if (!atPageTop) newPage();
      continue;
    }
    final style = _styles[block.type]!;
    final text = toPrintable(block.text);
    if (block.type == BlockType.title || block.type == BlockType.heading) number = 0;
    if (style.before > 0 && !atPageTop) {
      if (room(style.before)) {
        y -= style.before;
      } else {
        newPage();
      }
    }
    switch (block.type) {
      case BlockType.title:
        flow(text, left, right - left, style, 'center');
      case BlockType.heading:
        // Keep a heading with at least one line after it.
        if (!room(style.lineHeight + _styles[BlockType.paragraph]!.lineHeight)) newPage();
        flow(text, left, right - left, style, 'left');
      case BlockType.paragraph:
        flow(text, left, right - left, style, 'justify');
      case BlockType.numbered:
        number += 1;
        flow(text, left + _numberIndent, right - left - _numberIndent, style, 'justify', (text: '$number.', x: left));
      case BlockType.bullet:
        flow(text, left + _bulletIndent, right - left - _bulletIndent, style, 'justify', (text: '•', x: left + 6));
      case BlockType.signature:
        // A signature line with the text centred under it, kept together on one page.
        final lines = [for (final segment in text.split('\n')) ...wrap(segment, _signatureWidth, style)];
        final needed = 6 + lines.length * style.lineHeight;
        if (!room(needed)) newPage();
        draw(LineOp(x1: right - _signatureWidth, y1: y, x2: right, y2: y));
        y -= 6;
        for (final words in lines) {
          drawLine(words, right - _signatureWidth, _signatureWidth, style, 'center');
        }
        atPageTop = false;
      case BlockType.pageBreak:
        break;
    }
    if (style.after > 0) {
      if (room(style.after)) {
        y -= style.after;
      } else {
        newPage();
      }
    }
  }

  // A trailing empty page (from spacing or a final page break) isn't printed.
  while (pages.length > 1 && pages.last.isEmpty) {
    pages.removeLast();
  }
  return Layout(paper: doc.paper, width: width, height: height, pages: pages);
}

/// Pages the document prints on (what the customer pays for).
Future<int> countTextPages(TextDocument doc) async => layoutTextDocument(doc).pages.length;

/// Printable text in the pdf package's WinAnsi form (one char code per byte, as its Type 1 fonts write strings).
String _winAnsi(String text) => String.fromCharCodes(text.runes.map((code) => _winAnsiCode[code] ?? 0x3f));

class RenderedPdf {
  const RenderedPdf({required this.bytes, required this.pageCount});
  final Uint8List bytes;
  final int pageCount;
}

/// The print-ready PDF, with "Page X of Y" at the foot of every page.
Future<RenderedPdf> renderTextPdf(TextDocument doc) async {
  final layout = layoutTextDocument(doc);
  final document = pdf.PdfDocument();
  final regular = pdf.PdfFont.times(document);
  final bold = pdf.PdfFont.timesBold(document);
  const black = pdf.PdfColor(0, 0, 0);
  final total = layout.pages.length;
  for (var index = 0; index < total; index++) {
    final page = pdf.PdfPage(document, pageFormat: pdf.PdfPageFormat(layout.width, layout.height));
    final g = page.getGraphics();
    for (final op in layout.pages[index]) {
      switch (op) {
        case TextOp():
          g
            ..setFillColor(black)
            ..drawString(op.bold ? bold : regular, op.size, _winAnsi(op.text), op.x, op.y);
        case LineOp():
          g
            ..setStrokeColor(black)
            ..setLineWidth(0.8)
            ..drawLine(op.x1, op.y1, op.x2, op.y2)
            ..strokePath();
      }
    }
    if (total > 1) {
      final footer = 'Page ${index + 1} of $total';
      final footerWidth = _regular.widthOfTextAtSize(footer, _footerSize);
      g
        ..setFillColor(const pdf.PdfColor(0.35, 0.35, 0.35))
        ..drawString(regular, _footerSize, footer, (layout.width - footerWidth) / 2, _footerY);
    }
  }
  // Registers itself as the document's info dictionary.
  pdf.PdfInfo(document, producer: 'PrintBot', creator: 'PrintBot');
  return RenderedPdf(bytes: await document.save(), pageCount: total);
}

// ---- Uploaded PDFs --------------------------------------------------------------------------------------------

/// Page count of an uploaded PDF, or null if it isn't a readable PDF.
Future<int?> countPdfPages(Uint8List bytes) async => countPdfPagesSync(bytes);
