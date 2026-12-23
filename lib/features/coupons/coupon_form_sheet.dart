import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:flutter_riverpod/misc.dart' show ProviderListenable;

import '../../core/theme/app_theme.dart';
import '../../core/api/api_error.dart';
import '../../core/api/json.dart';
import '../../core/format.dart';
import '../../core/theme/tokens.dart';
import '../../data/models.dart' show cleanCouponCode;
import '../../ui/ui.dart';
import '../checkout/rules.dart' show serviceFallbackLabels;
import 'coupons.dart';

/// `shop`: the shop's own offer (it gives the discount, at its shop). `admin`: a PrintBot coupon (any shop).
enum CouponAudience { shop, admin }

class _Copy {
  const _Copy({required this.noun, required this.firstOrder, required this.listed, required this.listedHint, required this.info});
  final String noun, firstOrder, listed, listedHint, info;
}

const _copy = {
  CouponAudience.shop: _Copy(
    noun: 'offer',
    firstOrder: 'First order at your shop only',
    listed: 'Show on your shop page',
    listedHint: 'Off: it works only when a customer types the code.',
    info: "You give this discount: it comes off the order's price, and your fees are on what the customer pays.",
  ),
  CouponAudience.admin: _Copy(
    noun: 'coupon',
    firstOrder: 'First PrintBot order only',
    listed: 'Show on shop pages and at checkout',
    listedHint: 'Off: it works only when a customer types the code.',
    info: 'PrintBot pays this discount: shops are paid as if the customer paid the full price.',
  ),
};

/// Sends the form: creates a coupon ([id] null) or changes one, and returns the saved coupon (its `code` and `summary`
/// go in the toast). Throws the API's error to show it in the form.
typedef CouponSave = Future<Json> Function(String? id, Json payload);

/// Opens the form; [coupon] null creates a new one. [save] goes through the area's own API (the shop's
/// `/vendor/coupons`, admin's `/admin/coupons`), which also reloads its list. A shop passes [shopServices] (its service
/// settings) so it picks among the services it offers; PrintBot's coupons can name any.
Future<void> showCouponForm(
  BuildContext context, {
  Json? coupon,
  CouponAudience audience = CouponAudience.shop,
  required CouponSave save,
  ProviderListenable<AsyncValue<List<Json>>>? shopServices,
}) =>
    openPbSheet<void>(context, (_) => CouponFormSheet(coupon: coupon, audience: audience, save: save, shopServices: shopServices));

/// Create or change an offer (shops) or a PrintBot coupon (admins) (expoPrintbotApp components/coupons/
/// CouponFormSheet.tsx): the code (new ones only), % or ₹ off, the cap for a percentage, the least order, services,
/// first order only, uses per customer and in all, when it starts and ends, and whether customers see it listed. The
/// API's own message shows when it says no; a refused form shakes.
class CouponFormSheet extends ConsumerStatefulWidget {
  const CouponFormSheet({super.key, this.coupon, this.audience = CouponAudience.shop, required this.save, this.shopServices});
  final Json? coupon;
  final CouponAudience audience;
  final CouponSave save;
  final ProviderListenable<AsyncValue<List<Json>>>? shopServices;

  @override
  ConsumerState<CouponFormSheet> createState() => _CouponFormSheetState();
}

String _text(Object? value) => value == null ? '' : (value is num && value == value.roundToDouble() ? '${value.round()}' : '$value');

class _CouponFormSheetState extends ConsumerState<CouponFormSheet> {
  late final Json? _coupon = widget.coupon;
  late final _code = TextEditingController(text: '${_coupon?['code'] ?? ''}');
  late final _value = TextEditingController(text: _text(_coupon?['discount_value']));
  late final _maxDiscount = TextEditingController(text: _text(_coupon?['max_discount']));
  late final _minOrder = TextEditingController(text: (toFiniteNumber(_coupon?['min_order']) ?? 0) > 0 ? _text(_coupon?['min_order']) : '');
  late final _usageLimit = TextEditingController(text: _text(_coupon?['usage_limit']));
  late String _type = _coupon?['discount_type'] == 'flat' ? 'flat' : 'percent';
  late List<String> _services = [for (final s in (_coupon?['service_types'] is List ? _coupon!['service_types'] as List : const [])) '$s'];
  late bool _firstOrderOnly = asBool(_coupon?['first_order_only']) ?? false;
  late int _perCustomer = asInt(_coupon?['per_customer_limit']) ?? 1;
  late StartChoice _starts = asString(_coupon?['starts_at']) != null ? StartChoice.keep : StartChoice.now;
  late EndChoice _ends = asString(_coupon?['ends_at']) != null ? EndChoice.keep : EndChoice.none;
  late bool _listed = asBool(_coupon?['listed']) ?? true;
  String? _error, _codeError;
  bool _saving = false;
  int _shake = 0;

