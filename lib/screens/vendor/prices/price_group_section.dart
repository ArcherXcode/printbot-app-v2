import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../../../core/api/json.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../ui/ui.dart';
import '../logic/pricing.dart';
import '../logic/vendor_format.dart';

const _inputWidth = 88.0;

/// Compact ₹ field for price tables (expoPrintbotApp components/prices/PriceGroupSection.tsx `PriceInput`): filled,
/// right-aligned tabular figures, decimal keyboard, selects all on focus. A danger ring on an error, the accent ring while
/// typing, and the figures in the accent colour once they differ from the saved price.
class PriceInput extends StatefulWidget {
  const PriceInput({super.key, required this.value, required this.onChanged, required this.semanticLabel, this.error, this.changed = false, this.enabled = true});
  final String value;
  final ValueChanged<String> onChanged;
  final String semanticLabel;
  final String? error;
  final bool changed, enabled;

  @override
  State<PriceInput> createState() => _PriceInputState();
}

class _PriceInputState extends State<PriceInput> {
  late final _controller = TextEditingController(text: widget.value);
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (_focus.hasFocus) _controller.selection = TextSelection(baseOffset: 0, extentOffset: _controller.text.length);
      setState(() {});
    });
  }

  @override
  void didUpdateWidget(PriceInput old) {
    super.didUpdateWidget(old);
    if (widget.value != _controller.text) {
      _controller.value = TextEditingValue(text: widget.value, selection: TextSelection.collapsed(offset: widget.value.length));
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final focused = _focus.hasFocus;
    final error = widget.error != null;
    final ring = error ? p.danger : (focused ? p.accent : Colors.transparent);
    final style = PbText.styleOf(context, TextVariant.body, color: widget.changed && !error ? p.accentText : p.text, tabular: true, weight: widget.changed ? FontWeight.w600 : FontWeight.w500);
    return AnimatedContainer(
      duration: Motion.of(context, Motion.press),
      curve: Motion.ease,
      width: _inputWidth,
      constraints: const BoxConstraints(minHeight: 40),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: focused ? p.surface : p.surfaceSunken,
        borderRadius: BorderRadius.circular(context.radii.control),
        border: Border.all(color: ring, width: 2),
      ),
      child: Row(
        children: [
          const ExcludeSemantics(
            child: PbText('₹', variant: TextVariant.subhead, tone: TextTone.textTertiary),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Semantics(
              label: widget.semanticLabel,
              hint: widget.error,
              child: MediaQuery.withClampedTextScaling(
                maxScaleFactor: 1.4,
                child: TextField(
                  controller: _controller,
                  focusNode: _focus,
                  enabled: widget.enabled,
                  onChanged: widget.onChanged,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  textInputAction: TextInputAction.done,
                  maxLength: 12,
                  textAlign: TextAlign.right,
                  cursorColor: p.accent,
                  style: style,
                  decoration: InputDecoration(
                    isDense: true,
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    disabledBorder: InputBorder.none,
                    counterText: '',
                    hintText: '0',
                    hintStyle: style.copyWith(color: p.textTertiary),
                    contentPadding: const EdgeInsets.symmetric(vertical: 8),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Separator extends StatelessWidget {
  const _Separator();
  @override
  Widget build(BuildContext context) => Container(
    height: 0.6,
    margin: EdgeInsets.only(left: context.design.listRow.paddingX),
    color: context.pb.border,
  );
}

class _PriceRow extends StatelessWidget {
  const _PriceRow({
    super.key,
    required this.item,
    required this.fields,
    required this.saved,
    required this.errors,
    required this.disabled,
    required this.removable,
    required this.removeColumn,
    required this.onChangePrice,
    required this.onRemove,
    required this.separator,
  });

  final DraftItem item;
  final List<PriceField> fields;
  final DraftItem? saved;
  final Map<String, String> errors;
  final bool disabled, removable, removeColumn, separator;
  final void Function(PriceField field, String value) onChangePrice;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final name = item.isNew ? customerLabel(optionKeyFromLabel(item.label)) : (item.label.isNotEmpty ? item.label : customerLabel(item.key));
    final photos = item.photosPerCopy != null ? num.tryParse(item.photosPerCopy!) : null;
    final subtitle = item.isNew ? 'New · not saved yet' : (photos != null && photos != 0 ? (photos == 1 ? '1 photo' : 'Sheet of ${pluralize(photos, 'photo')}') : null);
    final rowErrors = <String>[];
    for (final message in [errors['${item.uid}:label'], errors['${item.uid}:photos'], for (final field in fields) errors['${item.uid}:${field.api}']]) {
      if (message != null && message.isNotEmpty && !rowErrors.contains(message)) rowErrors.add(message);
    }
    return ColoredBox(
      color: p.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: context.design.listRow.paddingX, vertical: 8),
              child: Row(
                children: [
                  Expanded(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minWidth: 48),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          PbText(name, variant: TextVariant.body, maxLines: 2),
                          if (subtitle != null) ...[const SizedBox(height: 2), PbText(subtitle, variant: TextVariant.footnote, tone: item.isNew ? TextTone.accentText : TextTone.textSecondary)],
                        ],
                      ),
                    ),
                  ),
                  for (final field in fields) ...[
                    const SizedBox(width: 8),
                    PriceInput(
                      value: item.prices[field] ?? '',
                      onChanged: (next) => onChangePrice(field, next),
                      semanticLabel: fields.length > 1 ? '$name, ${priceLabels[field]!.toLowerCase()} price in rupees' : '$name price in rupees',
                      error: errors['${item.uid}:${field.api}'],
                      changed: isPriceChanged(saved, item, field),
                      enabled: !disabled,
                    ),
                  ],
                  if (removable) ...[
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 34,
                      height: 44,
                      child: OverflowBox(
                        maxWidth: 44,
                        alignment: Alignment.centerLeft,
                        child: PbIconButton(icon: LucideIcons.trash, label: 'Remove $name', tone: IconButtonTone.destructive, size: 18, onPressed: disabled ? null : onRemove),
                      ),
                    ),
                  ] else if (removeColumn) ...[
                    const SizedBox(width: 8),
                    const SizedBox(width: 34),
                  ],
                ],
              ),
            ),
          ),
          AnimatedSize(
            duration: Motion.of(context, Motion.press),
            alignment: Alignment.topCenter,
            child: rowErrors.isEmpty
                ? const SizedBox(width: double.infinity)
                : Padding(
                    padding: EdgeInsets.fromLTRB(context.design.listRow.paddingX, 0, context.design.listRow.paddingX, 10),
                    child: Semantics(
                      liveRegion: true,
                      child: PbText(rowErrors.join(' '), variant: TextVariant.footnote, tone: TextTone.dangerText, align: TextAlign.right),
                    ),
                  ),
          ),
          if (separator) const _Separator(),
        ],
      ),
    );
  }
}

