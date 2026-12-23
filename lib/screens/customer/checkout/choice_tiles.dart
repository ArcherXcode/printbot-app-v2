import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../ui/ui.dart';

class Choice<T> {
  const Choice({required this.value, required this.label, this.hint, this.disabled = false});
  final T value;
  final String label;
  final String? hint;
  final bool disabled;
}

/// Exclusive choice as equal-width tiles (expoPrintbotApp components/checkout/ChoiceTiles.tsx): name and its price
/// effect ("₹2/page") on two lines, the chosen one with a brand ring, tint and a tick, so the state never relies on
/// colour alone. The ring, fill and tick ease over 150 ms.
class ChoiceTiles<T> extends StatelessWidget {
  const ChoiceTiles({super.key, required this.choices, required this.value, required this.onChange, required this.label, this.columns});
  final List<Choice<T>> choices;
  final T? value;
  final ValueChanged<T> onChange;

  /// Spoken group name ("Colour").
  final String label;

  /// Tiles per row (default: all on one row up to 3, else 2).
  final int? columns;

  @override
  Widget build(BuildContext context) {
    final perRow = columns ?? (choices.length <= 3 ? choices.length : 2);
    final rows = <List<Choice<T>>>[
      for (var i = 0; i < choices.length; i += perRow) choices.sublist(i, (i + perRow).clamp(0, choices.length)),
    ];
    return Semantics(
      container: true,
      label: label,
      explicitChildNodes: true,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (var r = 0; r < rows.length; r++) ...[
          if (r > 0) const SizedBox(height: 8),
          IntrinsicHeight(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (var i = 0; i < perRow; i++) ...[
                if (i > 0) const SizedBox(width: 8),
                // Keep tiles the same width on a short last row.
                Expanded(child: i < rows[r].length ? _Tile(choice: rows[r][i], selected: rows[r][i].value == value, onChange: onChange) : const SizedBox()),
              ],
            ]),
          ),
        ],
      ]),
    );
  }
}

class _Tile<T> extends StatelessWidget {
  const _Tile({required this.choice, required this.selected, required this.onChange});
  final Choice<T> choice;
  final bool selected;
  final ValueChanged<T> onChange;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final duration = Motion.of(context, Motion.press);
    return Semantics(
      inMutuallyExclusiveGroup: true,
      checked: selected,
      child: Pressable(
        semanticLabel: choice.hint != null ? '${choice.label}, ${choice.hint}' : choice.label,
        excludeChildSemantics: true,
        selected: selected,
        onPressed: choice.disabled
            ? null
            : () {
                if (selected) return;
                Haptics.select();
                onChange(choice.value);
              },
        builder: (context, pressed) => Opacity(
          opacity: choice.disabled ? 0.45 : 1,
          child: AnimatedContainer(
            duration: duration,
            curve: Motion.ease,
            constraints: const BoxConstraints(minHeight: 56),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: selected ? p.accentSubtle : (pressed ? p.surfaceSunken : p.surface),
              borderRadius: BorderRadius.circular(context.radii.tile),
              border: Border.all(color: selected ? p.accent : p.border, width: 1.5),
            ),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  PbText(choice.label, variant: TextVariant.subheadStrong, tone: selected ? TextTone.accentText : TextTone.text, maxLines: 2),
                  if (choice.hint != null) ...[
                    const SizedBox(height: 2),
                    PbText(choice.hint!, variant: TextVariant.caption, tone: selected ? TextTone.accentText : TextTone.textSecondary, tabular: true, maxLines: 2),
                  ],
                ]),
              ),
              const SizedBox(width: 8),
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: AnimatedContainer(
                  duration: duration,
                  curve: Motion.ease,
                  width: 20,
                  height: 20,
                  decoration: BoxDecoration(
                    color: selected ? p.accent : Colors.transparent,
                    shape: BoxShape.circle,
                    border: Border.all(color: selected ? p.accent : p.borderStrong, width: 1.5),
                  ),
                  child: AnimatedScale(
                    scale: selected ? 1 : 0,
                    duration: duration,
                    curve: Motion.ease,
                    child: Icon(LucideIcons.check, size: 12, color: p.onAccent),
                  ),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
