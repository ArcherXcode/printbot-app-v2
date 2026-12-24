import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../core/theme/app_theme.dart';
import '../core/theme/tokens.dart';
import 'adaptive.dart';
import 'brand.dart' show brandStatusBar;
import 'containers.dart' show Pill;
import 'foundation.dart';

/// The page header: a brand-blue bar (`brandSurface`; a neutral band in dark mode) that runs behind the status bar, as
/// on the sign-in screens. A back arrow on pushed screens, then the same two lines on every page, whether or not there is
/// a back arrow: the title (`title2`) with its tags right beside it, and one line under it — what the page is for, or
/// "Updated 9:03 pm. New orders appear instantly." — and the actions (48 dp icon buttons: the bell) at the right.
/// [Layout.headerTop] under the status bar and [Layout.headerHeight] tall; only large text makes it taller.
///
/// On tablets and foldables the row lines up with the screen's content column, as the cards under it do.
class PageHeader extends StatelessWidget {
  const PageHeader({
    super.key,
    this.title = '',
    this.titleWidget,
    this.subtitle,
    this.tags = const [],
    this.actions = const [],
    this.back,
    this.onBack,
  });

  final String title;

  /// Replaces the title text (a search field, a step bar's title).
  final Widget? titleWidget;

  /// The line under the title (13/18 `onBrandSecondary`). One line: say it in about 40 characters.
  final String? subtitle;

  /// Status tags beside the title (`Pill(ring: true)`): "Open", "1 new · 2 printing". Beside a long title they lead
  /// the line under it instead.
  final List<Widget> tags;
  final List<Widget> actions;

  /// Whether to show the back arrow; null shows it when there is somewhere to go back to.
  final bool? back;

  /// Replaces the default pop (e.g. to ask before leaving).
  final VoidCallback? onBack;

  /// The same header with other [actions].
  PageHeader withActions(List<Widget> actions) =>
      PageHeader(key: key, title: title, titleWidget: titleWidget, subtitle: subtitle, tags: tags, actions: actions, back: back, onBack: onBack);

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final gutter = context.spacing.gutter;
    final canPop = Navigator.maybeOf(context)?.canPop() ?? false;
    // In the detail pane of a list–detail layout the list is beside it, so there is nothing to go back to.
    final showBack = (back ?? true) && !DetailPane.of(context) && (canPop || onBack != null);
    final insets = MediaQuery.viewPaddingOf(context);
    final heading = titleWidget ?? _Heading(title: title, subtitle: subtitle, tags: tags);
    final row = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: Layout.headerHeight - Layout.headerBottom),
      child: Row(children: [
        if (showBack)
          Padding(
            padding: const EdgeInsets.only(left: 4, right: 2),
            child: Semantics(
              button: true,
              label: 'Back',
              excludeSemantics: true,
              child: IconButton(
                onPressed: onBack ?? () => Navigator.of(context).maybePop(),
                icon: Icon(LucideIcons.arrow_left, size: 22, color: p.onBrand),
                constraints: const BoxConstraints.tightFor(width: touchTarget, height: touchTarget),
                padding: EdgeInsets.zero,
              ),
            ),
          )
        else
          SizedBox(width: gutter + 4),
        Expanded(child: heading),
        // An icon button's circle is 4 dp inside its tap area: it ends where the cards and the search field do.
        if (actions.isNotEmpty) ...[const SizedBox(width: 4), ...actions, SizedBox(width: gutter - 4)] else SizedBox(width: gutter),
      ]),
    );
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: brandStatusBar(context),
      child: Container(
        color: p.brandSurface,
        padding: EdgeInsets.only(top: insets.top + Layout.headerTop, bottom: Layout.headerBottom, left: insets.left, right: insets.right),
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: contentMaxWidth), child: SurfaceScope(level: SurfaceLevel.brand, child: row)),
        ),
      ),
    );
  }
}

/// Whether the text size setting is too large for a header of two single lines: then its lines may wrap.
bool _largeText(BuildContext context) => MediaQuery.textScalerOf(context).scale(10) > 13;

double _textWidth(BuildContext context, String text, TextVariant variant, double maxScale) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: PbText.styleOf(context, variant)),
    textDirection: TextDirection.ltr,
    textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: maxScale),
    maxLines: 1,
  )..layout();
  final width = painter.width;
  painter.dispose();
  return width.ceilToDouble();
}

