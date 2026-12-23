import 'package:flutter/material.dart';

import 'tokens.dart';

/// The design the app draws with: every token a design file (schema 1, backend docs/design-files.md) may change, as
/// runtime values. [PbDesign.builtIn] is the app as it ships (the values the server calls "built in"); a verified design
/// file replaces it whole (lib/core/design/design_runtime.dart). Widgets read it through the theme: `context.design`,
/// `context.radii`, `context.spacing`, `context.pb` (the palette) and `context.service(key)` (lib/core/theme/app_theme.dart).
///
/// Only data lives here. What a file can't change, whatever it says: the 48 dp minimum touch target ([touchTarget]),
/// text-scaling caps, reduce-motion handling, icons, copy, layout structure and behaviour.

/// Schema versions this build reads (sent to the server as `schema=`; the newest is last).
const designSchemaVersions = [1];
int get newestDesignSchema => designSchemaVersions.last;

/// Optional parts of screens a design file may hide (`sections.<key>`, true = shown). Only these; everything else in
/// the app always shows.
enum DesignSection {
  homePrintSomething('home.print_something'),
  homePrintAgain('home.print_again'),
  shopOffers('shop.offers'),
  reviewPickup('review.pickup'),
  successWhatHappensNext('success.what_happens_next'),
  earningsSalesChart('earnings.sales_chart');

  const DesignSection(this.key);
  final String key;
}

/// Corner radii (`radii.*`, was `Radii.*`).
@immutable
class PbRadii {
  const PbRadii({required this.control, required this.tile, required this.panel, required this.card, required this.sheet, required this.ticket, required this.hero});

  /// Buttons and inputs.
  final double control;

  /// Icon tiles (at 40 dp; scaled for other sizes) and toasts.
  final double tile;

  /// Banners and panels.
  final double panel;

  /// Cards and list sections.
  final double card;

  /// Sheets and bottom bars.
  final double sheet;

  /// Pickup tickets.
  final double ticket;

  /// Hero panels.
  final double hero;

  /// Full rounding (pills, badges): not a design token.
  static const double pill = 999;

  // Voltrack layout language (reactPrintbotDashboard docs/design-system.md §0): controls 8, cards and tickets 12, icon
  // tiles 8 at 40 dp (6 on a 28 dp KPI chip). Sheets keep 20 and the sign-in sheet 28.
  static const builtIn = PbRadii(control: 8, tile: 8, panel: 12, card: 12, sheet: 20, ticket: 12, hero: 28);

  @override
  bool operator ==(Object other) =>
      other is PbRadii && other.control == control && other.tile == tile && other.panel == panel && other.card == card && other.sheet == sheet && other.ticket == ticket && other.hero == hero;

  @override
  int get hashCode => Object.hash(control, tile, panel, card, sheet, ticket, hero);
}

/// Screen spacing (`spacing.*`).
@immutable
class PbSpacing {
  const PbSpacing({required this.gutter, required this.screenTop, required this.sectionGap, required this.stackGap});

  /// Screen side padding (12 dp built in: the web app's `--page-gutter`).
  final double gutter;

  /// Space above a screen's first section (`PbScreen.topPadding`).
  final double screenTop;

  /// Between a screen's sections (`PbScreen.gap`).
  final double sectionGap;

  /// Between stacked items in brand headers and card stacks (`spaced(children, 12)`).
  final double stackGap;

  // Voltrack: a 12 dp gutter on every side, and the gap between blocks equals the gutter.
  static const builtIn = PbSpacing(gutter: 12, screenTop: 12, sectionGap: 12, stackGap: 12);

  @override
  bool operator ==(Object other) => other is PbSpacing && other.gutter == gutter && other.screenTop == screenTop && other.sectionGap == sectionGap && other.stackGap == stackGap;

  @override
  int get hashCode => Object.hash(gutter, screenTop, sectionGap, stackGap);
}

/// One style of the type scale (`typography.scale.<variant>`): size and line height in dp, weight, letter spacing.
@immutable
class TypeToken {
  const TypeToken(this.size, this.lineHeight, this.weight, [this.letterSpacing = 0]);
  final double size, lineHeight, letterSpacing;
  final int weight;

