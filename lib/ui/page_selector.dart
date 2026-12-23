import 'package:flutter/material.dart';

import '../core/theme/app_theme.dart';
import '../core/theme/tokens.dart';
import '../data/page_selection.dart';
import 'controls.dart';
import 'foundation.dart';

/// A range without pages. (An empty string means every page.)
const _noPages = ',';

/// "All pages" / "Choose pages", a range field checked as it's typed ("Pages 1–3, 5 · 4 of 12 pages") and a tappable
/// page grid (expoPrintbotApp components/ui/PageSelector.tsx).
class PageSelector extends StatefulWidget {
  const PageSelector({super.key, required this.pageCount, required this.value, required this.onChange, this.showGrid = true});
  final int pageCount;

  /// "all" or a range like "1-3,5".
  final String? value;

  /// Also called with a range that isn't valid (yet), so the order waits until it is (`fileProblem`).
  final ValueChanged<String> onChange;

  /// Hide the number grid (when thumbnails are shown elsewhere).
  final bool showGrid;

  @override
  State<PageSelector> createState() => _PageSelectorState();
}

class _PageSelectorState extends State<PageSelector> {
  late String _mode;
  late final TextEditingController _text;
  String? _error;

  /// Values emitted here; anything else came from outside (thumbnail taps) and is mirrored.
  String? _emitted;

  PageSelectionResult get _parsed => parsePageSelection(widget.value, widget.pageCount < 1 ? 1 : widget.pageCount);
  Set<int> get _selected => switch (_parsed) {
        PagesOk(:final pages) => pages.toSet(),
        PagesError() => <int>{},
      };
  bool get _isAll {
    final value = widget.value;
    final parsed = _parsed;
    return value == null || value.isEmpty || value == 'all' || (parsed is PagesOk && parsed.pages.length == widget.pageCount);
  }

  @override
  void initState() {
    super.initState();
    _emitted = widget.value;
    _mode = _isAll ? 'all' : 'choose';
    _text = TextEditingController(text: _isAll || widget.value == _noPages ? '' : widget.value ?? '');
    final parsed = _parsed;
    _error = parsed is PagesError ? parsed.message : null;
  }

  @override
  void didUpdateWidget(PageSelector old) {
    super.didUpdateWidget(old);
    if (widget.value == _emitted) return;
    _emitted = widget.value;
    final all = widget.value == null || widget.value == 'all';
    _mode = all ? 'all' : 'choose';
    _text.text = all ? '' : widget.value ?? '';
    _error = widget.value == '' ? 'Choose at least one page' : null;
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _emit(String next) {
    _emitted = next;
    widget.onChange(next);
  }

  void _commit(Iterable<int> pages) {
    final next = formatPageSelection(pages, widget.pageCount);
    if (next.isEmpty) {
      setState(() => _error = 'Choose at least one page');
      return;
    }
    setState(() => _error = null);
    _emit(next);
  }

  void _toggle(int page) {
    Haptics.select();
    final next = {..._selected};
    if (!next.remove(page)) next.add(page);
    final formatted = formatPageSelection(next, widget.pageCount);
    _text.text = formatted == 'all' ? '1-${widget.pageCount}' : formatted;
    _commit(next);
  }

  void _onText(String input) {
    if (input.trim().isEmpty) {
      setState(() => _error = 'Type the pages you want, e.g. 1-3, 5');
      _emit(_noPages);
      return;
    }
    final result = parsePageSelection(input, widget.pageCount);
    switch (result) {
      case PagesOk(:final pages):
        setState(() => _error = null);
        _emit(pages.length == widget.pageCount ? 'all' : formatPageSelection(pages, widget.pageCount));
      case PagesError(:final message):
        setState(() => _error = message);
        _emit(input);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final selected = _selected;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SegmentedControl<String>(
        semanticLabel: 'Pages to print',
        segments: [Segment('all', 'All ${widget.pageCount} pages'), const Segment('choose', 'Choose pages')],
        value: _mode,
        onChanged: (next) {
          final wasAll = _isAll;
          setState(() => _mode = next);
          if (next == 'all') {
            setState(() => _error = null);
            _text.text = '';
            _emit('all');
          } else if (wasAll) {
            _text.text = '1-${widget.pageCount}';
          }
        },
      ),
      AnimatedSize(
        duration: Motion.of(context, const Duration(milliseconds: 200)),
        curve: Motion.ease,
        alignment: Alignment.topCenter,
        child: _mode != 'choose'
            ? const SizedBox(width: double.infinity)
            : Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  PbTextField(
                    label: 'Pages',
                    controller: _text,
                    placeholder: 'e.g. 1-3, 5',
                    keyboardType: TextInputType.text,
                    onChanged: _onText,
                    error: _error,
                    hint: _error == null ? describePageSelection(widget.value, widget.pageCount) : null,
                  ),
                  if (widget.showGrid) ...[
                    const SizedBox(height: 12),
                    Semantics(
                      label: 'Tap pages to include or skip them',
                      explicitChildNodes: true,
                      child: Wrap(spacing: 8, runSpacing: 8, children: [
                        for (var page = 1; page <= widget.pageCount; page++)
                          Builder(builder: (context) {
                            final on = selected.contains(page);
                            final number = page;
                            return Semantics(
                              checked: on,
                              child: Pressable(
                                semanticLabel: 'Page $number',
                                excludeChildSemantics: true,
                                onPressed: () => _toggle(number),
                                builder: (context, pressed) => AnimatedContainer(
                                  duration: Motion.of(context, Motion.press),
                                  constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                                  padding: const EdgeInsets.symmetric(horizontal: 6),
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: on ? p.accentSubtle : (pressed ? p.surfaceSunken : p.surface),
                                    borderRadius: BorderRadius.circular(context.radii.control),
                                    border: Border.all(color: on ? p.accent : p.borderStrong),
                                  ),
                                  child: PbText('$number', variant: on ? TextVariant.subheadStrong : TextVariant.subhead, tone: on ? TextTone.accentText : TextTone.textSecondary, tabular: true, maxScale: 1.4),
                                ),
                              ),
                            );
                          }),
                      ]),
                    ),
                  ],
                ]),
              ),
      ),
    ]);
  }
}
