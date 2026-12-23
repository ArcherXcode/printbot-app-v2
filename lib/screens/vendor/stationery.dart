import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_error.dart';
import '../../core/api/json.dart';
import '../../core/auth/session.dart';
import '../../core/config.dart';
import '../../core/theme/app_theme.dart';
import '../../ui/ui.dart';
import 'data/vendor_api.dart';
import 'logic/stationery.dart';
import 'logic/vendor_format.dart';
import 'prices/services_section.dart';
import 'prices/stationery_item_sheet.dart';

const _searchFrom = 8;

/// The item's photo (the API serves it to the signed-in shop), or a stationery tile.
class _ItemImage extends ConsumerWidget {
  const _ItemImage({required this.item});
  final StationeryRow item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final photo = item.photoUrl;
    const tile = IconTile(LucideIcons.package, tone: TileTone.stationery, size: 40, iconSize: 20);
    if (photo == null) return tile;
    final token = ref.watch(sessionProvider.select((s) => s.accessToken));
    return ClipRRect(
      borderRadius: BorderRadius.circular(context.radii.tile),
      child: Container(
        width: 40,
        height: 40,
        color: context.pb.surfaceSunken,
        child: Image.network(
          AppConfig.resolveApiUrl(photo),
          headers: token != null ? {'Authorization': 'Bearer $token'} : null,
          width: 40,
          height: 40,
          fit: BoxFit.cover,
          excludeFromSemantics: true,
          frameBuilder: (context, child, frame, sync) => sync ? child : AnimatedOpacity(opacity: frame == null ? 0 : 1, duration: Motion.of(context, Motion.press), child: child),
          errorBuilder: (_, _, _) => tile,
        ),
      ),
    );
  }
}

class _ItemRow extends StatelessWidget {
  const _ItemRow({super.key, required this.item, required this.onPressed});
  final StationeryRow item;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final out = item.stock == 0;
    return ListRow(
      leading: _ItemImage(item: item),
      leadingWidth: 40,
      title: item.name,
      subtitle: '${formatPrice(item.price)} · ${categoryLabel(item.category)}',
      value: out ? null : '${item.stock} in stock',
      trailing: out ? const Pill(label: 'Out of stock', tone: StatusTone.warning) : null,
      chevron: true,
      onPressed: onPressed,
      semanticLabel: '${item.name}, ${formatPrice(item.price)}, ${out ? 'out of stock' : '${item.stock} in stock'}${item.active ? '' : ', hidden from customers'}',
      semanticHint: 'Edit the item',
    );
  }
}

/// Prices and services → Stationery (expoPrintbotApp app/(private)/(more)/stationery.tsx; stock alerts open it too): a
/// cobalt hero with "Add item" → a warning when the Stationery service is off → the items customers see, by category,
/// then the hidden ones. Tapping an item opens it to change its name, category, price, stock or whether customers see it.
class StationeryScreen extends ConsumerStatefulWidget {
  const StationeryScreen({super.key});

  @override
  ConsumerState<StationeryScreen> createState() => _StationeryScreenState();
}

class _StationeryScreenState extends ConsumerState<StationeryScreen> {
  final _search = TextEditingController();
  // Made in initState: a first use in dispose would look up the ProviderScope from a deactivated element.
  late final ServiceSwitch _service;

  void _changed() => setState(() {});

  @override
  void initState() {
    super.initState();
    _service = ServiceSwitch(ProviderScope.containerOf(context, listen: false))..addListener(_changed);
  }

  @override
  void dispose() {
    _search.dispose();
    _service.removeListener(_changed);
    _service.dispose();
    super.dispose();
  }

  void _edit(StationeryRow? item) => showStationeryItemSheet(context, item: item);