  @override
  bool operator ==(Object other) => other is TypeToken && other.size == size && other.lineHeight == lineHeight && other.weight == weight && other.letterSpacing == letterSpacing;

  @override
  int get hashCode => Object.hash(size, lineHeight, weight, letterSpacing);
}

/// The styles drawn in the platform's monospace font; every other style is Inter.
const monoVariants = {TextVariant.mono, TextVariant.monoStrong, TextVariant.code};

const _inter = 'Inter';
const _mono = 'monospace';

FontWeight fontWeightOf(int weight) => FontWeight.values[(weight ~/ 100 - 1).clamp(0, FontWeight.values.length - 1)];

TextStyle textStyleOf(TextVariant variant, TypeToken t) => TextStyle(
      fontFamily: monoVariants.contains(variant) ? _mono : _inter,
      fontWeight: fontWeightOf(t.weight),
      fontSize: t.size,
      height: t.lineHeight / t.size,
      letterSpacing: t.letterSpacing,
    );

enum ButtonShape { rounded, pill }

enum CardStyle { raised, outlined }

enum ChipShape { pill, rounded }

enum ChipSelectedStyle { tinted, filled }

enum NavSelectedColor { link, accent, accentText }

/// `components.button`: PbButton.
@immutable
class ButtonTokens {
  const ButtonTokens({required this.heightSm, required this.heightMd, required this.heightLg, required this.paddingSm, required this.paddingMd, required this.paddingLg, required this.labelWeight, required this.shape});
  final double heightSm, heightMd, heightLg, paddingSm, paddingMd, paddingLg;
  final int labelWeight;
  final ButtonShape shape;

  static const builtIn = ButtonTokens(heightSm: 32, heightMd: 44, heightLg: 48, paddingSm: 12, paddingMd: 16, paddingLg: 20, labelWeight: 600, shape: ButtonShape.rounded);

  @override
  bool operator ==(Object other) =>
      other is ButtonTokens &&
      other.heightSm == heightSm &&
      other.heightMd == heightMd &&
      other.heightLg == heightLg &&
      other.paddingSm == paddingSm &&
      other.paddingMd == paddingMd &&
      other.paddingLg == paddingLg &&
      other.labelWeight == labelWeight &&
      other.shape == shape;

  @override
  int get hashCode => Object.hash(heightSm, heightMd, heightLg, paddingSm, paddingMd, paddingLg, labelWeight, shape);
}

/// `components.card`: PbCard and every raised card (Depth).
@immutable
class CardTokens {
  const CardTokens({required this.padding, required this.style});
  final double padding;
  final CardStyle style;

  static const builtIn = CardTokens(padding: 16, style: CardStyle.raised);

  @override
  bool operator ==(Object other) => other is CardTokens && other.padding == padding && other.style == style;

  @override
  int get hashCode => Object.hash(padding, style);
}

/// `components.input`: PbTextField (and the kit's other filled inputs).
@immutable
class InputTokens {
  const InputTokens({required this.minHeight, required this.paddingX, required this.focusRingWidth});

  /// The drawn field's height, 48–56 dp (never under [touchTarget], so the cPanel's preview draws what phones draw).
  final double minHeight;
  final double paddingX, focusRingWidth;

  static const builtIn = InputTokens(minHeight: 48, paddingX: 12, focusRingWidth: 2);

  @override
  bool operator ==(Object other) => other is InputTokens && other.minHeight == minHeight && other.paddingX == paddingX && other.focusRingWidth == focusRingWidth;

  @override
  int get hashCode => Object.hash(minHeight, paddingX, focusRingWidth);
}

/// `components.chip`: PbChip.
@immutable
class ChipTokens {
  const ChipTokens({required this.minHeight, required this.paddingX, required this.borderWidth, required this.shape, required this.selectedStyle});

  /// The drawn chip's height, 48–56 dp (never under [touchTarget]).
  final double minHeight;
  final double paddingX, borderWidth;
  final ChipShape shape;
  final ChipSelectedStyle selectedStyle;

  static const builtIn = ChipTokens(minHeight: 48, paddingX: 16, borderWidth: 1, shape: ChipShape.pill, selectedStyle: ChipSelectedStyle.tinted);

