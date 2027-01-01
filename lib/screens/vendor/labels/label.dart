import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:pdf/pdf.dart' show PdfPageFormat;
import 'package:pdf/widgets.dart' as pw;

import '../../../core/api/json.dart';
import '../../../data/status.dart';
import '../logic/vendor_format.dart';

// Pickup labels: the sticker on a packed order, with its pickup code big enough to find on a shelf. When the customer
// says the code, the shop checks it in PrintBot and picks the package with the same code. The web app draws the same
// label (reactPrintbotDashboard src/modules/printing/label.ts): change both together.

/// The shop's label printer (`label` in GET /vendor/print-settings), shared with the web app.
class LabelSettings {
  const LabelSettings({this.enabled = false, this.widthMm = 50, this.heightMm = 25, this.afterReady = true, this.printer});

  factory LabelSettings.fromJson(Json json) => LabelSettings(
        enabled: asBool(json['enabled']) ?? false,
        widthMm: asDouble(json['width_mm']) ?? 50,
        heightMm: asDouble(json['height_mm']) ?? 25,
        afterReady: asBool(json['after_ready']) ?? true,
        printer: asString(json['printer']),
      );

  static const minWidth = 25.0, maxWidth = 210.0, minHeight = 15.0, maxHeight = 300.0;

  final bool enabled;
  final double widthMm, heightMm;

  /// The web app prints the label as soon as an order is ready. A phone has a switch of its own ([labelAfterReadyProvider]).
  final bool afterReady;

  /// What the computer's print dialog calls the printer; kept as it is here.
  final String? printer;

  Json toJson() => {'enabled': enabled, 'width_mm': widthMm, 'height_mm': heightMm, 'after_ready': afterReady, 'printer': printer};

  LabelSettings copyWith({bool? enabled, double? widthMm, double? heightMm}) =>
      LabelSettings(enabled: enabled ?? this.enabled, widthMm: widthMm ?? this.widthMm, heightMm: heightMm ?? this.heightMm, afterReady: afterReady, printer: printer);
}

/// "482 913": read out in two halves, as the customer's screen shows it.
String spacedCode(String code) => code.length == 6 ? '${code.substring(0, 3)} ${code.substring(3)}' : code;

class LabelContent {
  const LabelContent({required this.ref, required this.code, required this.customer, required this.contents, this.collectBy});

  final String ref, code;

  /// First name only: labels are seen by others.
  final String customer;

  /// "2 files · Blue pen × 1"
  final String contents;

  /// "3 Jan", the last day to collect it.
  final String? collectBy;

  static const sample = LabelContent(ref: '#A1B2C3', code: '482913', customer: 'Ananya', contents: '2 files · Blue pen × 1', collectBy: '3 Jan');

  /// What goes on the label of a ready order (GET /orders/:id); null when it has no code.
  static LabelContent? of(Json order) {
    final code = asString(order['pickup_otp']);
    if (normalizeStatus(order['status']) != 'READY' || code == null || code.isEmpty) return null;
    final files = asJsonList(order['items']).length;
    final name = (asString(asJson(order['customer'])['first_name']) ?? '').trim();
    final closes = formatDate(order['pickup_closes_at']);
    return LabelContent(
      ref: orderRef(order['id']),
      code: code,
      customer: name.isEmpty ? 'Customer' : name,
      contents: [
        if (files > 0) pluralize(files, 'file'),
        for (final entry in asJsonList(order['stationery_items'])) '${entry['name']} × ${entry['quantity']}',
      ].join(' · '),
      // "3 Jan 2027" without its year.
      collectBy: closes?.split(' ').take(2).join(' '),
    );
  }
}

const _ink = Color(0xFF000000);

