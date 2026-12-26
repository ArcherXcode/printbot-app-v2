import 'dart:async';
import 'dart:convert';

import 'package:cross_file/cross_file.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/api/api_error.dart';
import '../../core/api/json.dart';
import '../../core/auth/session.dart';
import '../../core/offline/network_status.dart';
import '../../core/preferences.dart';
import '../../data/api.dart';
import '../../data/models.dart';
import '../orders/orders_data.dart' show ordersRevisionProvider;
import 'draft.dart';
import 'payments.dart';
import 'photo.dart';
import 'rules.dart';

export 'draft.dart';

/// One checkout at a time (expoPrintbotApp lib/store/checkout-store.ts): the shop and service, the files with their
/// settings and upload state, stationery, the chosen coupon code and a payment that may still be going through. Kept on
/// the phone, so an order in progress survives the app being closed.
class CheckoutState {
  const CheckoutState({this.draftId, this.vendor, this.serviceType, this.files = const [], this.stationery = const {}, this.pendingPayment, this.couponCode});

  /// Changes with every new draft.
  final String? draftId;
  final DraftVendor? vendor;

  /// "NORMAL_PRINT", "PASSPORT_PHOTOS"…
  final String? serviceType;
  final List<DraftFile> files;

  /// Stationery add-ons: item id → quantity.
  final Map<String, int> stationery;
  final PendingPayment? pendingPayment;

  /// The coupon or offer code the customer chose, sent with the quote; whether it applies is the quote's call.
  final String? couponCode;

  bool get isPhotos => isPhotoService(serviceType);

  /// True when the draft has anything the customer would lose by discarding it.
  bool get hasContent => files.isNotEmpty || stationery.isNotEmpty;

  /// The quote/payment payload without the coupon, or null until the order is complete.
  Json? payload() => buildCheckoutPayload(serviceType: serviceType, files: files, stationery: stationery);

  DraftFile? file(String key) => files.where((f) => f.key == key).firstOrNull;

  static const _keep = Object();

  CheckoutState copyWith({
    Object? draftId = _keep,
    Object? vendor = _keep,
    Object? serviceType = _keep,
    List<DraftFile>? files,
    Map<String, int>? stationery,
    Object? pendingPayment = _keep,
    Object? couponCode = _keep,
  }) =>
      CheckoutState(
        draftId: identical(draftId, _keep) ? this.draftId : draftId as String?,
        vendor: identical(vendor, _keep) ? this.vendor : vendor as DraftVendor?,
        serviceType: identical(serviceType, _keep) ? this.serviceType : serviceType as String?,
        files: files ?? this.files,
        stationery: stationery ?? this.stationery,
        pendingPayment: identical(pendingPayment, _keep) ? this.pendingPayment : pendingPayment as PendingPayment?,
        couponCode: identical(couponCode, _keep) ? this.couponCode : couponCode as String?,
      );

  Json toJson() => {
        'draftId': draftId,
        'vendor': vendor?.toJson(),
        'serviceType': serviceType,
        'files': [for (final f in files) f.toJson()],
        'stationery': stationery,
        'pendingPayment': pendingPayment?.toJson(),
        'couponCode': couponCode,
      };

  factory CheckoutState.fromJson(Json json) => CheckoutState(
        draftId: asString(json['draftId']),
        vendor: json['vendor'] is Map ? DraftVendor.fromJson(asJson(json['vendor'])) : null,
        serviceType: asString(json['serviceType']),
        files: asJsonList(json['files']).map(DraftFile.fromJson).toList(),
        stationery: {for (final e in asJson(json['stationery']).entries) e.key: asInt(e.value) ?? 0},
        pendingPayment: json['pendingPayment'] is Map ? PendingPayment.fromJson(asJson(json['pendingPayment'])) : null,
        couponCode: asString(json['couponCode']),
      );
}

SharedPreferences? _preferences(Ref ref) {
  try {
    return ref.read(preferencesProvider);
  } catch (_) {
    return null;
  }
}

