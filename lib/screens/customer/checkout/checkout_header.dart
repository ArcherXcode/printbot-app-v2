import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../ui/ui.dart';
import 'common.dart';

/// expoPrintbotApp components/checkout/CheckoutHeader.tsx.

/// The checkout steps, named for the service: Shop → Files / Photos / Document → Options → Review & pay.
List<String> checkoutStepsFor(String? serviceType) {
  // Stationery has nothing to upload: Shop → Items → Review & pay.
  if (serviceType == 'STATIONERY_ITEMS') return const ['Shop', 'Items', 'Review & pay'];
  final second = serviceType == 'PASSPORT_PHOTOS' ? 'Photos' : (serviceType == 'LEGAL_DOCUMENTS' ? 'Document' : 'Files');
  return ['Shop', second, 'Options', 'Review & pay'];
}

/// Maps the 1–4 step number to the service's own list (stationery skips the files step).
int _stepIndex(int step, String? serviceType) => serviceType == 'STATIONERY_ITEMS' ? (step <= 1 ? 1 : step - 1) : step;

/// Nav bar of a checkout step (`CheckoutNavTitle`): on the surface colour with no shadow, so the step tracker below
/// joins it; the shop's name with the service tag (service colour and icon) under it, or [subtitle].
class CheckoutNavBar extends StatelessWidget implements PreferredSizeWidget {
  const CheckoutNavBar({super.key, required this.shopName, this.serviceType, this.subtitle});
  final String shopName;
  final String? serviceType, subtitle;

  @override
  Size get preferredSize => const Size.fromHeight(56);

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final tile = serviceInfo(serviceType);
    final tagged = serviceType != null && subtitle == null;
    final back = Navigator.of(context).canPop();
    return AppBar(
      backgroundColor: p.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      systemOverlayStyle: canvasStatusBar(context),
      automaticallyImplyLeading: false,
      titleSpacing: back ? 0 : 16,
      leading: back
          ? Semantics(
              button: true,
              label: 'Back',
              excludeSemantics: true,
              child: IconButton(onPressed: () => Navigator.of(context).maybePop(), icon: Icon(LucideIcons.arrow_left, size: 24, color: p.link)),
            )
          : null,
      title: NavTitle(title: shopName, subtitle: subtitle ?? tile.label, tone: tagged ? tile.tone : null, icon: tagged ? tile.icon : null),
    );
  }
}

/// A checkout step's frame: the surface nav bar over a canvas screen (scroll, pull to refresh, bottom bar). The first
/// child is usually a [CheckoutStepHeader]; children are 24 pt apart ([PullUp] for less).
class CheckoutScaffold extends StatelessWidget {
  const CheckoutScaffold({super.key, required this.shopName, required this.serviceType, required this.children, this.navSubtitle, this.footer, this.onRefresh});
  final String shopName;
  final String? serviceType, navSubtitle;
  final List<Widget?> children;
  final Widget? footer;
  final Future<void> Function()? onRefresh;

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: context.pb.canvas,
        appBar: CheckoutNavBar(shopName: shopName, serviceType: serviceType, subtitle: navSubtitle),
        body: PbScreen(navBar: NavBarStyle.none, topPadding: 0, gap: 0, onRefresh: onRefresh, footer: footer, children: checkoutChildren(children)),
      );
}

/// The header every checkout step shares (§1.4 "always show where you are"): the step tracker on the nav bar's surface
/// right below it, then an optional heading and one line on the canvas.
class CheckoutStepHeader extends StatelessWidget {
  const CheckoutStepHeader({super.key, required this.step, required this.serviceType, this.title, this.note});

  /// 1 Shop · 2 Files · 3 Options · 4 Review.
  final int step;
  final String? serviceType, title, note;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final band = Container(
      padding: const EdgeInsets.only(top: 6, bottom: 14),
      decoration: BoxDecoration(
        color: p.surface,
        border: context.isDark ? Border(bottom: BorderSide(color: p.border, width: 0.6)) : null,
        boxShadow: context.isDark ? null : const [BoxShadow(color: Color(0x1F121826), offset: Offset(0, 6), blurRadius: 12, spreadRadius: -8)],
      ),
      child: StepTracker(steps: checkoutStepsFor(serviceType), current: _stepIndex(step, serviceType)),
    );
    if (title == null && note == null) return band;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      band,
      const SizedBox(height: 24),
      // RN marginBottom -8: the next child sits 16 pt below.
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (title != null) Semantics(header: true, child: AnimatedSwitcher(duration: Motion.of(context, Motion.press), child: PbText(title!, key: ValueKey(title), variant: TextVariant.title2))),
          if (title != null && note != null) const SizedBox(height: 4),
          if (note != null) AnimatedSwitcher(duration: Motion.of(context, Motion.press), child: PbText(note!, key: ValueKey(note), variant: TextVariant.subhead, tone: TextTone.textSecondary)),
        ]),
      ),
    ]);
  }

  /// The heading's negative bottom margin, for the screen's spacing.
  bool get hasHeading => title != null || note != null;
}

/// The step header followed by the screen's content, spaced like the Expo screen (16 pt under a heading, 24 otherwise).
List<Widget?> withStepHeader(CheckoutStepHeader header, List<Widget?> content) {
  final rest = content.whereType<Widget>().toList();
  if (rest.isEmpty) return [header];
  final first = rest.first;
  final pull = (header.hasHeading ? 8.0 : 0.0) + (first is PullUp ? first.by : 0.0);
  return [header, PullUp(by: pull, child: first is PullUp ? first.child : first), ...rest.skip(1)];
}
