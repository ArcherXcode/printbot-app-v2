import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_error.dart';
import '../../core/api/json.dart';
import '../../core/format.dart';
import '../../data/api.dart';
import '../../data/models.dart';
import 'checkout_state.dart';
import 'rules.dart';

/// The server's price for the draft (expoPrintbotApp lib/checkout/useDraftQuote.ts): prices only ever come from the
/// server. Re-quotes at most every 400 ms while options change; a coupon change re-quotes at once; the last quote stays
/// on screen (dimmed) while a new one loads.

/// The quote payload: the draft plus the chosen coupon code, if any.
Json? withCoupon(Json? payload, String? couponCode) => payload != null && couponCode != null ? {...payload, 'coupon_code': couponCode} : payload;

typedef QuoteFetcher = Future<Quote> Function(String vendorId, Json payload);

/// `POST /vendors/:vendor_id/catalog/quote` (replaced in tests).
final quoteFetcherProvider = Provider<QuoteFetcher>((ref) => (vendorId, payload) => ref.read(apiProvider).quote(vendorId, payload));

/// Quotes by shop and exact payload (coupon code included), fresh for 30 s (the Expo app's query cache).
abstract final class QuoteCache {
  static const fresh = Duration(seconds: 30);
  static final _entries = <String, ({DateTime at, Quote quote})>{};

  static String keyOf(String vendorId, Json payload) => '$vendorId|${jsonEncode(payload)}';
  static ({DateTime at, Quote quote})? peek(String key) => _entries[key];
  static bool isFresh(String key) {
    final entry = _entries[key];
    return entry != null && DateTime.now().difference(entry.at) < fresh;
  }

  static void put(String key, Quote quote) {
    _entries[key] = (at: DateTime.now(), quote: quote);
    if (_entries.length > 60) _entries.remove(_entries.keys.first);
  }

  static void clear() => _entries.clear();
}

/// The quote for [payload], from the cache when it's fresh or from the server.
Future<Quote> fetchCheckoutQuote(QuoteFetcher fetch, String vendorId, Json payload) async {
  final key = QuoteCache.keyOf(vendorId, payload);
  if (QuoteCache.isFresh(key)) return QuoteCache.peek(key)!.quote;
  final quote = await fetch(vendorId, payload);
  QuoteCache.put(key, quote);
  return quote;
}

/// What [CouponCodes.apply] found: the coupon it applied, or why it can't be used.
class CouponOutcome {
  const CouponOutcome.applied(AppliedCoupon this.coupon) : message = null;
  const CouponOutcome.failed(String this.message) : coupon = null;
  final AppliedCoupon? coupon;
  final String? message;
  bool get ok => coupon != null;
}

class DraftQuote {
  const DraftQuote({this.payload, this.quote, this.isUpdating = false, this.error, this.couponCode, this.pendingCoupon});

  /// The draft's payload (without the coupon); null until the order is complete.
  final Json? payload;

  /// The quote shown: null without a payload, before the first answer, or after an error.
  final Quote? quote;

  /// A newer quote is on its way (or the options are still changing): show [quote] dimmed.
  final bool isUpdating;
  final String? error;
  final String? couponCode;

  /// The code being tried by `apply`.
  final String? pendingCoupon;

  Map<String, QuoteLine> get linesByFile => {for (final line in quote?.lines ?? const <QuoteLine>[]) line.fileId: line};

  bool get canPay => payload != null && quote != null && !isUpdating && error == null && quote!.total > 0;
}

class DraftQuoteController extends Notifier<DraftQuote> {
  Timer? _debounce;
  String? _vendorId, _coupon, _pendingCoupon;
  Json? _payload, _debounced;
  String? _payloadKey, _debouncedKey;
  Quote? _shown;
  String? _shownKey, _error, _errorKey;
  final Set<String> _fetching = {};
  bool _building = false;

  @override
  DraftQuote build() {
    _building = true;
    ref.onDispose(() => _debounce?.cancel());
    ref.listen<CheckoutState>(checkoutProvider, (_, next) => _sync(next));
    _sync(ref.read(checkoutProvider));
    _building = false;
    return _snapshot();
  }

  String? get _currentKey {
    final quoted = withCoupon(_debounced, _coupon);
    return _vendorId == null || quoted == null ? null : QuoteCache.keyOf(_vendorId!, quoted);
  }

  void _sync(CheckoutState draft) {
    _vendorId = draft.vendor?.id;
    _coupon = draft.couponCode;
    final payload = draft.payload();
    final key = payload == null ? null : jsonEncode(payload);
    if (key != _payloadKey) {
      _payload = payload;
      _payloadKey = key;
      _debounce?.cancel();
      if (_debouncedKey == null || payload == null) {
        _debounced = payload;
        _debouncedKey = key;
      } else {
        _debounce = Timer(const Duration(milliseconds: 400), () {
          _debounced = _payload;
          _debouncedKey = _payloadKey;
          _quoteCurrent();
          _emit();
        });
      }
    }
    _quoteCurrent();
    _emit();
  }

  void _quoteCurrent({bool force = false}) {
    final key = _currentKey;
    if (key == null) return;
    final cached = QuoteCache.peek(key);
    if (cached != null) {
      _shown = cached.quote;
      _shownKey = key;
    }
    if (!force && (QuoteCache.isFresh(key) || _fetching.contains(key))) return;
    if (_fetching.contains(key)) return;
    unawaited(_fetch(key, _vendorId!, withCoupon(_debounced, _coupon)!));
  }

