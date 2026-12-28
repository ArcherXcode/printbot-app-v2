import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/session.dart';
import '../../../core/config.dart';
import '../../../core/format.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../features/checkout/catalog.dart';
import '../../../features/checkout/checkout_state.dart';
import '../../../features/checkout/rules.dart';
import '../../../ui/ui.dart';
import 'edited_photo.dart';

/// expoPrintbotApp components/checkout/Extras.tsx: file thumbnails, setting tags and stationery cards.

/// A file's thumbnail in checkout rows: the photo itself, or a document tile tinted with the service colour (optionally
/// with a "PDF"/"DOC" tag). Radius 10.
class FileThumb extends StatelessWidget {
  const FileThumb({super.key, required this.file, required this.serviceType, this.size = 40, this.tag});
  final DraftFile file;
  final String? serviceType;
  final double size;
  final String? tag;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final tint = tileColors(context, serviceInfo(serviceType).tone);
    if (file.isImage) {
      Widget missing(BuildContext context) => Icon(LucideIcons.image, size: size * 0.45, color: p.textTertiary);
      final pixels = file.pixels;
      return ExcludeSemantics(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(context.radii.control),
          child: Container(
            width: size,
            height: size,
            color: p.surfaceSunken,
            // As it will print.
            child: pixels == null
                ? Image.file(File(file.localPath), fit: BoxFit.cover, cacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).round(), gaplessPlayback: true, errorBuilder: (context, _, _) => missing(context))
                : EditedPhoto(
                    path: file.localPath,
                    size: pixels,
                    edit: file.edit,
                    shape: isPhotoService(serviceType) ? photoAspect(file.settings.photoSize) : null,
                    width: size,
                    fit: BoxFit.cover,
                    error: missing,
                  ),
          ),
        ),
      );
    }
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: tint.bg, borderRadius: BorderRadius.circular(context.radii.control)),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(LucideIcons.file_text, size: (size * (tag != null ? 0.36 : 0.45)).roundToDouble(), color: tint.fg),
          if (tag != null) ...[
            const SizedBox(height: 1),
            Text(
              tag!,
              textScaler: TextScaler.noScaling,
              style: PbText.styleOf(context, TextVariant.captionStrong, color: tint.fg).copyWith(fontSize: 10, height: 12 / 10, letterSpacing: 0.4),
            ),
          ],
        ]),
      ),
    );
  }
}

/// A file's print settings as small neutral pills ("A4", "Black & white", "All 12 pages", "2 copies").
class SettingTags extends StatelessWidget {
  const SettingTags({super.key, required this.parts, this.padding = EdgeInsets.zero});
  final List<String> parts;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    if (parts.isEmpty) return const SizedBox.shrink();
    final p = context.pb;
    return Padding(
      padding: padding,
      child: Semantics(
        container: true,
        label: parts.join(', '),
        excludeSemantics: true,
        child: Wrap(spacing: 6, runSpacing: 6, children: [
          for (final part in parts)
            Container(
              constraints: const BoxConstraints(minHeight: 22),
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
              decoration: BoxDecoration(color: p.surfaceSunken, borderRadius: BorderRadius.circular(999)),
              child: PbText(part, variant: TextVariant.caption, tone: TextTone.textSecondary, maxLines: 1, maxScale: 1.4),
            ),
        ]),
      ),
    );
  }
}

class _ItemImage extends ConsumerWidget {
  const _ItemImage({required this.item, required this.size});
  final StationeryItem item;
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final token = ref.watch(sessionProvider.select((s) => s.accessToken));
    if (item.photoUrl != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(context.radii.tile),
        child: Container(
          width: size,
          height: size,
          color: context.pb.surfaceSunken,
          child: Image.network(
            AppConfig.resolveApiUrl(item.photoUrl!),
            headers: token != null ? {'Authorization': 'Bearer $token'} : null,
            fit: BoxFit.cover,
            errorBuilder: (context, _, _) => IconTile(LucideIcons.package, tone: TileTone.stationery, size: size, iconSize: (size * 0.45).roundToDouble()),
          ),
        ),
      );
    }
    return IconTile(LucideIcons.package, tone: TileTone.stationery, size: size, iconSize: (size * 0.45).roundToDouble());
  }
}

/// − 2 + in a pill that fills its card (stationery cards are too narrow for the list stepper).
class _QuantityPill extends StatelessWidget {
  const _QuantityPill({super.key, required this.label, required this.value, required this.max, required this.onChange});
  final String label;
  final int value, max;
  final ValueChanged<int> onChange;

  void _step(int delta) {
    final next = (value + delta).clamp(0, max);
    if (next == value) return;
    Haptics.select();
    onChange(next);
  }

