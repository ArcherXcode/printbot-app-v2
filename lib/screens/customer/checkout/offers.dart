import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/format.dart';
import '../../../core/theme/tokens.dart';
import '../../../data/models.dart';
import '../../../features/checkout/checkout_state.dart';
import '../../../features/checkout/offers.dart';
import '../../../ui/ui.dart';

/// expoPrintbotApp components/checkout/Offers.tsx.

void _applied(AppliedCoupon coupon) => Toasts.success('${coupon.code} applied', description: 'You save ${formatMoney(coupon.discount)}.');

/// Review → Offers: the coupon applied (code, what it says, "You save ₹X", Remove), or the chosen code that no longer
/// applies with the quote's reason, or else the best offer for this order with Apply; then every offer (a sheet that
/// also lists those a bigger order unlocks) and "Enter a coupon code". Nothing here says who pays for an offer.
class OffersSection extends ConsumerWidget {
  const OffersSection({super.key, required this.quote, required this.couponCode, this.updating = false});
  final Quote quote;
  final String? couponCode;
  final bool updating;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pending = ref.watch(draftQuoteProvider.select((q) => q.pendingCoupon));
    final offers = quote.offers;
    final coupon = quote.coupon;
    // The quote answers for the code it was asked about; while a new one loads, the last answer stays.
    final failed = coupon == null && couponCode != null && quote.couponError != null ? (code: couponCode!, message: quote.couponError!) : null;
    final best = coupon == null && failed == null ? offers.where((o) => o.eligible).firstOrNull : null;

    void remove() {
      Haptics.select();
      ref.read(checkoutProvider.notifier).setCouponCode(null);
    }

    Future<void> applyOffer(String code) async {
      final result = await ref.read(draftQuoteProvider.notifier).apply(code);
      if (result.ok) {
        _applied(result.coupon!);
      } else {
        Toasts.error("$code can't be used", description: result.message);
      }
    }

    final Widget? top = coupon != null
        ? OfferItem(
            key: ValueKey('applied:${coupon.code}'),
            tone: TileTone.success,
            icon: LucideIcons.ticket_check,
            code: coupon.code,
            summary: coupon.summary,
            note: 'You save ${formatMoney(coupon.discount)}',
            noteSuccess: true,
            action: PbButton(label: 'Remove', size: ButtonSize.sm, variant: ButtonVariant.secondary, semanticLabel: 'Remove ${coupon.code}', onPressed: updating ? null : remove),
          )
        : failed != null
            ? OfferItem(
                key: ValueKey('failed:${failed.code}'),
                tone: TileTone.warning,
                icon: LucideIcons.ticket_x,
                code: failed.code,
                summary: failed.message,
                action: PbButton(label: 'Remove', size: ButtonSize.sm, variant: ButtonVariant.secondary, semanticLabel: 'Remove ${failed.code}', onPressed: remove),
              )
            : best != null
                ? OfferItem(
                    key: ValueKey('best:${best.code}'),
                    tone: TileTone.brand,
                    icon: LucideIcons.ticket_percent,
                    code: best.code,
                    summary: best.summary,
                    note: 'Save ${formatMoney(best.discount)} on this order',
                    noteSuccess: true,
                    action: PbButton(
                      label: 'Apply',
                      size: ButtonSize.sm,
                      variant: ButtonVariant.tinted,
                      semanticLabel: 'Apply ${best.code}',
                      loading: pending == best.code,
                      onPressed: pending != null || updating ? null : () => applyOffer(best.code),
                    ),
                  )
                : null;

