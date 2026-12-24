import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../core/theme/app_theme.dart';
import '../../core/theme/tokens.dart';
import '../../ui/ui.dart';

/// Google's "G" (its four colours on any background), for the Google button and rows that name a linked Google
/// account (reactPrintbotDashboard src/modules/auth/methods/GoogleMark.tsx).
class GoogleMark extends StatelessWidget {
  const GoogleMark({super.key, this.size = 18});
  final double size;

  static const _svg = '<svg viewBox="0 0 48 48" xmlns="http://www.w3.org/2000/svg">'
      '<path fill="#EA4335" d="M24 9.5c3.54 0 6.71 1.22 9.21 3.6l6.85-6.85C35.9 2.38 30.47 0 24 0 14.62 0 6.51 5.38 2.56 13.22l7.98 6.19C12.43 13.72 17.74 9.5 24 9.5z"/>'
      '<path fill="#4285F4" d="M46.98 24.55c0-1.57-.15-3.09-.38-4.55H24v9.02h12.94c-.58 2.96-2.26 5.48-4.78 7.18l7.73 6c4.51-4.18 7.09-10.36 7.09-17.65z"/>'
      '<path fill="#FBBC05" d="M10.53 28.59c-.48-1.45-.76-2.99-.76-4.59s.27-3.14.76-4.59l-7.98-6.19C.92 16.46 0 20.12 0 24c0 3.88.92 7.54 2.56 10.78l7.97-6.19z"/>'
      '<path fill="#34A853" d="M24 48c6.48 0 11.93-2.13 15.89-5.81l-7.73-6c-2.15 1.45-4.92 2.3-8.16 2.3-6.26 0-11.57-4.22-13.47-9.91l-7.98 6.19C6.51 42.62 14.62 48 24 48z"/>'
      '</svg>';

  @override
  Widget build(BuildContext context) => ExcludeSemantics(child: SvgPicture.string(_svg, width: size, height: size));
}

/// The G on a neutral tile, drawn like the kit's IconTile (same size, corner and glyph proportions): 36 in list rows,
/// 40 in a sheet's status block.
class GoogleTile extends StatelessWidget {
  const GoogleTile({super.key, this.size = 40});
  final double size;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular((size * 12 / 40).roundToDouble()), border: Border.all(color: p.border)),
      child: GoogleMark(size: (size / 2).roundToDouble()),
    );
  }
}

/// "Continue with Google" as Google's branding asks (Android Sign in with Google): a neutral button with the full-colour
/// G and Roboto Medium, light (white, the kit's outline) or dark (#131314) with the app's theme. The same height and corners
/// as the kit's large buttons, at least 48 dp tall to tap.
class GoogleButton extends StatelessWidget {
  const GoogleButton({super.key, required this.label, required this.onPressed, this.loading = false, this.semanticLabel});
  final String label;

  /// The whole of it ("Continue with Google") when [label] is short.
  final String? semanticLabel;
  final VoidCallback? onPressed;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final background = dark ? const Color(0xFF131314) : const Color(0xFFFFFFFF);
    final pressedBackground = dark ? const Color(0xFF1F1F20) : const Color(0xFFF2F3F3);
    final foreground = dark ? const Color(0xFFE3E3E3) : const Color(0xFF1F1F1F);
    final disabled = onPressed == null;
    final textScaler = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.5);
    return Opacity(
      opacity: disabled && !loading ? 0.4 : 1,
      child: PressableScale(
        semanticLabel: semanticLabel ?? label,
        excludeChildSemantics: true,
        onPressed: disabled || loading
            ? null
            : () {
                Haptics.tap();
                onPressed!();
              },
        builder: (context, pressed, child) => ConstrainedBox(
          constraints: const BoxConstraints(minHeight: touchTarget),
          child: Align(
            heightFactor: 1,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 100),
              // As tall and as round as the large buttons next to it (a design file may change both); Google's own
              // colours, mark and type stay.
              constraints: BoxConstraints(minHeight: context.design.button.heightLg, minWidth: double.infinity),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              decoration: BoxDecoration(
                color: pressed && !loading ? pressedBackground : background,
                borderRadius: BorderRadius.circular(context.design.button.shape == ButtonShape.pill ? PbRadii.pill : context.radii.control),
                border: Border.all(color: context.pb.borderStrong),
              ),
              child: child,
            ),
          ),
        ),
        child: loading
            ? Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.2, color: foreground)))
            : Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                const GoogleMark(size: 20),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textScaler: textScaler,
                    style: TextStyle(fontFamily: 'Roboto', fontWeight: FontWeight.w500, fontSize: 16, height: 1.3, color: foreground, letterSpacing: 0.1),
                  ),
                ),
              ]),
      ),
    );
  }
}
