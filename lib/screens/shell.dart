import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show DisplayFeature;

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/api/json.dart';
import '../core/auth/jwt.dart';
import '../core/auth/session.dart';
import '../core/theme/app_theme.dart';
import '../core/theme/tokens.dart';
import '../ui/ui.dart';

class TabSpec {
  const TabSpec(this.title, this.icon, [this.group]);
  final String title;
  final IconData icon;

  /// The sidebar group it starts (the voltrack sidebar's uppercase labels); null continues the group above.
  final String? group;
}

/// Tab bars per role (expoPrintbotApp app/(private)/(tabs)/_layout.tsx): Customer — Shop, Orders, Payments, Settings
/// · Shop owner — Orders, Earnings, Settings · Admin — Overview, Shops, Orders, Money, More. The groups are the web app's sidebar groups.
const customerTabs = [
  TabSpec('Shop', LucideIcons.store, 'Printing'),
  TabSpec('Orders', LucideIcons.package),
  TabSpec('Payments', LucideIcons.credit_card, 'Account'),
  TabSpec('Settings', LucideIcons.settings),
];
const vendorTabs = [TabSpec('Orders', LucideIcons.inbox, 'Counter'), TabSpec('Earnings', LucideIcons.chart_column, 'Money'), TabSpec('Settings', LucideIcons.settings, 'Shop')];
const adminTabs = [
  TabSpec('Overview', LucideIcons.layout_dashboard, 'Monitor'),
  TabSpec('Shops', LucideIcons.store, 'Operations'),
  TabSpec('Orders', LucideIcons.receipt_text),
  TabSpec('Money', LucideIcons.indian_rupee, 'Money'),
  TabSpec('More', LucideIcons.ellipsis, 'Tools'),
];

/// The role's tab shell: the screens of each tab keep their state. Phones get the bottom tab bar; tablets, foldables
/// opened up and phones in wide landscape get the voltrack navigation at the side (lib/ui/adaptive.dart): the icon rail
/// on medium windows, the full sidebar on expanded ones.
class TabShell extends ConsumerWidget {
  const TabShell({super.key, required this.shell, required this.tabs});
  final StatefulNavigationShell shell;
  final List<TabSpec> tabs;

  void _select(int index) {
    Haptics.select();
    shell.goBranch(index, initialLocation: index == shell.currentIndex);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final window = windowSizeOf(context);
    if (window == WindowSize.compact) {
      // The keyboard covers the bar, as it does the pages.
      final keyboard = MediaQuery.viewInsetsOf(context).bottom;
      final bar = PbTabBar.heightOf(context);
      final path = shell.shellRouteContext.routerState.uri;
      // Only the tabs' own pages (/orders) have the bar, not the ones opened from them (/orders/:id): those have Back.
      final subPage = path.pathSegments.length > 1;
      final inset = math.max(0.0, bar - keyboard);
      // Pages run on under the floating bar (their last row clears it: TabBarInset). A screen reader gets them above it.
      final under = !MediaQuery.accessibleNavigationOf(context);
      return Scaffold(
        body: HideOnScroll(
          enabled: HideBarsSettings.tabBarOf(context),
          showFor: path.path,
          // The Scaffold has already made room for the keyboard: a page that made it again would end half way up.
          child: MediaQuery(
            data: MediaQuery.of(context).removePadding(removeBottom: true).removeViewInsets(removeBottom: true),
            child: Padding(
              padding: EdgeInsets.only(bottom: under || subPage ? 0 : inset),
              child: TabBarInset(height: under ? inset : 0, child: HingeSafe(child: shell)),
            ),
          ),
          builder: (context, hidden, page) => Stack(clipBehavior: Clip.none, children: [
            Positioned.fill(child: page),
            Positioned(
              left: 0,
              right: 0,
              bottom: -keyboard,
              child: TweenAnimationBuilder<double>(
                tween: Tween(end: subPage ? 1 : 0),
                duration: Motion.of(context, const Duration(milliseconds: 220)),
                curve: Curves.easeOutCubic,
                builder: (_, away, child) => AnimatedBuilder(
                  animation: hidden,
                  builder: (_, child) {
                    final gone = math.max(away, hidden.value);
                    return IgnorePointer(
                      ignoring: subPage || gone > 0.5,
                      child: Transform.translate(
                        // Its shadow goes too.
                        offset: Offset(0, (bar + 16) * gone),
                        child: child,
                      ),
                    );
                  },
                  child: child,
                ),
                child: ExcludeFocus(
                  excluding: subPage,
                  child: ExcludeSemantics(excluding: subPage, child: PbTabBar(tabs: tabs, index: shell.currentIndex, onSelect: _select)),
                ),
              ),
            ),
          ]),
        ),
      );
    }
    final session = ref.watch(sessionProvider);
    final size = MediaQuery.sizeOf(context);
    final expanded = window == WindowSize.expanded;
    final sideWidth = (expanded ? PbSidebar.width : PbNavRail.width) + MediaQuery.viewPaddingOf(context).left;
    // The account is the last tab (Settings, or More for admins).
    void openAccount() => _select(tabs.length - 1);
    return Scaffold(
      body: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (expanded)
          PbSidebar(tabs: tabs, index: shell.currentIndex, onSelect: _select, session: session, onAccount: openAccount)
        else
          PbNavRail(tabs: tabs, index: shell.currentIndex, onSelect: _select, session: session, onAccount: openAccount),
        // The side navigation takes the left inset (a landscape camera cut-out); the screens lay out in what is left.
        Expanded(
          child: MediaQuery(
            data: MediaQuery.of(context).removeViewInsets(removeBottom: true).copyWith(
              size: Size(size.width - sideWidth, size.height),
              padding: MediaQuery.paddingOf(context).copyWith(left: 0),
              viewPadding: MediaQuery.viewPaddingOf(context).copyWith(left: 0),
              displayFeatures: [
                for (final f in MediaQuery.displayFeaturesOf(context)) DisplayFeature(bounds: f.bounds.shift(Offset(-sideWidth, 0)), type: f.type, state: f.state),
              ],
            ),
            child: HingeSafe(child: shell),
          ),
        ),
      ]),
    );
  }
}

