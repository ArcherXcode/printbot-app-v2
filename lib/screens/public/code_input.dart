import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme/app_theme.dart';
import '../../core/theme/tokens.dart';
import '../../features/auth/signup_rules.dart';
import '../../ui/ui.dart';

/// Six large digit boxes backed by one hidden input, so the keyboard's one-time-code autofill works
/// (expoPrintbotApp components/auth/CodeInput.tsx). v4: filled `surfaceSunken` boxes, radius 12; the next box gets a
/// white fill and a 2 pt brand ring; errors a danger ring. Digits pop in as they're typed.
class CodeInput extends StatefulWidget {
  const CodeInput({
    super.key,
    required this.value,
    required this.onChanged,
    this.length = 6,
    this.error = false,
    this.autofocus = false,
    this.onComplete,
    this.label = 'Verification code',
    this.focusNode,
  });

  final String value;
  final ValueChanged<String> onChanged;
  final int length;
  final bool error, autofocus;

  /// Called with the code each time all the boxes are filled (typed or pasted).
  final ValueChanged<String>? onComplete;
  final String label;
  final FocusNode? focusNode;

  @override
  State<CodeInput> createState() => _CodeInputState();
}

class _CodeInputState extends State<CodeInput> {
  late final _controller = TextEditingController(text: widget.value);
  late final FocusNode _focus = widget.focusNode ?? FocusNode();

  @override
  void initState() {
    super.initState();
    _controller.addListener(_keepCaretAtEnd);
  }

  /// Digits always go on the end, wherever the hidden field was tapped.
  void _keepCaretAtEnd() {
    final end = TextSelection.collapsed(offset: _controller.text.length);
    if (_controller.selection != end) _controller.selection = end;
  }

  @override
  void didUpdateWidget(CodeInput old) {
    super.didUpdateWidget(old);
    // The screen owns the value (it clears it after a wrong code).
    if (widget.value != _controller.text) {
      _controller.value = TextEditingValue(text: widget.value, selection: TextSelection.collapsed(offset: widget.value.length));
    }
  }

  @override
  void dispose() {
    _controller
      ..removeListener(_keepCaretAtEnd)
      ..dispose();
    if (widget.focusNode == null) _focus.dispose();
    super.dispose();
  }

  void _changed(String text) {
    final next = sanitizeCode(text, widget.length);
    if (next != text) _controller.value = TextEditingValue(text: next, selection: TextSelection.collapsed(offset: next.length));
    widget.onChanged(next);
    if (next.length == widget.length) widget.onComplete?.call(next);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final digits = widget.value.split('');
    final duration = Motion.of(context, Motion.press);
    final digitStyle = PbText.styleOf(context, TextVariant.monoStrong, color: p.text, tabular: true).copyWith(fontSize: 28, height: 34 / 28, fontWeight: FontWeight.w700);

    Widget box(int index) {
      final active = index == digits.length;
      final digit = index < digits.length ? digits[index] : '';
      return AnimatedContainer(
        duration: duration,
        curve: Motion.ease,
        constraints: const BoxConstraints(minHeight: 60, maxWidth: 54),
        width: double.infinity,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: active ? p.surface : p.surfaceSunken,
          borderRadius: BorderRadius.circular(context.radii.tile),
          border: Border.all(color: widget.error ? p.danger : (active ? p.accent : Colors.transparent), width: 2),
        ),
        child: AnimatedSwitcher(
          duration: duration,
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: ScaleTransition(scale: Tween<double>(begin: 0.7, end: 1).animate(animation), child: child),
          ),
          child: Text(
            digit,
            key: ValueKey('$index:$digit'),
            style: digitStyle,
            textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.2),
          ),
        ),
      );
    }

    return Stack(children: [
      ExcludeSemantics(
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          for (var i = 0; i < widget.length; i++) ...[
            if (i > 0) const SizedBox(width: 8),
            Flexible(child: box(i)),
          ],
        ]),
      ),
      // The real input lies invisibly over the boxes: a tap anywhere focuses it and brings the keyboard back (also after
      // Android's Back hid it), and screen readers find one text field with the label.
      Positioned.fill(
        child: Opacity(
          opacity: 0,
          alwaysIncludeSemantics: true,
          child: Semantics(
            container: true,
            label: widget.label,
            child: TextField(
              controller: _controller,
              focusNode: _focus,
              autofocus: widget.autofocus,
              onChanged: _changed,
              keyboardType: TextInputType.number,
              autofillHints: const [AutofillHints.oneTimeCode],
              inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(widget.length)],
              showCursor: false,
              enableInteractiveSelection: false,
              autocorrect: false,
              enableSuggestions: false,
              expands: true,
              maxLines: null,
              style: const TextStyle(color: Colors.transparent, fontSize: 1),
              decoration: const InputDecoration.collapsed(hintText: null),
            ),
          ),
        ),
      ),
    ]);
  }
}
