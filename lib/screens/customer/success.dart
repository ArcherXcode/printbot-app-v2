import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/json.dart';
import '../../core/auth/session.dart';
import '../../core/format.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/tokens.dart';
import '../../ui/ui.dart';
import 'orders/order_format.dart' show statusSentence;

/// How far the timeline card overlaps the bottom of the brand panel (§4: 24–32).
const _overlap = 28.0;

/// `GET /orders/:id` as JSON (the kit's OrderTimeline reads it directly).
final _orderProvider = FutureProvider.autoDispose.family<Json, String>(
  (ref, id) async => asJson(await ref.watch(apiClientProvider).get('/orders/${Uri.encodeComponent(id)}')),
  retry: (_, _) => null,
);


/// After payment (expoPrintbotApp app/(private)/(checkout)/success.tsx, §2.1 "success states are cobalt"): a brand
/// panel where a white tick settles in once, what happened and the order ref; "What happens next" — the order's live
/// timeline overlapping the panel and three plain facts; "View order" / "Done" pinned at the bottom. Calm: no confetti,
/// no bounce.
class SuccessScreen extends ConsumerStatefulWidget {
  const SuccessScreen({super.key, required this.orderId});
  final String orderId;

  @override
  ConsumerState<SuccessScreen> createState() => _SuccessScreenState();
}

class _SuccessScreenState extends ConsumerState<SuccessScreen> {
  Timer? _live;
  final _createdAt = DateTime.now().toUtc().toIso8601String();

  @override
  void initState() {
    super.initState();
    // Live while the order moves (every 10 s until it's final).
    _live = Timer.periodic(const Duration(seconds: 10), (_) {
      final status = normalizeStatus(ref.read(_orderProvider(widget.orderId)).value?['status']);
      if (isFinalOrderStatus(status)) {
        _live?.cancel();
        return;
      }
      ref.invalidate(_orderProvider(widget.orderId));
    });
  }

  @override
  void dispose() {
    _live?.cancel();
    super.dispose();
  }

  void _goHome() => context.go('/home');

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final insets = MediaQuery.viewPaddingOf(context);
    final reduced = Motion.reduced(context);
    // The shop name comes from the order, never from the link.
    final order = ref.watch(_orderProvider(widget.orderId)).value;
    final name = asString(asJson(order?['vendor'])['business_legal_name'])?.trim();
    final shop = name == null || name.isEmpty ? 'the shop' : name;
    final ref6 = orderRef(widget.orderId);