/// Who is signed in, as the sidebar's user card shows it: initials, name, role ("Customer", "Shop owner", "PrintBot
/// team").
({String name, String role, String? workspace}) _who(SessionState session) {
  final user = session.user;
  final first = asString(user['first_name']) ?? '';
  final last = asString(user['last_name']) ?? '';
  final name = '$first $last'.trim().isEmpty ? (asString(user['username']) ?? 'PrintBot') : '$first $last'.trim();
  return switch (session.role) {
    Role.vendor => (name: name, role: 'Shop owner', workspace: asString(session.vendor['business_legal_name'])),
    Role.admin => (name: name, role: 'PrintBot team', workspace: 'PrintBot'),
    _ => (name: name, role: 'Customer', workspace: null),
  };
}

/// One tab in the side navigation: a filled brand pill when it is the current one (the voltrack sidebar).
class _NavItem extends StatelessWidget {
  const _NavItem({required this.tab, required this.selected, required this.label, required this.onTap, required this.child});
  final TabSpec tab;
  final bool selected;
  final String label;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        selected: selected,
        label: label,
        excludeSemantics: true,
        child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: onTap, child: child),
      );
}

/// The user card at the foot of the side navigation (voltrack: 32 dp avatar in the brand fill, name, role, the up-down
/// chevrons): opens the account. In the rail only the avatar shows.
class _UserCard extends StatelessWidget {
  const _UserCard({required this.session, required this.onTap, this.compact = false});
  final SessionState session;
  final VoidCallback onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final who = _who(session);
    final avatar = Avatar(name: who.name, size: 32, tone: AvatarTone.brand);
    return Pressable(
      semanticLabel: '${who.name}, ${who.role}. Your account',
      excludeChildSemantics: true,
      onPressed: onTap,
      builder: (context, pressed) => Container(
        constraints: const BoxConstraints(minHeight: touchTarget),
        padding: EdgeInsets.symmetric(horizontal: compact ? 0 : 8, vertical: 6),
        decoration: BoxDecoration(color: pressed ? p.surfaceSunken : null, borderRadius: BorderRadius.circular(context.radii.control)),
        child: compact
            ? Center(child: avatar)
            : Row(children: [
                avatar,
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                    PbText(who.name, variant: TextVariant.subheadStrong, maxLines: 1, maxScale: 1.3),
                    PbText(who.role, variant: TextVariant.caption, tone: TextTone.textTertiary, weight: FontWeight.w400, maxLines: 1, maxScale: 1.3),
                  ]),
                ),
                Icon(LucideIcons.chevrons_up_down, size: 16, color: p.textTertiary),
              ]),
      ),
    );
  }
}