    return ListSection(
      header: 'Offers',
      footer: coupon != null || best != null ? "One offer per order. It's checked again when you pay." : null,
      children: [
        if (top != null)
          ListItem(
            padding: EdgeInsets.zero,
            child: AnimatedSwitcher(
              duration: Motion.of(context, const Duration(milliseconds: 220)),
              switchInCurve: Motion.ease,
              transitionBuilder: (child, animation) => FadeTransition(
                opacity: animation,
                child: SizeReveal(sizeFactor: animation, child: child),
              ),
              child: top,
            ),
          ),
        if (offers.isNotEmpty)
          ListRow(
            icon: LucideIcons.tickets,
            iconTone: TileTone.brand,
            title: 'See all offers',
            value: '${offers.length}',
            semanticLabel: 'See all offers, ${offers.length}',
            onPressed: () => showAllOffers(context, offers: offers, appliedCode: coupon?.code),
          ),
        ListRow(icon: LucideIcons.ticket_plus, iconTone: TileTone.brand, title: 'Enter a coupon code', onPressed: () => showCouponCodeSheet(context)),
      ],
    );
  }
}

/// Tile · code · what it says · a green or quiet line · its button.
class OfferItem extends StatelessWidget {
  const OfferItem({super.key, required this.tone, required this.icon, required this.code, required this.summary, this.note, this.noteSuccess = false, this.action, this.dim = false});
  final TileTone tone;
  final IconData icon;
  final String code, summary;
  final String? note;
  final bool noteSuccess, dim;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final text = Row(children: [
      IconTile(icon, tone: tone, size: 36, iconSize: 18),
      const SizedBox(width: 12),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          PbText(code, variant: TextVariant.monoStrong),
          const SizedBox(height: 2),
          PbText(summary, variant: TextVariant.footnote, tone: TextTone.textSecondary),
          if (note != null) ...[const SizedBox(height: 2), PbText(note!, variant: TextVariant.footnoteStrong, tone: noteSuccess ? TextTone.successText : TextTone.textTertiary)],
        ]),
      ),
      if (action != null) ...[const SizedBox(width: 12), action!],
    ]);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Opacity(
        opacity: dim ? 0.6 : 1,
        child: action == null ? Semantics(container: true, label: [code, summary, note].whereType<String>().join('. '), excludeSemantics: true, child: text) : text,
      ),
    );
  }
}

/// Every offer for this order: usable ones with Apply, then those a bigger order unlocks with what's missing.
Future<void> showAllOffers(BuildContext context, {required List<Offer> offers, required String? appliedCode}) => showPbSheet<void>(
      context,
      title: 'Offers',
      cancelLabel: 'Close',
      action: (sheet) => SheetAction(label: 'Done', onPressed: () => Navigator.of(sheet).pop()),
      builder: (_) => _AllOffers(offers: offers, appliedCode: appliedCode),
    );

class _AllOffers extends ConsumerStatefulWidget {
  const _AllOffers({required this.offers, required this.appliedCode});
  final List<Offer> offers;
  final String? appliedCode;

  @override
  ConsumerState<_AllOffers> createState() => _AllOffersState();
}

class _AllOffersState extends ConsumerState<_AllOffers> {
  String? _error;
  int _shake = 0;