  Widget _button(BuildContext context, int delta) {
    final enabled = delta < 0 ? value > 0 : value < max;
    return Pressable(
      semanticLabel: '${delta < 0 ? 'One less' : 'One more'} $label',
      excludeChildSemantics: true,
      onPressed: enabled ? () => _step(delta) : null,
      builder: (context, pressed) => SizedBox(
        width: 44,
        height: 40,
        child: Opacity(
          opacity: enabled ? (pressed ? 0.5 : 1) : 0.3,
          child: Icon(delta < 0 ? LucideIcons.minus : LucideIcons.plus, size: 16, color: context.pb.accentText),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Semantics(
        container: true,
        label: label,
        value: '$value in your order',
        increasedValue: '${(value + 1).clamp(0, max)} in your order',
        decreasedValue: '${(value - 1).clamp(0, max)} in your order',
        onIncrease: () => _step(1),
        onDecrease: () => _step(-1),
        child: Container(
          constraints: const BoxConstraints(minHeight: 40),
          decoration: BoxDecoration(color: context.pb.accentSubtle, borderRadius: BorderRadius.circular(999)),
          child: Row(children: [
            _button(context, -1),
            Expanded(
              child: AnimatedSwitcher(
                duration: Motion.of(context, Motion.press),
                transitionBuilder: (child, animation) => FadeTransition(opacity: animation, child: ScaleTransition(scale: Tween<double>(begin: 0.8, end: 1).animate(animation), child: child)),
                child: PbText('$value', key: ValueKey(value), variant: TextVariant.calloutStrong, tone: TextTone.accentText, tabular: true, align: TextAlign.center),
              ),
            ),
            _button(context, 1),
          ]),
        ),
      );
}

/// One stationery item as a small card: picture, name, price, then "Add" that turns into − n +.
class _ExtraCard extends ConsumerWidget {
  const _ExtraCard({required this.item, this.width});
  final StationeryItem item;
  final double? width;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.pb;
    final quantity = ref.watch(checkoutProvider.select((s) => (s.stationery[item.id] ?? 0).clamp(0, item.stockQty < 0 ? 0 : item.stockQty)));
    final outOfStock = item.stockQty <= 0;
    final added = quantity > 0;
    final lowStock = !outOfStock && item.stockQty <= 5;
    void setQuantity(int next) => ref.read(checkoutProvider.notifier).setStationeryQuantity(item.id, next);

    final card = AnimatedContainer(
      duration: Motion.of(context, Motion.press),
      width: width,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(context.radii.card),
        boxShadow: Depth.raisedShadow(context),
        border: Border.all(color: added ? p.accent : (context.isDark ? p.border : Colors.transparent), width: 1.5),
      ),
      child: SurfaceScope(
        level: SurfaceLevel.surface,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _ItemImage(item: item, size: 44),
            const Spacer(),
            AnimatedScale(
              scale: added ? 1 : 0,
              duration: Motion.of(context, Motion.press),
              curve: Motion.ease,
              child: ExcludeSemantics(
                child: Container(
                  width: 20,
                  height: 20,
                  decoration: BoxDecoration(color: p.accent, shape: BoxShape.circle),
                  child: Icon(LucideIcons.check, size: 12, color: p.onAccent),
                ),
              ),
            ),
          ]),
          const SizedBox(height: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              PbText(item.name, variant: TextVariant.subheadStrong, maxLines: 2),
              const SizedBox(height: 2),
              PbText(
                outOfStock ? 'Out of stock' : (lowStock ? '${formatMoney(item.unitPrice)} · ${item.stockQty} left' : formatMoney(item.unitPrice)),
                variant: TextVariant.footnote,
                tone: outOfStock ? TextTone.dangerText : (lowStock ? TextTone.warningText : TextTone.textSecondary),
                tabular: true,
                maxLines: 1,
              ),
            ]),
          ),
          if (!outOfStock) ...[
            const SizedBox(height: 10),
            AnimatedSwitcher(
              duration: Motion.of(context, const Duration(milliseconds: 180)),
              switchInCurve: Motion.ease,
              transitionBuilder: (child, animation) => FadeTransition(opacity: animation, child: ScaleTransition(scale: Tween<double>(begin: 0.94, end: 1).animate(animation), child: child)),
              child: added
                  ? _QuantityPill(key: const ValueKey('qty'), label: item.name, value: quantity, max: item.stockQty, onChange: setQuantity)
                  : PressableScale(
                      key: const ValueKey('add'),
                      semanticLabel: 'Add ${item.name}, ${formatMoney(item.unitPrice)}',
                      excludeChildSemantics: true,
                      onPressed: () {
                        Haptics.select();
                        setQuantity(1);
                      },
                      builder: (context, pressed, child) => AnimatedContainer(
                        duration: const Duration(milliseconds: 100),
                        constraints: const BoxConstraints(minHeight: 40),
                        decoration: BoxDecoration(color: pressed ? p.accentSubtle : p.surfaceSunken, borderRadius: BorderRadius.circular(999)),
                        child: child,
                      ),
                      child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                        Icon(LucideIcons.plus, size: 16, color: p.accentText),
                        const SizedBox(width: 6),
                        const PbText('Add', variant: TextVariant.subheadStrong, tone: TextTone.accentText),
                      ]),
                    ),
            ),
          ],
        ]),
      ),
    );
    return Opacity(opacity: outOfStock ? 0.55 : 1, child: card);
  }
}

