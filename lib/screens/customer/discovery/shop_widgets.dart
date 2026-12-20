import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../features/discovery/discovery_data.dart';
import '../../../ui/ui.dart';
import '../../../core/format.dart';

class ShopFact {
  const ShopFact({required this.key, required this.value, required this.label, this.star = false});
  final String key, value, label;
  final bool star;
}

/// Shop step summary card (expoPrintbotApp components/checkout/ShopSummary.tsx): initials avatar, name, address, open
/// pill and hours, a strip of at-a-glance facts (rating, distance, ready time, queue) and Call / Directions.
class ShopSummary extends StatelessWidget {
  const ShopSummary({
    super.key,
    required this.name,
    this.address,
    required this.isOpen,
    required this.statusLabel,
    this.hoursLine,
    required this.facts,
    required this.factsLabel,
    this.onCall,
    this.onDirections,
  });

  final String name;
  final String? address;
  final bool isOpen;

  /// "Open" / "Closed" pill text.
  final String statusLabel;

  /// "8:00 am – 10:30 pm" or "Opens 9:00 am".
  final String? hoursLine;
  final List<ShopFact> facts;
  final String factsLabel;
  final VoidCallback? onCall, onDirections;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    return PbCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Avatar(name: name, size: 56),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Semantics(header: true, child: PbText(name, variant: TextVariant.title2, maxLines: 3)),
              if (address != null && address!.isNotEmpty) ...[
                const SizedBox(height: 4),
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Padding(padding: const EdgeInsets.only(top: 3), child: Icon(LucideIcons.map_pin, size: 14, color: p.textTertiary)),
                  const SizedBox(width: 4),
                  Flexible(child: PbText(address!, variant: TextVariant.subhead, tone: TextTone.textSecondary, maxLines: 3)),
                ]),
              ],
            ]),
          ),
        ]),
        Semantics(
          container: true,
          label: [statusLabel, hoursLine].whereType<String>().join(', '),
          excludeSemantics: true,
          child: Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 8, runSpacing: 8, children: [
            Pill(label: statusLabel, tone: isOpen ? StatusTone.success : StatusTone.neutral),
            if (hoursLine != null) PbText(hoursLine!, variant: TextVariant.subhead, tone: TextTone.textSecondary, tabular: true),
          ]),
        ),
        if (facts.isNotEmpty)
          Semantics(
            container: true,
            label: factsLabel,
            excludeSemantics: true,
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 12),
              decoration: BoxDecoration(color: p.surfaceSunken, borderRadius: BorderRadius.circular(Radii.tile)),
              child: IntrinsicHeight(
                child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  for (var i = 0; i < facts.length; i++) ...[
                    if (i > 0) Container(width: 0.6, margin: const EdgeInsets.symmetric(vertical: 2), color: p.border),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Column(children: [
                          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                            if (facts[i].star) ...[Icon(Icons.star_rounded, size: 15, color: p.warning), const SizedBox(width: 4)],
                            Flexible(child: PbText(facts[i].value, variant: TextVariant.headline, tabular: true, maxLines: 1, maxScale: 1.4)),
                          ]),
                          const SizedBox(height: 2),
                          PbText(facts[i].label, variant: TextVariant.caption, tone: TextTone.textSecondary, align: TextAlign.center, maxLines: 2, maxScale: 1.4),
                        ]),
                      ),
                    ),
                  ],
                ]),
              ),
            ),
          ),
        Row(children: [
          Expanded(child: PbButton(label: 'Call', icon: LucideIcons.phone, variant: ButtonVariant.tinted, fullWidth: true, semanticLabel: 'Call the shop', onPressed: onCall)),
          const SizedBox(width: 10),
          Expanded(child: PbButton(label: 'Directions', icon: LucideIcons.navigation, variant: ButtonVariant.tinted, fullWidth: true, onPressed: onDirections)),
        ]),
      ], 16)),
    );
  }
}

