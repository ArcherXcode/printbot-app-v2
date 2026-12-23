import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../core/theme/app_theme.dart';
import '../core/theme/tokens.dart';
import 'containers.dart';
import 'feedback.dart';
import 'foundation.dart';

class ChartPoint {
  const ChartPoint(this.label, this.value);
  final String label;
  final double value;
}

/// Daily bar chart (expoPrintbotApp components/ui/Charts.tsx `BarChart`): one accent, quieter bars (45 %) for past days
/// and a solid one for today, a hairline baseline, first / middle / last labels. The bars grow from the baseline once,
/// and again when a new range comes in (14 → 30 days), in 260 ms; still with Reduce Motion. The semantics label
/// summarises the data ("… Total ₹1,200, highest ₹300 on 24 Oct.").
class BarChart extends StatelessWidget {
  const BarChart({super.key, required this.points, required this.semanticLabel, this.height = 120, this.formatValue});
  final List<ChartPoint> points;
  final String semanticLabel;
  final double height;
  final String Function(double value)? formatValue;

  @override
  Widget build(BuildContext context) {
    final format = formatValue ?? (double v) => v == v.roundToDouble() ? '${v.round()}' : '$v';
    final total = points.fold<double>(0, (sum, point) => sum + point.value);
    if (total == 0) {
      return PbText('Nothing in this period yet.', variant: TextVariant.subhead, tone: TextTone.textTertiary, semanticsLabel: '$semanticLabel: nothing yet');
    }
    ChartPoint? peak;
    for (final point in points) {
      if (peak == null || point.value > peak.value) peak = point;
    }
    final ticks = points.length > 2 ? [0, (points.length - 1) ~/ 2, points.length - 1] : [for (var i = 0; i < points.length; i++) i];
    final p = context.pb;
    final spoken = '$semanticLabel. Total ${format(total)}${peak != null && peak.value > 0 ? ', highest ${format(peak.value)} on ${peak.label}' : ''}.';
    return Semantics(
      container: true,
      image: true,
      label: spoken,
      excludeSemantics: true,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(
          height: height,
          child: TweenAnimationBuilder<double>(
            key: ValueKey(points.length),
            tween: Tween(begin: 0, end: 1),
            duration: Motion.of(context, const Duration(milliseconds: 260)),
            curve: Motion.ease,
            builder: (context, grow, _) => CustomPaint(size: Size.infinite, painter: _BarPainter(points: points, grow: grow, bar: p.accent, baseline: p.border)),
          ),
        ),
        const SizedBox(height: 6),
        Row(children: [
          for (final index in ticks)
            Expanded(
              child: PbText(
                points[index].label,
                variant: TextVariant.caption,
                tone: TextTone.textTertiary,
                maxLines: 1,
                align: index == 0 ? TextAlign.left : (index == points.length - 1 ? TextAlign.right : TextAlign.center),
              ),
            ),
        ]),
      ]),
    );
  }
}

class _BarPainter extends CustomPainter {
  _BarPainter({required this.points, required this.grow, required this.bar, required this.baseline});
  final List<ChartPoint> points;
  final double grow;
  final Color bar, baseline;