class CheckoutController extends Notifier<CheckoutState> {
  static const storageKey = 'printbot-checkout-draft';

  final Map<String, CancelToken> _inFlight = {};

  /// The crop being made per photo: a newer one replaces it, and the slower result is then ignored.
  final Map<String, _Crop> _making = {};

  @override
  CheckoutState build() {
    ref.onDispose(cancelAllUploads);
    return _restore();
  }

  CheckoutState _restore() {
    final raw = _preferences(ref)?.getString(storageKey);
    if (raw == null) return const CheckoutState();
    try {
      final saved = CheckoutState.fromJson(asJson(jsonDecode(raw)));
      final now = DateTime.now();
      final files = [
        for (final file in saved.files)
          if (file.status == UploadStatus.uploading)
            file.copyWith(status: UploadStatus.failed, progress: 0, error: 'Upload was interrupted. Tap retry.')
          else if (file.status == UploadStatus.uploaded && (DateTime.tryParse(file.uploaded?.expiresAt ?? '')?.isAfter(now) == false))
            file.copyWith(status: UploadStatus.failed, uploaded: null, progress: 0, error: 'This upload expired. Tap retry to upload it again.')
          else
            file,
      ];
      return saved.copyWith(files: files);
    } catch (_) {
      return const CheckoutState();
    }
  }

  void _set(CheckoutState next, {bool persist = true}) {
    if (!ref.mounted) return;
    state = next;
    if (persist) _preferences(ref)?.setString(storageKey, jsonEncode(next.toJson()));
  }

  // ---- the store (checkout-store.ts) ----

  /// A new draft for [vendor] + [serviceType]. A payment for the previous draft is followed until its order or refund
  /// is known.
  void startDraft(DraftVendor vendor, String serviceType) => _set(CheckoutState(
        draftId: '${DateTime.now().millisecondsSinceEpoch}',
        vendor: vendor,
        serviceType: serviceType,
        pendingPayment: isPaymentUnresolved(state.pendingPayment) ? state.pendingPayment : null,
      ));

  /// Starts (or continues, for the same shop and service) an order from the shop page. To ask before replacing a draft
  /// with files, use `beginOrder` (lib/screens/customer/checkout/begin_order.dart).
  void start(Vendor vendor, Catalog catalog, CatalogService service) {
    final type = serviceTypeOf(service);
    if (type == null) return;
    begin(DraftVendor(id: vendor.id, name: vendor.name), type);
  }

  /// [start] without the shop page's objects.
  void begin(DraftVendor vendor, String serviceType) {
    if (state.vendor?.id != vendor.id || state.serviceType != serviceType) {
      cancelAllUploads();
      startDraft(vendor, serviceType);
    }
    ref.read(lastShopProvider.notifier).set(LastShop(id: vendor.id, name: vendor.name, serviceType: serviceType));
  }

  void addFile(DraftFile file) => _set(state.copyWith(files: [...state.files, file]));

  void updateFile(String key, DraftFile Function(DraftFile file) change, {bool persist = true}) {
    if (state.file(key) == null) return;
    _set(state.copyWith(files: [for (final f in state.files) f.key == key ? change(f) : f]), persist: persist);
  }

  void updateSettings(String key, PrintSettings patch) => updateFile(key, (f) => f.copyWith(settings: f.settings.merge(patch)));

  void replaceSettings(String key, PrintSettings settings) => updateFile(key, (f) => f.copyWith(settings: settings));

  void removeFile(String key) => _set(state.copyWith(files: state.files.where((f) => f.key != key).toList()));

  void setStationeryQuantity(String itemId, int quantity) {
    final next = {...state.stationery};
    if (quantity <= 0) {
      next.remove(itemId);
    } else {
      next[itemId] = quantity;
    }
    _set(state.copyWith(stationery: next));
  }

  void setPendingPayment(PendingPayment? payment) => _set(state.copyWith(pendingPayment: payment));

  void setCouponCode(String? code) => _set(state.copyWith(couponCode: code));