  @override
  bool operator ==(Object other) =>
      other is ChipTokens && other.minHeight == minHeight && other.paddingX == paddingX && other.borderWidth == borderWidth && other.shape == shape && other.selectedStyle == selectedStyle;

  @override
  int get hashCode => Object.hash(minHeight, paddingX, borderWidth, shape, selectedStyle);
}

/// `components.list_row`: ListRow.
@immutable
class ListRowTokens {
  const ListRowTokens({required this.minHeight, required this.leadingMinHeight, required this.paddingX});
  final double minHeight, leadingMinHeight, paddingX;

  static const builtIn = ListRowTokens(minHeight: 48, leadingMinHeight: 56, paddingX: 16);

  @override
  bool operator ==(Object other) => other is ListRowTokens && other.minHeight == minHeight && other.leadingMinHeight == leadingMinHeight && other.paddingX == paddingX;

  @override
  int get hashCode => Object.hash(minHeight, leadingMinHeight, paddingX);
}

/// `components.nav_bar`: PbTabBar and PbNavRail.
@immutable
class NavBarTokens {
  const NavBarTokens({required this.height, required this.iconSize, required this.labelSize, required this.labelWeight, required this.selectedColor});
  final double height, iconSize, labelSize;
  final int labelWeight;
  final NavSelectedColor selectedColor;

  static const builtIn = NavBarTokens(height: 64, iconSize: 24, labelSize: 12, labelWeight: 500, selectedColor: NavSelectedColor.link);

  Color selected(Palette p) => switch (selectedColor) {
        NavSelectedColor.link => p.link,
        NavSelectedColor.accent => p.accent,
        NavSelectedColor.accentText => p.accentText,
      };

  @override
  bool operator ==(Object other) =>
      other is NavBarTokens && other.height == height && other.iconSize == iconSize && other.labelSize == labelSize && other.labelWeight == labelWeight && other.selectedColor == selectedColor;

  @override
  int get hashCode => Object.hash(height, iconSize, labelSize, labelWeight, selectedColor);
}

/// A design file's tokens, or the built-in design. Immutable: a new design replaces the whole object.
@immutable
class PbDesign {
  PbDesign({
    required this.light,
    required this.dark,
    required this.services,
    required this.radii,
    required this.spacing,
    required this.type,
    required this.button,
    required this.card,
    required this.input,
    required this.chip,
    required this.listRow,
    required this.navBar,
    required this.sections,
    this.version,
    this.versionId,
  }) : typeScale = Map.unmodifiable({for (final v in TextVariant.values) v: textStyleOf(v, type[v]!)});

  /// The published version's number and id; null for the built-in design.
  final int? version;
  final String? versionId;

  final Palette light, dark;
  final Map<Brightness, Map<ServiceKey, ServiceColors>> services;
  final PbRadii radii;
  final PbSpacing spacing;
  final Map<TextVariant, TypeToken> type;

  /// [type] as text styles (Inter; the mono styles in the platform's monospace font).
  final Map<TextVariant, TextStyle> typeScale;
  final ButtonTokens button;
  final CardTokens card;
  final InputTokens input;
  final ChipTokens chip;
  final ListRowTokens listRow;
  final NavBarTokens navBar;
  final Map<DesignSection, bool> sections;

  bool get isBuiltIn => versionId == null;

  Palette palette(Brightness brightness) => brightness == Brightness.dark ? dark : light;

  ServiceColors service(Brightness brightness, ServiceKey key) => services[brightness]![key]!;

  /// Whether an optional section shows. Every design has every flag ([PbDesign.fromJson] refuses a file without one,
  /// and the server always sends complete files); the fallback only keeps the lookup total.
  bool shows(DesignSection section) => sections[section] ?? true;

  /// "built-in" or "v7 (id …)": for debug logs and the debug screen (nothing secret).
  String get label => isBuiltIn ? 'built-in' : 'v$version ($versionId)';

  static final PbDesign builtIn = PbDesign(
    light: Palette.light,
    dark: Palette.dark,
    services: servicePalettes,
    radii: PbRadii.builtIn,
    spacing: PbSpacing.builtIn,
    type: builtInType,
    button: ButtonTokens.builtIn,
    card: CardTokens.builtIn,
    input: InputTokens.builtIn,
    chip: ChipTokens.builtIn,
    listRow: ListRowTokens.builtIn,
    navBar: NavBarTokens.builtIn,
    sections: {for (final s in DesignSection.values) s: true},
  );

