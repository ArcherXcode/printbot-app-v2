import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../ui/ui.dart';

/// expoPrintbotApp components/checkout/AddFiles.tsx.

class AddAction {
  const AddAction({required this.key, required this.label, required this.icon, required this.onPress, this.loading = false});
  final String key, label;
  final IconData icon;
  final VoidCallback onPress;
  final bool loading;
}

/// The inviting empty state of the files step: a tile tinted with the service colour and a dashed edge, a large icon on
/// a white disc, one sentence, the primary action and the other sources, and the accepted formats.
class DropZone extends StatelessWidget {
  const DropZone({super.key, required this.tone, required this.icon, required this.title, required this.message, required this.actions, required this.formats, this.disabled = false});
  final TileTone tone;
  final IconData icon;
  final String title, message;

  /// The first action is the screen's primary; the rest sit side by side under it.
  final List<AddAction> actions;

  /// "PDF", "Word (.docx)", "Up to 150 MB" …
  final List<String> formats;
  final bool disabled;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final tint = tileColors(context, tone);
    final primary = actions.isNotEmpty ? actions.first : null;
    final rest = actions.skip(1).toList();
    return Padding(
      padding: context.gutter,
      child: DashedBorder(
        color: tint.fg.withValues(alpha: 0.35),
        child: Container(
          padding: const EdgeInsets.fromLTRB(20, 28, 20, 20),
          decoration: BoxDecoration(color: tint.bg, borderRadius: BorderRadius.circular(context.radii.card)),
          child: Column(children: [
            ExcludeSemantics(
              child: Container(
                width: 68,
                height: 68,
                decoration: BoxDecoration(color: context.isDark ? p.brandOverlay : p.surface, borderRadius: BorderRadius.circular(22)),
                child: Icon(icon, size: 30, color: tint.fg),
              ),
            ),
            const SizedBox(height: 16),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 320),
              child: Column(children: [
                Semantics(header: true, child: PbText(title, variant: TextVariant.title3, color: tint.fg, align: TextAlign.center)),
                const SizedBox(height: 4),
                PbText(message, variant: TextVariant.subhead, tone: TextTone.textSecondary, align: TextAlign.center),
              ]),
            ),
            const SizedBox(height: 16),
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (primary != null)
                PbButton(
                  label: primary.label,
                  icon: primary.icon,
                  size: ButtonSize.lg,
                  fullWidth: true,
                  loading: primary.loading,
                  haptic: false,
                  onPressed: disabled ? null : primary.onPress,
                ),
              if (rest.isNotEmpty) ...[
                const SizedBox(height: 10),
                Row(children: [
                  for (var i = 0; i < rest.length; i++) ...[
                    if (i > 0) const SizedBox(width: 10),
                    Expanded(
                      child: PbButton(
                        label: rest[i].label,
                        icon: rest[i].icon,
                        variant: ButtonVariant.secondary,
                        fullWidth: true,
                        loading: rest[i].loading,
                        onPressed: disabled ? null : rest[i].onPress,
                      ),
                    ),
                  ],
                ]),
              ],
            ]),
            if (formats.isNotEmpty) ...[const SizedBox(height: 16), FormatList(formats: formats)],
          ]),
        ),
      ),
    );
  }
}

/// Accepted formats as small pills ("PDF", "Word (.docx)", "Up to 150 MB").
class FormatList extends StatelessWidget {
  const FormatList({super.key, required this.formats, this.center = true});
  final List<String> formats;
  final bool center;

  @override
  Widget build(BuildContext context) {
    if (formats.isEmpty) return const SizedBox.shrink();
    final p = context.pb;
    return Semantics(
      container: true,
      label: 'Accepted: ${formats.join(', ')}',
      excludeSemantics: true,
      child: Wrap(alignment: center ? WrapAlignment.center : WrapAlignment.start, spacing: 6, runSpacing: 6, children: [
        for (final format in formats)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(color: context.isDark ? p.brandOverlay : p.surface, borderRadius: BorderRadius.circular(999)),
            child: PbText(format, variant: TextVariant.caption, tone: TextTone.textSecondary, maxScale: 1.4),
          ),
      ]),
    );
  }
}

/// "Add more" under the file list: a dashed card with one button per source.
class AddMoreBar extends StatelessWidget {
  const AddMoreBar({super.key, required this.actions, this.disabled = false, this.label = 'Add more'});
  final List<AddAction> actions;
  final bool disabled;
  final String label;

  @override
  Widget build(BuildContext context) => Padding(
        padding: context.gutter,
        child: DashedBorder(
          color: context.pb.borderStrong,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              PbText(label, variant: TextVariant.footnoteStrong, tone: TextTone.textSecondary),
              const SizedBox(height: 10),
              Row(children: [
                for (var i = 0; i < actions.length; i++) ...[
                  if (i > 0) const SizedBox(width: 8),
                  Expanded(
                    child: PbButton(
                      label: actions[i].label,
                      icon: actions[i].icon,
                      variant: ButtonVariant.tinted,
                      fullWidth: true,
                      loading: actions[i].loading,
                      onPressed: disabled ? null : actions[i].onPress,
                    ),
                  ),
                ],
              ]),
            ]),
          ),
        ),
      );
}
