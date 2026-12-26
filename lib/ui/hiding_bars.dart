import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/theme/app_theme.dart';
import 'adaptive.dart';
import 'foundation.dart';

/// Whether the page header and the bottom tab bar slide away while a page scrolls down (Settings → Scrolling). Put
/// above the navigator (main.dart); without one, neither hides.
class HideBarsSettings extends InheritedWidget {
  const HideBarsSettings({super.key, required this.header, required this.tabBar, required super.child});
  final bool header, tabBar;

  /// Phones only: on tablets the header lines up with the side navigation. Never with a screen reader on, which has to
  /// reach both.
  static bool _allowed(BuildContext context) {
    // The window itself, not a list–detail pane of it.
    final window = MediaQueryData.fromView(View.of(context));
    return window.size.width < compactMaxWidth && MediaQuery.sizeOf(context).width < compactMaxWidth && !MediaQuery.accessibleNavigationOf(context);
  }

  static bool headerOf(BuildContext context) => (context.dependOnInheritedWidgetOfExactType<HideBarsSettings>()?.header ?? false) && _allowed(context);
  static bool tabBarOf(BuildContext context) => (context.dependOnInheritedWidgetOfExactType<HideBarsSettings>()?.tabBar ?? false) && _allowed(context);

  @override
  bool updateShouldNotify(HideBarsSettings old) => old.header != header || old.tabBar != tabBar;
}

/// The bottom tab bar's height over the page: scrolling pages end this much lower, so their last row clears it.
class TabBarInset extends InheritedWidget {
  const TabBarInset({super.key, required this.height, required super.child});
  final double height;

  static double of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<TabBarInset>()?.height ?? 0;

  @override
  bool updateShouldNotify(TabBarInset old) => old.height != height;
}

/// A page opened from a tab's own page (an order, a payment, Account). Phones show no tab bar on it (lib/screens/shell.dart),
/// so it keeps no room for one and gets back the room at the phone's bottom edge.
class TabSubPage extends StatelessWidget {
  const TabSubPage({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final window = MediaQueryData.fromView(View.of(context));
    final compact = windowSizeOf(context) == WindowSize.compact;
    return MediaQuery(
      data: compact
          ? media.copyWith(padding: media.padding.copyWith(bottom: window.padding.bottom), viewPadding: media.viewPadding.copyWith(bottom: window.viewPadding.bottom))
          : media,
      child: TabBarInset(height: 0, child: child),
    );
  }
}

/// How much of the top of a scrolling page its header covers: 0 when the page starts under the header.
class HeaderInset extends InheritedWidget {
  const HeaderInset({super.key, required this.height, required super.child});
  final double height;

  static double of(BuildContext context) => context.getInheritedWidgetOfExactType<HeaderInset>()?.height ?? 0;

  @override
  bool updateShouldNotify(HeaderInset old) => old.height != height;
}

/// Slides a bar away as the page under it is dragged down, and back as soon as it is dragged up or reaches the top.
/// [hidden] runs from 0 (shown) to 1 (away). Only a finger hides it: a page that scrolls itself (to its newest
/// message, to a section) keeps its header.
class HideOnScroll extends StatefulWidget {
  const HideOnScroll({super.key, required this.enabled, required this.builder, required this.child, this.showFor, this.travel});
  final bool enabled;

  /// How far the bar goes to be away. With it the bar moves with the page, dp for dp, and never rests half way; without
  /// it the bar slides away and back by itself.
  final double Function()? travel;

  /// The bar comes back when this changes (another tab, another page).
  final Object? showFor;

  /// The scrolling page. [builder] gets it wrapped so that its scrolling is heard.
  final Widget child;
  final Widget Function(BuildContext context, Animation<double> hidden, Widget child) builder;

  @override
  State<HideOnScroll> createState() => _HideOnScrollState();
}

class _HideOnScrollState extends State<HideOnScroll> with SingleTickerProviderStateMixin {
  static const _nearTop = 24.0, _hideAfter = 28.0, _showAfter = 14.0;

  /// The least a page must scroll for its bars to hide: just over the header's own way up, so a page that ends sooner
  /// never shows a gap where the header was. More than that and a short page (Shops with few shops) scrolls its search
  /// away under a header that stays.
  static const _worthHiding = 72.0;
  late final _controller = AnimationController(vsync: this, duration: const Duration(milliseconds: 320), reverseDuration: const Duration(milliseconds: 260));
  late final _hidden = CurvedAnimation(parent: _controller, curve: Curves.easeInOutCubic, reverseCurve: Curves.easeInCubic);
  bool _byFinger = false;
  double _travel = 0;
  bool _down = false;

  @override
  void didUpdateWidget(HideOnScroll old) {
    super.didUpdateWidget(old);
    if (!widget.enabled || widget.showFor != old.showFor) _show();
  }

