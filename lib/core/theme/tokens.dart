import 'package:flutter/material.dart';

/// Design tokens, ported one for one from expoPrintbotApp/lib/theme/tokens.ts (design language v4).
@immutable
class Palette {
  const Palette({
    required this.canvas,
    required this.surface,
    required this.surfaceSunken,
    required this.fill,
    required this.border,
    required this.borderStrong,
    required this.text,
    required this.textSecondary,
    required this.textTertiary,
    required this.accent,
    required this.accentHover,
    required this.accentPressed,
    required this.accentSubtle,
    required this.accentText,
    required this.link,
    required this.brandSurface,
    required this.onBrand,
    required this.onBrandSecondary,
    required this.brandOverlay,
    required this.success,
    required this.successPressed,
    required this.successSubtle,
    required this.successText,
    required this.warning,
    required this.warningSubtle,
    required this.warningText,
    required this.danger,
    required this.dangerPressed,
    required this.dangerSubtle,
    required this.dangerText,
    required this.neutralSubtle,
    required this.neutralText,
    required this.onAccent,
    required this.overlay,
    required this.shadow,
    required this.skeleton,
  });

  final Color canvas, surface, surfaceSunken, fill, border, borderStrong, text, textSecondary, textTertiary;
  final Color accent, accentHover, accentPressed, accentSubtle, accentText, link;
  final Color brandSurface, onBrand, onBrandSecondary, brandOverlay;
  final Color success, successPressed, successSubtle, successText;
  final Color warning, warningSubtle, warningText;
  final Color danger, dangerPressed, dangerSubtle, dangerText;
  final Color neutralSubtle, neutralText, onAccent, overlay, shadow, skeleton;

  static const light = Palette(
    canvas: Color(0xFFF4F6FB),
    surface: Color(0xFFFFFFFF),
    surfaceSunken: Color(0xFFEEF1F6),
    fill: Color(0xFFEEF1F6),
    border: Color(0xFFE4E8EF),
    borderStrong: Color(0xFFCDD3DD),
    text: Color(0xFF121826),
    textSecondary: Color(0xFF4A5366),
    textTertiary: Color(0xFF626A7C),
    accent: Color(0xFF2E5BDA),
    accentHover: Color(0xFF2650C6),
    accentPressed: Color(0xFF1F43AA),
    accentSubtle: Color(0xFFEAF0FE),
    accentText: Color(0xFF1D3C96),
    link: Color(0xFF2E5BDA),
    brandSurface: Color(0xFF2E5BDA),
    onBrand: Color(0xFFFFFFFF),
    onBrandSecondary: Color(0xFFE3EAFD),
    // A darker inset on the cobalt header (chips, panels, tracks): white text keeps 7:1 and the secondary text 5.8:1.
    // A white overlay can't: at 16% it left them at 4.2:1 and 3.5:1 (store contrast checks).
    brandOverlay: Color(0x1F000000),
    success: Color(0xFF16A34A),
    successPressed: Color(0xFF166534),
    successSubtle: Color(0xFFE7F6EC),
    successText: Color(0xFF166534),
    warning: Color(0xFFD97706),
    warningSubtle: Color(0xFFFEF3E2),
    warningText: Color(0xFF92400E),
    danger: Color(0xFFDC2626),
    dangerPressed: Color(0xFF991B1B),
    dangerSubtle: Color(0xFFFDECEC),
    dangerText: Color(0xFF991B1B),
    neutralSubtle: Color(0xFFEEF1F6),
    neutralText: Color(0xFF4A5366),
    onAccent: Color(0xFFFFFFFF),
    overlay: Color(0x66121826),
    shadow: Color(0xFF121826),
    skeleton: Color(0xFFEEF1F6),
  );

  /// Dark: a calm Material-style dark grey (canvas #121620, cards one step up, raised fills and inputs one more), not
  /// near-black, with hairline borders. Brand headers are a neutral band a step above the canvas that fades into it;
  /// cobalt stays for actions, a light tint for text. Every text colour is at least 5:1 on every dark background, the
  /// tertiary text included (the store checks in test/{discovery,orders,vendor}_test.dart run both themes).
  static const dark = Palette(
    canvas: Color(0xFF121620),
    surface: Color(0xFF1A1F2A),
    surfaceSunken: Color(0xFF232937),
    fill: Color(0xFF232937),
    border: Color(0xFF2A3140),
    borderStrong: Color(0xFF3A4254),
    text: Color(0xFFEDF0F5),
    textSecondary: Color(0xFFA8B1C2),
    textTertiary: Color(0xFF959EB1),
    accent: Color(0xFF3F67DB),
    accentHover: Color(0xFF4A70E0),
    accentPressed: Color(0xFF3459C9),
    accentSubtle: Color(0xFF202B46),
    accentText: Color(0xFFA9BFFA),
    link: Color(0xFFA9BFFA),
    brandSurface: Color(0xFF1D2330),
    onBrand: Color(0xFFFFFFFF),
    onBrandSecondary: Color(0xFFA8B1C2),
    brandOverlay: Color(0x1FFFFFFF),
    success: Color(0xFF16A34A),
    successPressed: Color(0xFF166534),
    successSubtle: Color(0xFF19312E),
    successText: Color(0xFF6FD69A),
    warning: Color(0xFFD97706),
    warningSubtle: Color(0xFF352B25),
    warningText: Color(0xFFF2C36B),
    danger: Color(0xFFDC2626),
    dangerPressed: Color(0xFF991B1B),
    dangerSubtle: Color(0xFF352029),
    dangerText: Color(0xFFF59A92),
    neutralSubtle: Color(0xFF232937),
    neutralText: Color(0xFFA8B1C2),
    onAccent: Color(0xFFFFFFFF),
    overlay: Color(0x99000000),
    shadow: Color(0xFF000000),
    skeleton: Color(0xFF232937),
  );
}