/// The voltrack sidebar for expanded windows (reactPrintbotDashboard docs/design-system.md §0.2): 240 dp on the surface
/// with a 1 px border at its right; the logo row (56 dp, robot tile and "PrintBot", a border under it), the workspace
/// (the shop, or PrintBot's admin console), the tabs in their groups (uppercase 11 dp labels; 48 dp rows, the current
/// one a filled brand pill with a white icon and label) and the user card at the foot.
class PbSidebar extends StatelessWidget {
  const PbSidebar({super.key, required this.tabs, required this.index, required this.onSelect, required this.session, required this.onAccount});
  final List<TabSpec> tabs;
  final int index;
  final ValueChanged<int> onSelect;
  final SessionState session;
  final VoidCallback onAccount;

  static const double width = Layout.sidebarWidth;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final insets = MediaQuery.viewPaddingOf(context);
    final who = _who(session);
    final textScaler = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3);
    return _RailSurface(
      width: width + insets.left,
      bottomInset: insets.bottom,
      child: MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: textScaler),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          // Logo row: the page header's blue, as tall as it and behind the status bar too, so the two are one band.
          Container(
            height: insets.top + Layout.headerTop + Layout.headerHeight,
            padding: EdgeInsets.only(left: insets.left + 12, right: 12, top: insets.top + Layout.headerTop, bottom: Layout.headerBottom),
            color: p.brandSurface,
            child: Semantics(
              header: true,
              label: 'PrintBot',
              excludeSemantics: true,
              child: Row(children: [
                const BrandMark(size: 32, onBrand: true),
                const SizedBox(width: 10),
                PbText('PrintBot', variant: TextVariant.title3, tone: TextTone.onBrand, weight: FontWeight.w700, maxLines: 1),
              ]),
            ),
          ),
          if (who.workspace != null)
            Container(
              padding: EdgeInsets.fromLTRB(insets.left + 12, 12, 12, 12),
              decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.border))),
              child: Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(borderRadius: BorderRadius.circular(context.radii.control), border: Border.all(color: p.borderStrong)),
                child: Row(children: [
                  Container(
                    width: 32,
                    height: 32,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(color: p.accentSubtle, borderRadius: BorderRadius.circular(6)),
                    child: PbText(initialsOf(who.workspace), variant: TextVariant.captionStrong, tone: TextTone.accentText, maxScale: 1),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                      PbText(who.workspace!, variant: TextVariant.subheadStrong, weight: FontWeight.w600, maxLines: 1),
                      PbText(session.role == Role.admin ? 'Admin console' : 'Shop', variant: TextVariant.caption, tone: TextTone.textTertiary, weight: FontWeight.w400, maxLines: 1),
                    ]),
                  ),
                ]),
              ),
            ),
          Expanded(
            child: ListView(padding: EdgeInsets.fromLTRB(insets.left + 12, 12, 12, 12), children: [
              for (var i = 0; i < tabs.length; i++) ...[
                if (tabs[i].group != null)
                  Padding(
                    padding: EdgeInsets.fromLTRB(12, i == 0 ? 0 : 12, 12, 6),
                    child: ExcludeSemantics(
                      child: Text(
                        tabs[i].group!.toUpperCase(),
                        style: PbText.styleOf(context, TextVariant.caption, color: p.textTertiary).copyWith(fontSize: 11, height: 16 / 11, fontWeight: FontWeight.w600, letterSpacing: 0.66),
                      ),
                    ),
                  ),
                _NavItem(
                  tab: tabs[i],
                  selected: i == index,
                  label: '${tabs[i].title}, tab ${i + 1} of ${tabs.length}',
                  onTap: () => onSelect(i),
                  child: AnimatedContainer(
                    duration: Motion.of(context, Motion.press),
                    constraints: const BoxConstraints(minHeight: Layout.navRow),
                    margin: const EdgeInsets.only(bottom: 2),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(color: i == index ? p.accent : Colors.transparent, borderRadius: BorderRadius.circular(context.radii.control)),
                    child: Row(children: [
                      Icon(tabs[i].icon, size: 20, color: i == index ? p.onAccent : p.textSecondary),
                      const SizedBox(width: 12),
                      Expanded(
                        child: PbText(tabs[i].title, variant: TextVariant.subheadStrong, color: i == index ? p.onAccent : p.text, weight: i == index ? FontWeight.w600 : FontWeight.w500, maxLines: 1),
                      ),
                    ]),
                  ),
                ),
              ],
            ]),
          ),
          Container(
            padding: EdgeInsets.fromLTRB(insets.left + 12, 12, 12, 12),
            decoration: BoxDecoration(border: Border(top: BorderSide(color: p.border))),
            child: _UserCard(session: session, onTap: onAccount),
          ),
        ]),
      ),
    );
  }
}

