import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../core/theme/app_theme.dart';
import '../core/theme/tokens.dart';
import 'adaptive.dart';
import 'brand.dart';
import 'foundation.dart';

/// Which nav bar a screen has: none (tab roots with a brand header), the canvas bar (expoPrintbotApp
/// lib/navigation/stackOptions.ts: canvas, 17 semibold title, link-tinted back arrow, a shadow on Android), or the
/// cobalt bar of a BrandHero screen (white chevron, title shown once the hero's title has scrolled away).
enum NavBarStyle { none, canvas, brand }

/// Canvas-coloured screen (expoPrintbotApp components/ui/Screen.tsx): a scroll view whose children are spaced 24 pt
/// apart, optional pull to refresh, a footer (BottomBar) and a brand header the first child overlaps by 28 pt. The gap
/// and the space above the first child default to the design's `spacing.section_gap` and `spacing.screen_top`.
class PbScreen extends StatefulWidget {
  const PbScreen({
    super.key,
    required this.children,
    this.title = '',
    this.titleWidget,
    this.navBar = NavBarStyle.canvas,
    this.navActions = const [],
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
  final Widget? brandHeader;
  final bool brandOverlap, padded, scroll, showBack;
  final Future<void> Function()? onRefresh;
  final Widget? footer;
  /// Between children; defaults to the design's section gap (24 dp built in).
  final double? gap;

  /// Above the first child when there is no brand header; defaults to the design's screen top (16 dp built in).
  final double? topPadding;
  final ScrollController? controller;

  /// Replaces the default pop (e.g. to ask before leaving).
  final VoidCallback? onBack;

  @override
  State<PbScreen> createState() => _PbScreenState();
}

class _PbScreenState extends State<PbScreen> {
  late final ScrollController _controller = widget.controller ?? ScrollController();
  final _heroKey = GlobalKey();
  bool _titleAway = false;

  @override
  void initState() {
    super.initState();
    if (widget.navBar == NavBarStyle.brand) _controller.addListener(_onScroll);
  }

  void _onScroll() {
    final box = _heroKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final away = _controller.offset > box.size.height * 0.6;
    if (away != _titleAway) setState(() => _titleAway = away);
  }

  @override
  void dispose() {
    _controller.removeListener(_onScroll);
    if (widget.controller == null) _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final children = widget.children.whereType<Widget>().toList();
    final hasBrand = widget.brandHeader != null;
    final bottomPad = widget.footer != null ? 24.0 : 40.0;
    final spacing = context.spacing;
    Widget content = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced(children, widget.gap ?? spacing.sectionGap));
    if (widget.padded) content = Padding(padding: context.gutter, child: content);
    content = Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: contentMaxWidth), child: content));

    Widget body;
    if (!widget.scroll) {
      body = content;
    } else {
      final overlap = hasBrand && widget.brandOverlap;
      body = SingleChildScrollView(
        controller: _controller,
        physics: const AlwaysScrollableScrollPhysics(),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (hasBrand) KeyedSubtree(key: _heroKey, child: BrandOverlap(overlapped: overlap, child: widget.brandHeader!)),
          // The first card overlaps the brand header's bottom edge (layout keeps the space; the bottom padding gives it back).
          // Without the overlap (tabs, a section title first) the content starts 16 dp under the header.
          Transform.translate(
            offset: Offset(0, overlap ? -brandOverlap : 0),
            child: Padding(padding: EdgeInsets.only(top: hasBrand ? (overlap ? 0 : spacing.screenTop) : widget.topPadding ?? spacing.screenTop), child: content),
          ),
          SizedBox(height: overlap ? (bottomPad - brandOverlap).clamp(0, 99) : bottomPad),
        ]),
      );
      if (widget.onRefresh != null) {
        body = RefreshIndicator(
          // Expo's PullToRefresh gives a selection tick when the refresh starts.
          onRefresh: () {
            Haptics.select();
            return widget.onRefresh!();
          },
          color: hasBrand ? p.brandSurface : p.accent,
          backgroundColor: p.surface,
          edgeOffset: hasBrand && widget.navBar == NavBarStyle.none ? MediaQuery.viewPaddingOf(context).top : 0,
          child: body,
        );
      }
    }

    final scaffold = Scaffold(
      backgroundColor: p.canvas,
      appBar: switch (widget.navBar) {
        NavBarStyle.none => null,
        NavBarStyle.canvas => PbNavBar(title: widget.title, titleWidget: widget.titleWidget, actions: widget.navActions, showBack: widget.showBack, onBack: widget.onBack),
        NavBarStyle.brand => PbNavBar(title: _titleAway ? widget.title : '', brand: true, actions: widget.navActions, showBack: widget.showBack, onBack: widget.onBack),
      },
      body: hasBrand && widget.navBar == NavBarStyle.none
          ? Stack(children: [
              body,
              // A brand strip stays behind the status bar while scrolling (BrandStatusBarCap).
              Positioned(top: 0, left: 0, right: 0, height: MediaQuery.viewPaddingOf(context).top, child: IgnorePointer(child: ColoredBox(color: p.brandSurface))),
            ])
          : body,
      bottomNavigationBar: widget.footer,
    );
    final light = hasBrand || widget.navBar == NavBarStyle.brand;
    return AnnotatedRegion<SystemUiOverlayStyle>(value: light ? brandStatusBar(context) : canvasStatusBar(context), child: scaffold);
  }
}

/// The nav bar (Android native-stack header): canvas with a link-tinted back arrow and a 17 pt semibold title, a light
/// shadow; or cobalt with the white chevron for BrandHero screens.
class PbNavBar extends StatelessWidget implements PreferredSizeWidget {
  const PbNavBar({super.key, this.title = '', this.titleWidget, this.brand = false, this.actions = const [], this.showBack = true, this.onBack});
  final String title;
  final Widget? titleWidget;
  final bool brand, showBack;
  final List<Widget> actions;
  final VoidCallback? onBack;

  @override
  Size get preferredSize => const Size.fromHeight(56);

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final canPop = Navigator.of(context).canPop();
    // In the detail pane of a list–detail layout the list is beside it, so there is nothing to go back to.
    final back = showBack && !DetailPane.of(context) && (canPop || onBack != null);
    return AppBar(
      backgroundColor: brand ? p.brandSurface : p.canvas,
      surfaceTintColor: Colors.transparent,
      elevation: brand ? 0 : 0,
      scrolledUnderElevation: brand ? 0 : 2,
      shadowColor: const Color(0x33121826),
      systemOverlayStyle: brand ? brandStatusBar(context) : canvasStatusBar(context),
      automaticallyImplyLeading: false,
      titleSpacing: back ? 0 : 16,
      leading: back
          ? Semantics(
              button: true,
              label: 'Back',
              excludeSemantics: true,
              child: IconButton(
                onPressed: onBack ?? () => Navigator.of(context).maybePop(),
                icon: Icon(brand ? LucideIcons.chevron_left : LucideIcons.arrow_left, size: brand ? 26 : 24, color: brand ? p.onBrand : p.link),
              ),
            )
          : null,
      title: titleWidget ??
          AnimatedSwitcher(
            duration: Motion.of(context, Motion.press),
            child: PbText(title, key: ValueKey(title), variant: TextVariant.headline, tone: brand ? TextTone.onBrand : TextTone.text, maxLines: 1, maxScale: 1.4),
          ),
      actions: [...actions, const SizedBox(width: 4)],
    );
  }
}
