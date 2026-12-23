import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../../../core/sealed/sealed.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../ui/ui.dart';
import 'device_gate.dart';
import 'text_document_preview.dart';

class EditorBlock {
  const EditorBlock({required this.id, required this.type, required this.text});
  final String id;
  final BlockType type;
  final String text;

  EditorBlock copyWith({BlockType? type, String? text}) => EditorBlock(id: id, type: type ?? this.type, text: text ?? this.text);
}

class EditorState {
  const EditorState({required this.title, required this.paper, required this.stampSpace, required this.blocks});
  final String title;
  final PaperSize paper;
  final bool stampSpace;
  final List<EditorBlock> blocks;

  EditorState copyWith({String? title, PaperSize? paper, bool? stampSpace, List<EditorBlock>? blocks}) =>
      EditorState(title: title ?? this.title, paper: paper ?? this.paper, stampSpace: stampSpace ?? this.stampSpace, blocks: blocks ?? this.blocks);
}

var _blockCounter = 0;
String _newBlockId() => 'b${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}${_blockCounter += 1}';

EditorState toEditorState(TextDocument doc) => EditorState(
      title: doc.title,
      paper: doc.paper,
      stampSpace: doc.stampSpace,
      blocks: [
        for (final block in doc.blocks.isNotEmpty ? doc.blocks : const [Block(BlockType.paragraph, '')]) EditorBlock(id: _newBlockId(), type: block.type, text: block.text),
      ],
    );

TextDocument toTextDocument(EditorState state) {
  final title = state.title.trim();
  return TextDocument(
    title: title.length > maxTitleChars ? title.substring(0, maxTitleChars) : title,
    paper: state.paper,
    stampSpace: state.stampSpace,
    blocks: [for (final block in state.blocks) Block(block.type, block.type == BlockType.pageBreak ? '' : block.text)],
  );
}

/// A new document starts with a title and a paragraph.
EditorState starterEditorState() => toEditorState(const TextDocument(title: '', blocks: [Block(BlockType.title, ''), Block(BlockType.paragraph, '')]));

const blockLabels = {
  BlockType.title: 'Title',
  BlockType.heading: 'Heading',
  BlockType.paragraph: 'Paragraph',
  BlockType.numbered: 'Numbered clause',
  BlockType.bullet: 'Bullet',
  BlockType.signature: 'Signature',
  BlockType.pageBreak: 'Page break',
};

const _blockIcons = {
  BlockType.title: LucideIcons.type,
  BlockType.heading: LucideIcons.heading_2,
  BlockType.paragraph: LucideIcons.pilcrow,
  BlockType.numbered: LucideIcons.list_ordered,
  BlockType.bullet: LucideIcons.list,
  BlockType.signature: LucideIcons.signature,
  BlockType.pageBreak: LucideIcons.separator_horizontal,
};

const _placeholders = {
  BlockType.title: 'e.g. Rental Agreement',
  BlockType.heading: 'e.g. Terms and conditions',
  BlockType.paragraph: 'Write a paragraph',
  BlockType.numbered: 'Write a clause',
  BlockType.bullet: 'Write a point',
  BlockType.signature: 'e.g. Signature of the Tenant',
};

/// Clause numbers as printed: 1, 2, 3… restarting after each title or heading.
Map<String, int> clauseNumbers(List<EditorBlock> blocks) {
  final numbers = <String, int>{};
  var n = 0;
  for (final block in blocks) {
    if (block.type == BlockType.title || block.type == BlockType.heading) n = 0;
    if (block.type == BlockType.numbered) numbers[block.id] = n += 1;
  }
  return numbers;
}

/// The legal-document editor (expoPrintbotApp components/legal-docs/DocumentEditor.tsx): name (not printed), paper,
/// stamp space, then blocks. Each block is a multiline field with its type (tap to change), move up/down and delete;
/// add blocks at the end or below the one you're in. Fields grow as you type and the screen scrolls above the keyboard.
class DocumentEditor extends StatefulWidget {
  const DocumentEditor({super.key, required this.state, required this.onChange, this.readOnly = false, this.otherSide = 'the shop'});
  final EditorState state;
  final ValueChanged<EditorState> onChange;
  final bool readOnly;