  Future<void> _fetch(String key, String vendorId, Json body) async {
    _fetching.add(key);
    try {
      final quote = await ref.read(quoteFetcherProvider)(vendorId, body);
      QuoteCache.put(key, quote);
      if (!ref.mounted) return;
      if (key == _currentKey) {
        _shown = quote;
        _shownKey = key;
        _error = null;
        _errorKey = null;
      }
    } on ApiError catch (error) {
      if (!ref.mounted) return;
      if (key == _currentKey) {
        _error = error.message;
        _errorKey = key;
      }
    } catch (_) {
      if (!ref.mounted) return;
      if (key == _currentKey) {
        _error = ApiError.fallbackMessage;
        _errorKey = key;
      }
    } finally {
      _fetching.remove(key);
      _emit();
    }
  }

  DraftQuote _snapshot() {
    final key = _currentKey;
    final failed = key != null && _errorKey == key && _error != null;
    final current = _shownKey == key ? _shown : null;
    final dropped = !failed && _debounced != null && current != null && !quoteKeepsMixedPages(_debounced!, current);
    return DraftQuote(
      payload: _payload,
      quote: _payload == null || failed || dropped ? null : _shown,
      isUpdating: _payloadKey != _debouncedKey || (key != null && _fetching.contains(key)) || (_shown != null && _shownKey != key),
      error: failed ? _error : (dropped && _payload != null ? mixedPagesNotKept : null),
      couponCode: _coupon,
      pendingCoupon: _pendingCoupon,
    );
  }

  void _emit() {
    if (_building || !ref.mounted) return;
    state = _snapshot();
  }

  /// Asks the server again (pull to refresh, "Try again").
  Future<void> refetch() async {
    _quoteCurrent(force: true);
    _emit();
  }

  /// Tries a code on the current draft before keeping it: it goes into the draft only when the quote applies it, so a
  /// code that doesn't apply never replaces one that does (the Expo app's useApplyCoupon).
  Future<CouponOutcome> apply(String code) async {
    final clean = cleanCouponCode(code);
    final draft = ref.read(checkoutProvider);
    final payload = draft.payload();
    if (clean.isEmpty) return const CouponOutcome.failed('Enter a code.');
    if (draft.vendor == null || payload == null) return const CouponOutcome.failed('Finish your order first, then add a code.');
    _pendingCoupon = clean;
    _emit();
    try {
      final quote = await fetchCheckoutQuote(ref.read(quoteFetcherProvider), draft.vendor!.id, withCoupon(payload, clean)!);
      if (quote.coupon != null) {
        ref.read(checkoutProvider.notifier).setCouponCode(quote.coupon!.code);
        return CouponOutcome.applied(quote.coupon!);
      }
      return CouponOutcome.failed(quote.couponError ?? "This code can't be used on this order.");
    } on ApiError catch (error) {
      return CouponOutcome.failed(error.message);
    } catch (_) {
      return const CouponOutcome.failed(ApiError.fallbackMessage);
    } finally {
      _pendingCoupon = null;
      _emit();
    }
  }
}

/// Watched by the checkout screens; lives while any of them is open (the cache outlives it).
final draftQuoteProvider = NotifierProvider.autoDispose<DraftQuoteController, DraftQuote>(DraftQuoteController.new);

// ---- what the Quote model doesn't read (expoPrintbotApp CheckoutQuote) ----

class QuoteBreakdownEntry {
  QuoteBreakdownEntry(Json json)
      : label = asString(json['label']) ?? '',
        unitPrice = asDouble(json['unit_price']) ?? 0,
        quantity = asInt(json['quantity']) ?? 0,
        total = asDouble(json['total']) ?? 0;
  final String label;
  final double unitPrice, total;
  final int quantity;
}

class QuoteStationeryLine {
  QuoteStationeryLine(Json json)
      : itemId = asString(json['item_id']) ?? '',
        name = asString(json['name']) ?? 'Item',
        unitPrice = asDouble(json['unit_price']) ?? 0,
        quantity = asInt(json['quantity']) ?? 0,
        total = asDouble(json['total']) ?? 0;
  final String itemId, name;
  final double unitPrice, total;
  final int quantity;
}

extension QuoteDetails on Quote {
  /// Every server breakdown entry with the file it belongs to.
  List<({String fileId, String fileName, QuoteBreakdownEntry entry})> get breakdownLines => [
        for (final line in asJsonList(this.json['lines']))
          for (final entry in asJsonList(line['breakdown']))
            (fileId: asString(line['file_id']) ?? '', fileName: asString(line['original_name']) ?? 'Document', entry: QuoteBreakdownEntry(entry)),
      ];

  List<QuoteStationeryLine> get stationeryLines => asJsonList(this.json['stationery']).map(QuoteStationeryLine.new).toList();

  /// "platform" (PrintBot's coupon) or "shop".
  String? get couponFundedBy => asString(asJson(this.json['coupon'])['funded_by']);
}

/// The server labels lines like "A4 B/W × 12 pages": show plain words.
String plainLabel(String label) =>
    label.replaceAll(RegExp(r'\bB/W\b'), 'Black and white').replaceAll(RegExp(r'\bduplex\b', caseSensitive: false), 'both sides');

/// "Includes ₹6 GST"; with a PrintBot coupon the GST is on the full price, so just "Prices include GST".
String? gstNote(Quote quote) {
  if (quote.couponFundedBy == 'platform') return 'Prices include GST';
  return (quote.gstIncluded ?? 0) > 0 ? 'Includes ${formatMoney(quote.gstIncluded)} GST' : null;
}