    final brand = Container(
      color: p.brandSurface,
      padding: EdgeInsets.fromLTRB(24, insets.top + 36, 24, 32 + _overlap),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Column(children: [
            // One gentle settle-in for the halo, then the tick draws itself.
            TweenAnimationBuilder<double>(
              tween: Tween(begin: reduced ? 1 : 0, end: 1),
              duration: Motion.of(context, const Duration(milliseconds: 420)),
              curve: Curves.easeOutCubic,
              builder: (context, t, child) => Opacity(opacity: t, child: Transform.scale(scale: 0.85 + 0.15 * t, child: child)),
              child: Container(
                width: 112,
                height: 112,
                margin: const EdgeInsets.only(bottom: 20),
                decoration: BoxDecoration(color: p.brandOverlay, shape: BoxShape.circle),
                alignment: Alignment.center,
                child: Container(
                  width: 88,
                  height: 88,
                  decoration: BoxDecoration(color: p.brandOverlay, shape: BoxShape.circle),
                  child: OverflowBox(
                    maxWidth: 112,
                    maxHeight: 112,
                    child: SuccessCheck(size: 64, discColor: p.onBrand, checkColor: p.brandSurface, haloColor: p.onBrand.withValues(alpha: 0.3)),
                  ),
                ),
              ),
            ),
            Semantics(header: true, child: const PbText('Order sent', variant: TextVariant.largeTitle, tone: TextTone.onBrand, align: TextAlign.center)),
            const SizedBox(height: 8),
            AnimatedSwitcher(
              duration: Motion.of(context, Motion.press),
              child: PbText(
                order != null ? statusSentence(order) : '$shop will accept it shortly.',
                key: ValueKey(order?['status']),
                variant: TextVariant.callout,
                tone: TextTone.onBrandSecondary,
                align: TextAlign.center,
              ),
            ),
            const SizedBox(height: 16),
            Wrap(alignment: WrapAlignment.center, crossAxisAlignment: WrapCrossAlignment.center, spacing: 10, runSpacing: 10, children: [
              Semantics(
                container: true,
                label: 'Order $ref6',
                excludeSemantics: true,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  decoration: BoxDecoration(color: p.brandOverlay, borderRadius: BorderRadius.circular(999)),
                  child: PbText(ref6, variant: TextVariant.monoStrong, tone: TextTone.onBrand),
                ),
              ),
              PbText(shop, variant: TextVariant.footnoteStrong, tone: TextTone.onBrandSecondary, maxLines: 2),
            ]),
          ]),
        ),
      ),
    );

    final next = Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          StaggeredIn(index: 2, child: OrderTimeline(order: order ?? {'status': 'PAID', 'created_at': _createdAt})),
          // "What happens next" (a design file may hide it: `sections.success.what_happens_next`).
          if (context.shows(DesignSection.successWhatHappensNext)) ...[
            const SizedBox(height: 24),
            StaggeredIn(
              index: 4,
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: Semantics(header: true, child: const PbText('What happens next', variant: TextVariant.calloutStrong))),
                const SizedBox(height: 10),
                Padding(
                  padding: context.gutter,
                  child: Container(
                    padding: const EdgeInsets.all(16),
                    decoration: Depth.raised(context),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced(const [
                      _Fact(icon: LucideIcons.bell_ring, title: 'We keep you posted', detail: 'You get a notification when the shop accepts, prints and finishes your order.'),
                      _Fact(icon: LucideIcons.ticket, title: 'Collect with your pickup code', detail: "It appears in your order when it's ready. Show it at the counter."),
                      _Fact(icon: LucideIcons.rotate_ccw, title: "Covered if it can't be printed", detail: "If the shop can't print it in time, you get a full refund."),
                    ], 16)),
                  ),
                ),
              ]),
            ),
          ],
        ]),
      ),
    );

    return PopScope(
      // The checkout steps underneath are for a draft that no longer exists.
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _goHome();
      },
      child: AnnotatedRegion(
        value: brandStatusBar(context),
        child: Scaffold(
          backgroundColor: p.canvas,
          body: Stack(children: [
            Column(children: [
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.only(bottom: 24),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    brand,
                    Transform.translate(offset: const Offset(0, -_overlap), child: next),
                  ]),
                ),
              ),
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(16, 12, 16, (insets.bottom > 16 ? insets.bottom : 16) + 8),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      PbButton(label: 'View order', size: ButtonSize.lg, fullWidth: true, onPressed: () => context.go('/home/orders/${widget.orderId}')),
                      const SizedBox(height: 10),
                      PbButton(label: 'Done', size: ButtonSize.lg, variant: ButtonVariant.secondary, fullWidth: true, onPressed: _goHome),
                    ]),
                  ),
                ),
              ),
            ]),
            // Keeps the status bar area on brand when the content scrolls under it.
            Positioned(top: 0, left: 0, right: 0, height: insets.top, child: IgnorePointer(child: ColoredBox(color: p.brandSurface))),
          ]),
        ),
      ),
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact({required this.icon, required this.title, required this.detail});
  final IconData icon;
  final String title, detail;

  @override
  Widget build(BuildContext context) => Semantics(
        container: true,
        label: '$title. $detail',
        excludeSemantics: true,
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          IconTile(icon, tone: TileTone.brand, size: 36, iconSize: 18),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              PbText(title, variant: TextVariant.subheadStrong),
              PbText(detail, variant: TextVariant.footnote, tone: TextTone.textSecondary),
            ]),
          ),
        ]),
      );
}