  /// "the shop" or "the customer": who else sees the document's name.
  final String otherSide;

  @override
  State<DocumentEditor> createState() => _DocumentEditorState();
}

class _DocumentEditorState extends State<DocumentEditor> {
  late final _title = TextEditingController(text: widget.state.title);
  final _controllers = <String, TextEditingController>{};
  final _focus = <String, FocusNode>{};
  String? _focusedId;
  String? _pickingId;

  EditorState get _state => widget.state;

  TextEditingController _controllerFor(EditorBlock block) => _controllers.putIfAbsent(block.id, () => TextEditingController(text: block.text));

  FocusNode _focusFor(EditorBlock block) => _focus.putIfAbsent(block.id, () {
        final node = FocusNode();
        node.addListener(() {
          if (node.hasFocus && _focusedId != block.id && mounted) setState(() => _focusedId = block.id);
        });
        return node;
      });

  @override
  void didUpdateWidget(DocumentEditor old) {
    super.didUpdateWidget(old);
    if (_title.text != widget.state.title) _title.text = widget.state.title;
    for (final block in widget.state.blocks) {
      final controller = _controllers[block.id];
      if (controller != null && controller.text != block.text) controller.text = block.text;
    }
    // Forget fields of blocks that are gone.
    final ids = widget.state.blocks.map((b) => b.id).toSet();
    for (final id in _controllers.keys.where((id) => !ids.contains(id)).toList()) {
      _controllers.remove(id)?.dispose();
      _focus.remove(id)?.dispose();
    }
  }

  @override
  void dispose() {
    _title.dispose();
    for (final c in _controllers.values) {
      c.dispose();
    }
    for (final f in _focus.values) {
      f.dispose();
    }
    super.dispose();
  }

  void _setBlocks(List<EditorBlock> blocks) => widget.onChange(_state.copyWith(blocks: blocks));
  void _updateBlock(String id, {BlockType? type, String? text}) => _setBlocks([for (final b in _state.blocks) b.id == id ? b.copyWith(type: type, text: text) : b]);

  void _move(int index, int delta) {
    final target = index + delta;
    if (target < 0 || target >= _state.blocks.length) return;
    final next = [..._state.blocks];
    final moving = next[index];
    next[index] = next[target];
    next[target] = moving;
    Haptics.select();
    _setBlocks(next);
  }

  Future<void> _remove(EditorBlock block) async {
    if (block.text.trim().isNotEmpty) {
      final ok = await confirmAction(context, title: 'Delete this ${blockLabels[block.type]!.toLowerCase()}?', message: 'Its text will be removed.', confirmLabel: 'Delete', destructive: true);
      if (!ok || !mounted) return;
    }
    final next = _state.blocks.where((candidate) => candidate.id != block.id).toList();
    _setBlocks(next.isNotEmpty ? next : [EditorBlock(id: _newBlockId(), type: BlockType.paragraph, text: '')]);
    if (_focusedId == block.id) setState(() => _focusedId = null);
  }

  void _add(BlockType type) {
    if (_state.blocks.length >= maxBlocks) return;
    final block = EditorBlock(id: _newBlockId(), type: type, text: '');
    final at = _focusedId != null ? _state.blocks.indexWhere((candidate) => candidate.id == _focusedId) : -1;
    final next = [..._state.blocks]..insert(at >= 0 ? at + 1 : _state.blocks.length, block);
    _setBlocks(next);
    Haptics.tap();
    if (type != BlockType.pageBreak) {
      Timer(const Duration(milliseconds: 80), () {
        if (mounted) _focus[block.id]?.requestFocus();
      });
    }
  }

  TextStyle _inputStyle(BlockType type, Color color) => switch (type) {
        BlockType.title => TextStyle(fontFamily: 'Inter', fontWeight: FontWeight.w700, fontSize: 19, height: 25 / 19, color: color),
        BlockType.heading => TextStyle(fontFamily: 'Inter', fontWeight: FontWeight.w600, fontSize: 17, height: 23 / 17, color: color),
        _ => TextStyle(fontFamily: 'Inter', fontWeight: FontWeight.w400, fontSize: 16, height: 22 / 16, color: color),
      };

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final numbers = clauseNumbers(_state.blocks);
    final readOnly = widget.readOnly;