  Future<void> _apply(String code) async {
    setState(() => _error = null);
    final result = await ref.read(draftQuoteProvider.notifier).apply(code);
    if (!mounted) return;
    if (!result.ok) {
      setState(() {
        _error = result.message;
        _shake++;
      });
      return;
    }
    _applied(result.coupon!);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final pending = ref.watch(draftQuoteProvider.select((q) => q.pendingCoupon));
    final usable = widget.offers.where((o) => o.eligible).toList();
    final later = widget.offers.where((o) => !o.eligible).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
      if (_error != null) Padding(padding: context.gutter, child: Shake(trigger: _shake, child: PbBanner(tone: BannerTone.danger, text: _error!))),
      if (usable.isNotEmpty)
        ListSection(header: 'For this order', footer: 'One offer per order.', children: [
          for (var i = 0; i < usable.length; i++)
            ListItem(
              padding: EdgeInsets.zero,
              child: StaggeredIn(
                index: i,
                child: Builder(builder: (context) {
                  final offer = usable[i];
                  final applied = offer.code == widget.appliedCode;
                  return OfferItem(
                    tone: applied ? TileTone.success : TileTone.brand,
                    icon: applied ? LucideIcons.ticket_check : LucideIcons.ticket_percent,
                    code: offer.code,
                    summary: offer.summary,
                    note: applied ? 'Applied · you save ${formatMoney(offer.discount)}' : 'Save ${formatMoney(offer.discount)}',
                    noteSuccess: true,
                    action: applied
                        ? null
                        : PbButton(
                            label: 'Apply',
                            size: ButtonSize.sm,
                            variant: ButtonVariant.tinted,
                            semanticLabel: 'Apply ${offer.code}',
                            loading: pending == offer.code,
                            onPressed: pending != null ? null : () => _apply(offer.code),
                          ),
                  );
                }),
              ),
            ),
        ]),
      if (later.isNotEmpty)
        ListSection(header: 'With a bigger order', children: [
          for (final offer in later)
            ListItem(padding: EdgeInsets.zero, child: OfferItem(tone: TileTone.neutral, icon: LucideIcons.ticket_percent, code: offer.code, summary: offer.summary, note: offer.reason, dim: true)),
        ]),
      if (widget.offers.isEmpty)
        Padding(
          padding: context.gutter,
          child: const PbText('No offers for this order right now. Have a code? Enter it on the Review screen.', variant: TextVariant.subhead, tone: TextTone.textSecondary),
        ),
    ], 24));
  }
}

/// Type a code (PrintBot's or this shop's): it's kept only if it applies; otherwise the reason shows under the field.
Future<void> showCouponCodeSheet(BuildContext context) {
  final form = _CouponForm();
  return showPbSheet<void>(
    context,
    title: 'Coupon code',
    builder: (_) => _CouponCodeField(form: form),
    footer: (_) => _CouponApplyButton(form: form),
  ).whenComplete(form.dispose);
}

class _CouponForm extends ChangeNotifier {
  final code = TextEditingController();
  String? error;
  int shake = 0;

  void setError(String? value) {
    error = value;
    if (value != null) shake++;
    notifyListeners();
  }

  @override
  void dispose() {
    code.dispose();
    super.dispose();
  }
}

Future<void> _submit(BuildContext context, WidgetRef ref, _CouponForm form) async {
  final code = form.code.text;
  if (code.length < minCouponLength) {
    form.setError('Codes have 4 to 20 letters and digits.');
    return;
  }
  final result = await ref.read(draftQuoteProvider.notifier).apply(code);
  if (!context.mounted) return;
  if (!result.ok) {
    form.setError(result.message);
    return;
  }
  _applied(result.coupon!);
  Navigator.of(context).pop();
}

class _CouponCodeField extends ConsumerWidget {
  const _CouponCodeField({required this.form});
  final _CouponForm form;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Padding(
        padding: context.gutter,
        child: ListenableBuilder(
          listenable: form,
          builder: (context, _) => Shake(
            trigger: form.error != null ? form.shake : null,
            child: PbTextField(
              label: 'Code',
              mono: true,
              controller: form.code,
              placeholder: 'Enter a code',
              textCapitalization: TextCapitalization.characters,
              autofocus: true,
              maxLength: 24,
              inputFormatters: const [CouponCodeFormatter()],
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _submit(context, ref, form),
              onChanged: (_) => form.setError(null),
              error: form.error,
              hint: 'A code from PrintBot or this shop. One per order.',
            ),
          ),
        ),
      );
}

class _CouponApplyButton extends ConsumerWidget {
  const _CouponApplyButton({required this.form});
  final _CouponForm form;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pending = ref.watch(draftQuoteProvider.select((q) => q.pendingCoupon));
    return ListenableBuilder(
      listenable: form.code,
      builder: (context, _) => PbButton(
        label: 'Apply',
        size: ButtonSize.lg,
        fullWidth: true,
        loading: pending != null,
        onPressed: form.code.text.isEmpty ? null : () => _submit(context, ref, form),
      ),
    );
  }
}