/// Loading state shaped like the summary card and the service grid (no spinners for content).
class ShopSummarySkeleton extends StatelessWidget {
  const ShopSummarySkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    Widget tile(double title, double line) => Expanded(
          child: Container(
            height: 176,
            padding: const EdgeInsets.all(14),
            decoration: Depth.raised(context),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Skeleton(width: 44, height: 44, radius: Radii.tile),
              const SizedBox(height: 12),
              Skeleton(widthFactor: title, height: 16, radius: 7),
              const SizedBox(height: 12),
              Skeleton(widthFactor: line, height: 12, radius: 6),
            ]),
          ),
        );
    return Semantics(
      label: 'Loading the shop',
      container: true,
      excludeSemantics: true,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
        PbCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
            const Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Skeleton(width: 56, height: 56, radius: 28),
              SizedBox(width: 14),
              Expanded(
                child: Padding(
                  padding: EdgeInsets.only(top: 6),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Skeleton(widthFactor: 0.7, height: 20, radius: 8),
                    SizedBox(height: 10),
                    Skeleton(widthFactor: 0.9, height: 13, radius: 6),
                  ]),
                ),
              ),
            ]),
            const Align(alignment: Alignment.centerLeft, child: Skeleton(width: 150, height: 22, radius: 11)),
            const Skeleton(height: 60, radius: Radii.tile),
            const Row(children: [
              Expanded(child: Skeleton(height: 44, radius: Radii.control)),
              SizedBox(width: 10),
              Expanded(child: Skeleton(height: 44, radius: Radii.control)),
            ]),
          ], 16)),
        ),
        const Padding(padding: EdgeInsets.symmetric(horizontal: 20), child: Align(alignment: Alignment.centerLeft, child: Skeleton(width: 220, height: 20, radius: 8))),
        Padding(
          padding: gutter,
          child: Column(children: spaced([
            Row(children: [tile(0.6, 0.85), const SizedBox(width: 12), tile(0.55, 0.8)]),
            Row(children: [tile(0.6, 0.85), const SizedBox(width: 12), tile(0.55, 0.8)]),
          ], 12)),
        ),
      ], 24)),
    );
  }
}

/// The shop page's offers (expoPrintbotApp components/checkout/ShopOffers.tsx, `GET /vendors/:id/coupons`): a strip of
/// small cards, what each takes off and its code, the shop's own first. They're applied at Review, so the cards only
/// tell; nothing here is tappable.
class ShopOffers extends StatelessWidget {
  const ShopOffers({super.key, required this.offers});
  final List<ShopOffer> offers;

  @override
  Widget build(BuildContext context) {
    if (offers.isEmpty) return const SizedBox.shrink();
    final width = MediaQuery.sizeOf(context).width;
    // A lone offer spans the gutters; several are 248 pt wide so the next one peeks in.
    final cardWidth = offers.length == 1 ? (width - 32).clamp(0.0, 608.0) : 248.0;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Semantics(header: true, child: const PbText('Offers', variant: TextVariant.headline)),
          const SizedBox(height: 2),
          const PbText('Choose one when you review your order.', variant: TextVariant.footnote, tone: TextTone.textSecondary),
        ]),
      ),
      const SizedBox(height: 10),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        // Room around the cards so their shadow isn't clipped by the scroller.
        padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
        clipBehavior: Clip.none,
        child: IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (var i = 0; i < offers.length; i++) ...[
              if (i > 0) const SizedBox(width: 10),
              StaggeredIn(index: i, child: _OfferCard(offer: offers[i], width: cardWidth)),
            ],
          ]),
        ),
      ),
    ]);
  }
}