    final settings = PbCard(
      child: CardColumn(children: [
        PbTextField(
          label: 'Document name (not printed)',
          controller: _title,
          placeholder: 'e.g. Rental agreement – Flat 4B',
          maxLength: maxTitleChars,
          enabled: !readOnly,
          hint: 'Only you and ${widget.otherSide} see this name.',
          onChanged: (title) => widget.onChange(_state.copyWith(title: title.length > maxTitleChars ? title.substring(0, maxTitleChars) : title)),
        ),
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const PbText('Paper', variant: TextVariant.footnoteStrong, tone: TextTone.textSecondary),
          const SizedBox(height: 6),
          SegmentedControl<PaperSize>(
            semanticLabel: 'Paper size',
            segments: const [Segment(PaperSize.a4, 'A4'), Segment(PaperSize.legal, 'Legal')],
            value: _state.paper,
            onChanged: (paper) => readOnly ? null : widget.onChange(_state.copyWith(paper: paper)),
          ),
        ]),
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Row(children: [
            Icon(LucideIcons.stamp, size: 20, color: p.textTertiary),
            const SizedBox(width: 12),
            const Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                PbText('Leave space for the stamp on page 1'),
                PbText('Keeps the top 10 cm of page 1 blank, for stamp paper.', variant: TextVariant.footnote, tone: TextTone.textSecondary),
              ]),
            ),
            const SizedBox(width: 12),
            PbSwitch(
              semanticLabel: 'Leave space for the stamp on page 1',
              value: _state.stampSpace,
              onChanged: readOnly ? null : (stampSpace) => widget.onChange(_state.copyWith(stampSpace: stampSpace)),
            ),
          ]),
        ),
      ]),
    );

    final blocks = <Widget>[];
    for (var index = 0; index < _state.blocks.length; index++) {
      final block = _state.blocks[index];
      final label = block.type == BlockType.numbered ? '${blockLabels[BlockType.numbered]} ${numbers[block.id] ?? ''}'.trim() : blockLabels[block.type]!;
      final focused = _focusedId == block.id;
      final picking = _pickingId == block.id;
      blocks.add(Padding(
        key: ValueKey(block.id),
        padding: context.gutter,
        child: AnimatedContainer(
          duration: Motion.of(context, Motion.press),
          decoration: BoxDecoration(
            color: p.surface,
            borderRadius: BorderRadius.circular(context.radii.card),
            border: Border.all(color: focused ? p.accent : p.border, width: focused ? 1.5 : 1),
          ),
          child: SurfaceScope(
            level: SurfaceLevel.surface,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Padding(
                padding: const EdgeInsets.only(left: 12, right: 4, top: 4),
                child: Row(children: [
                  Pressable(
                    semanticLabel: '$label. Change block type',
                    excludeChildSemantics: true,
                    onPressed: readOnly ? null : () => setState(() => _pickingId = picking ? null : block.id),
                    builder: (context, pressed) => Container(
                      constraints: const BoxConstraints(minHeight: 32),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      decoration: BoxDecoration(color: pressed ? p.border : p.surfaceSunken, borderRadius: BorderRadius.circular(context.radii.control)),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(_blockIcons[block.type], size: 16, color: p.textSecondary),
                        const SizedBox(width: 6),
                        PbText(label, variant: TextVariant.footnoteStrong, tone: TextTone.textSecondary),
                        if (!readOnly) ...[const SizedBox(width: 6), Icon(LucideIcons.chevron_down, size: 14, color: p.textTertiary)],
                      ]),
                    ),
                  ),
                  const Spacer(),
                  if (!readOnly) ...[
                    PbIconButton(icon: LucideIcons.arrow_up, label: 'Move $label up', size: 18, onPressed: index == 0 ? null : () => _move(index, -1)),
                    PbIconButton(icon: LucideIcons.arrow_down, label: 'Move $label down', size: 18, onPressed: index == _state.blocks.length - 1 ? null : () => _move(index, 1)),
                    PbIconButton(icon: LucideIcons.trash, label: 'Delete $label', size: 18, tone: IconButtonTone.destructive, onPressed: () => _remove(block)),
                  ],
                ]),
              ),
              AnimatedSize(
                duration: Motion.of(context, const Duration(milliseconds: 200)),
                curve: Motion.ease,
                alignment: Alignment.topCenter,
                child: picking
                    ? Padding(
                        padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: ChipGroup(children: [
                            for (final type in blockTypes)
                              PbChip(
                                label: blockLabels[type]!,
                                selected: block.type == type,
                                onPressed: () {
                                  _updateBlock(block.id, type: type);
                                  setState(() => _pickingId = null);
                                },
                              ),
                          ]),
                        ),
                      )
                    : const SizedBox(width: double.infinity),
              ),
              if (block.type == BlockType.pageBreak)
                Semantics(
                  container: true,
                  label: 'Page break: what follows starts on a new page',
                  excludeSemantics: true,
                  child: const Padding(
                    padding: EdgeInsets.all(16),
                    child: Row(children: [
                      Expanded(child: DashedRule()),
                      SizedBox(width: 8),
                      PbText('Next block starts on a new page', variant: TextVariant.footnote, tone: TextTone.textTertiary),
                      SizedBox(width: 8),
                      Expanded(child: DashedRule()),
                    ]),
                  ),
                )
              else
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    if (block.type == BlockType.numbered || block.type == BlockType.bullet) ...[
                      SizedBox(
                        width: 24,
                        child: Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: PbText(block.type == BlockType.numbered ? '${numbers[block.id] ?? 1}.' : '•', tone: TextTone.textSecondary),
                        ),
                      ),
                      const SizedBox(width: 6),
                    ],
                    Expanded(
                      child: Semantics(
                        label: label,
                        textField: true,
                        child: TextField(
                          controller: _controllerFor(block),
                          focusNode: _focusFor(block),
                          readOnly: readOnly,
                          maxLines: null,
                          minLines: 1,
                          keyboardType: TextInputType.multiline,
                          textCapitalization: TextCapitalization.sentences,
                          maxLength: maxBlockChars,
                          maxLengthEnforcement: MaxLengthEnforcement.enforced,
                          cursorColor: p.accent,
                          textAlign: block.type == BlockType.title || block.type == BlockType.signature ? TextAlign.center : TextAlign.start,
                          style: _inputStyle(block.type, p.text),
                          onChanged: (text) => _updateBlock(block.id, text: text.length > maxBlockChars ? text.substring(0, maxBlockChars) : text),
                          decoration: InputDecoration(
                            isDense: true,
                            filled: false,
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            disabledBorder: InputBorder.none,
                            counterText: '',
                            hintText: _placeholders[block.type],
                            hintStyle: _inputStyle(block.type, p.textTertiary),
                            constraints: const BoxConstraints(minHeight: 44),
                            contentPadding: const EdgeInsets.symmetric(vertical: 8),
                          ),
                        ),
                      ),
                    ),
                  ]),
                ),
              if (block.type == BlockType.signature)
                Transform.translate(
                  offset: const Offset(0, -6),
                  child: const Padding(
                    padding: EdgeInsets.fromLTRB(16, 0, 16, 6),
                    child: PbText('Prints a signature line with this text under it, on the right.', variant: TextVariant.caption, tone: TextTone.textTertiary),
                  ),
                ),
            ]),
          ),
        ),
      ));
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
      settings,
      ...blocks,
      if (!readOnly)
        Padding(
          padding: context.gutter,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Icon(LucideIcons.plus, size: 18, color: p.textSecondary),
              const SizedBox(width: 8),
              Semantics(header: true, child: PbText(_focusedId != null ? 'Add below the selected block' : 'Add a block', variant: TextVariant.headline)),
            ]),
            const SizedBox(height: 10),
            ChipGroup(children: [for (final type in blockTypes) PbChip(label: blockLabels[type]!, onPressed: () => _add(type))]),
          ]),
        ),
    ], 12));
  }
}