/// Draws the label over [size]; [widthMm] × [heightMm] is its real size. Black on white: label printers print nothing
/// else well.
void paintLabel(Canvas canvas, Size size, LabelContent label, {required double widthMm, required double heightMm}) {
  final scale = size.width / widthMm;
  double px(double mm) => mm * scale;
  canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFFFFFFFF));
  final ink = Paint()..color = _ink;
  final pad = px((math.min(widthMm, heightMm) * 0.07).clamp(1.5, 4));
  final inner = size.width - pad * 2;

  TextPainter text(String value, double pixels, FontWeight weight, {double maxWidth = double.infinity}) => TextPainter(
        text: TextSpan(text: value, style: TextStyle(fontFamily: 'Inter', fontSize: pixels, height: 1, fontWeight: weight, color: _ink)),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: maxWidth);

  void draw(TextPainter painter, double left, double baseline) {
    painter.paint(canvas, Offset(left, baseline - painter.computeDistanceToActualBaseline(TextBaseline.alphabetic)));
  }

  /// One line with a text at each end: the one that matters more is kept [whole], the other is shortened to the room
  /// that leaves.
  void line(double baseline, double pixels, String left, String? right, (FontWeight, FontWeight) weights, {required bool wholeLeft}) {
    double write(bool isLeft, double room) {
      final painter = text(isLeft ? left : right!, pixels, isLeft ? weights.$1 : weights.$2, maxWidth: math.max(0, room));
      final width = painter.width;
      draw(painter, isLeft ? pad : size.width - pad - width, baseline);
      painter.dispose();
      return width;
    }

    if (right == null) {
      write(true, inner);
      return;
    }
    final used = write(wholeLeft, inner * 0.68);
    write(!wholeLeft, inner - used - pixels * 0.6);
  }

  final small = px(math.min(heightMm * 0.13, widthMm * 0.1).clamp(2.4, 7));
  final top = pad + small * 0.8;
  line(top, small, label.ref, label.customer, (FontWeight.w700, FontWeight.w600), wholeLeft: true);
  final rule = top + small * 0.45;
  canvas.drawRect(Rect.fromLTWH(pad, rule, inner, px(0.25)), ink);

  // Under 20 mm there is only room for the code.
  final foot = heightMm >= 20;
  final bottom = size.height - pad - (foot ? small * 0.2 : 0);
  if (foot) line(bottom, small * 0.9, label.contents, label.collectBy == null ? null : 'by ${label.collectBy}', (FontWeight.w500, FontWeight.w600), wholeLeft: false);

  final from = rule + px(0.6);
  final to = foot ? bottom - small * 1.05 : bottom;
  final code = spacedCode(label.code);
  // Digits are about 0.73 of the font size high.
  var pixels = (to - from) / 0.78;
  final wide = text(code, pixels, FontWeight.w700);
  if (wide.width > inner) pixels *= inner / wide.width;
  wide.dispose();
  final big = text(code, pixels, FontWeight.w700);
  draw(big, (size.width - big.width) / 2, from + (to - from) / 2 + pixels * 0.365);
  big.dispose();
}

/// The label as it prints, for the settings screen.
class LabelPainter extends CustomPainter {
  const LabelPainter(this.label, {required this.widthMm, required this.heightMm});
  final LabelContent label;
  final double widthMm, heightMm;

  @override
  void paint(Canvas canvas, Size size) => paintLabel(canvas, size, label, widthMm: widthMm, heightMm: heightMm);

  @override
  bool shouldRepaint(LabelPainter old) => old.label != label || old.widthMm != widthMm || old.heightMm != heightMm;
}

/// The label as a picture at its real size: 600 dots per inch, 300 for big ones (a shipping label).
Future<ui.Image> labelImage(LabelContent label, LabelSettings settings) async {
  final dpi = settings.widthMm * settings.heightMm > 6000 ? 300 : 600;
  final width = (settings.widthMm / 25.4 * dpi).round(), height = (settings.heightMm / 25.4 * dpi).round();
  final recorder = ui.PictureRecorder();
  paintLabel(Canvas(recorder), Size(width.toDouble(), height.toDouble()), label, widthMm: settings.widthMm, heightMm: settings.heightMm);
  final picture = recorder.endRecording();
  try {
    return await picture.toImage(width, height);
  } finally {
    picture.dispose();
  }
}

Future<Uint8List> _bytes(LabelContent label, LabelSettings settings, ui.ImageByteFormat format, void Function(ui.Image image)? use) async {
  final image = await labelImage(label, settings);
  try {
    use?.call(image);
    return (await image.toByteData(format: format))!.buffer.asUint8List();
  } finally {
    image.dispose();
  }
}

/// For a label printer's own app.
Future<Uint8List> labelPng(LabelContent label, LabelSettings settings) => _bytes(label, settings, ui.ImageByteFormat.png, null);

/// A page per label, each exactly the label's size.
Future<Uint8List> labelsPdf(List<LabelContent> labels, LabelSettings settings) async {
  final document = pw.Document(title: 'PrintBot labels');
  final format = PdfPageFormat(settings.widthMm * PdfPageFormat.mm, settings.heightMm * PdfPageFormat.mm, marginAll: 0);
  for (final label in labels) {
    late final int width, height;
    final pixels = await _bytes(label, settings, ui.ImageByteFormat.rawRgba, (image) {
      width = image.width;
      height = image.height;
    });
    final picture = pw.RawImage(bytes: pixels, width: width, height: height);
    document.addPage(pw.Page(pageFormat: format, build: (_) => pw.FullPage(ignoreMargins: true, child: pw.Image(picture, fit: pw.BoxFit.fill))));
  }
  return document.save();
}
