import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../../../core/api/api_error.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../ui/ui.dart';

/// What the sheet's body and its pinned button share (they are built apart by the sheet frame).
class _ReasonModel extends SheetForm {
  final reason = TextEditingController();
  bool done = false;

  @override
  void dispose() {
    reason.dispose();
    super.dispose();
  }
}

/// Confirm an admin action with a reason that is written to the audit log (expoPrintbotApp
/// components/admin/ReasonSheet.tsx, design principle 6). Money-moving and restricting actions require a reason of
/// 3–500 characters; [reasonRequired] false makes it an optional note. [hint] says who else is told the reason. [onConfirm] resolves when the server accepted
/// the action, or throws to show the error inline. On success the sheet shows a check for a moment, then closes and
/// returns true.
Future<bool> showReasonSheet(
  BuildContext context, {
  required String title,
  required String consequence,
  required String confirmLabel,
  bool destructive = false,
  bool reasonRequired = true,
  String? placeholder,
  String? hint,
  required Future<void> Function(String reason) onConfirm,
}) async {
  final model = _ReasonModel();

  Future<void> submit(BuildContext sheetContext) async {
    final reduced = Motion.reduced(sheetContext);
    final trimmed = model.reason.text.trim();
    final invalid = reasonRequired ? trimmed.length < 3 : trimmed.isNotEmpty && trimmed.length < 3;
    if (invalid) {
      model.update(() {
        model.error = reasonRequired ? 'Add a reason of at least 3 characters.' : 'Make the note at least 3 characters, or leave it empty.';
        model.shake++;
      });
      return;
    }
    model.update(() {
      model.saving = true;
      model.error = null;
    });
    try {
      await onConfirm(trimmed);
      Haptics.success();
      model.update(() {
        model.saving = false;
        model.done = true;
      });
      FocusManager.instance.primaryFocus?.unfocus();
      await Future<void>.delayed(reduced ? const Duration(milliseconds: 400) : const Duration(milliseconds: 900));
      if (sheetContext.mounted) Navigator.of(sheetContext).pop(true);
    } catch (cause) {
      model.update(() {
        model.saving = false;
        model.error = asApiError(cause).message;
        model.shake++;
      });
    }
  }

  final result = await showPbSheet<bool>(
    context,
    title: title,
    builder: (sheetContext) => _ReasonBody(
      model: model,
      consequence: consequence,
      destructive: destructive,
      reasonRequired: reasonRequired,
      placeholder: placeholder,
      hint: hint,
    ),
    listenable: model,
    footer: (context) => AnimatedOpacity(
      duration: Motion.of(context, Motion.press),
      opacity: model.done ? 0.4 : 1,
      child: PbButton(
        label: confirmLabel,
        size: ButtonSize.lg,
        variant: destructive ? ButtonVariant.destructive : ButtonVariant.primary,
        loading: model.saving,
        fullWidth: true,
        onPressed: model.done ? null : () => unawaited(submit(context)),
      ),
    ),
  );
  return result ?? false;
}

class _ReasonBody extends StatefulWidget {
  const _ReasonBody({required this.model, required this.consequence, required this.destructive, required this.reasonRequired, this.placeholder, this.hint});
  final _ReasonModel model;
  final String consequence;
  final bool destructive, reasonRequired;
  final String? placeholder;

  /// Who else reads the reason, when it isn't only kept in the audit log.
  final String? hint;

  @override
  State<_ReasonBody> createState() => _ReasonBodyState();
}

class _ReasonBodyState extends State<_ReasonBody> {
  // The body owns the model: the button below may still listen while the sheet slides away (allowed after dispose).
  @override
  void dispose() {
    widget.model.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final model = widget.model;
    return ListenableBuilder(
      listenable: model,
      builder: (context, _) => SmoothSwitcher(
        child: model.done
            ? Padding(
                key: const ValueKey('done'),
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Center(child: SuccessCheck(size: 72, haptic: false, discColor: context.pb.successSubtle, checkColor: context.pb.success)),
              )
            : Padding(
                key: const ValueKey('form'),
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    IconTile(widget.destructive ? LucideIcons.triangle_exclamation_point : LucideIcons.info, tone: widget.destructive ? TileTone.danger : TileTone.brand, size: 40),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Padding(padding: const EdgeInsets.only(top: 2), child: PbText(widget.consequence, variant: TextVariant.callout, tone: TextTone.textSecondary)),
                    ),
                  ]),
                  const SizedBox(height: 20),
                  // A refused reason or a refusal from the server shakes the form (with the error haptic).
                  Shake(
                    trigger: model.shake,
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      PbTextField(
                        label: widget.reasonRequired ? 'Reason' : 'Note (optional)',
                        controller: model.reason,
                        placeholder: widget.placeholder ?? 'What happened and why',
                        maxLines: 6,
                        maxLength: 500,
                        autofocus: true,
                        textCapitalization: TextCapitalization.sentences,
                        hint: widget.hint ?? 'Recorded in the audit log with your name.',
                        onChanged: (_) {
                          if (model.error != null) model.update(() => model.error = null);
                        },
                      ),
                      if (model.error != null) ...[const SizedBox(height: 20), PbBanner(tone: BannerTone.danger, text: model.error!)],
                    ]),
                  ),
                ]),
              ),
      ),
    );
  }
}
