import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/api/api_error.dart';
import '../../../core/theme/tokens.dart';
import '../../../ui/ui.dart';
import '../data/vendor_api.dart';
import '../logic/pricing.dart';
import '../logic/stationery.dart';

class _Draft {
  const _Draft({required this.name, required this.category, required this.price, required this.stock, required this.active});

  factory _Draft.from(StationeryRow? item) => item == null
      ? const _Draft(name: '', category: 'FILE', price: '', stock: '', active: true)
      : _Draft(name: item.name, category: item.category, price: _priceText(item.price), stock: '${item.stock}', active: item.active);

  final String name, category, price, stock;
  final bool active;

  bool differs(_Draft other) => name != other.name || category != other.category || price != other.price || stock != other.stock || active != other.active;
}

String _priceText(double value) => value == value.roundToDouble() ? '${value.round()}' : value.toStringAsFixed(2);

/// Add a stationery item, or change one ([item] null adds).
Future<void> showStationeryItemSheet(BuildContext context, {StationeryRow? item}) => openPbSheet<void>(context, (_) => StationeryItemSheet(item: item), guarded: true);

/// Add a stationery item, or change one (expoPrintbotApp components/prices/StationeryItemSheet.tsx): name, category,
/// price, how many are in stock and whether customers see it. Only what changed is sent; the stock sent is the number
/// typed, not a difference (orders may have taken some since). The API's own message shows when it says no. Closing
/// with unsaved changes asks first.
class StationeryItemSheet extends ConsumerStatefulWidget {
  const StationeryItemSheet({super.key, this.item});
  final StationeryRow? item;

  @override
  ConsumerState<StationeryItemSheet> createState() => _StationeryItemSheetState();
}

class _StationeryItemSheetState extends ConsumerState<StationeryItemSheet> {
  late final _initial = _Draft.from(widget.item);
  late final _name = TextEditingController(text: _initial.name);
  late final _price = TextEditingController(text: _initial.price);
  late final _stock = TextEditingController(text: _initial.stock);
  late String _category = _initial.category;
  late bool _active = _initial.active;
  final _errors = <String, String?>{};
  String? _failure;
  bool _saving = false;
  int _shake = 0;

  _Draft get _draft => _Draft(name: _name.text, category: _category, price: _price.text, stock: _stock.text, active: _active);
  bool get _dirty => _draft.differs(_initial);

  @override
  void dispose() {
    _name.dispose();
    _price.dispose();
    _stock.dispose();
    super.dispose();
  }

  void _set(String key, VoidCallback change) => setState(() {
        change();
        _errors[key] = null;
        _failure = null;
      });