  /// Reads a design file's design (schema 1). Every value the app uses must be present and within its range; anything
  /// wrong throws [DesignFormatException] (the file is then discarded whole). Keys the app doesn't use are ignored.
  factory PbDesign.fromJson(Map<String, Object?> json, {int? version, String? versionId}) => _DesignReader(json).read(version: version, versionId: versionId);

  /// The design as a schema-1 file holds it (colours `#RRGGBB`, `#RRGGBBAA` when translucent).
  Map<String, Object?> toJson() {
    Map<String, Object?> palette(Palette p) => {for (final c in paletteTokens) c.name: hexOf(c.read(p))};
    Map<String, Object?> svc(Brightness b) => {
          for (final key in ServiceKey.values) key.name: {'bg': hexOf(services[b]![key]!.bg), 'fg': hexOf(services[b]![key]!.fg)},
        };
    return {
      'schema_version': 1,
      'colors': {'light': palette(light), 'dark': palette(dark)},
      'service_colors': {'light': svc(Brightness.light), 'dark': svc(Brightness.dark)},
      'radii': {'control': radii.control, 'tile': radii.tile, 'panel': radii.panel, 'card': radii.card, 'sheet': radii.sheet, 'ticket': radii.ticket, 'hero': radii.hero},
      'spacing': {'gutter': spacing.gutter, 'screen_top': spacing.screenTop, 'section_gap': spacing.sectionGap, 'stack_gap': spacing.stackGap},
      'typography': {
        'font_family': 'Inter',
        'scale': {
          for (final v in TextVariant.values) v.name: {'size': type[v]!.size, 'line_height': type[v]!.lineHeight, 'weight': type[v]!.weight, 'letter_spacing': type[v]!.letterSpacing},
        },
      },
      'components': {
        'button': {
          'height_sm': button.heightSm,
          'height_md': button.heightMd,
          'height_lg': button.heightLg,
          'padding_sm': button.paddingSm,
          'padding_md': button.paddingMd,
          'padding_lg': button.paddingLg,
          'label_weight': button.labelWeight,
          'shape': button.shape.name,
        },
        'card': {'padding': card.padding, 'style': card.style.name},
        'input': {'min_height': input.minHeight, 'padding_x': input.paddingX, 'focus_ring_width': input.focusRingWidth},
        'chip': {'min_height': chip.minHeight, 'padding_x': chip.paddingX, 'border_width': chip.borderWidth, 'shape': chip.shape.name, 'selected_style': chip.selectedStyle.name},
        'list_row': {'min_height': listRow.minHeight, 'leading_min_height': listRow.leadingMinHeight, 'padding_x': listRow.paddingX},
        'nav_bar': {'height': navBar.height, 'icon_size': navBar.iconSize, 'label_size': navBar.labelSize, 'label_weight': navBar.labelWeight, 'selected_color': navBar.selectedColor.name},
      },
      'sections': {for (final s in DesignSection.values) s.key: shows(s)},
    };
  }
}

/// The built-in type scale (iOS-style sizes, Inter), the Expo app's values but for the page title (`title3`) and the
/// KPI figures (`kpi`), which follow the web app's voltrack scale.
const Map<TextVariant, TypeToken> builtInType = {
  TextVariant.largeTitle: TypeToken(34, 41, 700, -0.6),
  TextVariant.brandHeadline: TypeToken(26, 32, 700, -0.4),
  TextVariant.title1: TypeToken(28, 34, 700, -0.4),
  TextVariant.title2: TypeToken(22, 28, 700, -0.3),
  // Page titles (the web app's 18/24 on phones), sheet and dialog titles.
  TextVariant.title3: TypeToken(18, 24, 600, -0.3),
  TextVariant.headline: TypeToken(17, 22, 600, -0.1),
  TextVariant.body: TypeToken(16, 22, 400),
  TextVariant.bodyStrong: TypeToken(16, 22, 500),
  TextVariant.callout: TypeToken(15, 20, 400),
  TextVariant.calloutStrong: TypeToken(15, 20, 600),
  TextVariant.subhead: TypeToken(14, 19, 400),
  TextVariant.subheadStrong: TypeToken(14, 19, 500),
  TextVariant.footnote: TypeToken(13, 18, 400),
  TextVariant.footnoteStrong: TypeToken(13, 18, 500),
  TextVariant.caption: TypeToken(12, 16, 500),
  TextVariant.captionStrong: TypeToken(12, 16, 600),
  TextVariant.mono: TypeToken(13, 18, 400),
  TextVariant.monoStrong: TypeToken(15, 20, 600),
  // KPI tile values (the web app's `text-kpi` on phones).
  TextVariant.kpi: TypeToken(24, 30, 600, -0.3),
  TextVariant.code: TypeToken(38, 44, 700, 4.5),
};