  bool get _editing => _coupon != null;
  _Copy get _c => _copy[widget.audience]!;

  @override
  void dispose() {
    for (final controller in [_code, _value, _maxDiscount, _minOrder, _usageLimit]) {
      controller.dispose();
    }
    super.dispose();
  }

  void _set(VoidCallback change) => setState(() {
        change();
        _error = null;
      });

  void _refuse({String? error, String? codeError}) => setState(() {
        _error = error ?? _error;
        _codeError = codeError ?? _codeError;
        _shake++;
      });

  Future<void> _submit() async {
    if (_saving) return;
    final percent = _type == 'percent';
    final value = readAmount(_value.text);
    final maxDiscount = readAmount(_maxDiscount.text);
    final minOrder = _minOrder.text.trim().isEmpty ? 0.0 : readAmount(_minOrder.text);
    final usageLimit = _usageLimit.text.trim().isEmpty ? null : readCount(_usageLimit.text);
    final valueError = _valueError(value, percent);
    if (!_editing && !RegExp(r'^[A-Z0-9]{4,20}$').hasMatch(_code.text)) return _refuse(codeError: 'Use 4 to 20 letters and digits.');
    if (value == null || valueError != null) return _refuse(error: percent ? 'Enter the percentage off, from 1 to 100.' : 'Enter the amount off in rupees.');
    if (percent && _maxDiscount.text.trim().isNotEmpty && (maxDiscount == null || maxDiscount < 1)) return _refuse(error: 'Enter the most it takes off in rupees, or leave it empty.');
    if (minOrder == null) return _refuse(error: 'Enter the minimum order in rupees, or leave it empty.');
    if (_usageLimit.text.trim().isNotEmpty && (usageLimit == null || usageLimit < 1)) return _refuse(error: 'Enter how many times it can be used in all, or leave it empty.');

    num n(double v) => v == v.roundToDouble() ? v.round() : v;
    final rules = <String, Object?>{
      'discount_type': _type,
      'discount_value': n(value),
      'max_discount': percent && _maxDiscount.text.trim().isNotEmpty ? n(maxDiscount!) : null,
      'min_order': n(minOrder),
      'service_types': _services.isNotEmpty ? _services : null,
      'first_order_only': _firstOrderOnly,
      'per_customer_limit': _perCustomer,
      'usage_limit': usageLimit,
      'listed': _listed,
    };
    // An unchanged end date isn't sent: the API refuses one in the past, which an ended offer has.
    if (_ends != EndChoice.keep) rules['ends_at'] = endsAt(_ends, _runsFrom)?.toUtc().toIso8601String();
    if (_starts != StartChoice.keep) rules['starts_at'] = startsAt(_starts)?.toUtc().toIso8601String();

    final navigator = Navigator.of(context);
    setState(() => _saving = true);
    try {
      final saved = _editing ? await widget.save('${_coupon!['id']}', rules) : await widget.save(null, {...rules, 'code': _code.text, 'is_active': true});
      Toasts.success(_editing ? '${saved['code']} updated' : '${saved['code']} created', description: asString(saved['summary']));
      navigator.pop();
    } catch (cause) {
      final mapped = asApiError(cause);
      if (!mounted) return;
      if (mapped.reason == 'COUPON_CODE_TAKEN') {
        _refuse(codeError: mapped.message);
      } else {
        _refuse(error: mapped.message);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String? _valueError(double? value, bool percent) {
    if (_value.text.trim().isEmpty) return null;
    if (value == null || value < 1) return 'Use a number like 10 or 12.5.';
    if (percent && value > 100) return 'At most 100%.';
    return null;
  }

  DateTime? get _startPreview => _starts == StartChoice.keep ? asDate(_coupon?['starts_at']) : startsAt(_starts);

  /// "In 1 week" and the rest count from the day it starts.
  bool get _startsLater => _startPreview?.isAfter(DateTime.now()) ?? false;

  DateTime get _runsFrom => _startsLater ? _startPreview! : DateTime.now();

  @override
  Widget build(BuildContext context) {
    final percent = _type == 'percent';
    final valueError = _valueError(readAmount(_value.text), percent);
    final startsLater = _startsLater;
    final endPreview = _ends == EndChoice.keep ? asDate(_coupon?['ends_at']) : endsAt(_ends, _runsFrom);
    final offered = widget.audience == CouponAudience.shop && widget.shopServices != null
        ? ref.watch(widget.shopServices!).value?.where((entry) => asBool(entry['is_enabled']) == true).map((entry) => '${entry['service_type']}').toSet()
        : null;
    // A shop picks among the services it offers (keeping any the offer already names); PrintBot's coupons can name any.
    final services = serviceOrder.where((service) => offered == null || offered.contains(service) || _services.contains(service)).toList();

    Widget group(String title, List<Widget> children) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
          Semantics(header: true, child: PbText(title, variant: TextVariant.headline)),
          ...children,
        ], 12));

    return PbSheet(
      title: _editing ? 'Edit ${_coupon!['code']}' : 'New ${_c.noun}',
      footer: PbButton(label: _editing ? 'Save changes' : 'Create ${_c.noun}', size: ButtonSize.lg, fullWidth: true, loading: _saving, onPressed: _submit),
      children: [
        Padding(
          padding: context.gutter,
          child: Shake(
            trigger: _shake == 0 ? null : _shake,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
              if (_error != null) PbBanner(key: ValueKey(_error), tone: BannerTone.danger, text: _error!),
              if (!_editing) PbBanner(tone: BannerTone.info, text: _c.info),
              if (!_editing)
                PbTextField(
                  label: 'Code',
                  mono: true,
                  controller: _code,
                  placeholder: 'SAVE20',
                  textCapitalization: TextCapitalization.characters,
                  maxLength: 24,
                  error: _codeError,
                  hint: "4 to 20 letters and digits. Customers type this, in any case. It can't be changed later.",
                  onChanged: (next) {
                    final clean = cleanCouponCode(next);
                    final limited = clean.length > 20 ? clean.substring(0, 20) : clean;
                    if (limited != next) _code.value = TextEditingValue(text: limited, selection: TextSelection.collapsed(offset: limited.length));
                    _set(() => _codeError = null);
                  },
                ),
              group('Discount', [
                SegmentedControl<String>(
                  semanticLabel: 'Discount type',
                  segments: const [Segment('percent', '% off'), Segment('flat', '₹ off')],
                  value: _type,
                  onChanged: (next) => _set(() => _type = next),
                ),
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(
                    child: PbTextField(
                      label: percent ? 'Percent off' : 'Amount off (₹)',
                      controller: _value,
                      placeholder: percent ? '15' : '20',
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      error: valueError,
                      onChanged: (_) => _set(() {}),
                    ),
                  ),
                  if (percent) ...[
                    const SizedBox(width: 12),
                    Expanded(
                      child: PbTextField(
                        label: 'Up to (₹)',
                        controller: _maxDiscount,
                        placeholder: 'No cap',
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        onChanged: (_) => _set(() {}),
                      ),
                    ),
                  ],
                ]),
                PbTextField(
                  label: 'Minimum order (₹)',
                  controller: _minOrder,
                  placeholder: 'Any order',
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  hint: 'The order value before the discount. Customers always pay at least ₹1.',
                  onChanged: (_) => _set(() {}),
                ),
              ]),
              group('Services', [
                ChipGroup(children: [
                  PbChip(label: 'All services', checkbox: true, selected: _services.isEmpty, onPressed: () => _set(() => _services = [])),
                  for (final service in services)
                    PbChip(
                      label: serviceFallbackLabels[service] ?? service,
                      checkbox: true,
                      selected: _services.contains(service),
                      onPressed: () => _set(() => _services = _services.contains(service) ? _services.where((s) => s != service).toList() : [..._services, service]),
                    ),
                ]),
              ]),
              group('Starts', [
                ChipGroup(children: [
                  if (asString(_coupon?['starts_at']) != null)
                    PbChip(label: 'Keep (${formatDate(_coupon!['starts_at'])})', selected: _starts == StartChoice.keep, onPressed: () => _set(() => _starts = StartChoice.keep)),
                  PbChip(label: 'Right away', selected: _starts == StartChoice.now, onPressed: () => _set(() => _starts = StartChoice.now)),
                  PbChip(label: 'Tomorrow', selected: _starts == StartChoice.tomorrow, onPressed: () => _set(() => _starts = StartChoice.tomorrow)),
                  PbChip(label: 'In 1 week', selected: _starts == StartChoice.week, onPressed: () => _set(() => _starts = StartChoice.week)),
                  PbChip(label: '1st of next month', selected: _starts == StartChoice.nextMonth, onPressed: () => _set(() => _starts = StartChoice.nextMonth)),
                ]),
                if (startsLater) PbText('First day: ${formatDate(_startPreview!.toIso8601String())}.', variant: TextVariant.footnote, tone: TextTone.textTertiary),
              ]),
              group('Ends', [
                ChipGroup(children: [
                  if (asString(_coupon?['ends_at']) != null)
                    PbChip(label: 'Keep (${formatDate(_coupon!['ends_at'])})', selected: _ends == EndChoice.keep, onPressed: () => _set(() => _ends = EndChoice.keep)),
                  PbChip(label: 'No end date', selected: _ends == EndChoice.none, onPressed: () => _set(() => _ends = EndChoice.none)),
                  PbChip(label: startsLater ? 'After 1 week' : 'In 1 week', selected: _ends == EndChoice.week, onPressed: () => _set(() => _ends = EndChoice.week)),
                  PbChip(label: startsLater ? 'After 1 month' : 'In 1 month', selected: _ends == EndChoice.month, onPressed: () => _set(() => _ends = EndChoice.month)),
                  PbChip(label: startsLater ? 'End of that month' : 'End of this month', selected: _ends == EndChoice.monthEnd, onPressed: () => _set(() => _ends = EndChoice.monthEnd)),
                ]),
                AnimatedSwitcher(
                  duration: Motion.of(context, Motion.press),
                  layoutBuilder: (current, previous) => Stack(alignment: Alignment.centerLeft, children: [...previous, ?current]),
                  child: PbText(
                    endPreview != null ? 'Last day: ${formatDate(endPreview.toIso8601String())}.' : 'Runs until you pause or delete it.',
                    key: ValueKey(endPreview),
                    variant: TextVariant.footnote,
                    tone: TextTone.textTertiary,
                  ),
                ),
              ]),
            ], 20)),
          ),
        ),
        ListSection(header: 'Who can use it', children: [
          ListRow(title: _c.firstOrder, trailing: PbSwitch(semanticLabel: _c.firstOrder, value: _firstOrderOnly, onChanged: (next) => _set(() => _firstOrderOnly = next))),
          ListRow(
            title: 'Uses per customer',
            trailing: PbStepper(label: 'uses per customer', value: _perCustomer, min: 1, max: 100, compact: true, onChanged: (next) => _set(() => _perCustomer = next)),
          ),
        ]),
        Padding(
          padding: context.gutter,
          child: PbTextField(
            label: 'Uses in all',
            controller: _usageLimit,
            placeholder: 'No limit',
            keyboardType: TextInputType.number,
            hint: 'It stops working once this many orders have used it.',
            onChanged: (_) => _set(() {}),
          ),
        ),
        ListSection(footer: _c.listedHint, children: [
          ListRow(title: _c.listed, trailing: PbSwitch(semanticLabel: _c.listed, value: _listed, onChanged: (next) => _set(() => _listed = next))),
        ]),
      ],
    );
  }
}