  @override
  void dispose() {
    _hidden.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _show() {
    _travel = 0;
    if (_controller.value == 0 || (_controller.isAnimating && _controller.status == AnimationStatus.reverse)) return;
    if (Motion.reduced(context)) {
      _controller.value = 0;
    } else {
      _controller.reverse();
    }
  }

  void _hide() {
    _travel = 0;
    if (_controller.value == 1 || (_controller.isAnimating && _controller.status == AnimationStatus.forward)) return;
    if (Motion.reduced(context)) {
      _controller.value = 1;
    } else {
      _controller.forward();
    }
  }

  /// The bar as part of the page: up with it, back down as soon as it is dragged down. When the scrolling ends on the way
  /// it is taken to one end: with the page if that is still near its top, over the page otherwise.
  void _follow(ScrollNotification scroll, double travel) {
    final metrics = scroll.metrics;
    final scrolled = metrics.pixels - metrics.minScrollExtent;
    if (scroll is ScrollStartNotification) {
      _byFinger = scroll.dragDetails != null;
    } else if (scroll is ScrollUpdateNotification) {
      if (scroll.dragDetails != null) _byFinger = true;
      final delta = scroll.scrollDelta ?? 0;
      if (scrolled > 0 && metrics.outOfRange) return;
      if (delta != 0) _down = delta > 0;
      // A page that scrolls itself (to the shops) doesn't bring the bar back over what it goes to.
      final away = _controller.value * travel + (_byFinger ? delta : math.max(0, delta));
      _controller.value = away.clamp(0.0, scrolled.clamp(0.0, travel)) / travel;
    } else if (scroll is ScrollEndNotification) {
      final value = _controller.value;
      if (scrolled >= travel - 0.5) {
        if (value > 0 && value < 1) _down || !_byFinger ? _hide() : _show();
      } else if (scrolled > 0.5 && _byFinger) {
        final target = metrics.minScrollExtent + (_down && metrics.maxScrollExtent - metrics.minScrollExtent >= travel - 0.5 ? travel : 0);
        final position = Scrollable.maybeOf(scroll.context!)?.position;
        // After the scrollable has come to rest: it is still ending this scroll.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || position == null || !position.hasPixels || position.isScrollingNotifier.value || position.pixels != metrics.pixels) return;
          if (Motion.reduced(context)) {
            position.jumpTo(target);
          } else {
            position.animateTo(target, duration: const Duration(milliseconds: 220), curve: Curves.easeOutCubic);
          }
        });
        WidgetsBinding.instance.ensureVisualUpdate();
      }
    }
  }

  bool _onScroll(ScrollNotification scroll) {
    if (!widget.enabled || scroll.depth != 0 || scroll.metrics.axis != Axis.vertical) return false;
    final travel = widget.travel?.call();
    if (travel != null) {
      if (travel > 0) _follow(scroll, travel);
      return false;
    }
    final metrics = scroll.metrics;
    if (scroll is ScrollStartNotification) {
      _byFinger = scroll.dragDetails != null;
      _travel = 0;
    } else if (scroll is ScrollUpdateNotification) {
      if (scroll.dragDetails != null) _byFinger = true;
      final delta = scroll.scrollDelta ?? 0;
      if (metrics.pixels <= metrics.minScrollExtent + _nearTop) {
        _show();
      } else if (_byFinger && !metrics.outOfRange && delta != 0) {
        _travel = _travel.sign == delta.sign ? _travel + delta : delta;
        if (_travel > _hideAfter && metrics.maxScrollExtent - metrics.minScrollExtent > _worthHiding) _hide();
        if (_travel < -_showAfter) _show();
      }
    }
    return false;
  }

  /// The page got shorter (a filter, an empty list): nothing left to scroll back up, so the bar returns.
  bool _onMetrics(ScrollMetricsNotification scroll) {
    if (scroll.depth == 0 && scroll.metrics.axis == Axis.vertical && scroll.metrics.pixels <= scroll.metrics.minScrollExtent + _nearTop) _show();
    return false;
  }

  @override
  Widget build(BuildContext context) => widget.builder(
        context,
        widget.travel == null ? _hidden : _controller,
        NotificationListener<ScrollNotification>(
          onNotification: _onScroll,
          child: NotificationListener<ScrollMetricsNotification>(onNotification: _onMetrics, child: widget.child),
        ),
      );
}

/// A page header over its scrolling [body]. When it may hide, the body runs under it, so nothing moves or jumps as it
/// goes: the header slides up into the status bar, its title fading into the blue, and a strip of blue stays behind
/// the clock. Otherwise the body starts at its edge, so nothing the page scrolls to is covered. Either way the tree is
/// the same, so switching keeps the page as it is.
class HidingHeader extends StatefulWidget {
  const HidingHeader({super.key, required this.header, required this.body, this.band});
  final Widget header;

  /// The rest of the page's blue (its search, its location). While the header hides, the two are one block that goes up
  /// and comes back with the page, away or shown whole; the page ends with a [HeaderFiller], so it can always go that
  /// far. Otherwise the header stays and the band leads the scrolling page: [body] puts it there when [joined] is false.
  final Widget? band;