/// One palette colour a design file sets: its name in the file and in [Palette], and whether it may be translucent.
class PaletteToken {
  const PaletteToken(this.name, this.read, {this.alpha = false});
  final String name;
  final Color Function(Palette p) read;
  final bool alpha;
}

/// The palette colours of schema 1, in the file's order. `Palette.fill`, `accentHover` and `shadow` are unused by the
/// app and not in the file (a file's palette keeps their built-in values).
final List<PaletteToken> paletteTokens = [
  PaletteToken('canvas', (p) => p.canvas),
  PaletteToken('surface', (p) => p.surface),
  PaletteToken('surfaceSunken', (p) => p.surfaceSunken),
  PaletteToken('skeleton', (p) => p.skeleton),
  PaletteToken('border', (p) => p.border),
  PaletteToken('borderStrong', (p) => p.borderStrong),
  PaletteToken('text', (p) => p.text),
  PaletteToken('textSecondary', (p) => p.textSecondary),
  PaletteToken('textTertiary', (p) => p.textTertiary),
  PaletteToken('link', (p) => p.link),
  PaletteToken('accent', (p) => p.accent),
  PaletteToken('accentPressed', (p) => p.accentPressed),
  PaletteToken('accentSubtle', (p) => p.accentSubtle),
  PaletteToken('accentText', (p) => p.accentText),
  PaletteToken('onAccent', (p) => p.onAccent),
  PaletteToken('brandSurface', (p) => p.brandSurface),
  PaletteToken('onBrand', (p) => p.onBrand),
  PaletteToken('onBrandSecondary', (p) => p.onBrandSecondary),
  PaletteToken('brandOverlay', (p) => p.brandOverlay, alpha: true),
  PaletteToken('success', (p) => p.success),
  PaletteToken('successPressed', (p) => p.successPressed),
  PaletteToken('successSubtle', (p) => p.successSubtle),
  PaletteToken('successText', (p) => p.successText),
  PaletteToken('warning', (p) => p.warning),
  PaletteToken('warningSubtle', (p) => p.warningSubtle),
  PaletteToken('warningText', (p) => p.warningText),
  PaletteToken('danger', (p) => p.danger),
  PaletteToken('dangerPressed', (p) => p.dangerPressed),
  PaletteToken('dangerSubtle', (p) => p.dangerSubtle),
  PaletteToken('dangerText', (p) => p.dangerText),
  PaletteToken('neutralSubtle', (p) => p.neutralSubtle),
  PaletteToken('neutralText', (p) => p.neutralText),
  PaletteToken('overlay', (p) => p.overlay, alpha: true),
];

