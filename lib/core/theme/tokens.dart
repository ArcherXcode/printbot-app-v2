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

  /// Dark: a soft blue-black page, cards one quiet step lighter (raised fills and inputs one more) and hairline borders. The brand
  /// stays blue: headers are a deeper cobalt than in light, buttons and the selected tab a bright one, and the status
  /// tints are saturated. Text is at least 4.8:1 on every background it is drawn on (the store checks in
  /// test/{discovery,orders,vendor}_test.dart run both themes).
  static const dark = Palette(
    canvas: Color(0xFF0A0C16),
    surface: Color(0xFF141725),
    surfaceSunken: Color(0xFF1E2234),
    fill: Color(0xFF1E2234),
    border: Color(0xFF262B3F),
    borderStrong: Color(0xFF40475F),
    text: Color(0xFFF1F4F8),
    textSecondary: Color(0xFFB9BFD0),
    textTertiary: Color(0xFFA0A6BA),
    accent: Color(0xFF2F64F2),
    accentHover: Color(0xFF4274F6),
    accentPressed: Color(0xFF2453D6),
    accentSubtle: Color(0xFF13296B),
    accentText: Color(0xFFB4CAFF),
    link: Color(0xFF8FB1FF),
    brandSurface: Color(0xFF1B44B8),
    onBrand: Color(0xFFFFFFFF),
    onBrandSecondary: Color(0xFFDBE6FF),
    brandOverlay: Color(0x33000000),
    success: Color(0xFF22B45A),
    successPressed: Color(0xFF15803D),
    successSubtle: Color(0xFF0B3D22),
    successText: Color(0xFF6BEBA0),
    warning: Color(0xFFF59E0B),
    warningSubtle: Color(0xFF4A3108),
    warningText: Color(0xFFFFD071),
    danger: Color(0xFFDC2626),
    dangerPressed: Color(0xFF991B1B),
    dangerSubtle: Color(0xFF54171B),
    dangerText: Color(0xFFFFABA5),
    neutralSubtle: Color(0xFF1E2234),
    neutralText: Color(0xFFB9BFD0),
    onAccent: Color(0xFFFFFFFF),
    overlay: Color(0xB3000000),
    shadow: Color(0xFF000000),
    skeleton: Color(0xFF1E2234),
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
  // Dark: deep, saturated grounds with a light glyph of the same hue.
  Brightness.dark: {
    ServiceKey.documents: ServiceColors(Color(0xFF16327F), Color(0xFFC3D5FF)),
    ServiceKey.photos: ServiceColors(Color(0xFF5A390A), Color(0xFFFFD48F)),
    ServiceKey.binding: ServiceColors(Color(0xFF0E4A28), Color(0xFF96F2B9)),
    ServiceKey.largeFormat: ServiceColors(Color(0xFF0A4B4A), Color(0xFF8AF1EA)),
    ServiceKey.stationery: ServiceColors(Color(0xFF40247C), Color(0xFFDECBFF)),
    ServiceKey.legal: ServiceColors(Color(0xFF611A3D), Color(0xFFFFBBD8)),
  },
};

abstract final class Space {
  static const double xxs = 4, xs = 8, sm = 12, md = 16, lg = 20, xl = 24, xxl = 32, xxxl = 40, huge = 48, giant = 64;
}

/// Corner radii are design tokens: `context.radii` (lib/core/theme/design.dart `PbRadii`).

/// Minimum tap target: 48 dp, Android's minimum (Apple's is 44 pt), so one value passes both stores' checks.
const double touchTarget = 48;

/// Layout numbers of the voltrack design language (reactPrintbotDashboard docs/design-system.md §0.1), scaled for touch.
/// Design files don't change these (they aren't in schema 1); the gutter, gaps, radii and card padding they sit with are
/// design tokens (`context.spacing`, `context.radii`, `context.design.card`).
abstract final class Layout {
  /// The brand page header's row under the status bar: back arrow, title with its tags and the subtitle line, actions.
  static const double headerHeight = 62;

  /// Blue between the status bar and that row, so the title and the bell stand clear of the clock and the battery.
  static const double headerTop = 4;

  /// Blue kept free under the title and the bell, inside [headerHeight]: the status bar already gives them room above.
  static const double headerBottom = 10;

  /// Search fields and the sort and filter pills beside them: one height, one shape (as tall as the segmented control).
  static const double toolbarHeight = 50;

  /// Tags and status pills (`--tag-height`); the 6 dp dot sits inside.
  static const double tagHeight = 20;

  /// A section card's header row (`--panel-header-height`) and its muted icon.
  static const double panelHeaderHeight = 48, panelIcon = 16;

  /// KPI tiles: the tinted icon chip and its glyph, the sparkline and the progress bar.
  static const double kpiChip = 28, kpiGlyph = 16, sparkline = 28, progress = 6;

  /// Tablet and foldable navigation: the sidebar (`--sidebar-width`), the rail (the web's 64 holds no labels; 80 keeps
  /// each tab's label under its icon) and a nav row (36 on the web, 44 in its drawer: 48 for touch).
  static const double sidebarWidth = 240, railWidth = 80, navRow = 48;
}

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

/// The type scale's values are design tokens: `context.design.typeScale` (lib/core/theme/design.dart `builtInType`).
