import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_error.dart';
import '../../../core/api/json.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../ui/ui.dart';
import '../data/vendor_api.dart';
import '../labels/label.dart' show spacedCode;
import '../logic/vendor_format.dart';

const _codeLength = 6;

/// Verify a 6-digit pickup code (expoPrintbotApp components/vendor/VerifyCodeSheet.tsx). From the board's header the
/// shop only types the code (`POST /vendor/orders/verify-pickup`, the server finds the order); from an order it checks
/// that order (`POST /orders/:id/verify-otp`). Six large digit boxes over a hidden field; the sixth digit submits. A
/// wrong code shakes the boxes and says why; the right one turns the sheet into "Collected" with a drawn check.
Future<void> showVerifyCodeSheet(BuildContext context, {required List<Json> readyOrders, String? orderId}) =>
    openPbSheet<void>(context, (_) => VerifyCodeSheet(readyOrders: readyOrders, orderId: orderId));

class VerifyCodeSheet extends ConsumerStatefulWidget {
  const VerifyCodeSheet({super.key, required this.readyOrders, this.orderId});

  /// Orders waiting for pickup (READY).
  final List<Json> readyOrders;

  /// Pre-selected order (row action or ticket). Without it the server finds the order from the code.
  final String? orderId;

  @override
  ConsumerState<VerifyCodeSheet> createState() => _VerifyCodeSheetState();
}

class _VerifyCodeSheetState extends ConsumerState<VerifyCodeSheet> {
  final _input = TextEditingController();
  final _focus = FocusNode();
  Timer? _focusTimer, _poll;
  String? _error;
  bool _pending = false;
  int _shake = 0;
  ({String ref, String code, String? customerName, int? items})? _verified;

  String get _code => _input.text;

  @override
  void initState() {
    super.initState();
    // Focus once the sheet has animated in.
    _focusTimer = Timer(const Duration(milliseconds: 450), () {
      if (mounted) _focus.requestFocus();
    });
    // Too many wrong codes lock an order until the customer gets a new one: checked every 10 s while the sheet is open.
    if (widget.orderId != null) {
      _poll = pollWhile(const Duration(seconds: 10), () => mounted && _verified == null, () => ref.invalidate(vendorOrderProvider(widget.orderId!)));
    }
  }

