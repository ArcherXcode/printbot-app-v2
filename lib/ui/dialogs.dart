import 'package:flutter/material.dart';

import '../core/theme/app_theme.dart';
import '../core/theme/tokens.dart';
import 'foundation.dart';

/// expoPrintbotApp lib/confirm.ts: "ask once" (§1.6). The Expo app shows Android's own alert; this is the same
/// dialog in the kit's look: a surface card with the title, the message and two text buttons, fading and growing in
/// over 200 ms (instant with Reduce Motion). Resolves to true only for the confirm button.
Future<bool> confirmAction(
  BuildContext context, {
  required String title,
  String? message,
  required String confirmLabel,
  String cancelLabel = 'Cancel',
  bool destructive = false,
}) async {
  final result = await _showAlert<bool>(
    context,
    title: title,
    message: message,
    buttons: (pop) => [
      _AlertButton(label: cancelLabel, onPressed: () => pop(false)),
      _AlertButton(
        label: confirmLabel,
        tone: destructive ? TextTone.dangerText : TextTone.link,
        strong: true,
        onPressed: () {
          Haptics.tap();
          pop(true);
        },
      ),
    ],
  );
  return result ?? false;
}

/// `notify`: a one-button notice.
Future<void> notify(BuildContext context, String title, [String? message]) =>
    _showAlert<void>(context, title: title, message: message, buttons: (pop) => [_AlertButton(label: 'OK', strong: true, onPressed: () => pop(null))]);

Future<T?> _showAlert<T>(BuildContext context, {required String title, String? message, required List<Widget> Function(void Function(T? value) pop) buttons}) {
  final reduced = Motion.reduced(context);
  return showGeneralDialog<T>(
    context: context,
    useRootNavigator: true,
    barrierDismissible: true,
    barrierLabel: 'Dismiss',
    barrierColor: context.pb.overlay,
    transitionDuration: reduced ? Duration.zero : const Duration(milliseconds: 200),
    pageBuilder: (dialogContext, _, _) => _AlertCard(
      title: title,
      message: message,
      buttons: buttons((value) => Navigator.of(dialogContext).pop(value)),
    ),
    transitionBuilder: (context, animation, _, child) {
      final curved = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
      return FadeTransition(opacity: curved, child: ScaleTransition(scale: Tween<double>(begin: 0.96, end: 1).animate(curved), child: child));
    },
  );
}

class _AlertCard extends StatelessWidget {
  const _AlertCard({required this.title, required this.buttons, this.message});
  final String title;
  final String? message;
  final List<Widget> buttons;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    return SafeArea(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 16),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: Material(
              type: MaterialType.transparency,
              child: Semantics(
                scopesRoute: true,
                namesRoute: true,
                explicitChildNodes: true,
                label: title,
                child: Container(
                  padding: const EdgeInsets.fromLTRB(24, 22, 12, 8),
                  decoration: BoxDecoration(
                    color: p.surface,
                    borderRadius: BorderRadius.circular(context.radii.sheet),
                    boxShadow: Depth.overlayShadow(context),
                    border: context.isDark ? Border.all(color: p.borderStrong) : null,
                  ),
                  child: SurfaceScope(
                    level: SurfaceLevel.surface,
                    child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      // A long message (or large text) scrolls; the buttons always stay on screen.
                      Flexible(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.only(right: 12),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                            Semantics(header: true, child: PbText(title, variant: TextVariant.title3)),
                            if (message != null) ...[
                              const SizedBox(height: 8),
                              PbText(message!, variant: TextVariant.callout, tone: TextTone.textSecondary),
                            ],
                          ]),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Wrap(alignment: WrapAlignment.end, spacing: 4, children: buttons),
                    ]),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AlertButton extends StatelessWidget {
  const _AlertButton({required this.label, required this.onPressed, this.tone = TextTone.link, this.strong = false});
  final String label;
  final VoidCallback onPressed;
  final TextTone tone;
  final bool strong;

  @override
  Widget build(BuildContext context) => Pressable(
        semanticLabel: label,
        excludeChildSemantics: true,
        onPressed: onPressed,
        // Sized to its label (at least 64 × 48: Android's minimum tap target), so Cancel and the confirm button sit
        // side by side on the right like Android's alert buttons.
        builder: (context, pressed) => AnimatedOpacity(
          duration: const Duration(milliseconds: 100),
          opacity: pressed ? 0.5 : 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: touchTarget, minWidth: 64),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Center(widthFactor: 1, heightFactor: 1, child: PbText(label, variant: strong ? TextVariant.calloutStrong : TextVariant.callout, tone: tone)),
            ),
          ),
        ),
      );
}
