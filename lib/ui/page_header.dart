import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../core/theme/app_theme.dart';
import '../core/theme/tokens.dart';
import 'adaptive.dart';
import 'brand.dart' show brandStatusBar;
import 'foundation.dart';

/// The page header: a brand-blue bar (`brandSurface`; a neutral band in dark mode) that runs behind the status bar, as
/// on the sign-in screens. A back arrow on pushed screens, the title (`title2` on a tab's root screen, `title3` on
/// pushed ones) with its tags right beside it (under it when they don't fit), a one-line subtitle under the
/// title — what the page is for, or "Updated 9:03 pm. New orders appear instantly." — and the actions (48 dp icon
/// buttons: the bell) at the right. [Layout.headerTop] under the status bar and at least [Layout.headerHeight]
/// tall; it grows with large text instead of clipping.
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
    this.titleLines = 2,
  });

  final String title;

  /// Replaces the title text (a search field, a step bar's title).
  final Widget? titleWidget;

  /// The line under the title (13/18 `onBrandSecondary`, up to two lines).
  final String? subtitle;

  /// Status tags beside the title (`Pill(ring: true)`): "Open", "1 new · 2 printing".
  final List<Widget> tags;
  final List<Widget> actions;

  /// Whether to show the back arrow; null shows it when there is somewhere to go back to.
  final bool? back;

  /// Replaces the default pop (e.g. to ask before leaving).
  final VoidCallback? onBack;
  final int titleLines;

  /// The same header with other [actions].
  PageHeader withActions(List<Widget> actions) =>
      PageHeader(key: key, title: title, titleWidget: titleWidget, subtitle: subtitle, tags: tags, actions: actions, back: back, onBack: onBack, titleLines: titleLines);

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final gutter = context.spacing.gutter;
    final canPop = Navigator.maybeOf(context)?.canPop() ?? false;
    // In the detail pane of a list–detail layout the list is beside it, so there is nothing to go back to.
    final showBack = (back ?? true) && !DetailPane.of(context) && (canPop || onBack != null);
    final insets = MediaQuery.viewPaddingOf(context);
    final titleView = titleWidget ??
        Semantics(
          header: true,
          child: PbText(title, variant: showBack ? TextVariant.title3 : TextVariant.title2, maxLines: titleLines, maxScale: 1.4),
        );
    final heading = Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (tags.isEmpty)
        titleView
      else
        Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [titleView, ...tags]),
      if (subtitle != null && subtitle!.isNotEmpty) ...[
        const SizedBox(height: 2),
        PbText(subtitle!, variant: TextVariant.footnote, tone: TextTone.textSecondary, maxLines: 2, maxScale: 1.5),
      ],
    ]);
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

/// The short intro line that leads a page when its header's subtitle is already taken (13/18, the secondary text).
class PageIntro extends StatelessWidget {
  const PageIntro(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.symmetric(horizontal: context.spacing.gutter + 4),
        child: PbText(text, variant: TextVariant.footnote, tone: TextTone.textSecondary),
      );
}