  @override
  void dispose() {
    _focusTimer?.cancel();
    _poll?.cancel();
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  Json? get _order => widget.orderId == null ? null : widget.readyOrders.where((o) => o['id'] == widget.orderId).firstOrNull;

  void _focusCode() {
    if (_focus.hasFocus) {
      // Hiding the keyboard (Android's Back) leaves the field focused; asking again shows it.
      SystemChannels.textInput.invokeMethod<void>('TextInput.show');
      return;
    }
    _focus.requestFocus();
  }

  void _onError(Object error) {
    // The API says which it is: a wrong code (and how many tries are left), a locked or expired one, or what to do.
    setState(() {
      _error = asApiError(error).message;
      _input.clear();
      _shake++;
    });
    if (widget.orderId != null) ref.invalidate(vendorOrderProvider(widget.orderId!));
  }

  Future<void> _submit(String value) async {
    if (value.length != _codeLength || _pending) return;
    final container = ProviderScope.containerOf(context, listen: false);
    final api = ref.read(vendorApiProvider);
    setState(() {
      _error = null;
      _pending = true;
    });
    try {
      if (widget.orderId != null) {
        await api.verifyOrderOtp(widget.orderId!, value);
        invalidateVendorOrder(container, widget.orderId!);
        _done((ref: orderRef(widget.orderId), code: value, customerName: asString(_order?['customer_name']), items: null));
      } else {
        final data = await api.verifyPickupCode(value);
        final id = asString(data['order_id']);
        if (id != null) invalidateVendorOrder(container, id);
        _done((ref: asString(data['order_ref']) ?? orderRef(id), code: value, customerName: asString(data['customer_name']), items: asInt(data['item_count'])));
      }
    } on ApiError catch (error) {
      if (mounted) _onError(error);
    } catch (error) {
      if (mounted) _onError(error);
    } finally {
      if (mounted) setState(() => _pending = false);
    }
  }

  void _done(({String ref, String code, String? customerName, int? items}) verified) {
    if (!mounted) return;
    Haptics.success();
    FocusManager.instance.primaryFocus?.unfocus();
    _focus.unfocus();
    setState(() => _verified = verified);
  }

  @override
  Widget build(BuildContext context) {
    final verified = _verified;
    final locked = widget.orderId != null && asBool(ref.watch(vendorOrderProvider(widget.orderId!)).value?['otp_locked']) == true;
    return PbSheet(
      title: verified != null ? 'Collected' : 'Verify pickup code',
      cancelLabel: verified != null ? 'Close' : 'Cancel',
      children: [
        Padding(
          padding: context.gutter,
          child: SmoothSwitcher(child: verified != null ? _success(context, verified) : _form(context, locked)),
        ),
      ],
    );
  }

  Widget _success(BuildContext context, ({String ref, String code, String? customerName, int? items}) verified) {
    final p = context.pb;
    final who = verified.customerName != null ? "${firstName(verified.customerName)}'s order" : 'The order';
    final items = verified.items != null && verified.items != 0 ? ' (${verified.items} ${verified.items == 1 ? 'item' : 'items'})' : '';
    return Semantics(
      key: const ValueKey('verified'),
      liveRegion: true,
      container: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: spaced([
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Column(
              children: [
                SizedBox(
                  height: 64,
                  child: OverflowBox(
                    maxWidth: 104,
                    maxHeight: 104,
                    child: SuccessCheck(size: 64, discColor: p.successSubtle, checkColor: p.successText, haloColor: p.success.withValues(alpha: 0.25), haptic: false),
                  ),
                ),
                const SizedBox(height: 12),
                PbText('Hand over ${verified.ref}', variant: TextVariant.title1, align: TextAlign.center),
                const SizedBox(height: 6),
                // The sticker on the package says the same.
                Semantics(
                  label: 'Code ${verified.code.split('').join(' ')}',
                  excludeSemantics: true,
                  child: Text(spacedCode(verified.code), style: TextStyle(fontFamily: 'monospace', fontSize: 30, height: 36 / 30, fontWeight: FontWeight.w700, color: p.text)),
                ),
              ],
            ),
          ),
          PbText('$who$items is marked as collected.', variant: TextVariant.callout, tone: TextTone.textSecondary, align: TextAlign.center),
          PbButton(label: 'Done', size: ButtonSize.lg, fullWidth: true, onPressed: () => Navigator.of(context).pop()),
        ], 20),
      ),
    );
  }

  Widget _form(BuildContext context, bool locked) {
    final order = _order;
    final ready = widget.readyOrders.length;
    final intro = order != null
        ? 'Order ${orderRef(order['id'])}${asString(order['customer_name']) != null ? ' · ${firstName(order['customer_name'])}' : ''}. Ask for the 6-digit code in their app.'
        : ready == 0
        ? 'Ask the customer for the 6-digit code in their app.'
        : "${ready == 1 ? '1 order is' : '$ready orders are'} ready. Enter the customer's code and we'll find the order.";
    return Column(
      key: const ValueKey('form'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: spaced([
        Row(
          children: [
            const IconTile(LucideIcons.key_round, tone: TileTone.brand, size: 48, iconSize: 24),
            const SizedBox(width: 12),
            Expanded(
              child: PbText(intro, variant: TextVariant.callout, tone: TextTone.textSecondary),
            ),
          ],
        ),
        Shake(trigger: _shake == 0 ? null : _shake, child: _boxes(context)),
        if (_error != null)
          PbBanner(key: ValueKey(_error), tone: BannerTone.danger, text: _error!)
        else if (locked)
          const PbBanner(
            tone: BannerTone.warning,
            title: 'This code is locked',
            text: 'Too many wrong codes were entered. Ask the customer to get a new pickup code in their app, then enter that one.',
          ),
        PbButton(label: 'Verify', size: ButtonSize.lg, fullWidth: true, loading: _pending, onPressed: _code.length == _codeLength ? () => _submit(_code) : null),
        if (widget.orderId != null) const PbText('5 wrong tries lock the code until the customer gets a new one.', variant: TextVariant.footnote, tone: TextTone.textTertiary),
      ], 20),
    );
  }

  Widget _boxes(BuildContext context) {
    final p = context.pb;
    final digits = _code.split('');
    final style = TextStyle(fontFamily: 'monospace', fontSize: 32, height: 38 / 32, fontWeight: FontWeight.w700, color: p.text);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _focusCode,
      child: Stack(
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              // RN: `flex: 1, maxWidth: 56`, spread with space-between.
              final wide = (constraints.maxWidth - 8 * (_codeLength - 1)) / _codeLength > 56;
              Widget box(int index) => AnimatedContainer(
                duration: Motion.of(context, Motion.press),
                curve: Motion.ease,
                width: wide ? 56 : null,
                constraints: const BoxConstraints(minHeight: 68),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: index == digits.length ? p.surface : p.surfaceSunken,
                  borderRadius: BorderRadius.circular(context.radii.tile),
                  border: Border.all(width: 2, color: _error != null ? p.danger : (index == digits.length ? p.accent : Colors.transparent)),
                ),
                child: AnimatedSwitcher(
                  duration: Motion.of(context, Motion.press),
                  transitionBuilder: (child, animation) => FadeTransition(
                    opacity: animation,
                    child: ScaleTransition(
                      scale: Tween<double>(begin: 0.7, end: 1).animate(CurvedAnimation(parent: animation, curve: Motion.ease)),
                      child: child,
                    ),
                  ),
                  child: Text(
                    index < digits.length ? digits[index] : '',
                    key: ValueKey('$index-${index < digits.length ? digits[index] : ''}'),
                    style: style,
                    textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.2),
                  ),
                ),
              );
              return ExcludeSemantics(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    for (var index = 0; index < _codeLength; index++) ...[if (index > 0 && !wide) const SizedBox(width: 8), wide ? box(index) : Expanded(child: box(index))],
                  ],
                ),
              );
            },
          ),
          Positioned(
            left: 0,
            top: 0,
            width: 1,
            height: 1,
            child: Opacity(
              opacity: 0,
              child: Semantics(
                label: 'Pickup code',
                child: TextField(
                  controller: _input,
                  focusNode: _focus,
                  keyboardType: TextInputType.number,
                  autofillHints: const [AutofillHints.oneTimeCode],
                  showCursor: false,
                  enableInteractiveSelection: false,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(_codeLength)],
                  decoration: const InputDecoration(border: InputBorder.none, counterText: '', isCollapsed: true),
                  onChanged: (text) {
                    setState(() => _error = null);
                    if (text.length == _codeLength) _submit(text);
                  },
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
