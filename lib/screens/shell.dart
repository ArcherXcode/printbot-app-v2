import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show DisplayFeature;

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/theme/app_theme.dart';
import '../core/theme/tokens.dart';
import '../ui/ui.dart';

class TabSpec {
  const TabSpec(this.title, this.icon);
  final String title;
  final IconData icon;
}

/// Tab bars per role (expoPrintbotApp app/(private)/(tabs)/_layout.tsx): Customer — Shops, Orders, Account · Shop —
/// Orders, Earnings, Account · Admin — Overview, Shops, Orders, Money, More.
const customerTabs = [TabSpec('Shops', LucideIcons.store), TabSpec('Orders', LucideIcons.package), TabSpec('Account', LucideIcons.circle_user)];
const vendorTabs = [TabSpec('Orders', LucideIcons.inbox), TabSpec('Earnings', LucideIcons.chart_column), TabSpec('Account', LucideIcons.circle_user)];
const adminTabs = [
  TabSpec('Overview', LucideIcons.layout_dashboard),
  TabSpec('Shops', LucideIcons.store),
  TabSpec('Orders', LucideIcons.receipt_text),
  TabSpec('Money', LucideIcons.indian_rupee),
  TabSpec('More', LucideIcons.ellipsis),
];

/// The role's tab shell: the screens of each tab keep their state. Phones get the bottom tab bar; tablets, foldables
/// opened up and phones in wide landscape get a side rail with the same tabs (lib/ui/adaptive.dart).
class TabShell extends StatelessWidget {
  const TabShell({super.key, required this.shell, required this.tabs});
  final StatefulNavigationShell shell;
  final List<TabSpec> tabs;

  void _select(int index) {
    Haptics.select();
    shell.goBranch(index, initialLocation: index == shell.currentIndex);
  }

  @override
  Widget build(BuildContext context) {
    if (windowSizeOf(context) == WindowSize.compact) {
      return Scaffold(
        body: HingeSafe(child: shell),
        bottomNavigationBar: PbTabBar(tabs: tabs, index: shell.currentIndex, onSelect: _select),
      );
    }
    final size = MediaQuery.sizeOf(context);
    final railWidth = PbNavRail.width + MediaQuery.viewPaddingOf(context).left;
    return Scaffold(
      body: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        PbNavRail(tabs: tabs, index: shell.currentIndex, onSelect: _select),
        // The rail takes the left inset (a landscape camera cut-out); the screens lay out in what is left.
        Expanded(
          child: MediaQuery(
            data: MediaQuery.of(context).copyWith(
              size: Size(size.width - railWidth, size.height),
              padding: MediaQuery.paddingOf(context).copyWith(left: 0),
              viewPadding: MediaQuery.viewPaddingOf(context).copyWith(left: 0),
              displayFeatures: [
                for (final f in MediaQuery.displayFeaturesOf(context)) DisplayFeature(bounds: f.bounds.shift(Offset(-railWidth, 0)), type: f.type, state: f.state),
              ],
            ),
            child: HingeSafe(child: shell),
          ),
        ),
      ]),
    );
  }
}

/// Side navigation for medium and expanded windows (Material navigation rail): the brand robot on top, then each
/// tab as a 24 pt icon in a 56 × 32 pill with its label under it; accent when selected. Same semantics as the tab bar.
/// A design file's `components.nav_bar` sets the icon size, the label size and weight, and the selected colour (the
/// built-in design keeps the rail's accent text on its accent-tint pill).
class PbNavRail extends StatelessWidget {
  const PbNavRail({super.key, required this.tabs, required this.index, required this.onSelect});
  final List<TabSpec> tabs;
  final int index;
  final ValueChanged<int> onSelect;