/// The icon rail for medium windows (the voltrack rail with each tab's label kept under its icon for touch): the robot
/// tile in a row as tall as the page header, then each tab as its icon in a 56 × 32 pill — the filled brand pill with a
/// white icon when current — and the label under it; the user's avatar at the foot opens the account. A design file's
/// `components.nav_bar` sets the icon size and the label size and weight.
class PbNavRail extends StatelessWidget {
  const PbNavRail({super.key, required this.tabs, required this.index, required this.onSelect, this.session, this.onAccount});
  final List<TabSpec> tabs;
  final int index;
  final ValueChanged<int> onSelect;
  final SessionState? session;
  final VoidCallback? onAccount;

  static const double width = Layout.railWidth;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final insets = MediaQuery.viewPaddingOf(context);
    final nav = context.design.navBar;
    return _RailSurface(
      width: width + insets.left,
      bottomInset: insets.bottom,
      child: Column(children: [
        Container(
          width: double.infinity,
          height: insets.top + Layout.headerTop + Layout.headerHeight,
          padding: EdgeInsets.only(left: insets.left, top: insets.top + Layout.headerTop, bottom: Layout.headerBottom),
          alignment: Alignment.center,
          color: p.brandSurface,
          child: const BrandMark(size: 32, onBrand: true),
        ),
        Expanded(child: Padding(padding: EdgeInsets.only(left: insets.left), child: Column(children: [
        const SizedBox(height: 8),
        for (var i = 0; i < tabs.length; i++) ...[
          if (i > 0 && tabs[i].group != null) Container(width: 32, height: 1, margin: const EdgeInsets.symmetric(vertical: 4), color: p.border),
          _NavItem(
            tab: tabs[i],
            selected: i == index,
            label: '${tabs[i].title}, tab ${i + 1} of ${tabs.length}',
            onTap: () => onSelect(i),
            child: SizedBox(
              width: width,
              height: 68,
              child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                AnimatedContainer(
                  duration: Motion.of(context, Motion.press),
                  width: 56,
                  height: 32,
                  decoration: BoxDecoration(color: i == index ? p.accent : Colors.transparent, borderRadius: BorderRadius.circular(16)),
                  child: Icon(tabs[i].icon, size: nav.iconSize - 2, color: i == index ? p.onAccent : p.textSecondary),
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
                    color: i == index ? nav.selected(p) : p.textSecondary,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3),
                ),
              ]),
            ),
          ),
        ],
        const Spacer(),
        if (session != null && onAccount != null)
          Container(
            width: width,
            padding: const EdgeInsets.symmetric(vertical: 8),
            decoration: BoxDecoration(border: Border(top: BorderSide(color: p.border))),
            child: _UserCard(session: session!, onTap: onAccount!, compact: true),
          ),
        ]))),
      ]),
    );
  }
}

/// The side navigation's surface with a 1 px line at its right. The line is painted under the content (a [Container]
/// would inset the content by it), so the blue header row covers it and joins the page header without a seam.
class _RailSurface extends StatelessWidget {
  const _RailSurface({required this.width, required this.bottomInset, required this.child});
  final double width, bottomInset;
  final Widget child;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: width,
        child: DecoratedBox(
          decoration: BoxDecoration(color: context.pb.surface, border: Border(right: BorderSide(color: context.pb.border))),
          child: Padding(padding: EdgeInsets.only(bottom: bottomInset), child: child),
        ),
      );
}

