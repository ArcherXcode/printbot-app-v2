import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/api/api_error.dart';
import '../../../ui/ui.dart';
import '../data/vendor_api.dart';
import '../logic/vendor_format.dart';
import '../../../features/orders/common.dart';

const _reasons = ['Printer out of order', 'Out of paper or ink', "File can't be printed", 'Shop closing early'];

/// Reject with a reason (expoPrintbotApp components/vendor/RejectSheet.tsx): the customer gets a full refund and sees
/// the reason. Pick one of four, or write your own; too short a reason shakes the form.
Future<void> showRejectSheet(BuildContext context, {required String orderId, Object? amount}) =>
    openPbSheet<void>(context, (_) => RejectSheet(orderId: orderId, amount: amount));

class RejectSheet extends ConsumerStatefulWidget {
  const RejectSheet({super.key, required this.orderId, this.amount});
  final String orderId;
  final Object? amount;

  @override
  ConsumerState<RejectSheet> createState() => _RejectSheetState();
}

class _RejectSheetState extends ConsumerState<RejectSheet> {
  final _own = TextEditingController();
  String _reason = '';
  String? _error;
  bool _pending = false;
  int _shake = 0;

  @override
  void dispose() {
    _own.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_pending) return;
    if (_reason.trim().length < 3) {
      // The shake plays the warning haptic.
      setState(() {
        _error = 'Tell the customer why in a few words.';
        _shake++;
      });
      return;
    }
    final container = ProviderScope.containerOf(context, listen: false);
    final navigator = Navigator.of(context);
    setState(() => _pending = true);
    try {
      await ref.read(vendorApiProvider).reject(widget.orderId, _reason.trim());
      invalidateVendorOrder(container, widget.orderId);
      Haptics.warning();
      Toasts.info('Order ${orderRef(widget.orderId)} rejected', description: 'The customer gets a full refund.');
      navigator.pop();
    } catch (error) {
      toastApiError(error);
      if (mounted) {
        setState(() {
          _error = asApiError(error).message;
          _shake++;
        });
      }
    } finally {
      if (mounted) setState(() => _pending = false);
    }
  }

  @override
  Widget build(BuildContext context) => PbSheet(
        title: 'Reject ${orderRef(widget.orderId)}',
        footer: PbButton(label: 'Reject and refund', size: ButtonSize.lg, variant: ButtonVariant.destructive, fullWidth: true, loading: _pending, onPressed: _submit),
        children: [
          Padding(
            padding: context.gutter,
            child: PbBanner(
              tone: BannerTone.warning,
              icon: LucideIcons.rotate_ccw,
              title: 'Full refund',
              text: 'The customer gets a full refund${widget.amount != null ? ' of ${formatPrice(widget.amount)}' : ''} and sees your reason.',
            ),
          ),
          ListSection(header: 'Reason', children: [
            for (final option in _reasons)
              ListRow(
                title: option,
                selected: _reason == option,
                onPressed: () => setState(() {
                  _reason = option;
                  _own.clear();
                }),
              ),
          ]),
          Padding(
            padding: context.gutter,
            child: Shake(
              trigger: _shake == 0 ? null : _shake,
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
                PbTextField(
                  label: 'Or write your own',
                  controller: _own,
                  placeholder: "e.g. Can't print A0 today",
                  maxLength: 200,
                  textCapitalization: TextCapitalization.sentences,
                  onChanged: (text) => setState(() => _reason = text),
                ),
                if (_error != null) PbBanner(key: ValueKey(_error), tone: BannerTone.danger, text: _error!),
              ], 12)),
            ),
          ),
        ],
      );
}