  @override
  void paint(Canvas canvas, Size size) {
    final height = size.height;
    final width = size.width;
    final maxValue = math.max(1.0, points.fold<double>(0, (best, point) => math.max(best, point.value)));
    final gap = points.length > 20 ? 2.0 : 4.0;
    final barWidth = points.isEmpty ? 0.0 : math.max(2.0, (width - gap * (points.length - 1)) / points.length);
    for (var index = 0; index < points.length; index++) {
      final value = points[index].value;
      if (value <= 0) continue;
      final barHeight = math.max(2.0, (value / maxValue) * (height - 4)) * grow;
      if (barHeight <= 0) continue;
      final isLast = index == points.length - 1;
      final rect = Rect.fromLTWH(index * (barWidth + gap), height - barHeight, barWidth, barHeight);
      canvas.drawRRect(RRect.fromRectAndRadius(rect, Radius.circular(math.min(4, barWidth / 2))), Paint()..color = bar.withValues(alpha: isLast ? 1 : 0.45));
    }
    canvas.drawLine(
      Offset(0, height - 0.5),
      Offset(width, height - 0.5),
      Paint()
        ..color = baseline
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(_BarPainter old) => old.grow != grow || old.points != points || old.bar != bar || old.baseline != baseline;
}

/// RN `deltaTone`: the delta line in green ("up"), red ("down") or quiet.
enum DeltaTone { up, down, neutral }

/// One KPI tile's content (expoPrintbotApp components/ui/Stat.tsx `StatProps`, the web app's `Stat`).
class StatSpec {
  const StatSpec({
    required this.label,
    required this.value,
    this.unit,
    this.delta,
    this.deltaTone = DeltaTone.neutral,
    this.icon,
    this.tone = TileTone.brand,
    this.onPressed,
    this.progress,
    this.spark,
  });
  final String label, value;

  /// A small unit after the value ("orders", "min").
  final String? unit;

  /// Small context line at the tile's foot: "12 orders", "₹1,23,456.00".
  final String? delta;
  final DeltaTone deltaTone;
  final IconData? icon;
  final TileTone tone;
  final VoidCallback? onPressed;

  /// 0–1: a 6 dp progress bar under the value.
  final double? progress;

  /// Values oldest first: a 28 dp sparkline under the value (brand line, faint fill).
  final List<double>? spark;
}

/// KPI tile (the voltrack `Stat`, reactPrintbotDashboard docs/design-system.md §0.5): a card with 14 dp padding; the
/// label (13/18 500 `textSecondary`) at the top left and a 28 dp tinted icon chip (16 dp glyph) at the top right; the
/// value (`kpi`, tabular; shrinks to fit) with an optional small unit; then a progress bar or a sparkline; the sub-line
/// pinned to the foot (`textTertiary`; green or red only for a real direction). Tappable tiles (filtered lists) get the
/// press scale and are read as one button. A new value cross-fades in.
class StatCard extends StatelessWidget {
  const StatCard({super.key, required this.stat, this.fill = false});
  final StatSpec stat;

  /// In a grid row the tile is as tall as the row (the sub-line sits at the foot); alone it is as tall as it needs.
  final bool fill;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final spoken = '${stat.label}: ${stat.value}${stat.unit != null ? ' ${stat.unit}' : ''}${stat.delta != null ? ', ${stat.delta}' : ''}';
    final deltaTone = switch (stat.deltaTone) { DeltaTone.up => TextTone.successText, DeltaTone.down => TextTone.dangerText, DeltaTone.neutral => TextTone.textTertiary };
    final spark = stat.spark;
    return PbCard(
      inset: false,
      padded: false,
      onPressed: stat.onPressed,
      semanticLabel: spoken,
      child: Semantics(
        container: true,
        label: stat.onPressed == null ? spoken : null,
        excludeSemantics: true,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: Padding(padding: const EdgeInsets.only(top: 4), child: PbText(stat.label, variant: TextVariant.footnoteStrong, tone: TextTone.textSecondary, maxLines: 3))),
              if (stat.icon != null) ...[
                const SizedBox(width: 8),
                IconTile(stat.icon!, tone: stat.tone, size: Layout.kpiChip, iconSize: Layout.kpiGlyph),
              ],
            ]),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: AnimatedSwitcher(
                  duration: Motion.of(context, const Duration(milliseconds: 200)),
                  child: Row(key: ValueKey(stat.value), mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
                    PbText(stat.value, variant: TextVariant.kpi, tabular: true, maxLines: 1),
                    if (stat.unit != null) ...[const SizedBox(width: 4), PbText(stat.unit!, variant: TextVariant.subhead, tone: TextTone.textTertiary, maxLines: 1)],
                  ]),
                ),
              ),
            ),
            if (stat.progress != null) ...[
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(Layout.progress / 2),
                child: SizedBox(
                  height: Layout.progress,
                  child: Stack(fit: StackFit.expand, children: [
                    ColoredBox(color: p.surfaceSunken),
                    FractionallySizedBox(alignment: Alignment.centerLeft, widthFactor: stat.progress!.clamp(0.0, 1.0), child: ColoredBox(color: p.success)),
                  ]),
                ),
              ),
            ] else if (spark != null && spark.length > 1) ...[
              const SizedBox(height: 6),
              SizedBox(height: Layout.sparkline, width: double.infinity, child: CustomPaint(painter: SparklinePainter(spark, line: p.accent))),
            ],
            if (fill) const Spacer(),
            if (stat.delta != null) ...[const SizedBox(height: 8), PbText(stat.delta!, variant: TextVariant.caption, tone: deltaTone, weight: FontWeight.w400, maxLines: 2)],
          ]),
        ),
      ),
    );
  }
}

/// A sparkline: the values as a brand line with a faint fill under it, a dot on the newest value.
class SparklinePainter extends CustomPainter {
  SparklinePainter(this.values, {required this.line});
  final List<double> values;
  final Color line;

  @override
  void paint(Canvas canvas, Size size) {
    if (values.length < 2) return;
    final hi = values.reduce(math.max), lo = values.reduce(math.min);
    final span = hi - lo == 0 ? 1.0 : hi - lo;
    final dx = size.width / (values.length - 1);
    Offset at(int i) => Offset(i * dx, size.height - 2 - (values[i] - lo) / span * (size.height - 4));
    final path = Path()..moveTo(0, at(0).dy);
    for (var i = 1; i < values.length; i++) {
      path.lineTo(at(i).dx, at(i).dy);
    }
    final fill = Path.from(path)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(fill, Paint()..color = line.withValues(alpha: 0.10));
    canvas.drawPath(
      path,
      Paint()
        ..color = line
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.drawCircle(at(values.length - 1), 2.5, Paint()..color = line);
  }

  @override
  bool shouldRepaint(SparklinePainter old) => old.line != line || !listEquals(old.values, values);
}

/// KPI tiles in a grid (the web app's `StatGrid`): 2 columns on phones, gaps equal to the gutter, rows as tall as their
/// tallest tile (the sub-lines line up at the foot); the tiles stagger in on first appearance.
class StatGrid extends StatelessWidget {
  const StatGrid({super.key, required this.stats, this.columns = 2});
  final List<StatSpec> stats;
  final int columns;

  @override
  Widget build(BuildContext context) {
    final gap = context.spacing.gutter;
    final rows = <List<StatSpec>>[];
    for (var i = 0; i < stats.length; i += columns) {
      rows.add(stats.sublist(i, math.min(i + columns, stats.length)));
    }
    return Padding(
      padding: context.gutter,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (var r = 0; r < rows.length; r++) ...[
          if (r > 0) SizedBox(height: gap),
          IntrinsicHeight(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (var c = 0; c < columns; c++) ...[
                if (c > 0) SizedBox(width: gap),
                Expanded(child: c < rows[r].length ? StaggeredIn(index: r * columns + c, child: StatCard(stat: rows[r][c], fill: true)) : const SizedBox()),
              ],
            ]),
          ),
        ],
      ]),
    );
  }
}