/// A page header's title: the same size on every page. One that is too long for the line (a shop's name, a customer's
/// question) is set smaller before it is cut short.
class HeaderTitle extends StatelessWidget {
  const HeaderTitle(this.title, {super.key});
  final String title;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) => PbText(
          title,
          variant: _textWidth(context, title, TextVariant.title2, 1.4) <= constraints.maxWidth ? TextVariant.title2 : TextVariant.title3,
          maxLines: _largeText(context) ? 2 : 1,
          maxScale: 1.4,
        ),
      );
}

/// The line under a page header's title.
class HeaderSubtitle extends StatelessWidget {
  const HeaderSubtitle(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) =>
      PbText(text, variant: TextVariant.footnote, tone: TextTone.textSecondary, maxLines: _largeText(context) ? 2 : 1, maxScale: 1.5);
}

/// The title, its tags and the line under it.
class _Heading extends StatelessWidget {
  const _Heading({required this.title, required this.subtitle, required this.tags});
  final String title;
  final String? subtitle;
  final List<Widget> tags;

  static const _enoughForLine = 96.0;

  static double _tagWidth(BuildContext context, Widget tag) =>
      tag is Pill ? _textWidth(context, tag.label, TextVariant.caption, 1.4) + 18 + (tag.dot ? 12 : 0) : 120;

  @override
  Widget build(BuildContext context) {
    final line = subtitle != null && subtitle!.isNotEmpty ? HeaderSubtitle(subtitle!) : null;
    final titleView = Semantics(header: true, child: HeaderTitle(title));
    Widget column(List<Widget> children) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: spaced(children, 2));
    if (tags.isEmpty) return column([titleView, ?line]);
    if (_largeText(context)) return column([titleView, Wrap(spacing: 8, runSpacing: 4, children: tags), ?line]);
    return LayoutBuilder(builder: (context, constraints) {
      final tagsWidth = tags.fold<double>(0, (sum, tag) => sum + 8 + _tagWidth(context, tag));
      final beside = _textWidth(context, title, TextVariant.title2, 1.4) + tagsWidth <= constraints.maxWidth;
      if (beside) {
        return column([
          Row(children: [Flexible(child: titleView), for (final tag in tags) Padding(padding: const EdgeInsets.only(left: 8), child: tag)]),
          ?line,
        ]);
      }
      // The state matters more than what the page is for: a line with no room for both keeps the tags.
      final room = constraints.maxWidth - tagsWidth;
      return column([
        titleView,
        Row(children: [
          for (final tag in tags) room >= _enoughForLine ? Padding(padding: const EdgeInsets.only(right: 8), child: tag) : Flexible(child: Padding(padding: const EdgeInsets.only(right: 8), child: tag)),
          if (line != null && room >= _enoughForLine) Expanded(child: line),
        ]),
      ]);
    });
  }
}

/// The room a page keeps at its top for the header over it ([HidingHeader]). On a page whose search field or chips lead it
/// on the header's blue ([PageHeaderBand]), this is blue too, so the header and the band are one surface: also while the
/// header slides, and when the page is pulled down.
class HeaderRoom extends StatelessWidget {
  const HeaderRoom({super.key, required this.height, required this.brand});
  final double height;
  final bool brand;

  @override
  Widget build(BuildContext context) => Container(height: height, color: brand ? context.pb.brandSurface : null);
}

/// The rest of the brand header under a [PageHeader]: the search field, chips and actions that lead the page, on the
/// same blue. It scrolls away with the content while the title stays pinned.
class PageHeaderBand extends StatelessWidget {
  const PageHeaderBand({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
        color: context.pb.brandSurface,
        padding: const EdgeInsets.only(bottom: 14),
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: contentMaxWidth),
            child: SurfaceScope(
              level: SurfaceLevel.brand,
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: spaced(children, 8)),
            ),
          ),
        ),
      );
}

/// What a page header and the blocks that lead the page are made of: [PbScreen] pins [header] above the scrolling
/// content and puts [lead] first in it, in a [PageHeaderBand]. The brand headers of the earlier design ([BrandHeader], [BrandHero]) describe
/// themselves this way, so a screen that still builds one gets the same header.
class PageHeaderParts {
  const PageHeaderParts({required this.header, this.lead = const []});
  final PageHeader header;

  /// Blocks under the header, on its blue band in the gutter: a search field, a location chip, an intro line.
  final List<Widget> lead;
}

abstract interface class PageHeaderSource {
  /// [back]: false on a tab's root screen (nothing to go back to).
  PageHeaderParts pageHeader({bool? back, VoidCallback? onBack});
}

/// A short intro line at the top of a page, under its header (13/18, the secondary text).
class PageIntro extends StatelessWidget {
  const PageIntro(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.symmetric(horizontal: context.spacing.gutter + 4),
        child: PbText(text, variant: TextVariant.footnote, tone: TextTone.textSecondary),
      );
}