  Future<void> _close() async {
    if (_saving) return;
    if (_dirty) {
      final editing = widget.item != null;
      final ok = await confirmAction(
        context,
        title: editing ? 'Discard your changes?' : 'Discard this item?',
        message: editing ? "Your changes to this item aren't saved." : "It hasn't been added.",
        confirmLabel: 'Discard',
        cancelLabel: 'Keep editing',
        destructive: true,
      );
      if (!ok) return;
    }
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _submit() async {
    if (_saving) return;
    final name = _name.text.trim().replaceAll(RegExp(r'\s+'), ' ');
    final stock = readStock(_stock.text);
    final next = {
      'name': name.length < 2 ? 'Enter a name (at least 2 characters).' : null,
      'price': stationeryPriceError(_price.text),
      'stock': _stock.text.trim().isEmpty ? 'Enter how many you have, or 0.' : (stock == null ? 'Use a whole number from 0 to ${NumberFormat.decimalPattern('en_IN').format(maxStock)}.' : null),
    };
    final price = readPrice(_price.text).value;
    setState(() {
      _errors
        ..clear()
        ..addAll(next);
    });
    if (next.values.any((e) => e != null) || price == null || stock == null) {
      setState(() => _shake++);
      return;
    }

    final item = widget.item;
    final api = ref.read(vendorApiProvider);
    final container = ProviderScope.containerOf(context, listen: false);
    final navigator = Navigator.of(context);
    num n(double v) => v == v.roundToDouble() ? v.round() : v;

    void done(String title, String description) {
      container.invalidate(myStationeryProvider);
      container.invalidate(shopHasPricesProvider);
      Toasts.success(title, description: description);
      navigator.pop();
    }

    setState(() => _saving = true);
    try {
      if (item == null) {
        await api.createStationery({'category': _category, 'name': name, 'unit_price': n(price), 'stock_qty': stock, 'is_active': _active});
        done('$name added', !_active ? "It's hidden until you show it." : (stock > 0 ? 'Customers can add it to their order.' : 'Customers see it once you add stock.'));
        return;
      }
      final changes = <String, Object>{
        if (name != item.name) 'name': name,
        if (_category != item.category) 'category': _category,
        if (price != item.price) 'unit_price': n(price),
        if (stock != item.stock) 'stock_qty': stock,
        if (_active != item.active) 'is_active': _active,
      };
      if (changes.isEmpty) {
        navigator.pop();
        return;
      }
      await api.updateStationery(item.id, changes);
      done('$name saved', changes['is_active'] == false ? "Customers don't see it any more." : "New orders use the new details. Orders already placed don't change.");
    } catch (error) {
      if (mounted) {
        setState(() {
          _failure = asApiError(error).message;
          _shake++;
        });
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    return PbSheet(
      title: item != null ? 'Edit ${item.name}' : 'Add stationery',
      onClose: _close,
      footer: PbButton(label: item != null ? 'Save changes' : 'Add item', size: ButtonSize.lg, fullWidth: true, loading: _saving, onPressed: _submit),
      children: [
        Padding(
          padding: context.gutter,
          child: Shake(
            trigger: _shake == 0 ? null : _shake,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
              if (_failure != null) PbBanner(key: ValueKey(_failure), tone: BannerTone.danger, title: item != null ? "Couldn't save it" : "Couldn't add it", text: _failure!),
              PbTextField(
                label: 'Name',
                controller: _name,
                placeholder: 'e.g. Cobra file',
                maxLength: maxStationeryName,
                textCapitalization: TextCapitalization.sentences,
                error: _errors['name'],
                onChanged: (_) => _set('name', () {}),
              ),
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const PbText('Category', variant: TextVariant.footnoteStrong, tone: TextTone.textSecondary),
                const SizedBox(height: 10),
                ChipGroup(children: [
                  for (final entry in stationeryCategories) PbChip(label: entry.$2, selected: _category == entry.$1, onPressed: () => _set('category', () => _category = entry.$1)),
                ]),
              ]),
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(
                  child: PbTextField(
                    label: 'Price (₹)',
                    icon: LucideIcons.indian_rupee,
                    controller: _price,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    placeholder: 'e.g. 10',
                    error: _errors['price'],
                    textInputAction: TextInputAction.done,
                    onChanged: (_) => _set('price', () {}),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: PbTextField(
                    label: 'In stock',
                    controller: _stock,
                    keyboardType: TextInputType.number,
                    placeholder: 'e.g. 50',
                    maxLength: 5,
                    error: _errors['stock'],
                    textInputAction: TextInputAction.done,
                    onChanged: (_) => _set('stock', () {}),
                  ),
                ),
              ]),
              const PbText("Each order takes from the stock. At 0, customers don't see the item until you add more.", variant: TextVariant.footnote, tone: TextTone.textTertiary),
            ], 20)),
          ),
        ),
        ListSection(
          footer: _active ? 'Customers can add it to any order.' : "Hidden: customers don't see it. Your price and stock stay saved.",
          children: [
            ListRow(title: 'Show to customers', trailing: PbSwitch(semanticLabel: 'Show to customers', value: _active, onChanged: (next) => _set('active', () => _active = next))),
          ],
        ),
      ],
    );
  }
}
