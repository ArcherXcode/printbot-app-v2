import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:go_router/go_router.dart';

import '../core/theme/app_theme.dart';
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
/// tertiary otherwise. The selected icon eases its colour over 150 ms.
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
      // React Navigation's default bottom tabs (the Expo app's): 49 pt plus the gesture-bar inset; each tab has 5 pt
      // padding, a 28 pt icon box and the label right under it.
      child: SizedBox(
        height: 49,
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
                      padding: const EdgeInsets.only(top: 5),
                      child: Column(children: [
                        SizedBox(height: 28, child: Center(child: Icon(tabs[i].icon, size: 24, color: color))),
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

/// Launch screen while the session restores: the logo on brand (the native splash's look).
class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key});

  @override
  Widget build(BuildContext context) => AnnotatedRegion(
        value: lightStatusBar,
        child: Scaffold(backgroundColor: context.pb.brandSurface, body: const Center(child: BrandMark(size: 88, onBrand: true))),
      );
}
