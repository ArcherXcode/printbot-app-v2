import 'dart:math' as math;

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

/// One stat card's content (expoPrintbotApp components/ui/Stat.tsx `StatProps`).
class StatSpec {
  const StatSpec({required this.label, required this.value, this.delta, this.deltaTone = DeltaTone.neutral, this.icon, this.tone = TileTone.brand, this.onPressed});
  final String label, value;

  /// Small context line under the value: "12 orders", "₹1,23,456.00".
  final String? delta;
  final DeltaTone deltaTone;
  final IconData? icon;
  final TileTone tone;
  final VoidCallback? onPressed;
}

/// Stat card (expoPrintbotApp components/ui/Stat.tsx `StatCard`, §4): an icon tile, the label, a big tabular value
/// (shrinks to fit, like RN's `adjustsFontSizeToFit`) and an optional delta. Tappable cards (filtered lists) get the press
/// scale and are read as one button. A new value cross-fades in.
class StatCard extends StatelessWidget {
  const StatCard({super.key, required this.stat});
  final StatSpec stat;

  @override
  Widget build(BuildContext context) {
    final spoken = '${stat.label}: ${stat.value}${stat.delta != null ? ', ${stat.delta}' : ''}';
    final deltaTone = switch (stat.deltaTone) { DeltaTone.up => TextTone.successText, DeltaTone.down => TextTone.dangerText, DeltaTone.neutral => TextTone.textTertiary };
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
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (stat.icon != null) ...[IconTile(stat.icon!, tone: stat.tone, size: 36, iconSize: 18), const SizedBox(height: 12)],
            PbText(stat.label, variant: TextVariant.footnote, tone: TextTone.textSecondary, maxLines: 2),
            const SizedBox(height: 4),
            SizedBox(
              width: double.infinity,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: AnimatedSwitcher(
                  duration: Motion.of(context, const Duration(milliseconds: 200)),
                  child: PbText(stat.value, key: ValueKey(stat.value), variant: TextVariant.kpi, tabular: true, maxLines: 1),
                ),
              ),
            ),
            if (stat.delta != null) ...[const SizedBox(height: 4), PbText(stat.delta!, variant: TextVariant.caption, tone: deltaTone, maxLines: 2)],
          ]),
        ),
      ),
    );
  }
}

/// Stat cards in a grid (expoPrintbotApp components/ui/Stat.tsx `StatGrid`): 2 columns on phones, 12 pt gaps, rows as
/// tall as their tallest card; the cards stagger in on first appearance.
class StatGrid extends StatelessWidget {
  const StatGrid({super.key, required this.stats, this.columns = 2});
  final List<StatSpec> stats;
  final int columns;

  @override
  Widget build(BuildContext context) {
    final rows = <List<StatSpec>>[];
    for (var i = 0; i < stats.length; i += columns) {
      rows.add(stats.sublist(i, math.min(i + columns, stats.length)));
    }
    return Padding(
      padding: context.gutter,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (var r = 0; r < rows.length; r++) ...[
          if (r > 0) const SizedBox(height: 12),
          IntrinsicHeight(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (var c = 0; c < columns; c++) ...[
                if (c > 0) const SizedBox(width: 12),
                Expanded(child: c < rows[r].length ? StaggeredIn(index: r * columns + c, child: StatCard(stat: rows[r][c])) : const SizedBox()),
              ],
            ]),
          ),
        ],
      ]),
    );
  }
}
