import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../../../core/format.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../data/models.dart';
import '../../../data/page_selection.dart';
import '../../../features/checkout/catalog.dart';
import '../../../features/checkout/checkout_state.dart';
import '../../../features/checkout/rules.dart';
import '../../../ui/ui.dart';
import 'choice_tiles.dart';
import 'extras.dart';
import 'price_summary.dart';

const _thumb = 48.0;

/// One card per file (expoPrintbotApp components/checkout/FileOptionsCard.tsx, §5 step 3): thumbnail, name, pages and
/// the live line price; the current settings as tags; "Change settings" opens grouped sections in place — tiles with
/// each option's price effect, segmented controls for pages and sides, a copies stepper and a note.
class FileOptionsCard extends StatefulWidget {
  const FileOptionsCard({
    super.key,
    required this.file,
    required this.catalog,
    required this.service,
    required this.expanded,
    required this.onToggle,
    required this.onChange,
    required this.onEditPhoto,
    this.line,
    this.onApplyToAll,
    this.onPreviewPages,
    this.priceUpdating = false,
  });

  final DraftFile file;
  final CheckoutCatalog catalog;
  final CatalogService service;
  final QuoteLine? line;
  final bool expanded, priceUpdating;
  final ValueChanged<bool> onToggle;
  final ValueChanged<PrintSettings> onChange;
  final VoidCallback onEditPhoto;
  final VoidCallback? onApplyToAll, onPreviewPages;

  @override
  State<FileOptionsCard> createState() => _FileOptionsCardState();
}

class _FileOptionsCardState extends State<FileOptionsCard> {
  late final TextEditingController _notes = TextEditingController(text: widget.file.settings.notes ?? '');

  @override
  void didUpdateWidget(FileOptionsCard old) {
    super.didUpdateWidget(old);
    final notes = widget.file.settings.notes ?? '';
    if (notes != _notes.text) _notes.text = notes;
  }

  @override
  void dispose() {
    _notes.dispose();
    super.dispose();
  }

  String? get _type => serviceTypeOf(widget.service);
  PrintSettings get _settings => sanitizeSettings(widget.catalog, widget.service, widget.file.kind, widget.file.settings);

  void _update(PrintSettings Function(PrintSettings settings) patch) =>
      widget.onChange(sanitizeSettings(widget.catalog, widget.service, widget.file.kind, patch(_settings)));