  static const double width = 88;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final insets = MediaQuery.viewPaddingOf(context);
    final nav = context.design.navBar;
    // The built-in tab bar's selected colour is `link`; the rail has always drawn its selected tab in the accent text
    // on the accent tint, so it keeps that unless a design file picks another colour.
    final selectedColor = nav.selectedColor == NavBarTokens.builtIn.selectedColor ? p.accentText : nav.selected(p);
    return Container(
      width: width + insets.left,
      decoration: BoxDecoration(color: p.surface, border: Border(right: BorderSide(color: p.border, width: 0.6))),
      child: Column(children: [
        // Under the status bar, the header colour: the tabs' brand headers make its icons light, and the clock sits over
        // the rail (white on white without this). ListDetailPlaceholder does the same for the detail pane.
        Container(height: insets.top, color: p.brandSurface),
        Expanded(
          child: Padding(
            padding: EdgeInsets.only(left: insets.left, top: 12, bottom: insets.bottom + 12),
            child: Column(children: [
              ExcludeSemantics(
                child: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(color: p.accent, borderRadius: BorderRadius.circular(10)),
                  alignment: Alignment.center,
                  child: const RobotMark(size: 26),
                ),
              ),
              const SizedBox(height: 20),
              for (var i = 0; i < tabs.length; i++)
                Semantics(
                  button: true,
                  selected: i == index,
                  label: '${tabs[i].title}, tab ${i + 1} of ${tabs.length}',
                  excludeSemantics: true,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => onSelect(i),
                    child: SizedBox(
                      width: width,
                      height: 72,
                      child: TweenAnimationBuilder<Color?>(
                        tween: ColorTween(end: i == index ? selectedColor : p.textSecondary),
                        duration: Motion.of(context, Motion.press),
                        builder: (context, color, _) => Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                          AnimatedContainer(
                            duration: Motion.of(context, Motion.press),
                            width: 56,
                            height: 32,
                            decoration: BoxDecoration(color: i == index ? p.accentSubtle : Colors.transparent, borderRadius: BorderRadius.circular(16)),
                            child: Icon(tabs[i].icon, size: nav.iconSize, color: color),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            tabs[i].title,
                            style: TextStyle(
                              fontFamily: 'Inter',
                              // The selected label one step bolder than the others (600 and 500 built in).
                              fontWeight: fontWeightOf(i == index ? math.min(nav.labelWeight + 100, 700) : nav.labelWeight),
                              fontSize: nav.labelSize,
                              height: 1.21,
                              color: color,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3),
                          ),
                        ]),
                      ),
                    ),
                  ),
                ),
            ]),
          ),
        ),
      ]),
    );
  }
}

/// White bar, hairline top border, 24 pt Lucide icons (stroke 1.75) and 12 pt medium labels; accent when selected,
/// tertiary otherwise. The selected icon eases its colour over 150 ms. 64 dp tall (Android-sized targets), and the bar's
/// surface runs on under the navigation bar or gesture handle: the app draws edge to edge (main.dart). A design file's
/// `components.nav_bar` sets the height (at least 56 dp), icon and label size, label weight and selected colour.
class PbTabBar extends StatelessWidget {
  const PbTabBar({super.key, required this.tabs, required this.index, required this.onSelect});
  final List<TabSpec> tabs;
  final int index;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final bottom = MediaQuery.viewPaddingOf(context).bottom;
    final nav = context.design.navBar;
    return Container(
      decoration: BoxDecoration(color: p.surface, border: Border(top: BorderSide(color: p.border, width: 0.6))),
      padding: EdgeInsets.only(bottom: bottom),
      // 64 dp plus the navigation-bar inset; each tab centres a 28 dp icon box and the label under it. (The Expo app's
      // 49 pt iOS bar was too short on Android.)
      child: SizedBox(
        height: math.max(nav.height, touchTarget),
        child: Row(children: [
          for (var i = 0; i < tabs.length; i++)
            Expanded(
              child: Semantics(
                button: true,
                selected: i == index,
                label: '${tabs[i].title}, tab ${i + 1} of ${tabs.length}',
                excludeSemantics: true,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onSelect(i),
                  child: TweenAnimationBuilder<Color?>(
                    tween: ColorTween(end: i == index ? nav.selected(p) : p.textTertiary),
                    duration: Motion.of(context, Motion.press),
                    builder: (context, color, _) => Padding(
                      padding: const EdgeInsets.only(bottom: 2),
                      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                        SizedBox(height: 28, child: Center(child: Icon(tabs[i].icon, size: nav.iconSize, color: color))),
                        const SizedBox(height: 3),
                        Text(
                          tabs[i].title,
                          style: TextStyle(fontFamily: 'Inter', fontWeight: fontWeightOf(nav.labelWeight), fontSize: nav.labelSize, height: 1.21, color: color),
                          maxLines: 1,
                          textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3),
                        ),
                      ]),
                    ),
                  ),
                ),
              ),
            ),
        ]),
      ),
    );
  }
}

/// Placeholder for a screen that is still being rebuilt to match the Expo app (replaced screen by screen).
class Stub extends StatelessWidget {
  const Stub(this.title, {super.key, this.rn});
  final String title;

  /// The Expo screen this will be, under `expoPrintbotApp/app/`.
  final String? rn;

  @override
  Widget build(BuildContext context) => PbScreen(title: title, children: [
        EmptyState(icon: LucideIcons.hammer, title: '$title is being rebuilt', message: rn != null ? 'Matching expoPrintbotApp/app/$rn.' : null),
      ]);
}