/// `#RRGGBB`, or `#RRGGBBAA` when not opaque (alpha last, as in CSS and the server).
String hexOf(Color c) {
  final argb = c.toARGB32();
  final rgb = (argb & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase();
  final a = argb >>> 24;
  return a == 0xFF ? '#$rgb' : '#$rgb${a.toRadixString(16).padLeft(2, '0').toUpperCase()}';
}

final _hex6 = RegExp(r'^#[0-9A-Fa-f]{6}$');
final _hex8 = RegExp(r'^#[0-9A-Fa-f]{8}$');

/// A design file's colour: `#RRGGBB`, or `#RRGGBBAA` where [alpha] allows it. Null when it is neither.
Color? parseDesignColor(Object? value, {bool alpha = false}) {
  if (value is! String) return null;
  if (_hex6.hasMatch(value)) return Color(0xFF000000 | int.parse(value.substring(1), radix: 16));
  if (alpha && _hex8.hasMatch(value)) {
    final rgb = int.parse(value.substring(1, 7), radix: 16), a = int.parse(value.substring(7), radix: 16);
    return Color((a << 24) | rgb);
  }
  return null;
}

/// A design file the app can't use: [path] names the value (`radii.card`), [message] what is wrong.
class DesignFormatException implements Exception {
  const DesignFormatException(this.path, this.message);
  final String path, message;
  @override
  String toString() => 'DesignFormatException($path: $message)';
}

/// A number's range (inclusive) and step, or the only values allowed.
class NumberRange {
  const NumberRange(this.min, this.max, {this.step = 1, this.options = const []});
  const NumberRange.options(List<num> values)
      : min = 400,
        max = 700,
        step = 100,
        options = values;
  final num min, max, step;
  final List<num> options;
}

const _labelWeights = [500, 600, 700];
const fontWeights = [400, 500, 600, 700];

/// Every number of schema 1 with its range (backend pb-design/src/schema.rs `NUMBERS`; test/design_test.dart checks them
/// against docs/design-files.schema.json).
const Map<String, NumberRange> designNumbers = {
  'radii.control': NumberRange(0, 24),
  'radii.tile': NumberRange(0, 24),
  'radii.panel': NumberRange(0, 24),
  'radii.card': NumberRange(0, 32),
  'radii.sheet': NumberRange(0, 32),
  'radii.ticket': NumberRange(0, 32),
  'radii.hero': NumberRange(0, 40),
  'spacing.gutter': NumberRange(8, 24),
  'spacing.screen_top': NumberRange(0, 32),
  'spacing.section_gap': NumberRange(12, 40),
  'spacing.stack_gap': NumberRange(4, 24),
  'components.button.height_sm': NumberRange(28, 40),
  'components.button.height_md': NumberRange(40, 52),
  'components.button.height_lg': NumberRange(44, 60),
  'components.button.padding_sm': NumberRange(8, 20),
  'components.button.padding_md': NumberRange(12, 28),
  'components.button.padding_lg': NumberRange(16, 32),
  'components.button.label_weight': NumberRange.options(_labelWeights),
  'components.card.padding': NumberRange(12, 24),
  'components.input.min_height': NumberRange(48, 56),
  'components.input.padding_x': NumberRange(8, 20),
  'components.input.focus_ring_width': NumberRange(1, 3, step: 0.5),
  'components.chip.min_height': NumberRange(48, 56),
  'components.chip.padding_x': NumberRange(10, 24),
  'components.chip.border_width': NumberRange(1, 2, step: 0.5),
  'components.list_row.min_height': NumberRange(48, 64),
  'components.list_row.leading_min_height': NumberRange(48, 72),
  'components.list_row.padding_x': NumberRange(12, 24),
  'components.nav_bar.height': NumberRange(56, 80),
  'components.nav_bar.icon_size': NumberRange(20, 28),
  'components.nav_bar.label_size': NumberRange(11, 14),
  'components.nav_bar.label_weight': NumberRange.options(fontWeights),
};

/// Each type style's allowed size (dp, whole); line height is from the size to twice it, weight one of [fontWeights],
/// letter spacing -1 to 6 in steps of 0.1.
const Map<TextVariant, (num, num)> typeSizeRanges = {
  TextVariant.largeTitle: (28, 40),
  TextVariant.brandHeadline: (22, 32),
  TextVariant.title1: (24, 34),
  TextVariant.title2: (18, 26),
  TextVariant.title3: (17, 24),
  TextVariant.headline: (15, 20),
  TextVariant.body: (14, 19),
  TextVariant.bodyStrong: (14, 19),
  TextVariant.callout: (14, 18),
  TextVariant.calloutStrong: (14, 18),
  TextVariant.subhead: (13, 17),
  TextVariant.subheadStrong: (13, 17),
  TextVariant.footnote: (12, 16),
  TextVariant.footnoteStrong: (12, 16),
  TextVariant.caption: (11, 14),
  TextVariant.captionStrong: (11, 14),
  TextVariant.mono: (12, 16),
  TextVariant.monoStrong: (13, 18),
  TextVariant.kpi: (22, 34),
  TextVariant.code: (30, 44),
};

const letterSpacingRange = NumberRange(-1, 6, step: 0.1);

/// Choices: each path's allowed values.
const Map<String, List<String>> designChoices = {
  'typography.font_family': ['Inter'],
  'components.button.shape': ['rounded', 'pill'],
  'components.card.style': ['raised', 'outlined'],
  'components.chip.shape': ['pill', 'rounded'],
  'components.chip.selected_style': ['tinted', 'filled'],
  'components.nav_bar.selected_color': ['link', 'accent', 'accentText'],
};

class _DesignReader {
  _DesignReader(this.root);
  final Map<String, Object?> root;

  Never _fail(String path, String message) => throw DesignFormatException(path, message);

  Map<String, Object?> _object(Object? value, String path) {
    if (value is Map<String, Object?>) return value;
    if (value is Map) return value.cast<String, Object?>();
    _fail(path, 'must be an object');
  }

  Object? _at(String path) {
    Object? value = root;
    for (final part in path.split('.')) {
      final map = _object(value, path);
      if (!map.containsKey(part)) _fail(path, 'is missing');
      value = map[part];
    }
    return value;
  }

  double _number(String path, NumberRange range) {
    final value = _at(path);
    if (value is! num || !value.isFinite) _fail(path, 'must be a number');
    if (range.options.isNotEmpty) {
      if (!range.options.contains(value)) _fail(path, 'must be one of ${range.options.join(', ')}');
      return value.toDouble();
    }
    if (value < range.min || value > range.max) _fail(path, 'must be from ${range.min} to ${range.max}');
    final steps = value / range.step;
    if ((steps - steps.round()).abs() > 1e-6) _fail(path, 'must be a multiple of ${range.step}');
    return value.toDouble();
  }

  double _n(String path) => _number(path, designNumbers[path]!);

  String _choice(String path) {
    final value = _at(path);
    if (value is! String || !designChoices[path]!.contains(value)) _fail(path, 'must be one of ${designChoices[path]!.join(', ')}');
    return value;
  }

  Color _color(String path, {bool alpha = false}) =>
      parseDesignColor(_at(path), alpha: alpha) ?? _fail(path, alpha ? 'must be a colour written #RRGGBB or #RRGGBBAA' : 'must be a colour written #RRGGBB');

  Palette _palette(String theme, Palette base) {
    final c = {for (final t in paletteTokens) t.name: _color('colors.$theme.${t.name}', alpha: t.alpha)};
    return Palette(
      canvas: c['canvas']!,
      surface: c['surface']!,
      surfaceSunken: c['surfaceSunken']!,
      fill: base.fill,
      border: c['border']!,
      borderStrong: c['borderStrong']!,
      text: c['text']!,
      textSecondary: c['textSecondary']!,
      textTertiary: c['textTertiary']!,
      accent: c['accent']!,
      accentHover: base.accentHover,
      accentPressed: c['accentPressed']!,
      accentSubtle: c['accentSubtle']!,
      accentText: c['accentText']!,
      link: c['link']!,
      brandSurface: c['brandSurface']!,
      onBrand: c['onBrand']!,
      onBrandSecondary: c['onBrandSecondary']!,
      brandOverlay: c['brandOverlay']!,
      success: c['success']!,
      successPressed: c['successPressed']!,
      successSubtle: c['successSubtle']!,
      successText: c['successText']!,
      warning: c['warning']!,
      warningSubtle: c['warningSubtle']!,
      warningText: c['warningText']!,
      danger: c['danger']!,
      dangerPressed: c['dangerPressed']!,
      dangerSubtle: c['dangerSubtle']!,
      dangerText: c['dangerText']!,
      neutralSubtle: c['neutralSubtle']!,
      neutralText: c['neutralText']!,
      onAccent: c['onAccent']!,
      overlay: c['overlay']!,
      shadow: base.shadow,
      skeleton: c['skeleton']!,
    );
  }

  Map<ServiceKey, ServiceColors> _services(String theme) => {
        for (final key in ServiceKey.values) key: ServiceColors(_color('service_colors.$theme.${key.name}.bg'), _color('service_colors.$theme.${key.name}.fg')),
      };

  TypeToken _type(TextVariant variant) {
    final path = 'typography.scale.${variant.name}';
    final (lo, hi) = typeSizeRanges[variant]!;
    final size = _number('$path.size', NumberRange(lo, hi));
    final line = _number('$path.line_height', const NumberRange(1, 100));
    if (line < size || line > size * 2) _fail('$path.line_height', 'must be from the size to twice the size');
    final weight = _number('$path.weight', const NumberRange.options(fontWeights)).toInt();
    final spacing = _number('$path.letter_spacing', letterSpacingRange);
    return TypeToken(size, line, weight, spacing);
  }

  T _enum<T extends Enum>(String path, List<T> values) => values.byName(_choice(path));

  PbDesign read({int? version, String? versionId}) {
    final schema = _at('schema_version');
    if (schema is! int || !designSchemaVersions.contains(schema)) _fail('schema_version', 'must be one of $designSchemaVersions');
    final builtIn = PbDesign.builtIn;
    _choice('typography.font_family');
    final heightSm = _n('components.button.height_sm'), heightMd = _n('components.button.height_md'), heightLg = _n('components.button.height_lg');
    if (heightSm > heightMd) _fail('components.button.height_md', "small buttons can't be taller than default ones");
    if (heightMd > heightLg) _fail('components.button.height_lg', "default buttons can't be taller than large ones");
    final rowHeight = _n('components.list_row.min_height'), leadingRowHeight = _n('components.list_row.leading_min_height');
    if (rowHeight > leadingRowHeight) _fail('components.list_row.leading_min_height', "rows with an icon tile can't be shorter than other rows");
    final sections = _object(_at('sections'), 'sections');
    return PbDesign(
      version: version,
      versionId: versionId,
      light: _palette('light', builtIn.light),
      dark: _palette('dark', builtIn.dark),
      services: {Brightness.light: _services('light'), Brightness.dark: _services('dark')},
      radii: PbRadii(
        control: _n('radii.control'),
        tile: _n('radii.tile'),
        panel: _n('radii.panel'),
        card: _n('radii.card'),
        sheet: _n('radii.sheet'),
        ticket: _n('radii.ticket'),
        hero: _n('radii.hero'),
      ),
      spacing: PbSpacing(gutter: _n('spacing.gutter'), screenTop: _n('spacing.screen_top'), sectionGap: _n('spacing.section_gap'), stackGap: _n('spacing.stack_gap')),
      type: {for (final v in TextVariant.values) v: _type(v)},
      button: ButtonTokens(
        heightSm: heightSm,
        heightMd: heightMd,
        heightLg: heightLg,
        paddingSm: _n('components.button.padding_sm'),
        paddingMd: _n('components.button.padding_md'),
        paddingLg: _n('components.button.padding_lg'),
        labelWeight: _n('components.button.label_weight').toInt(),
        shape: _enum('components.button.shape', ButtonShape.values),
      ),
      card: CardTokens(padding: _n('components.card.padding'), style: _enum('components.card.style', CardStyle.values)),
      input: InputTokens(minHeight: _n('components.input.min_height'), paddingX: _n('components.input.padding_x'), focusRingWidth: _n('components.input.focus_ring_width')),
      chip: ChipTokens(
        minHeight: _n('components.chip.min_height'),
        paddingX: _n('components.chip.padding_x'),
        borderWidth: _n('components.chip.border_width'),
        shape: _enum('components.chip.shape', ChipShape.values),
        selectedStyle: _enum('components.chip.selected_style', ChipSelectedStyle.values),
      ),
      listRow: ListRowTokens(minHeight: rowHeight, leadingMinHeight: leadingRowHeight, paddingX: _n('components.list_row.padding_x')),
      navBar: NavBarTokens(
        height: _n('components.nav_bar.height'),
        iconSize: _n('components.nav_bar.icon_size'),
        labelSize: _n('components.nav_bar.label_size'),
        labelWeight: _n('components.nav_bar.label_weight').toInt(),
        selectedColor: _enum('components.nav_bar.selected_color', NavSelectedColor.values),
      ),
      sections: {
        for (final s in DesignSection.values)
          s: switch (sections[s.key]) {
            null when !sections.containsKey(s.key) => _fail('sections.${s.key}', 'is missing'),
            final bool shown => shown,
            _ => _fail('sections.${s.key}', 'must be true or false'),
          },
      },
    );
  }
}
