import 'package:flutter/material.dart';

import '../../ui/transitions.dart';
import 'tokens.dart';

/// The palette and service colours, reachable from any widget as `context.pb` / `context.service(key)`.
@immutable
class PbTheme extends ThemeExtension<PbTheme> {
  const PbTheme({required this.palette, required this.brightness});

  final Palette palette;
  final Brightness brightness;

  ServiceColors service(ServiceKey key) => servicePalettes[brightness]![key]!;

  @override
  PbTheme copyWith({Palette? palette, Brightness? brightness}) =>
      PbTheme(palette: palette ?? this.palette, brightness: brightness ?? this.brightness);

  @override
  PbTheme lerp(covariant ThemeExtension<PbTheme>? other, double t) => t < 0.5 || other is! PbTheme ? this : other;
}

extension PbThemeContext on BuildContext {
  Palette get pb => Theme.of(this).extension<PbTheme>()!.palette;
  ServiceColors service(ServiceKey key) => Theme.of(this).extension<PbTheme>()!.service(key);
  TextStyle text(TextVariant variant, {Color? color}) => typeScale[variant]!.copyWith(color: color ?? pb.text);
}

ThemeData buildTheme(Brightness brightness) {
  final p = brightness == Brightness.dark ? Palette.dark : Palette.light;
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
    extensions: [PbTheme(palette: p, brightness: brightness)],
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
      titleTextStyle: typeScale[TextVariant.headline]!.copyWith(color: p.text),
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
            ? typeScale[TextVariant.captionStrong]!.copyWith(color: p.accentText)
            : typeScale[TextVariant.caption]!.copyWith(color: p.textSecondary),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: p.surfaceSunken,
      hintStyle: typeScale[TextVariant.body]!.copyWith(color: p.textTertiary),
      contentPadding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: 14),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(Radii.control), borderSide: BorderSide.none),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(Radii.control), borderSide: BorderSide.none),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(Radii.control),
        borderSide: BorderSide(color: p.accent, width: 2),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(Radii.control),
        borderSide: BorderSide(color: p.danger, width: 2),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(Radii.control),
        borderSide: BorderSide(color: p.danger, width: 2),
      ),
      errorStyle: typeScale[TextVariant.footnote]!.copyWith(color: p.dangerText),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: p.text,
      contentTextStyle: typeScale[TextVariant.subhead]!.copyWith(color: p.canvas),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.tile)),
    ),
  );
}