  void clearDraft() {
    cancelAllUploads();
    _set(const CheckoutState());
  }

  /// The old name of [clearDraft].
  void reset() => clearDraft();

  // ---- uploads (lib/assetHooksApis/files/hooks.ts) ----

  /// Uploads (or uploads again) a draft file to `POST /files/upload`, with its progress in the draft. Runs here rather
  /// than in a screen, so leaving the screen doesn't stop it.
  Future<void> startUpload(String key) async {
    final file = state.file(key);
    // A legal document has no file on the phone: it's saved encrypted by the document editor, never uploaded from here.
    if (file == null || file.sealed != null) return;
    _inFlight.remove(key)?.cancel();
    // Offline: not started (and not queued); the file says why and can be sent again later.
    if (ref.read(networkStatusProvider).offline) {
      updateFile(key, (f) => f.copyWith(status: UploadStatus.failed, progress: 0, error: "You're offline. Uploading needs an internet connection.", uploaded: null));
      return;
    }
    final token = CancelToken();
    _inFlight[key] = token;
    updateFile(key, (f) => f.copyWith(status: UploadStatus.uploading, progress: 0, error: null, uploaded: null));
    bool current() => ref.mounted && identical(_inFlight[key], token);

    var reported = 0.0;
    try {
      final uploaded = await ref.read(apiProvider).upload(
        source: XFile(file.localPath),
        name: file.name,
        mimeType: file.mimeType,
        cancelToken: token,
        onProgress: (fraction) {
          // Not on every tick: every 2 %.
          if ((fraction - reported >= 0.02 || fraction >= 1) && current()) {
            reported = fraction;
            updateFile(key, (f) => f.copyWith(progress: fraction), persist: false);
          }
        },
      );
      if (!current()) return;
      updateFile(key, (f) => f.copyWith(status: UploadStatus.uploaded, progress: 1, error: null, uploaded: uploaded));
    } on ApiError catch (error) {
      if (!current() || error.code == 'ABORTED') return;
      updateFile(key, (f) => f.copyWith(status: UploadStatus.failed, progress: 0, error: error.message, uploaded: null));
    } catch (_) {
      if (!current()) return;
      updateFile(key, (f) => f.copyWith(status: UploadStatus.failed, progress: 0, error: "This file can't be read any more. Remove it and add it again.", uploaded: null));
    } finally {
      if (identical(_inFlight[key], token)) _inFlight.remove(key);
    }
  }

  void cancelUpload(String key) => _inFlight.remove(key)?.cancel();

  void cancelAllUploads() {
    for (final token in _inFlight.values) {
      token.cancel();
    }
    _inFlight.clear();
  }

  // ---- photo crops (lib/checkout/photoCrop.ts) ----

  /// The photo size changed: crops the photo again when the new size has another ratio, keeping its rotation and flip,
  /// and uploads it in place of the old one. Until then the file counts as uploading, so it can't be ordered with the
  /// old crop. False when the crop is already right.
  Future<bool> cropToPhotoSize(String key, PhotoShape? aspect) async {
    final file = state.file(key);
    if (file == null || file.kind != DraftFileKind.image) return false;
    final edits = file.photo ?? unedited.copyWith(aspect: null);
    final wanted = edits.crop ? aspect?.key : null;
    final making = _making[key];
    if (wanted == (making != null ? making.aspect : edits.aspect)) return false;

    final crop = _Crop(wanted);
    _making[key] = crop;
    cancelUpload(key);
    final source = file.originalPath ?? file.localPath;
    // The old crop is dropped right away: a retry after an interruption must not upload it for the new size.
    updateFile(key, (f) => f.copyWith(status: UploadStatus.uploading, progress: 0, error: null, uploaded: null, localPath: source, photo: edits.copyWith(aspect: null)));
    try {
      // Framed by hand: the new shape is cut from the whole picture, around the same spot, not from the old cut.
      final whole = file.wholePath, frame = file.frame;
      final base = whole != null && frame != null && edits.crop && aspect != null
          ? (await cropPhoto(whole, refitFrame(frame, await photoSize(whole), aspect))).path
          : source;
      final rendered = await renderPhoto(base, PhotoEdits(rotation: edits.rotation, flipHorizontal: edits.flipHorizontal, aspect: edits.crop ? aspect : null));
      if (!identical(_making[key], crop)) return true;
      updateFile(key, (f) => f.copyWith(localPath: rendered.path, originalPath: base, width: rendered.width, height: rendered.height, mimeType: 'image/jpeg', photo: edits.copyWith(aspect: wanted)));
      unawaited(startUpload(key));
    } catch (_) {
      if (!identical(_making[key], crop)) return true;
      updateFile(key, (f) => f.copyWith(status: UploadStatus.failed, error: "Couldn't crop this photo to the new size. Open Crop and rotate, or add it again."));
    }
    _making.remove(key);
    return true;
  }

