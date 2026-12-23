import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/api/json.dart';
import '../../../core/theme/tokens.dart';
import '../../../ui/ui.dart';
import '../logic/pricing.dart';

/// Adds a shop's own item to a price group (expoPrintbotApp components/prices/AddPriceItemSheet.tsx): a paper, binding,
/// cover or finish, its name and prices. It joins the list as an unsaved change; "Save prices" sends it with the rest.
/// Closing with something typed asks first. Resolves to the new item, or null.
Future<DraftItem?> showAddPriceItem(BuildContext context, {required Json group, required List<String> takenKeys}) =>
    openPbSheet<DraftItem>(context, (_) => AddPriceItemSheet(group: group, takenKeys: takenKeys), guarded: true);

class AddPriceItemSheet extends StatefulWidget {
  const AddPriceItemSheet({super.key, required this.group, required this.takenKeys});
  final Json group;

  /// Keys already in the group (saved and added), to refuse a second item with the same name.
  final List<String> takenKeys;

  @override
  State<AddPriceItemSheet> createState() => _AddPriceItemSheetState();
}

class _AddPriceItemSheetState extends State<AddPriceItemSheet> {
  final _name = TextEditingController();
  late final List<PriceField> _fields = priceFieldsFor(widget.group);
  late final Map<PriceField, TextEditingController> _prices = {for (final field in _fields) field: TextEditingController()};
  final _errors = <String, String?>{};
  int _shake = 0;

  @override
  void dispose() {
    _name.dispose();
    for (final controller in _prices.values) {
      controller.dispose();
    }
    super.dispose();
  }

  bool get _dirty => _name.text.trim().isNotEmpty || _prices.values.any((c) => c.text.trim().isNotEmpty);

  Future<void> _close() async {
    if (_dirty) {
      final ok = await confirmAction(context, title: 'Discard this item?', message: "It hasn't been added to your prices.", confirmLabel: 'Discard', cancelLabel: 'Keep editing', destructive: true);
      if (!ok) return;
    }
    if (mounted) Navigator.of(context).pop();
  }

  void _add() {
    final next = <String, String?>{'name': newItemNameError(_name.text, widget.takenKeys)};
    for (final field in _fields) {
      // An extra left empty (the golden border) is 0: not offered.
      final raw = _prices[field]!.text.trim().isEmpty && field != _fields.first ? '0' : _prices[field]!.text;
      next[field.api] = readPrice(raw, 'Enter a price.').error;
    }
    setState(() {
      _errors
        ..clear()
        ..addAll(next);
    });
    if (next.values.any((message) => message != null)) {
      // The shake plays the warning haptic.
      setState(() => _shake++);
      return;
    }
    final filled = {for (final field in _fields) field: _prices[field]!.text.trim().isEmpty ? '0' : _prices[field]!.text.trim()};
    Haptics.success();
    Navigator.of(context).pop(newDraftItem(widget.group, _name.text, filled));
  }

  @override
  Widget build(BuildContext context) {
    final copy = groupCopy(widget.group);
    final key = optionKeyFromLabel(_name.text);
    return PbSheet(
      title: 'Add a ${copy.noun}',
      onClose: _close,
      footer: PbButton(label: 'Add to prices', size: ButtonSize.lg, fullWidth: true, onPressed: _add),
      children: [
        Padding(
          padding: context.gutter,
          child: Shake(
            trigger: _shake == 0 ? null : _shake,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
              PbTextField(
                label: 'Name',
                controller: _name,
                placeholder: copy.placeholder,
                maxLength: 60,
                textCapitalization: TextCapitalization.words,
                autofocus: true,
                textInputAction: TextInputAction.next,
                error: _errors['name'],
                hint: key.isNotEmpty ? 'Customers see it as “${customerLabel(key)}”.' : 'A name customers will recognise.',
                onChanged: (_) => setState(() => _errors['name'] = null),
              ),
              for (final field in _fields)
                PbTextField(
                  label: _fields.length > 1 ? '${priceLabels[field]} (₹)' : 'Price (₹)',
                  icon: LucideIcons.indian_rupee,
                  controller: _prices[field]!,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  placeholder: field == PriceField.goldenBorder ? "0 if you don't offer it" : '0',
                  error: _errors[field.api],
                  textInputAction: TextInputAction.done,
                  onChanged: (_) => setState(() => _errors[field.api] = null),
                ),
              PbText("${copy.footer != null ? '${copy.footer} ' : ''}It's added when you save your prices.", variant: TextVariant.footnote, tone: TextTone.textTertiary),
            ], 20)),
          ),
        ),
      ],
    );
  }
}