/// "Black & white · Colour" over the price columns of a two-price group.
class _ColumnCaptions extends StatelessWidget {
  const _ColumnCaptions({required this.fields, required this.removable, required this.separator});
  final List<PriceField> fields;
  final bool removable, separator;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: ColoredBox(
      color: context.pb.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(context.design.listRow.paddingX, 10, context.design.listRow.paddingX, 6),
            child: Row(
              children: [
                const Expanded(child: SizedBox()),
                for (final field in fields) ...[
                  const SizedBox(width: 8),
                  SizedBox(
                    width: _inputWidth,
                    child: PbText(priceLabels[field]!, variant: TextVariant.caption, tone: TextTone.textSecondary, align: TextAlign.center, maxLines: 2, maxScale: 1.3),
                  ),
                ],
                if (removable) ...[const SizedBox(width: 8), const SizedBox(width: 34)],
              ],
            ),
          ),
          if (separator) const _Separator(),
        ],
      ),
    ),
  );
}

/// One price group (paper sizes, binding, …) as a card of rows with ₹ fields, its note below and "Add" where shops can
/// add their own items.
class PriceGroupSection extends StatelessWidget {
  const PriceGroupSection({
    super.key,
    required this.group,
    required this.items,
    required this.saved,
    required this.errors,
    required this.disabled,
    this.preview,
    required this.isRemovable,
    required this.onChangePrice,
    required this.onAdd,
    required this.onRemove,
  });

  final Json group;
  final List<DraftItem> items;

  /// The saved items, to mark what changed.
  final List<DraftItem> saved;
  final Map<String, String> errors;
  final bool disabled;

  /// Under the group's own note, e.g. the A4 price check.
  final String? preview;
  final bool Function(DraftItem item) isRemovable;
  final void Function(String uid, PriceField field, String value) onChangePrice;
  final VoidCallback onAdd;
  final ValueChanged<DraftItem> onRemove;

  @override
  Widget build(BuildContext context) {
    final copy = groupCopy(group);
    final fields = priceFieldsFor(group);
    final anyRemovable = items.any(isRemovable);
    // Drafts keep the saved items' order: match them by key.
    final savedByUid = <String, DraftItem>{};
    for (final item in items) {
      final original = item.isNew ? null : saved.where((entry) => entry.key == item.key).firstOrNull;
      if (original != null) savedByUid[item.uid] = original;
    }
    final footer = [copy.footer, preview].whereType<String>().where((part) => part.isNotEmpty).join(' ');
    final captions = fields.length > 1 && items.isNotEmpty;
    final rowsAfterCaptions = (items.isEmpty ? 1 : items.length) + (copy.canAdd ? 1 : 0);
    return ListSection(
      header: copy.title,
      footer: footer.isEmpty ? null : footer,
      children: [
        if (captions) _ColumnCaptions(fields: fields, removable: anyRemovable, separator: rowsAfterCaptions > 0),
        if (items.isEmpty) ListRow(title: 'Nothing here yet.', subtitle: copy.canAdd ? 'Add a ${copy.noun} to offer it to customers.' : null),
        for (final (index, item) in items.indexed)
          _PriceRow(
            key: ValueKey(item.uid),
            item: item,
            fields: fields,
            saved: savedByUid[item.uid],
            errors: errors,
            disabled: disabled,
            removable: isRemovable(item),
            removeColumn: anyRemovable,
            onChangePrice: (field, value) => onChangePrice(item.uid, field, value),
            onRemove: () => onRemove(item),
            separator: index < items.length - 1 || copy.canAdd,
          ),
        if (copy.canAdd) ListRow(icon: LucideIcons.plus, title: 'Add a ${copy.noun}', tint: true, disabled: disabled, onPressed: onAdd),
      ],
    );
  }
}
