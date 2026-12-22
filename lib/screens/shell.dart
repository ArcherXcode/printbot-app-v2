import 'dart:async';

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

/// The role's tab shell: the screens of each tab keep their state; the bar is the Android JS tab bar of the Expo app.
class TabShell extends StatelessWidget {
  const TabShell({super.key, required this.shell, required this.tabs});
  final StatefulNavigationShell shell;
  final List<TabSpec> tabs;

  @override
  Widget build(BuildContext context) => Scaffold(
        body: shell,
        bottomNavigationBar: PbTabBar(
          tabs: tabs,
          index: shell.currentIndex,
          onSelect: (index) {
            Haptics.select();
            shell.goBranch(index, initialLocation: index == shell.currentIndex);
          },
        ),
      );
}

/// White bar, hairline top border, 24 pt Lucide icons (stroke 1.75) and 12 pt medium labels; accent when selected,
/// tertiary otherwise. The selected icon eases its colour over 150 ms. 64 dp tall (Android-sized targets), and the bar's
/// surface runs on under the navigation bar or gesture handle: the app draws edge to edge (main.dart).
class PbTabBar extends StatelessWidget {
  const PbTabBar({super.key, required this.tabs, required this.index, required this.onSelect});
  final List<TabSpec> tabs;
  final int index;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final bottom = MediaQuery.viewPaddingOf(context).bottom;
    return Container(
      decoration: BoxDecoration(color: p.surface, border: Border(top: BorderSide(color: p.border, width: 0.6))),
      padding: EdgeInsets.only(bottom: bottom),
      // 64 dp plus the navigation-bar inset; each tab centres a 28 dp icon box and the label under it. (The Expo app's
      // 49 pt iOS bar was too short on Android.)
      child: SizedBox(
        height: 64,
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
                    tween: ColorTween(end: i == index ? p.accent : p.textTertiary),
                    duration: Motion.of(context, Motion.press),
                    builder: (context, color, _) => Padding(
                      padding: const EdgeInsets.only(bottom: 2),
                      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                        SizedBox(height: 28, child: Center(child: Icon(tabs[i].icon, size: 24, color: color))),
                        const SizedBox(height: 3),
                        Text(
                          tabs[i].title,
                          style: TextStyle(fontFamily: 'Inter', fontWeight: FontWeight.w500, fontSize: 12, height: 1.21, color: color),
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
  /// The still opening frame is held while Android 12+ fades its launch screen out over it: moving sooner would blend
  /// two robots of different sizes into a ghost.
  static const _hold = Duration(milliseconds: 350);
  Timer? _start;
  late final AnimationController _intro = AnimationController(vsync: this, duration: const Duration(milliseconds: 1150));

  // Robot: a hop (up and a little bigger, a small settle), then it moves up to make room for the wordmark.
  late final Animation<double> _scale = TweenSequence<double>([
    TweenSequenceItem(tween: Tween(begin: 1.0, end: 1.1).chain(CurveTween(curve: Curves.easeOutCubic)), weight: 26),
    TweenSequenceItem(tween: Tween(begin: 1.1, end: 0.97).chain(CurveTween(curve: Curves.easeInOutCubic)), weight: 18),
    TweenSequenceItem(tween: Tween(begin: 0.97, end: 1.0).chain(CurveTween(curve: Curves.easeOutCubic)), weight: 16),
    TweenSequenceItem(tween: ConstantTween(1.0), weight: 40),
  ]).animate(_intro);
  late final Animation<double> _lift = CurvedAnimation(parent: _intro, curve: const Interval(0.3, 0.8, curve: Curves.easeInOutCubic));
  late final Animation<double> _ring = CurvedAnimation(parent: _intro, curve: const Interval(0.12, 0.85, curve: Curves.easeOutCubic));
  late final Animation<double> _word = CurvedAnimation(parent: _intro, curve: const Interval(0.45, 1.0, curve: Curves.easeOutCubic));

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
    return AnnotatedRegion(
      value: withNavigationBar(lightStatusBar, darkBottom: true),
      child: Scaffold(
        backgroundColor: background,
        body: Semantics(
          label: 'PrintBot',
          child: AnimatedBuilder(
            animation: _intro,
            builder: (context, _) => Center(
              child: SizedBox(
                width: 320,
                height: 320,
                child: Stack(alignment: Alignment.center, clipBehavior: Clip.none, children: [
                  // A soft ring pulses out from behind the robot and fades.
                  Opacity(
                    opacity: (1 - _ring.value) * 0.28,
                    child: Container(
                      width: _robot + _ring.value * 170,
                      height: _robot + _ring.value * 170,
                      decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 2)),
                    ),
                  ),
                  Transform.translate(
                    offset: Offset(0, -26 * _lift.value),
                    child: Transform.scale(scale: _scale.value, child: const RobotMark(size: _robot)),
                  ),
                  Transform.translate(
                    offset: Offset(0, _robot / 2 + 30 + 14 * (1 - _word.value)),
                    child: Opacity(
                      opacity: _word.value,
                      child: const Text(
                        'PrintBot',
                        style: TextStyle(fontFamily: 'Inter', fontWeight: FontWeight.w700, fontSize: 30, letterSpacing: -0.6, color: Colors.white, height: 1.1),
                      ),
                    ),
                  ),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