  /// The photo was edited by hand meanwhile: a crop still being made must not replace that.
  void stopPhotoCrop(String key) => _making.remove(key);

  // ---- payments (lib/checkout/pending-payment.ts) ----

  Future<PaymentCheck> checkPayment(String razorpayOrderId) => fetchPaymentCheck(ref.read(apiClientProvider), razorpayOrderId);

  /// Keeps what the server said: an order clears the draft it was for, a refund ends the wait, anything else is noted on
  /// the pending payment. Ignored when that payment isn't the pending one any more.
  void applyPaymentCheck(PendingPayment payment, PaymentCheck check) {
    final pending = state.pendingPayment;
    if (pending?.razorpayOrderId != payment.razorpayOrderId) return;
    switch (check) {
      case PaymentOrdered():
        if (state.draftId == payment.draftId) {
          if (state.vendor != null && state.serviceType != null) {
            ref.read(lastShopProvider.notifier).set(LastShop(id: state.vendor!.id, name: state.vendor!.name, serviceType: state.serviceType!));
          }
          clearDraft();
        } else {
          setPendingPayment(null);
        }
        ref.read(ordersRevisionProvider.notifier).orderPlaced();
      case PaymentRefunded():
        setPendingPayment(null);
        ref.read(ordersRevisionProvider.notifier).paymentRefunded();
      case PaymentPaid():
        if (pending!.state != PendingPaymentState.paid) setPendingPayment(pending.withState(PendingPaymentState.paid));
      case PaymentUnpaid():
        // Razorpay told the app it was paid and the server hasn't heard yet: keep waiting for the server.
        if (pending!.state == PendingPaymentState.paid) return;
        if (DateTime.now().millisecondsSinceEpoch - payment.startedAt > watchUnpaidFor.inMilliseconds) {
          setPendingPayment(null);
        } else if (pending.state != PendingPaymentState.unpaid) {
          setPendingPayment(pending.withState(PendingPaymentState.unpaid));
        }
      case PaymentUnknown():
        return;
    }
  }
}

class _Crop {
  _Crop(this.aspect);
  final String? aspect;
}

final checkoutProvider = NotifierProvider<CheckoutController, CheckoutState>(CheckoutController.new);

/// The shop the customer last ordered from, kept on the phone (expoPrintbotApp discovery-store `lastShop`).
class LastShopController extends Notifier<LastShop?> {
  static const storageKey = 'printbot.last_shop';

  @override
  LastShop? build() {
    final raw = _preferences(ref)?.getString(storageKey);
    if (raw == null) return null;
    try {
      return LastShop.fromJson(asJson(jsonDecode(raw)));
    } catch (_) {
      return null;
    }
  }

  void set(LastShop? shop) {
    state = shop;
    final prefs = _preferences(ref);
    if (shop == null) {
      prefs?.remove(storageKey);
    } else {
      prefs?.setString(storageKey, jsonEncode(shop.toJson()));
    }
  }
}

final lastShopProvider = NotifierProvider<LastShopController, LastShop?>(LastShopController.new);