extension GoBackX on BuildContext {
  /// Back, or to [fallback] when there's nothing to go back to (opened from a link).
  void goBack([String fallback = '/']) => canPop() ? pop() : go(fallback);
}

/// Whether the opening animation has played: the router keeps a cold start on /splash until it has (and the session
/// is known), so the first screen never cuts in mid-animation.
final splashIntroDoneProvider = NotifierProvider<SplashIntroDone, bool>(SplashIntroDone.new);

class SplashIntroDone extends Notifier<bool> {
  @override
  bool build() => false;

  void done() => state = true;
}

/// The opening screen. It starts as Android's launch screen leaves off (the white robot, 106 dp, centred on the brand
/// blue: android res splash_robot) and holds it while Android's launch screen fades out, then the robot hops, a soft ring pulses out behind it and the wordmark rises under
/// it, about a second in all. With reduced motion it is a still frame and the app moves on at once.
class SplashScreen extends ConsumerStatefulWidget {
  const SplashScreen({super.key});

  @override
  ConsumerState<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends ConsumerState<SplashScreen> with SingleTickerProviderStateMixin {
  static const _robot = 106.0;
  /// Space between the robot and the printout under it.
  static const _slotGap = 10.0;
  /// The still opening frame is held while Android 12+ takes its launch screen away over it (MainActivity removes
  /// it at once; older Androids swap the window background): moving sooner could blend two robots.
  static const _hold = Duration(milliseconds: 300);
  Timer? _start;
  late final AnimationController _intro = AnimationController(vsync: this, duration: const Duration(milliseconds: 1550));

  Animation<double> _phase(double begin, double end, [Curve curve = Curves.easeInOutCubic]) =>
      CurvedAnimation(parent: _intro, curve: Interval(begin, end, curve: curve));

  // 1. The robot crouches, hops and lands (squash and stretch).
  late final Animation<double> _hop = TweenSequence<double>([
    TweenSequenceItem(tween: ConstantTween(0.0), weight: 6),
    TweenSequenceItem(tween: Tween(begin: 0.0, end: -30.0).chain(CurveTween(curve: Curves.easeOutCubic)), weight: 14),
    TweenSequenceItem(tween: Tween(begin: -30.0, end: 0.0).chain(CurveTween(curve: Curves.easeInCubic)), weight: 11),
    TweenSequenceItem(tween: ConstantTween(0.0), weight: 69),
  ]).animate(_intro);
  late final Animation<double> _squash = TweenSequence<double>([
    TweenSequenceItem(tween: Tween(begin: 1.0, end: 0.86).chain(CurveTween(curve: Curves.easeOut)), weight: 6),
    TweenSequenceItem(tween: Tween(begin: 0.86, end: 1.08).chain(CurveTween(curve: Curves.easeOut)), weight: 9),
    TweenSequenceItem(tween: Tween(begin: 1.08, end: 1.0).chain(CurveTween(curve: Curves.easeIn)), weight: 16),
    TweenSequenceItem(tween: Tween(begin: 1.0, end: 0.92).chain(CurveTween(curve: Curves.easeOut)), weight: 4),
    TweenSequenceItem(tween: Tween(begin: 0.92, end: 1.0).chain(CurveTween(curve: Curves.easeOutBack)), weight: 9),
    TweenSequenceItem(tween: ConstantTween(1.0), weight: 56),
  ]).animate(_intro);
  // 2. Signal waves from both antennas while it's in the air.
  late final Animation<double> _signal = _phase(0.12, 0.6, Curves.easeOut);
  // 3. A blink after landing.
  late final Animation<double> _eyes = TweenSequence<double>([
    TweenSequenceItem(tween: ConstantTween(1.0), weight: 44),
    TweenSequenceItem(tween: Tween(begin: 1.0, end: 0.08).chain(CurveTween(curve: Curves.easeIn)), weight: 4),
    TweenSequenceItem(tween: Tween(begin: 0.08, end: 1.0).chain(CurveTween(curve: Curves.easeOut)), weight: 6),
    TweenSequenceItem(tween: ConstantTween(1.0), weight: 46),
  ]).animate(_intro);
  // 4. It prints: a sheet feeds out from under it with the wordmark on it, and the pair moves up to stay centred.
  late final Animation<double> _feed = _phase(0.5, 0.92, Curves.easeOutCubic);
  late final Animation<double> _ink = _phase(0.62, 1.0, Curves.easeOut);
  late final Animation<double> _rise = _phase(0.45, 0.95);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (Motion.reduced(context)) {
        _intro.value = 1;
        _finish();
      } else {
        _start = Timer(_hold, () {
          if (mounted) _intro.forward().whenComplete(_finish);
        });
      }
    });
  }

  void _finish() {
    if (mounted) ref.read(splashIntroDoneProvider.notifier).done();
  }

  @override
  void dispose() {
    _start?.cancel();
    _intro.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // The phone's light/dark setting, not the app's: it has to match Android's launch screen (res values-night).
    final dark = MediaQuery.platformBrightnessOf(context) == Brightness.dark;
    final background = dark ? Palette.dark.brandSurface : Palette.light.brandSurface;
    const paperWidth = 168.0, paperHeight = 64.0;
    return AnnotatedRegion(
      value: withNavigationBar(lightStatusBar, darkBottom: true),
      child: Scaffold(
        backgroundColor: background,
        body: Semantics(
          label: 'PrintBot',
          child: AnimatedBuilder(
            animation: _intro,
            builder: (context, _) {
              final squash = _squash.value;
              return Center(
                child: Transform.translate(
                  // The robot and its printout end up centred together.
                  offset: Offset(0, -(paperHeight + _slotGap) / 2 * _rise.value),
                  child: SizedBox(
                    width: 260,
                    height: _robot + 2 * (paperHeight + 40),
                    child: Stack(alignment: Alignment.center, clipBehavior: Clip.none, children: [
                      // The slot it prints from, just under the robot.
                      Positioned(
                        top: (_robot + 2 * (paperHeight + 40)) / 2 + _robot / 2 + _slotGap - 3,
                        child: Opacity(
                          opacity: (_feed.value * 4).clamp(0.0, 1.0) * 0.35,
                          child: Container(
                            width: paperWidth + 16,
                            height: 4,
                            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(2)),
                          ),
                        ),
                      ),
                      // The printout, fed out of the slot: revealed from the top down, like a print in progress.
                      Positioned(
                        top: (_robot + 2 * (paperHeight + 40)) / 2 + _robot / 2 + _slotGap,
                        child: ClipRect(
                          child: Align(
                            alignment: Alignment.topCenter,
                            heightFactor: _feed.value,
                            child: Transform.translate(
                              offset: Offset(0, -paperHeight * (1 - _feed.value)),
                              child: _Printout(width: paperWidth, height: paperHeight, ink: _ink.value, background: background),
                            ),
                          ),
                        ),
                      ),
                      // Signal waves from the antennas.
                      Transform.translate(
                        offset: Offset(0, _hop.value),
                        child: CustomPaint(size: const Size.square(_robot), painter: _SignalPainter(_signal.value)),
                      ),
                      // The robot: squashed and stretched about its feet, so it lands on the spot.
                      Transform.translate(
                        offset: Offset(0, _hop.value),
                        child: Transform(
                          alignment: Alignment.bottomCenter,
                          transform: Matrix4.diagonal3Values(2 - squash, squash, 1),
                          child: RobotMark(size: _robot, eyesOpen: _eyes.value),
                        ),
                      ),
                    ]),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// The sheet the robot prints: white paper with the wordmark inked onto it.
class _Printout extends StatelessWidget {
  const _Printout({required this.width, required this.height, required this.ink, required this.background});
  final double width, height, ink;
  final Color background;

  @override
  Widget build(BuildContext context) => Container(
        width: width,
        height: height,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: const BorderRadius.vertical(bottom: Radius.circular(10)),
          boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.18), blurRadius: 14, offset: const Offset(0, 6))],
        ),
        child: Opacity(
          opacity: ink,
          child: Text(
            'PrintBot',
            style: TextStyle(fontFamily: 'Inter', fontWeight: FontWeight.w700, fontSize: 28, letterSpacing: -0.6, color: background, height: 1.1),
          ),
        ),
      );
}

/// Two arcs pulsing up from each antenna ball (in the robot's own box), fading as they spread.
class _SignalPainter extends CustomPainter {
  const _SignalPainter(this.progress);
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0 || progress >= 1) return;
    final unit = size.width / 800;
    for (final ball in const [Offset(200, 167), Offset(800, 167)]) {
      final centre = Offset((ball.dx - 100) * unit, (ball.dy - 100) * unit);
      for (var i = 0; i < 2; i++) {
        final t = (progress - i * 0.22).clamp(0.0, 1.0);
        if (t <= 0) continue;
        final radius = (67 + 40 + 110 * t) * unit;
        final paint = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.2
          ..strokeCap = StrokeCap.round
          ..color = Colors.white.withValues(alpha: 0.55 * (1 - t));
        canvas.drawArc(Rect.fromCircle(center: centre, radius: radius), -2.6, 2.06, false, paint);
      }
    }
  }

  @override
  bool shouldRepaint(_SignalPainter oldDelegate) => oldDelegate.progress != progress;
}
