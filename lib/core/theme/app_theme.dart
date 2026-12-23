import 'package:flutter/material.dart';

import '../../ui/transitions.dart';
import 'design.dart';
import 'tokens.dart';

export 'design.dart';

/// The active design (lib/core/theme/design.dart) for one brightness, reachable from any widget: `context.pb` (the
/// palette), `context.service(key)`, `context.design` (every token), `context.radii`, `context.spacing`.
@immutable
class PbTheme extends ThemeExtension<PbTheme> {
  PbTheme({required this.brightness, PbDesign? design, Palette? palette})
      : design = design ?? PbDesign.builtIn,
        palette = palette ?? (design ?? PbDesign.builtIn).palette(brightness);

  final Palette palette;
  final Brightness brightness;
  final PbDesign design;

  ServiceColors service(ServiceKey key) => design.service(brightness, key);

  @override
  PbTheme copyWith({Palette? palette, Brightness? brightness, PbDesign? design}) =>
      PbTheme(palette: palette ?? this.palette, brightness: brightness ?? this.brightness, design: design ?? this.design);

  @override
  PbTheme lerp(covariant ThemeExtension<PbTheme>? other, double t) => t < 0.5 || other is! PbTheme ? this : other;
}

extension PbThemeContext on BuildContext {
  Palette get pb => Theme.of(this).extension<PbTheme>()!.palette;
  ServiceColors service(ServiceKey key) => Theme.of(this).extension<PbTheme>()!.service(key);

  /// Every token of the active design (the built-in design outside a PrintBot theme).
  PbDesign get design => Theme.of(this).extension<PbTheme>()?.design ?? PbDesign.builtIn;
  PbRadii get radii => design.radii;
  PbSpacing get spacing => design.spacing;

  /// The screen gutter (`spacing.gutter`, 12 dp built in) as side padding.
  EdgeInsets get gutter => EdgeInsets.symmetric(horizontal: design.spacing.gutter);

  /// Whether an optional section of a screen shows (`sections.<key>` of the design file).
  bool shows(DesignSection section) => design.shows(section);

  TextStyle text(TextVariant variant, {Color? color}) => design.typeScale[variant]!.copyWith(color: color ?? pb.text);
}

ThemeData buildTheme(Brightness brightness, [PbDesign? design]) {
  final d = design ?? PbDesign.builtIn;
  final p = d.palette(brightness);
  final type = d.typeScale;
  final r = d.radii;
  final input = d.input;
  final scheme = ColorScheme(
    brightness: brightness,
    primary: p.accent,
    onPrimary: p.onAccent,
    secondary: p.accent,
    onSecondary: p.onAccent,
    error: p.danger,
    onError: p.onAccent,
    surface: p.surface,
    onSurface: p.text,
  );
  final base = ThemeData(useMaterial3: true, brightness: brightness, colorScheme: scheme, fontFamily: 'Inter');
  return base.copyWith(
    scaffoldBackgroundColor: p.canvas,
    extensions: [PbTheme(brightness: brightness, design: d)],
    textTheme: base.textTheme.apply(bodyColor: p.text, displayColor: p.text, fontFamily: 'Inter'),
    dividerColor: p.border,
    // RN presses don't ripple: pressed fills and the 0.98 scale do the work (lib/ui/foundation.dart).
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
    pageTransitionsTheme: const PageTransitionsTheme(builders: {
      TargetPlatform.android: PbPageTransitionsBuilder(),
      TargetPlatform.iOS: PbPageTransitionsBuilder(),
    }),
    appBarTheme: AppBarTheme(
      backgroundColor: p.canvas,
      foregroundColor: p.text,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleTextStyle: type[TextVariant.headline]!.copyWith(color: p.text),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: p.surface,
      indicatorColor: p.accentSubtle,
      // Explicit colours: Material's default selected icon (onSecondaryContainer) was near white on the light pill.
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(color: states.contains(WidgetState.selected) ? p.accentText : p.textSecondary, size: 24),
      ),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? type[TextVariant.captionStrong]!.copyWith(color: p.accentText)
            : type[TextVariant.caption]!.copyWith(color: p.textSecondary),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: p.surfaceSunken,
      hintStyle: type[TextVariant.body]!.copyWith(color: p.textTertiary),
      contentPadding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: 14),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(r.control), borderSide: BorderSide.none),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(r.control), borderSide: BorderSide.none),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(r.control),
        borderSide: BorderSide(color: p.accent, width: input.focusRingWidth),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(r.control),
        borderSide: BorderSide(color: p.danger, width: input.focusRingWidth),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(r.control),
        borderSide: BorderSide(color: p.danger, width: input.focusRingWidth),
      ),
      errorStyle: type[TextVariant.footnote]!.copyWith(color: p.dangerText),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: p.text,
      contentTextStyle: type[TextVariant.subhead]!.copyWith(color: p.canvas),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(r.tile)),
    ),
  );
}