  void _toggle() {
    Haptics.select();
    widget.onToggle(!widget.expanded);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final file = widget.file;
    final settings = _settings;
    final isPhotos = _type == 'PASSPORT_PHOTOS';
    final copies = settings.copies ?? 1;
    final pages = file.uploaded?.pageCount ?? 0;
    final shown = file.copyWith(settings: settings);
    final parts = describeSettings(shown, _type, widget.catalog);
    final problem = fileProblem(shown);
    final meta = file.kind == DraftFileKind.document ? '$pages ${pages == 1 ? 'page' : 'pages'}' : 'Photo';
    final price = widget.line != null ? formatMoney(widget.line!.amount) : null;
    final expanded = widget.expanded;
    final duration = Motion.of(context, const Duration(milliseconds: 200));

    return Padding(
      padding: context.gutter,
      child: Container(
        decoration: Depth.raised(context),
        child: SurfaceScope(
          level: SurfaceLevel.surface,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Semantics(
              container: true,
              label: [file.name, meta, price, parts.join(', ')].whereType<String>().join(', '),
              excludeSemantics: true,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
                child: Row(children: [
                  FileThumb(file: file, serviceType: _type, size: _thumb, tag: file.kind == DraftFileKind.document ? (file.mimeType == 'application/pdf' ? 'PDF' : 'DOC') : null),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      MiddleText(file.name, variant: TextVariant.headline),
                      const SizedBox(height: 2),
                      PbText(meta, variant: TextVariant.footnote, tone: TextTone.textSecondary, tabular: true),
                    ]),
                  ),
                  if (price != null) ...[
                    const SizedBox(width: 4),
                    Amount(price, variant: TextVariant.headline, weight: FontWeight.w700, dim: widget.priceUpdating),
                  ],
                ]),
              ),
            ),
            AnimatedSize(
              duration: duration,
              curve: Curves.easeInOut,
              alignment: Alignment.topCenter,
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (!expanded) SettingTags(parts: parts, padding: const EdgeInsets.fromLTRB(16, 0, 16, 14)),
                // A page range that isn't valid is explained under its own field while the card is open.
                if (problem != null && !(expanded && file.status == UploadStatus.uploaded))
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Padding(padding: const EdgeInsets.only(top: 2), child: Icon(LucideIcons.circle_exclamation_point, size: 14, color: p.dangerText)),
                      const SizedBox(width: 6),
                      Expanded(child: PbText(problem, variant: TextVariant.footnote, tone: TextTone.dangerText)),
                    ]),
                  ),
                if (photoLooksSoft(widget.catalog, _type, shown))
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Padding(padding: const EdgeInsets.only(top: 2), child: Icon(LucideIcons.triangle_exclamation_point, size: 14, color: p.warningText)),
                      const SizedBox(width: 6),
                      Expanded(child: PbText(softPhotoText, variant: TextVariant.footnote, color: p.warningText)),
                    ]),
                  ),
                if (expanded) FadeSlideIn(offset: 6, child: _body(context, settings, isPhotos, copies)),
              ]),
            ),
            Pressable(
              semanticLabel: expanded ? 'Done changing ${file.name}' : 'Change settings for ${file.name}',
              excludeChildSemantics: true,
              onPressed: _toggle,
              builder: (context, pressed) => Container(
                constraints: const BoxConstraints(minHeight: 48),
                decoration: BoxDecoration(
                  color: pressed ? p.surfaceSunken : Colors.transparent,
                  border: Border(top: BorderSide(color: p.border, width: 0.6)),
                  borderRadius: BorderRadius.vertical(bottom: Radius.circular(context.radii.card)),
                ),
                child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  AnimatedSwitcher(
                    duration: Motion.of(context, Motion.press),
                    child: PbText(expanded ? 'Done' : 'Change settings', key: ValueKey(expanded), variant: TextVariant.calloutStrong, tone: TextTone.link),
                  ),
                  const SizedBox(width: 6),
                  AnimatedRotation(
                    turns: expanded ? 0.5 : 0,
                    duration: duration,
                    curve: Motion.ease,
                    child: Icon(LucideIcons.chevron_down, size: 18, color: p.link),
                  ),
                ]),
              ),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _body(BuildContext context, PrintSettings settings, bool isPhotos, int copies) {
    final p = context.pb;
    final notes = widget.file.settings.notes ?? '';
    final photoSize = widget.catalog.photoSizes.where((s) => s.key == settings.photoSize).firstOrNull;
    // Passport, stamp and visa photos are sold by the full sheet; larger prints one by one.
    final inSets = isPhotos && (photoSize?.photosPerCopy ?? 1) > 1;
    return Container(
      decoration: BoxDecoration(border: Border(top: BorderSide(color: p.border, width: 0.6))),
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
        ...(isPhotos ? _photoOptions(settings) : _documentOptions(context, settings)),
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                PbText(inSets ? 'Sheets' : 'Copies', variant: TextVariant.subheadStrong),
                PbText(inSets ? 'Minimum ${photoSize!.photosPerCopy} photos: one full sheet' : isPhotos ? 'Each copy is one photo' : 'Each copy prints all chosen pages', variant: TextVariant.caption, tone: TextTone.textSecondary),
              ]),
            ),
            const SizedBox(width: 12),
            PbStepper(label: inSets ? 'sheets' : 'copies', value: copies, min: 1, max: maxCopies, onChanged: (value) => _update((s) => s.copyWith(copies: value))),
          ]),
        ),
        if (isPhotos && photoSize != null)
          Semantics(
            liveRegion: true,
            child: AnimatedSwitcher(
              duration: Motion.of(context, Motion.press),
              child: PbText(
                'You get ${pluralize(photoSize.photosPerCopy * copies, 'photo')}${inSets ? ' on ${pluralize(copies, 'sheet')} of ${photoSize.photosPerCopy}' : ''}.',
                key: ValueKey('$copies-${photoSize.key}'),
                variant: TextVariant.footnote,
                tone: TextTone.textSecondary,
                tabular: true,
              ),
            ),
          ),
        PbTextField(
          label: 'Note for the shop (optional)',
          controller: _notes,
          placeholder: 'e.g. Staple each copy',
          maxLines: 5,
          maxLength: maxNotesLength,
          onChanged: (value) {
            widget.onChange(settings.copyWith(notes: value.length > maxNotesLength ? value.substring(0, maxNotesLength) : value));
            setState(() {});
          },
          hint: _type == 'LEGAL_DOCUMENTS'
              ? "Notes aren't encrypted: keep document details out of them. ${notes.length}/$maxNotesLength"
              : '${notes.length}/$maxNotesLength',
        ),
        if (widget.file.isImage || widget.onApplyToAll != null)
          Row(children: [
            if (widget.file.isImage) Expanded(child: PbButton(label: 'Crop and rotate', icon: LucideIcons.crop, variant: ButtonVariant.secondary, fullWidth: true, onPressed: widget.onEditPhoto)),
            if (widget.file.isImage && widget.onApplyToAll != null) const SizedBox(width: 10),
            if (widget.onApplyToAll != null) Expanded(child: PbButton(label: 'Use for all files', icon: LucideIcons.copy, variant: ButtonVariant.tinted, fullWidth: true, onPressed: widget.onApplyToAll)),
          ]),
      ], 22)),
    );
  }

  List<Widget> _documentOptions(BuildContext context, PrintSettings settings) {
    final p = context.pb;
    final catalog = widget.catalog;
    final service = widget.service;
    // A written legal document is laid out for its paper: another one means editing the document.
    final written = widget.file.sealed?.kind == 'text';
    final sizes = [
      for (final option in availablePaperSizes(catalog, service))
        if (!written || option.key == settings.pageSize) option,
    ];
    final size = sizes.where((s) => s.key == settings.pageSize).firstOrNull;
    final bindings = availableBindings(catalog, service, settings.pageSize);
    final pages = widget.file.uploaded?.pageCount ?? 0;
    final cover = catalog.covers.where((c) => c.key == settings.coverColor).firstOrNull;
    final mixesColour = settings.mixedColor != null, mixesSides = settings.mixedSides != null;
    // Different options for some pages: only where the server prices them, for files of two pages or more.
    final canMix = catalog.pageOverrides && showsPageSelection(widget.file.kind, _type) && pages > 1;
    final canMixColour = mixesColour || (canMix && size?.bwPrice != null && size?.colorPrice != null);
    final sheetPrice = mixesColour ? null : (settings.color == 'color' ? size?.colorDoublePrice : size?.bwDoublePrice);
    return [
      _Section(
        label: 'Colour',
        child: ChoiceTiles<String>(
          label: 'Colour',
          value: mixesColour ? 'mixed' : (settings.color == 'color' ? 'color' : 'bw'),
          onChange: (next) => _update((s) => s.copyWith(color: next == 'color' ? 'color' : 'bw', mixedColor: next == 'mixed' ? '' : null)),
          columns: 2,
          choices: [
            Choice(value: 'bw', label: 'Black & white', hint: size?.bwPrice != null ? '${formatMoney(size!.bwPrice)}/page' : 'Not offered', disabled: size == null || size.bwPrice == null),
            Choice(value: 'color', label: 'Colour', hint: size?.colorPrice != null ? '${formatMoney(size!.colorPrice)}/page' : 'Not offered', disabled: size == null || size.colorPrice == null),
            if (canMixColour) const Choice(value: 'mixed', label: 'Mixed', hint: 'Some in colour'),
          ],
        ),
      ),
      if (mixesColour) _mixedPicker(settings, MixedOption.color, pages),
      if (sizes.length > 1)
        _Section(
          label: 'Paper size',
          child: ChoiceTiles<String>(
            label: 'Paper size',
            value: settings.pageSize,
            onChange: (next) => _update((s) => s.copyWith(pageSize: next)),
            choices: [
              for (final option in sizes)
                Choice(
                  value: option.key,
                  label: option.label,
                  hint: option.bwPrice != null ? 'from ${formatMoney(option.bwPrice)}/page' : (option.colorPrice != null ? '${formatMoney(option.colorPrice)}/page' : null),
                ),
            ],
          ),
        ),
      if (showsPageSelection(widget.file.kind, _type) && pages > 1)
        _Section(
          label: 'Pages',
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            PageSelector(pageCount: pages, value: settings.pageSelection, onChange: (selection) => _update((s) => s.copyWith(pageSelection: selection))),
            if (widget.onPreviewPages != null) ...[
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerLeft,
                child: PbButton(label: 'Choose from page previews', icon: LucideIcons.file_search, variant: ButtonVariant.plain, size: ButtonSize.sm, onPressed: widget.onPreviewPages),
              ),
            ],
          ]),
        ),
      if (showsSides(_type, widget.file.kind))
        _Section(
          label: 'Sides',
          hint: sheetPrice != null ? 'Both sides: ${formatMoney(sheetPrice)} a sheet (2 pages)' : (settings.sides == 'double' ? 'Uses less paper' : null),
          child: SegmentedControl<String>(
            semanticLabel: 'Sides',
            value: mixesSides ? 'mixed' : (settings.sides == 'double' ? 'double' : 'single'),
            onChanged: (next) => _update((s) => s.copyWith(sides: next == 'double' ? 'double' : 'single', mixedSides: next == 'mixed' ? '' : null)),
            segments: [const Segment('single', 'One side'), const Segment('double', 'Both sides'), if (canMix || mixesSides) const Segment('mixed', 'Mixed')],
          ),
        ),
      if (mixesSides) _mixedPicker(settings, MixedOption.sides, pages),
      if (service.allowsBinding && _type != 'HARD_BINDING' && (bindings.isNotEmpty || _type == 'ARCHITECTURAL_DESIGN_PRINT'))
        _Section(
          label: 'Binding',
          hint: _type == 'ARCHITECTURAL_DESIGN_PRINT' ? 'Spiral binding on A3 only' : null,
          child: ChoiceTiles<String>(
            label: 'Binding',
            value: settings.bindingType == null || settings.bindingType == 'none' ? 'none' : settings.bindingType,
            onChange: (next) => _update((s) => s.copyWith(bindingType: next)),
            choices: [
              const Choice(value: 'none', label: 'No binding', hint: 'Loose pages'),
              for (final binding in bindings) Choice(value: binding.key, label: binding.label, hint: '+${formatMoney(binding.pricePerCopy)}/copy'),
            ],
          ),
        ),
      if (showsPaperType(catalog, service) && catalog.paperTypes.length > 1)
        _Section(
          label: 'Paper',
          child: ChoiceTiles<String>(
            label: 'Paper',
            value: settings.paperType,
            onChange: (next) => _update((s) => s.copyWith(paperType: next)),
            choices: [
              for (final type in catalog.paperTypes) Choice(value: type.key, label: type.label, hint: type.pricePerPage > 0 ? '+${formatMoney(type.pricePerPage)}/page' : 'Included'),
            ],
          ),
        ),
      if (_type == 'HARD_BINDING')
        _Section(
          label: 'Hard cover',
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (catalog.covers.isEmpty)
              const PbText("This shop hasn't priced hard covers yet.", variant: TextVariant.subhead, tone: TextTone.textTertiary)
            else
              ChoiceTiles<String>(
                label: 'Hard cover',
                value: settings.coverColor,
                onChange: (next) => _update((s) => s.copyWith(coverColor: next)),
                choices: [for (final option in catalog.covers) Choice(value: option.key, label: option.label, hint: '${formatMoney(option.pricePerCopy)}/copy')],
              ),
            const SizedBox(height: 10),
            Container(
              constraints: const BoxConstraints(minHeight: 52),
              padding: const EdgeInsets.only(top: 10),
              decoration: BoxDecoration(border: Border(top: BorderSide(color: p.border, width: 0.6))),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const PbText('Golden border', variant: TextVariant.subheadStrong),
                    PbText(
                      cover?.goldenBorderPrice != null ? '+${formatMoney(cover!.goldenBorderPrice)}/copy' : 'Not offered for this cover',
                      variant: TextVariant.caption,
                      tone: TextTone.textSecondary,
                    ),
                  ]),
                ),
                const SizedBox(width: 12),
                PbSwitch(
                  semanticLabel: 'Golden border',
                  value: settings.goldenBorder ?? false,
                  onChanged: cover?.goldenBorderPrice == null ? null : (value) => _update((s) => s.copyWith(goldenBorder: value)),
                ),
              ]),
            ),
          ]),
        ),
    ];
  }

  /// The pages of a "Mixed" choice, under it.
  Widget _mixedPicker(PrintSettings settings, MixedOption option, int pageCount) {
    final file = widget.file.copyWith(settings: settings);
    final printed = printedPages(file), picked = mixedPages(file, option);
    final rest = printed.length - picked.length;
    final empty = (option.pagesOf(settings) ?? '').trim().isEmpty;
    final pages = picked.length == pageCount ? '1-$pageCount' : formatPageSelection(picked, pageCount);
    return PagePicker(
      key: ValueKey('mixed-${option.name}'),
      label: 'Pages ${option.words}',
      pageCount: pageCount,
      value: option.pagesOf(settings) ?? '',
      available: printed.toSet(),
      // Nothing chosen yet isn't a mistake: it's what to do next.
      error: empty ? null : mixedProblem(file, option),
      hint: empty ? mixedProblem(file, option) : '${picked.length == 1 ? 'Page' : 'Pages'} ${prettyPageSelection(pages)} ${option.words}${rest > 0 ? ', the other $rest ${option.otherWords}' : ''}',
      onChange: (value) => _update((s) => option == MixedOption.color ? s.copyWith(mixedColor: value) : s.copyWith(mixedSides: value)),
    );
  }

  List<Widget> _photoOptions(PrintSettings settings) {
    final catalog = widget.catalog;
    final sets = catalog.photoSizes.any((size) => size.key == settings.photoSize && size.photosPerCopy > 1);
    final unit = sets ? 'sheet' : 'copy';
    return [
      _Section(
        label: 'Photo size',
        child: catalog.photoSizes.isEmpty
            ? const PbText("This shop hasn't priced photo sizes yet.", variant: TextVariant.subhead, tone: TextTone.textTertiary)
            : ChoiceTiles<String>(
                label: 'Photo size',
                columns: 1,
                value: settings.photoSize,
                onChange: (next) => _update((s) => s.copyWith(photoSize: next)),
                choices: [
                  for (final size in catalog.photoSizes)
                    Choice(value: size.key, label: size.label, hint: '${size.photosPerCopy == 1 ? '1 photo' : 'Sheet of ${size.photosPerCopy} photos'} · ${formatMoney(size.pricePerCopy)}'),
                ],
              ),
      ),
      if (catalog.photoFinishes.isNotEmpty)
        _Section(
          label: 'Finish',
          child: ChoiceTiles<String>(
            label: 'Finish',
            value: settings.photoFinish,
            onChange: (next) => _update((s) => s.copyWith(photoFinish: next)),
            choices: [
              for (final finish in catalog.photoFinishes) Choice(value: finish.key, label: finish.label, hint: finish.pricePerCopy > 0 ? '+${formatMoney(finish.pricePerCopy)}/$unit' : 'Included'),
            ],
          ),
        ),
    ];
  }
}

/// A labelled block inside the expanded card.
class _Section extends StatelessWidget {
  const _Section({required this.label, required this.child, this.hint});
  final String label;
  final String? hint;
  final Widget child;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
          Semantics(header: true, child: PbText(label, variant: TextVariant.subheadStrong)),
          const SizedBox(width: 8),
          Expanded(
            child: AnimatedSwitcher(
              duration: Motion.of(context, Motion.press),
              child: hint != null ? PbText(hint!, key: ValueKey(hint), variant: TextVariant.caption, tone: TextTone.textTertiary, align: TextAlign.right) : const SizedBox.shrink(),
            ),
          ),
        ]),
        const SizedBox(height: 10),
        child,
      ]);
}