enum StationeryLayout { carousel, grid }

/// Stationery as small cards with an Add button that turns into − n + (§5 "Add extras"): a horizontal row for extras
/// on print orders, a two-column grid for stationery-only orders.
class StationeryList extends StatelessWidget {
  const StationeryList({super.key, required this.items, this.hideOutOfStock = false, this.layout = StationeryLayout.carousel});
  final List<StationeryItem> items;
  final bool hideOutOfStock;
  final StationeryLayout layout;

  @override
  Widget build(BuildContext context) {
    final visible = hideOutOfStock ? items.where((item) => item.stockQty > 0).toList() : items;
    if (visible.isEmpty) return const SizedBox.shrink();
    return layout == StationeryLayout.carousel
        ? SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            clipBehavior: Clip.none,
            // Vertical padding keeps the cards' shadow from being clipped.
            padding: const EdgeInsets.fromLTRB(16, 2, 16, 12),
            child: IntrinsicHeight(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (var i = 0; i < visible.length; i++) ...[
                  if (i > 0) const SizedBox(width: 12),
                  StaggeredIn(index: i, child: _ExtraCard(item: visible[i], width: 152)),
                ],
              ]),
            ),
          )
        : Padding(
            padding: context.gutter,
            child: Column(children: [
              for (var i = 0; i < visible.length; i += 2) ...[
                if (i > 0) const SizedBox(height: 12),
                IntrinsicHeight(
                  child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Expanded(child: StaggeredIn(index: i, child: _ExtraCard(item: visible[i]))),
                    const SizedBox(width: 12),
                    Expanded(child: i + 1 < visible.length ? StaggeredIn(index: i + 1, child: _ExtraCard(item: visible[i + 1])) : const SizedBox()),
                  ]),
                ),
              ],
            ]),
          );
  }
}

/// Stationery to add to a print order, under the print options: one closed row that says what was chosen and opens into
/// the shop's items.
class ExtrasSection extends ConsumerWidget {
  const ExtrasSection({super.key, required this.items, required this.open, required this.onToggle});
  final List<StationeryItem> items;
  final bool open;
  final ValueChanged<bool> onToggle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.pb;
    final offered = items.where((item) => item.stockQty > 0);
    if (offered.isEmpty) return const SizedBox.shrink();
    final quantities = ref.watch(checkoutProvider.select((s) => s.stationery));
    final chosen = [
      for (final item in offered)
        if ((quantities[item.id] ?? 0) > 0) '${quantities[item.id]!.clamp(0, item.stockQty)} × ${item.name}',
    ].join(', ');
    final action = open ? 'Hide' : (chosen.isEmpty ? 'Add items' : 'Change');
    final duration = Motion.of(context, const Duration(milliseconds: 200));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: context.gutter,
        child: Container(
          decoration: Depth.raised(context),
          child: SurfaceScope(
            level: SurfaceLevel.surface,
            child: Pressable(
              semanticLabel: ['Extras', if (chosen.isNotEmpty) chosen, action].join(', '),
              excludeChildSemantics: true,
              onPressed: () {
                Haptics.select();
                onToggle(!open);
              },
              builder: (context, pressed) => Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(color: pressed ? p.surfaceSunken : Colors.transparent, borderRadius: BorderRadius.circular(context.radii.card)),
                child: Row(children: [
                  const IconTile(LucideIcons.package, tone: TileTone.stationery, size: 48),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const PbText('Extras', variant: TextVariant.headline),
                      const SizedBox(height: 2),
                      PbText(chosen.isEmpty ? 'Pens, files and more, collected with your prints.' : chosen, variant: TextVariant.footnote, tone: TextTone.textSecondary, maxLines: 2),
                    ]),
                  ),
                  const SizedBox(width: 12),
                  PbText(action, variant: TextVariant.calloutStrong, tone: TextTone.link),
                  const SizedBox(width: 6),
                  AnimatedRotation(turns: open ? 0.5 : 0, duration: duration, curve: Motion.ease, child: Icon(LucideIcons.chevron_down, size: 18, color: p.link)),
                ]),
              ),
            ),
          ),
        ),
      ),
      AnimatedSize(
        duration: duration,
        curve: Curves.easeInOut,
        alignment: Alignment.topCenter,
        clipBehavior: Clip.none,
        child: open ? Padding(padding: const EdgeInsets.only(top: 12), child: StationeryList(items: items, hideOutOfStock: true)) : const SizedBox(width: double.infinity),
      ),
    ]);
  }
}
