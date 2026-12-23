import 'package:flutter/material.dart';

import '../../../core/sealed/sealed.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../ui/ui.dart';

/// The platform serif ("serif" on Android, Times New Roman on iOS), as the Expo preview uses.
const _serif = 'serif';
const _serifFallback = ['Times New Roman', 'Times', 'Noto Serif'];

/// A readable preview of a written legal document, drawn natively from its blocks (expoPrintbotApp
/// components/legal-docs/TextDocumentPreview.tsx): the same order, numbering and styles as the print (serif, numbered
/// clauses, signature lines), reflowed to the screen. Text shows as it will print (₹ as "Rs.", unsupported
/// characters as "?"). The exact pages come from the print layout; page breaks and the stamp space are marked.
class TextDocumentPreview extends StatelessWidget {
  const TextDocumentPreview({super.key, required this.document, this.pageCount});
  final TextDocument document;
  final int? pageCount;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final scaler = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.8);
    TextStyle base(double size, double lineHeight, {FontWeight weight = FontWeight.w400}) =>
        TextStyle(fontFamily: _serif, fontFamilyFallback: _serifFallback, fontSize: size, height: lineHeight / size, fontWeight: weight, color: p.text);
    final body = base(16, 24);
    Widget text(String value, TextStyle style, {TextAlign align = TextAlign.left, bool header = false}) {
      final widget = Text(value, style: style, textAlign: align, textScaler: scaler);
      return header ? Semantics(header: true, child: widget) : widget;
    }

    Widget dashedRule() => Expanded(child: CustomPaint(size: const Size.fromHeight(1), painter: _DashPainter(p.borderStrong)));

    var number = 0;
    final children = <Widget>[];
    if (document.stampSpace) {
      children.add(Container(
        height: 96,
        margin: const EdgeInsets.only(bottom: 16),
        child: CustomPaint(
          painter: _DashedBoxPainter(p.borderStrong, context.radii.control),
          child: const Center(child: PbText('Space for the stamp (top of page 1)', variant: TextVariant.footnote, tone: TextTone.textTertiary, align: TextAlign.center)),
        ),
      ));
    }
    for (final block in document.blocks) {
      if (block.type == BlockType.pageBreak) {
        children.add(Semantics(
          container: true,
          label: 'Page break',
          excludeSemantics: true,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Row(children: [dashedRule(), const SizedBox(width: 8), const PbText('Page break', variant: TextVariant.caption, tone: TextTone.textTertiary), const SizedBox(width: 8), dashedRule()]),
          ),
        ));
        continue;
      }
      if (block.type == BlockType.title || block.type == BlockType.heading) number = 0;
      final value = toPrintable(block.text);
      switch (block.type) {
        case BlockType.title:
          children.add(Padding(padding: const EdgeInsets.only(bottom: 14), child: text(value, base(20, 27, weight: FontWeight.w700), align: TextAlign.center, header: true)));
        case BlockType.heading:
          children.add(Padding(padding: const EdgeInsets.only(top: 10, bottom: 6), child: text(value, base(17, 24, weight: FontWeight.w700), header: true)));
        case BlockType.numbered:
          number += 1;
          children.add(Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [SizedBox(width: 30, child: text('$number.', body)), Expanded(child: text(value, body))]),
          ));
        case BlockType.bullet:
          children.add(Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 22, child: Padding(padding: const EdgeInsets.only(left: 6), child: text('•', body))),
              Expanded(child: text(value, body)),
            ]),
          ));
        case BlockType.signature:
          children.add(Padding(
            padding: const EdgeInsets.only(top: 30, bottom: 10),
            child: Align(
              alignment: Alignment.centerRight,
              child: FractionallySizedBox(
                widthFactor: 0.62,
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Container(height: 1, color: p.text), const SizedBox(height: 4), text(value, body, align: TextAlign.center)]),
              ),
            ),
          ));
        case BlockType.paragraph:
        case BlockType.pageBreak:
          // Print is justified; on a phone-width column that leaves wide gaps, so the preview reads left-aligned.
          children.add(Padding(padding: const EdgeInsets.only(bottom: 10), child: text(value, body)));
      }
    }

    final pages = pageCount;
    return Semantics(
      container: true,
      label: 'Preview of the document${pages != null ? ', $pages ${pages == 1 ? 'page' : 'pages'} when printed' : ''}',
      child: Padding(
        padding: context.gutter,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
          decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(context.radii.tile), border: Border.all(color: p.border, width: 0.6)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
        ),
      ),
    );
  }
}

/// A dashed hairline (RN `borderStyle: "dashed"`).
class _DashPainter extends CustomPainter {
  _DashPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1;
    for (double x = 0; x < size.width; x += 6) {
      canvas.drawLine(Offset(x, 0.5), Offset((x + 3).clamp(0, size.width), 0.5), paint);
    }
  }

  @override
  bool shouldRepaint(_DashPainter old) => old.color != color;
}

/// A dashed rounded border around the stamp space.
class _DashedBoxPainter extends CustomPainter {
  _DashedBoxPainter(this.color, this.radius);
  final Color color;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final path = Path()..addRRect(RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius)).deflate(0.5));
    for (final metric in path.computeMetrics()) {
      for (double d = 0; d < metric.length; d += 6) {
        canvas.drawPath(metric.extractPath(d, d + 3), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DashedBoxPainter old) => old.color != color || old.radius != radius;
}

/// A dashed rule between two widgets, for the editor's page-break block too.
class DashedRule extends StatelessWidget {
  const DashedRule({super.key});
  @override
  Widget build(BuildContext context) => CustomPaint(size: const Size.fromHeight(1), painter: _DashPainter(context.pb.borderStrong));
}