class _OfferCard extends StatelessWidget {
  const _OfferCard({required this.offer, required this.width});
  final ShopOffer offer;
  final double width;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final ends = formatDate(offer.endsAt);
    return Semantics(
      container: true,
      label: '${offer.summary}. Code ${offer.code}${ends != null ? '. Until $ends' : ''}',
      excludeSemantics: true,
      child: Container(
        width: width,
        padding: const EdgeInsets.all(14),
        decoration: Depth.raised(context),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const IconTile(LucideIcons.ticket_percent, tone: TileTone.success, size: 32, iconSize: 16),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              PbText(offer.summary, variant: TextVariant.subheadStrong, maxLines: 3),
              const SizedBox(height: 4),
              Text.rich(
                TextSpan(children: [
                  const TextSpan(text: 'Code '),
                  TextSpan(text: offer.code, style: PbText.styleOf(context, TextVariant.mono, color: p.text)),
                  if (ends != null) TextSpan(text: ' · until $ends'),
                ]),
                style: PbText.styleOf(context, TextVariant.caption, color: p.textSecondary),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.8),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// Shop page service tile (expoPrintbotApp components/checkout/ShopServiceTile.tsx): tinted with the service colour
/// (§3.3), icon on a white disc, name, one plain line and the shop's starting price as a pill. A draft in progress
/// swaps the price for a filled "Continue" pill.
class ShopServiceTile extends StatelessWidget {
  const ShopServiceTile({
    super.key,
    required this.label,
    required this.description,
    this.price,
    this.progress,
    required this.icon,
    required this.tone,
    this.selected = false,
    required this.onPressed,
  });

  final String label, description;

  /// "from ₹2/page".
  final String? price;

  /// Shown instead of the price when this service already has a draft ("Continue · 2 files").
  final String? progress;
  final IconData icon;
  final TileTone tone;

  /// Ring in the service colour (the service the customer picked on Home).
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final tint = tileColors(context, tone);
    final disc = context.isDark ? p.brandOverlay : p.surface;
    final spoken = [label, description, progress != null ? 'In progress, $progress' : price].whereType<String>().join('. ');
    // One accessibility item: name, line, price or progress, and "selected" for the service picked on Home.
    return MergeSemantics(
      child: Semantics(
        selected: selected,
        child: PressableScale(
          semanticLabel: spoken,
          semanticHint: progress != null ? 'Continues your order' : 'Starts an order',
          excludeChildSemantics: true,
          onPressed: () {
            Haptics.select();
            onPressed();
          },
          child: AnimatedContainer(
            duration: Motion.of(context, Motion.press),
            constraints: const BoxConstraints(minHeight: 176),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: tint.bg, borderRadius: BorderRadius.circular(Radii.card), border: Border.all(color: selected ? tint.fg : Colors.transparent, width: 2)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(color: disc, borderRadius: BorderRadius.circular(Radii.tile)),
                  alignment: Alignment.center,
                  child: Icon(icon, size: 22, color: tint.fg),
                ),
                const Spacer(),
                Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(color: disc, shape: BoxShape.circle),
                  alignment: Alignment.center,
                  child: Icon(LucideIcons.arrow_right, size: 16, color: tint.fg),
                ),
              ]),
              const SizedBox(height: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  PbText(label, variant: TextVariant.headline, color: tint.fg, maxLines: 2),
                  const SizedBox(height: 3),
                  PbText(description, variant: TextVariant.footnote, tone: TextTone.textSecondary, maxLines: 3),
                ]),
              ),
              if (progress != null || price != null) ...[
                const SizedBox(height: 12),
                AnimatedSwitcher(
                  duration: Motion.of(context, Motion.press),
                  child: Container(
                    key: ValueKey(progress ?? price),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(color: progress != null ? tint.fg : disc, borderRadius: BorderRadius.circular(999)),
                    child: PbText(progress ?? price!, variant: TextVariant.captionStrong, color: progress != null ? tint.bg : tint.fg, tabular: progress == null, maxLines: 1),
                  ),
                ),
              ],
            ]),
          ),
        ),
      ),
    );
  }
}

/// Two tiles per row, equal heights, 12 pt gaps (an odd last tile keeps half width).
class ShopServiceGrid extends StatelessWidget {
  const ShopServiceGrid({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i += 2) {
      rows.add(IntrinsicHeight(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(child: children[i]),
          const SizedBox(width: 12),
          Expanded(child: i + 1 < children.length ? children[i + 1] : const SizedBox()),
        ]),
      ));
    }
    return Padding(padding: gutter, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced(rows, 12)));
  }
}
