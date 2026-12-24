import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/theme/app_theme.dart';
import '../core/theme/tokens.dart';
import 'adaptive.dart';
import 'brand.dart';
import 'foundation.dart';
import 'hiding_bars.dart';
import 'page_header.dart';

/// Which header a screen has: none (the screen draws its own top), the page header with the screen's [PbScreen.title]
/// (`canvas`), or the page header a [BrandHeader] / [BrandHero] describes (`brand`). Every header is the blue page
/// header ([PageHeader]); the names are the earlier design's.
enum NavBarStyle { none, canvas, brand }

/// Canvas-coloured screen (expoPrintbotApp components/ui/Screen.tsx) in the voltrack language: the page header pinned at
/// the top ([header], or the one [brandHeader] describes, or the [title]), then a scroll view whose children are the
/// design's `spacing.section_gap` apart (12 dp built in: the gap equals the gutter) starting `spacing.screen_top` under
/// the header, optional pull to refresh, and a footer (BottomBar).
class PbScreen extends StatefulWidget {
  const PbScreen({
    super.key,
    required this.children,
    this.title = '',
    this.titleWidget,
    this.navBar = NavBarStyle.canvas,
    this.navActions = const [],
    this.header,
    this.brandHeader,
    this.brandOverlap = true,
    this.padded = false,
    this.scroll = true,
    this.onRefresh,
    this.footer,
    this.gap,
    this.topPadding,
    this.controller,
    this.showBack = true,
    this.onBack,
  });

  final List<Widget?> children;
  final String title;
  final Widget? titleWidget;
  final NavBarStyle navBar;
  final List<Widget> navActions;

  /// The page header; when null it comes from [brandHeader] or the [title].
  final PageHeader? header;

  /// A [BrandHeader] or [BrandHero] (they describe a page header and the blocks that lead the page); any other widget
  /// is the first block of the scroll view.
  final Widget? brandHeader;

  /// Kept for the earlier API: nothing overlaps a page header.
  final bool brandOverlap;
  final bool padded, scroll, showBack;
  final Future<void> Function()? onRefresh;
  final Widget? footer;

  /// Between children; defaults to the design's section gap (12 dp built in).
  final double? gap;

  /// Above the first child; defaults to the design's screen top (12 dp built in).
  final double? topPadding;
  final ScrollController? controller;

  /// Replaces the default pop (e.g. to ask before leaving).
  final VoidCallback? onBack;

  @override
  State<PbScreen> createState() => _PbScreenState();
}

class _PbScreenState extends State<PbScreen> {
  late final ScrollController _controller = widget.controller ?? ScrollController();

  @override
  void dispose() {
    if (widget.controller == null) _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final spacing = context.spacing;
    final back = widget.navBar == NavBarStyle.none || !widget.showBack ? false : null;
    final source = widget.brandHeader is PageHeaderSource ? widget.brandHeader! as PageHeaderSource : null;
    final parts = source?.pageHeader(back: back, onBack: widget.onBack);
    PageHeader? header = widget.header ?? parts?.header;
    if (header != null && widget.navActions.isNotEmpty) header = header.withActions([...header.actions, ...widget.navActions]);
    header ??= widget.navBar == NavBarStyle.none
        ? null
        : PageHeader(title: widget.title, titleWidget: widget.titleWidget, actions: widget.navActions, back: back, onBack: widget.onBack);
    final legacyTop = source == null ? widget.brandHeader : null;
    final lead = parts?.lead ?? const <Widget>[];
    final children = widget.children.whereType<Widget>().toList();
    final bottomPad = widget.footer != null ? 24.0 : 32.0;
    Widget content = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced(children, widget.gap ?? spacing.sectionGap));
    if (widget.padded) content = Padding(padding: context.gutter, child: content);
    content = Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: contentMaxWidth), child: content));

    Widget scrolling(BuildContext context, double headerInset) {
      final Widget body = SingleChildScrollView(
        controller: _controller,
        physics: const AlwaysScrollableScrollPhysics(),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          HeaderRoom(height: headerInset, brand: lead.isNotEmpty),
          ?legacyTop,
          if (lead.isNotEmpty) PageHeaderBand(children: lead),
          Padding(padding: EdgeInsets.only(top: widget.topPadding ?? spacing.screenTop), child: content),
          SizedBox(height: bottomPad + TabBarInset.of(context)),
        ]),
      );
      if (widget.onRefresh == null) return body;
      return RefreshIndicator(
        // Expo's PullToRefresh gives a selection tick when the refresh starts.
        onRefresh: () {
          Haptics.select();
          return widget.onRefresh!();
        },
        edgeOffset: headerInset,
        color: p.accent,
        backgroundColor: p.surface,
        child: body,
      );
    }

    final Widget page;
    if (!widget.scroll) {
      final body = lead.isEmpty ? content : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [PageHeaderBand(children: lead), Expanded(child: content)]);
      page = header == null ? body : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [header, Expanded(child: body)]);
    } else {
      page = header == null ? scrolling(context, 0) : HidingHeader(header: header, body: scrolling);
    }

    final scaffold = Scaffold(
      backgroundColor: p.canvas,
      body: page,
      bottomNavigationBar: widget.footer,
    );
    return AnnotatedRegion<SystemUiOverlayStyle>(value: header == null ? canvasStatusBar(context) : brandStatusBar(context), child: scaffold);
  }
}

/// The nav bar for a screen with its own Scaffold: the page header ([PageHeader]) with the title under the
/// status bar. [brand] is kept for the earlier API (the header is the same).
class PbNavBar extends StatelessWidget implements PreferredSizeWidget {
  const PbNavBar({super.key, this.title = '', this.titleWidget, this.brand = false, this.actions = const [], this.showBack = true, this.onBack});
  final String title;
  final Widget? titleWidget;
  final bool brand, showBack;
  final List<Widget> actions;
  final VoidCallback? onBack;

  @override
  Size get preferredSize => const Size.fromHeight(Layout.headerTop + Layout.headerHeight);

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
        duration: Motion.of(context, Motion.press),
        child: PageHeader(
          key: ValueKey(title),
          title: title,
          titleWidget: titleWidget,
          actions: actions,
          back: showBack ? null : false,
          onBack: onBack,
        ),
      );
}