  @override
  Widget build(BuildContext context) {
    final query = ref.watch(myStationeryProvider);
    final settings = ref.watch(myServicesProvider);
    final items = (query.value ?? const <Json>[]).map(StationeryRow.fromJson).toList()..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final needle = _search.text.trim().toLowerCase();
    final matching = needle.isEmpty ? items : items.where((item) => item.name.toLowerCase().contains(needle)).toList();
    final shown = matching.where((item) => item.active).toList();
    final hidden = matching.where((item) => !item.active).toList();
    final outOfStock = items.where((item) => item.active && item.stock == 0).length;
    final serviceOff = settings.value != null && !_service.isOn(settings.value, 'STATIONERY_ITEMS');

    final Widget body;
    if (query.isLoading && !query.hasValue) {
      body = const SkeletonRows(key: ValueKey('loading'), count: 4, withLeading: true);
    } else if (query.hasError && !query.hasValue) {
      body = EmptyState(
        key: const ValueKey('error'),
        tone: TileTone.danger,
        title: "Your stationery didn't load.",
        message: asApiError(query.error!).message,
        actionLabel: 'Try again',
        onAction: () => ref.invalidate(myStationeryProvider),
      );
    } else if (items.isEmpty) {
      body = EmptyState(
        key: const ValueKey('empty'),
        icon: LucideIcons.package,
        tone: TileTone.stationery,
        title: 'No stationery yet.',
        message: 'Add files, pens or notebooks so customers can pick them up with their prints.',
        actionLabel: 'Add an item',
        onAction: () => _edit(null),
      );
    } else {
      final categories = [
        for (final (index, category) in stationeryCategories.indexed)
          if (shown.any((item) => item.category == category.$1))
            ListSection(
              key: ValueKey(category.$1),
              header: category.$2,
              footer: stationeryCategories.skip(index + 1).every((later) => !shown.any((item) => item.category == later.$1))
                  ? "Customers don't see items that are out of stock until you add more."
                  : null,
              children: [for (final item in shown.where((item) => item.category == category.$1)) _ItemRow(key: ValueKey(item.id), item: item, onPressed: () => _edit(item))],
            ),
      ];
      body = Column(key: const ValueKey('items'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final (index, child) in spaced([
          if (serviceOff)
            PbBanner(
              inset: true,
              tone: BannerTone.warning,
              title: "Customers can't see your stationery",
              text: 'The Stationery service is off.',
              actionLabel: _service.pending ? 'Turning it on…' : 'Turn it on',
              onAction: () {
                if (!_service.pending) _service.toggle('STATIONERY_ITEMS', true);
              },
            ),
          if (items.length >= _searchFrom)
            Padding(padding: context.gutter, child: SearchField(controller: _search, placeholder: 'Search stationery', onChanged: (_) => setState(() {}))),
          if (matching.isEmpty)
            EmptyState(
              icon: LucideIcons.package,
              title: 'Nothing matches your search.',
              actionLabel: 'Clear search',
              onAction: () => setState(_search.clear),
            ),
          ...categories,
          if (hidden.isNotEmpty)
            ListSection(
              key: const ValueKey('hidden'),
              header: 'Hidden from customers',
              footer: 'Tap one to show it again.',
              children: [for (final item in hidden) _ItemRow(key: ValueKey(item.id), item: item, onPressed: () => _edit(item))],
            ),
          ListSection(
            key: const ValueKey('add'),
            footer: '${pluralize(items.length, 'item')}. Changes apply to new orders.',
            children: [ListRow(icon: LucideIcons.plus, iconTone: TileTone.stationery, title: 'Add an item', tint: true, onPressed: () => _edit(null))],
          ),
        ], 24).indexed)
          index.isEven ? StaggeredIn(index: index ~/ 2, child: child) : child,
      ]);
    }

    return PbScreen(
      navBar: NavBarStyle.brand,
      title: 'Stationery',
      onRefresh: () => Future.wait([
        ref.refresh(myStationeryProvider.future).then<void>((_) {}, onError: (_) {}),
        ref.refresh(myServicesProvider.future).then<void>((_) {}, onError: (_) {}),
      ]),
      brandHeader: BrandHero(
        icon: LucideIcons.pencil,
        eyebrow: 'Your shop',
        title: 'Stationery',
        subtitle: 'Files, pens and notebooks customers can add to any order.',
        children: [
          BrandChipRow(children: [
            BrandChip(icon: LucideIcons.plus, label: 'Add item', onPressed: () => _edit(null)),
            if (outOfStock > 0) BrandChip(icon: LucideIcons.package_x, label: '$outOfStock out of stock', tone: StatusTone.warning),
          ]),
        ],
      ),
      children: [SmoothSwitcher(child: body)],
    );
  }
}
