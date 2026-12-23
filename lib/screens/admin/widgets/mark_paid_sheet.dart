import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_error.dart';
import '../../../core/api/json.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../ui/ui.dart';
import '../data/admin_api.dart';
import '../data/admin_format.dart';

class _MarkPaidModel extends SheetForm {
  final reference = TextEditingController();
  final note = TextEditingController();
  bool done = false;

  @override
  void dispose() {
    reference.dispose();
    note.dispose();
    super.dispose();
  }
}

/// Record a payout made outside RazorpayX (bank transfer / UPI) with its bank reference (expoPrintbotApp
/// components/admin/MarkPaidSheet.tsx, §13.5). Shows a check when the server accepts it, then closes.
Future<void> showMarkPaidSheet(BuildContext context, WidgetRef ref, Json payout) async {
  final model = _MarkPaidModel();
  final shopName = asString(payout['business_legal_name']);
  final bankLast4 = asString(payout['bank_last4']);

  Future<void> submit(BuildContext sheetContext) async {
    final reduced = Motion.reduced(sheetContext);
    final reference = model.reference.text.trim();
    if (reference.length < 4 || reference.length > 64) {
      model.update(() {
        model.error = 'Enter the bank or UTR reference (4–64 characters).';
        model.shake++;
      });
      return;
    }
    model.update(() {
      model.saving = true;
      model.error = null;
    });
    try {
      final note = model.note.text.trim();
      await adminMutation(ref, (api) => api.markPayoutPaid('${payout['id']}', reference: reference, note: note.isEmpty ? null : note));
      model.update(() {
        model.saving = false;
        model.done = true;
      });
      Toasts.success('Payout marked as paid', description: '${shopName ?? 'Shop'} · ${formatMoneyFixed(payout['amount'])}');
      FocusManager.instance.primaryFocus?.unfocus();
      await Future<void>.delayed(reduced ? const Duration(milliseconds: 400) : const Duration(milliseconds: 900));
      if (sheetContext.mounted) Navigator.of(sheetContext).pop();
    } catch (cause) {
      model.update(() {
        model.saving = false;
        model.error = asApiError(cause).message;
        model.shake++;
      });
    }
  }

  await showPbSheet<void>(
    context,
    title: 'Mark as paid',
    builder: (sheetContext) => _MarkPaidBody(model: model, payout: payout, shopName: shopName, bankLast4: bankLast4),
    listenable: model,
    footer: (context) => AnimatedOpacity(
      duration: Motion.of(context, Motion.press),
      opacity: model.done ? 0.4 : 1,
      child: PbButton(
        label: 'Mark ${formatMoneyFixed(payout['amount'])} as paid',
        size: ButtonSize.lg,
        loading: model.saving,
        fullWidth: true,
        onPressed: model.done ? null : () => unawaited(submit(context)),
      ),
    ),
  );
}

class _MarkPaidBody extends StatefulWidget {
  const _MarkPaidBody({required this.model, required this.payout, this.shopName, this.bankLast4});
  final _MarkPaidModel model;
  final Json payout;
  final String? shopName, bankLast4;

  @override
  State<_MarkPaidBody> createState() => _MarkPaidBodyState();
}

class _MarkPaidBodyState extends State<_MarkPaidBody> {
  @override
  void dispose() {
    widget.model.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final model = widget.model;
    final amount = formatMoneyFixed(widget.payout['amount']);
    final bank = widget.bankLast4;
    return ListenableBuilder(
      listenable: model,
      builder: (context, _) => SmoothSwitcher(
        child: model.done
            ? Padding(
                key: const ValueKey('done'),
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Center(child: SuccessCheck(size: 72, haptic: false, discColor: p.successSubtle, checkColor: p.success)),
              )
            : Padding(
                key: const ValueKey('form'),
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
                  Semantics(
                    container: true,
                    label: '${widget.shopName ?? 'Shop'}, $amount${bank != null ? ', account ending $bank' : ''}',
                    excludeSemantics: true,
                    child: Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(color: p.surfaceSunken, borderRadius: BorderRadius.circular(context.radii.panel)),
                      child: Row(children: [
                        const IconTile(LucideIcons.landmark, size: 40),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            PbText(widget.shopName ?? 'Shop', variant: TextVariant.subheadStrong, maxLines: 2),
                            if (bank != null) ...[const SizedBox(height: 2), PbText('Account ••$bank', variant: TextVariant.footnote, tone: TextTone.textSecondary, tabular: true)],
                          ]),
                        ),
                        const SizedBox(width: 12),
                        PbText(amount, variant: TextVariant.title3, tabular: true),
                      ]),
                    ),
                  ),
                  PbText(
                    'Use this after paying ${widget.shopName ?? 'the shop'} by bank transfer or UPI${bank != null ? ' to the account ending $bank' : ''}. The payout is closed and recorded in the audit log.',
                    variant: TextVariant.callout,
                    tone: TextTone.textSecondary,
                  ),
                  Shake(
                    trigger: model.shake,
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
                      PbTextField(
                        label: 'Bank / UTR reference',
                        controller: model.reference,
                        placeholder: 'e.g. HDFCN52026102412345',
                        textCapitalization: TextCapitalization.characters,
                        mono: true,
                        autofocus: true,
                        maxLength: 64,
                        onChanged: (_) {
                          if (model.error != null) model.update(() => model.error = null);
                        },
                      ),
                      PbTextField(label: 'Note (optional)', controller: model.note, placeholder: 'Paid via NEFT from the ops account', maxLines: 6, maxLength: 500),
                      if (model.error != null) PbBanner(tone: BannerTone.danger, text: model.error!),
                    ], 20)),
                  ),
                ], 20)),
              ),
      ),
    );
  }
}