  /// The scrolling page; [inset] is what the header covers of it.
  final Widget Function(BuildContext context, double inset) body;

  /// Whether a [band] is part of the header here.
  static bool joined(BuildContext context) => HideBarsSettings.headerOf(context);

  @override
  State<HidingHeader> createState() => _HidingHeaderState();
}

class _HidingHeaderState extends State<HidingHeader> {
  /// As laid out last.
  double _height = 0;

  @override
  Widget build(BuildContext context) {
    final hides = HideBarsSettings.headerOf(context);
    final block = hides && widget.band != null;
    final strip = MediaQuery.viewPaddingOf(context).top;
    final blue = context.pb.brandSurface;
    return HideOnScroll(
      enabled: hides,
      travel: block ? () => math.max(0, _height - strip) : null,
      child: LayoutBuilder(builder: (context, constraints) {
        final inset = constraints is _UnderHeader ? constraints.header : 0.0;
        return HeaderInset(height: inset, child: Builder(builder: (context) => widget.body(context, inset)));
      }),
      builder: (context, hidden, page) => CustomMultiChildLayout(
        delegate: _HeaderLayout(hidden: hidden, strip: strip, over: hides, onHeight: (height) => _height = height),
        children: [
          LayoutId(id: _Slot.body, child: page),
          LayoutId(
            id: _Slot.header,
            child: Stack(children: [
              Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [widget.header, if (block) widget.band!]),
              if (!block)
                Positioned.fill(
                  child: IgnorePointer(
                    child: AnimatedBuilder(
                      animation: hidden,
                      builder: (_, _) => hidden.value == 0 ? const SizedBox.shrink() : ColoredBox(color: blue.withValues(alpha: (hidden.value * 1.5).clamp(0.0, 1.0))),
                    ),
                  ),
                ),
            ]),
          ),
          // The block goes up behind the clock.
          if (block) LayoutId(id: _Slot.strip, child: IgnorePointer(child: AnimatedBuilder(animation: hidden, builder: (_, _) => hidden.value == 0 ? const SizedBox.shrink() : ColoredBox(color: blue, child: const SizedBox.expand())))),
        ],
      ),
    );
  }
}

/// The last sliver of a page whose header has a [HidingHeader.band]: room, when the page is short, to scroll until the
/// whole block is away.
class HeaderFiller extends StatelessWidget {
  const HeaderFiller({super.key, required this.inset});

  /// What the header covers of the page.
  final double inset;

  @override
  Widget build(BuildContext context) {
    if (!HidingHeader.joined(context)) return const SliverToBoxAdapter(child: SizedBox.shrink());
    final travel = inset - MediaQuery.viewPaddingOf(context).top;
    return SliverLayoutBuilder(
      builder: (context, constraints) => SliverToBoxAdapter(
        child: SizedBox(height: math.max(0, constraints.viewportMainAxisExtent + travel - constraints.precedingScrollExtent)),
      ),
    );
  }
}

enum _Slot { body, header, strip }

/// The body's constraints, with the header's height over it.
class _UnderHeader extends BoxConstraints {
  const _UnderHeader({required super.minWidth, required super.maxWidth, required super.minHeight, required super.maxHeight, required this.header});
  final double header;

  @override
  bool operator ==(Object other) => super == other && other is _UnderHeader && other.header == header;

  @override
  int get hashCode => Object.hash(super.hashCode, header);
}

class _HeaderLayout extends MultiChildLayoutDelegate {
  _HeaderLayout({required this.hidden, required this.strip, required this.over, required this.onHeight}) : super(relayout: hidden);
  final Animation<double> hidden;
  final double strip;
  final bool over;
  final ValueChanged<double> onHeight;

  @override
  void performLayout(Size size) {
    final header = layoutChild(_Slot.header, BoxConstraints(minWidth: size.width, maxWidth: size.width, maxHeight: size.height)).height;
    onHeight(header);
    if (hasChild(_Slot.strip)) {
      layoutChild(_Slot.strip, BoxConstraints.tight(Size(size.width, strip)));
      positionChild(_Slot.strip, Offset.zero);
    }
    // Never edge to edge: on a fraction of a pixel a line of the page would show between two blues.
    final inset = over ? header : math.min(2.0, header);
    final top = header - inset;
    layoutChild(
      _Slot.body,
      _UnderHeader(minWidth: size.width, maxWidth: size.width, minHeight: size.height - top, maxHeight: size.height - top, header: inset),
    );
    positionChild(_Slot.body, Offset(0, top));
    positionChild(_Slot.header, Offset(0, -(header - strip).clamp(0.0, header) * hidden.value));
  }

  @override
  bool shouldRelayout(_HeaderLayout old) => old.hidden != hidden || old.strip != strip || old.over != over;
}