enum ServiceKey { documents, photos, binding, largeFormat, stationery, legal }

@immutable
class ServiceColors {
  const ServiceColors(this.bg, this.fg);
  final Color bg, fg;
}

const Map<Brightness, Map<ServiceKey, ServiceColors>> servicePalettes = {
  Brightness.light: {
    ServiceKey.documents: ServiceColors(Color(0xFFE6EEFF), Color(0xFF1E3A8A)),
    ServiceKey.photos: ServiceColors(Color(0xFFFDF0DC), Color(0xFF7A4A06)),
    ServiceKey.binding: ServiceColors(Color(0xFFE3F4EA), Color(0xFF14532D)),
    ServiceKey.largeFormat: ServiceColors(Color(0xFFDDF3F2), Color(0xFF0F4C4A)),
    ServiceKey.stationery: ServiceColors(Color(0xFFF1E9FB), Color(0xFF4C1D95)),
    ServiceKey.legal: ServiceColors(Color(0xFFFCE8F0), Color(0xFF801842)),
  },
  // Dark: each glyph colour at 14% over the surface: icon tiles stay quiet (no saturated blocks) and the glyph keeps
  // at least 6.6:1.
  Brightness.dark: {
    ServiceKey.documents: ServiceColors(Color(0xFF2F3648), Color(0xFFAFC4FF)),
    ServiceKey.photos: ServiceColors(Color(0xFF393736), Color(0xFFF5C77E)),
    ServiceKey.binding: ServiceColors(Color(0xFF2A393C), Color(0xFF8FDBAE)),
    ServiceKey.largeFormat: ServiceColors(Color(0xFF293942), Color(0xFF86DCD6)),
    ServiceKey.stationery: ServiceColors(Color(0xFF333446), Color(0xFFCDB4F5)),
    ServiceKey.legal: ServiceColors(Color(0xFF393340), Color(0xFFF6ACCA)),
  },
};

abstract final class Space {
  static const double xxs = 4, xs = 8, sm = 12, md = 16, lg = 20, xl = 24, xxl = 32, xxxl = 40, huge = 48, giant = 64;
}

abstract final class Radii {
  static const double badge = 999, control = 10, tile = 12, panel = 12, group = 16, card = 16, sheet = 20, ticket = 20, hero = 28;
}

/// Minimum tap target: 48 dp, Android's minimum (Apple's is 44 pt), so one value passes both stores' checks.
const double touchTarget = 48;

enum TextVariant {
  largeTitle,
  brandHeadline,
  title1,
  title2,
  title3,
  headline,
  body,
  bodyStrong,
  callout,
  calloutStrong,
  subhead,
  subheadStrong,
  footnote,
  footnoteStrong,
  caption,
  captionStrong,
  mono,
  monoStrong,
  kpi,
  code,
}

const _inter = 'Inter';
const _mono = 'monospace';

TextStyle _s(String family, FontWeight weight, double size, double lineHeight, [double letterSpacing = 0]) =>
    TextStyle(fontFamily: family, fontWeight: weight, fontSize: size, height: lineHeight / size, letterSpacing: letterSpacing);

/// The type scale (iOS-style sizes, Inter), same values as the Expo app.
final Map<TextVariant, TextStyle> typeScale = {
  TextVariant.largeTitle: _s(_inter, FontWeight.w700, 34, 41, -0.6),
  TextVariant.brandHeadline: _s(_inter, FontWeight.w700, 26, 32, -0.4),
  TextVariant.title1: _s(_inter, FontWeight.w700, 28, 34, -0.4),
  TextVariant.title2: _s(_inter, FontWeight.w700, 22, 28, -0.3),
  TextVariant.title3: _s(_inter, FontWeight.w600, 20, 25, -0.2),
  TextVariant.headline: _s(_inter, FontWeight.w600, 17, 22, -0.1),
  TextVariant.body: _s(_inter, FontWeight.w400, 16, 22),
  TextVariant.bodyStrong: _s(_inter, FontWeight.w500, 16, 22),
  TextVariant.callout: _s(_inter, FontWeight.w400, 15, 20),
  TextVariant.calloutStrong: _s(_inter, FontWeight.w600, 15, 20),
  TextVariant.subhead: _s(_inter, FontWeight.w400, 14, 19),
  TextVariant.subheadStrong: _s(_inter, FontWeight.w500, 14, 19),
  TextVariant.footnote: _s(_inter, FontWeight.w400, 13, 18),
  TextVariant.footnoteStrong: _s(_inter, FontWeight.w500, 13, 18),
  TextVariant.caption: _s(_inter, FontWeight.w500, 12, 16),
  TextVariant.captionStrong: _s(_inter, FontWeight.w600, 12, 16),
  TextVariant.mono: _s(_mono, FontWeight.w400, 13, 18),
  TextVariant.monoStrong: _s(_mono, FontWeight.w600, 15, 20),
  TextVariant.kpi: _s(_inter, FontWeight.w700, 28, 34, -0.4),
  TextVariant.code: _s(_mono, FontWeight.w700, 38, 44, 4.5),
};