/// The bottom tab bar on phones: a floating capsule over the page's own background, each tab its Lucide icon with the
/// label under it. A soft brand pill sits behind the current tab and slides to the next one. Pages show at full strength
/// right up to the bar and fade only behind it, towards the gesture handle. A design file's `components.nav_bar` sets the height (at least 56 dp), icon and
/// label size, label weight and selected colour.
class PbTabBar extends StatelessWidget {
  const PbTabBar({super.key, required this.tabs, required this.index, required this.onSelect});
  final List<TabSpec> tabs;
  final int index;
  final ValueChanged<int> onSelect;

  static const _inset = 5.0, _above = 2.0;

  /// From the bar's top to the bottom of the screen.
  static double heightOf(BuildContext context) => _above + math.max(context.design.navBar.height, touchTarget) + math.max(MediaQuery.viewPaddingOf(context).bottom, 12);

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final bottom = MediaQuery.viewPaddingOf(context).bottom;
    final nav = context.design.navBar;
    final height = math.max(nav.height, touchTarget);
    final radius = BorderRadius.circular(height / 2);
    final slide = Motion.of(context, const Duration(milliseconds: 280));
    return Stack(children: [
      Positioned.fill(
        child: IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, stops: const [0.4, 0.85], colors: [p.canvas.withValues(alpha: 0), p.canvas]),
            ),
          ),
        ),
      ),
      Padding(
        padding: EdgeInsets.fromLTRB(12, _above, 12, math.max(bottom, 12)),
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: context.isDark ? p.surfaceSunken : p.surface,
                borderRadius: radius,
                border: Border.all(color: context.isDark ? p.borderStrong : p.border),
                boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: context.isDark ? 0.4 : 0.10), blurRadius: 20, offset: const Offset(0, 6))],
              ),
              child: SizedBox(
                height: height,
                child: Padding(
                  padding: const EdgeInsets.all(_inset),
                  child: Stack(children: [
                    AnimatedAlign(
                      duration: slide,
                      curve: Curves.easeOutCubic,
                      alignment: AlignmentDirectional(tabs.length < 2 ? 0 : -1 + 2 * index / (tabs.length - 1), 0),
                      child: FractionallySizedBox(
                        widthFactor: 1 / tabs.length,
                        heightFactor: 1,
                        child: DecoratedBox(decoration: BoxDecoration(color: context.isDark ? p.accent : p.accentSubtle, borderRadius: radius)),
                      ),
                    ),
                    Row(children: [
                      for (var i = 0; i < tabs.length; i++) Expanded(child: _tab(context, i, context.isDark ? p.onAccent : nav.selected(p), slide)),
                    ]),
                  ]),
                ),
              ),
            ),
          ),
        ),
      ),
    ]);
  }

  Widget _tab(BuildContext context, int i, Color selectedColor, Duration duration) {
    final nav = context.design.navBar;
    final selected = i == index;
    return Semantics(
      button: true,
      selected: selected,
      label: '${tabs[i].title}, tab ${i + 1} of ${tabs.length}',
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => onSelect(i),
        child: TweenAnimationBuilder<Color?>(
          duration: duration,
          tween: ColorTween(end: selected ? selectedColor : context.pb.textSecondary),
          builder: (context, color, _) => Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(tabs[i].icon, size: nav.iconSize - 2, color: color),
            const SizedBox(height: 3),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 7),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  tabs[i].title,
                  style: TextStyle(
                    fontFamily: 'Inter',
                    fontWeight: fontWeightOf(selected ? math.min(nav.labelWeight + 100, 700) : nav.labelWeight),
                    fontSize: nav.labelSize,
                    height: 1.21,
                    color: color,
                  ),
                  maxLines: 1,
                  textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3),
                ),
              ),
            ),
          ]),
        ),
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
                        child: CustomPaint(size: const Size.square(_robot), painter: SignalPainter(_signal.value)),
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
class SignalPainter extends CustomPainter {
  const SignalPainter(this.progress);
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
  bool shouldRepaint(SignalPainter oldDelegate) => oldDelegate.progress != progress;
}
