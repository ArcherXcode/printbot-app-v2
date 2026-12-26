import '../../core/api/json.dart';
import '../../data/models.dart' show UploadedInfo;
import 'photo_shape.dart';

export '../../data/models.dart' show UploadedInfo;

/// The draft order's data, as expoPrintbotApp lib/store/checkout-store.ts keeps it (and persists it).

const _keep = Object();

/// Per-file settings of the checkout payload (contract v2 §3, `CheckoutFileSettings`). A null field is left out of
/// the payload, as an `undefined` key is in the Expo app.
class PrintSettings {
  const PrintSettings({
    this.pageSize,
    this.color,
    this.copies,
    this.pageSelection,
    this.sides,
    this.bindingType,
    this.paperType,
    this.coverColor,
    this.goldenBorder,
    this.photoSize,
    this.photoFinish,
    this.notes,
    this.mixedColor,
    this.mixedSides,
  });

  /// "A4"…; "bw" | "color"; "all" or "1-3,5"; "single" | "double".
  final String? pageSize, color, pageSelection, sides;
  final String? bindingType, paperType, coverColor, photoSize, photoFinish, notes;
  final int? copies;
  final bool? goldenBorder;

  /// "Mixed" colour or sides: the pages in colour, and the pages printed on both sides ("2-3", as typed; "" while none
  /// are chosen). [color] is then "bw" and [sides] "single", for the other pages. Null: every page is the same. The
  /// payload sends them as `page_overrides` (`payloadSettings`).
  final String? mixedColor, mixedSides;

  /// `null` keeps a field; pass a value (or `null` through [clear]) to change it.
  PrintSettings copyWith({
    Object? pageSize = _keep,
    Object? color = _keep,
    Object? copies = _keep,
    Object? pageSelection = _keep,
    Object? sides = _keep,
    Object? bindingType = _keep,
    Object? paperType = _keep,
    Object? coverColor = _keep,
    Object? goldenBorder = _keep,
    Object? photoSize = _keep,
    Object? photoFinish = _keep,
    Object? notes = _keep,
    Object? mixedColor = _keep,
    Object? mixedSides = _keep,
  }) =>
      PrintSettings(
        pageSize: identical(pageSize, _keep) ? this.pageSize : pageSize as String?,
        color: identical(color, _keep) ? this.color : color as String?,
        copies: identical(copies, _keep) ? this.copies : copies as int?,
        pageSelection: identical(pageSelection, _keep) ? this.pageSelection : pageSelection as String?,
        sides: identical(sides, _keep) ? this.sides : sides as String?,
        bindingType: identical(bindingType, _keep) ? this.bindingType : bindingType as String?,
        paperType: identical(paperType, _keep) ? this.paperType : paperType as String?,
        coverColor: identical(coverColor, _keep) ? this.coverColor : coverColor as String?,
        goldenBorder: identical(goldenBorder, _keep) ? this.goldenBorder : goldenBorder as bool?,
        photoSize: identical(photoSize, _keep) ? this.photoSize : photoSize as String?,
        photoFinish: identical(photoFinish, _keep) ? this.photoFinish : photoFinish as String?,
        notes: identical(notes, _keep) ? this.notes : notes as String?,
        mixedColor: identical(mixedColor, _keep) ? this.mixedColor : mixedColor as String?,
        mixedSides: identical(mixedSides, _keep) ? this.mixedSides : mixedSides as String?,
      );

  /// `{ ...this, ...patch }`: the fields [patch] sets win.
  PrintSettings merge(PrintSettings patch) => PrintSettings(
        pageSize: patch.pageSize ?? pageSize,
        color: patch.color ?? color,
        copies: patch.copies ?? copies,
        pageSelection: patch.pageSelection ?? pageSelection,
        sides: patch.sides ?? sides,
        bindingType: patch.bindingType ?? bindingType,
        paperType: patch.paperType ?? paperType,
        coverColor: patch.coverColor ?? coverColor,
        goldenBorder: patch.goldenBorder ?? goldenBorder,
        photoSize: patch.photoSize ?? photoSize,
        photoFinish: patch.photoFinish ?? photoFinish,
        notes: patch.notes ?? notes,
        mixedColor: patch.mixedColor ?? mixedColor,
        mixedSides: patch.mixedSides ?? mixedSides,
      );

  /// How the draft is kept on the phone; the API gets `payloadSettings`.
  Json toJson() => {
        'page_size': ?pageSize,
        'color': ?color,
        'copies': ?copies,
        'page_selection': ?pageSelection,
        'sides': ?sides,
        'binding_type': ?bindingType,
        'paper_type': ?paperType,
        'cover_color': ?coverColor,
        'golden_border': ?goldenBorder,
        'photo_size': ?photoSize,
        'photo_finish': ?photoFinish,
        'notes': ?notes,
        'mixed_color': ?mixedColor,
        'mixed_sides': ?mixedSides,
      };

  factory PrintSettings.fromJson(Json json) => PrintSettings(
        pageSize: asString(json['page_size']),
        color: asString(json['color']),
        copies: asInt(json['copies']),
        pageSelection: json['page_selection'] is String ? json['page_selection'] as String : null,
        sides: asString(json['sides']),
        bindingType: asString(json['binding_type']),
        paperType: asString(json['paper_type']),
        coverColor: asString(json['cover_color']),
        goldenBorder: asBool(json['golden_border']),
        photoSize: asString(json['photo_size']),
        photoFinish: asString(json['photo_finish']),
        notes: json['notes'] is String ? json['notes'] as String : null,
        mixedColor: json['mixed_color'] is String ? json['mixed_color'] as String : null,
        mixedSides: json['mixed_sides'] is String ? json['mixed_sides'] as String : null,
      );

  @override
  bool operator ==(Object other) => other is PrintSettings && _sameJson(toJson(), other.toJson());

  @override
  int get hashCode => Object.hashAll(toJson().entries.map((e) => Object.hash(e.key, e.value)));
}

bool _sameJson(Json a, Json b) => a.length == b.length && a.entries.every((e) => b[e.key] == e.value);

enum DraftFileKind {
  document,
  image;

  static DraftFileKind from(Object? value) => value == 'image' ? image : document;
}

enum UploadStatus {
  uploading,
  uploaded,
  failed;

  static UploadStatus from(Object? value) => values.firstWhere((s) => s.name == value, orElse: () => failed);
}

/// The edits a photo's file was made with, so the editor reopens on them and a new size can be cropped again.
class PhotoRender {
  const PhotoRender({this.rotation = 0, this.flipHorizontal = false, this.crop = true, this.aspect});

  /// Clockwise degrees, a multiple of 90.
  final int rotation;
  final bool flipHorizontal;

  /// Cropped to the photo size (the editor's switch).
  final bool crop;

  /// The ratio it was cropped to, e.g. "35:45"; null for the whole photo.
  final String? aspect;

  PhotoRender copyWith({int? rotation, bool? flipHorizontal, bool? crop, Object? aspect = _keep}) => PhotoRender(
        rotation: rotation ?? this.rotation,
        flipHorizontal: flipHorizontal ?? this.flipHorizontal,
        crop: crop ?? this.crop,
        aspect: identical(aspect, _keep) ? this.aspect : aspect as String?,
      );

  Json toJson() => {'rotation': rotation, 'flipHorizontal': flipHorizontal, 'crop': crop, 'aspect': aspect};

  factory PhotoRender.fromJson(Json json) => PhotoRender(
        rotation: asInt(json['rotation']) ?? 0,
        flipHorizontal: asBool(json['flipHorizontal']) ?? false,
        crop: asBool(json['crop']) ?? true,
        aspect: asString(json['aspect']),
      );
}

/// A photo straight from the picker: upright, not flipped, cropped to the photo size when it has one.
const unedited = PhotoRender();

/// One file of the draft. [localPath] is what is (or will be) uploaded: for photos, the edited picture;
/// [originalPath] the picked one, so edits never add up.
/// The legal document a draft file is (expoPrintbotApp DraftFile `sealed: { kind, version }`): its encrypted file was
/// saved by the document editor ("text") or from a PDF ("pdf"), at [version]. It has no file on the phone, so it's never
/// uploaded again from here.
class DraftSealed {
  const DraftSealed({required this.kind, required this.version});

  /// "text" | "pdf".
  final String kind;
  final int version;

  Json toJson() => {'kind': kind, 'version': version};

  static DraftSealed? fromJson(Object? json) {
    final map = asJson(json);
    final kind = asString(map['kind']);
    if (kind != 'text' && kind != 'pdf') return null;
    return DraftSealed(kind: kind!, version: asInt(map['version']) ?? 1);
  }
}

/// The draft's legal document (the file whose [DraftFile.sealed] is set), if one has been saved for this order.
DraftFile? legalDraftFile(List<DraftFile> files) => files.where((file) => file.sealed != null).firstOrNull;

class DraftFile {
  const DraftFile({
    required this.key,
    required this.kind,
    required this.name,
    required this.mimeType,
    required this.localPath,
    required this.settings,
    this.size,
    this.originalPath,
    this.wholePath,
    this.frame,
    this.width,
    this.height,
    this.status = UploadStatus.uploading,
    this.progress = 0,
    this.error,
    this.uploaded,
    this.photo,
    this.sealed,
  });

  final String key, name, mimeType, localPath;
  final DraftFileKind kind;
  final int? size, width, height;
  final String? originalPath, error;

  /// Framed on the crop screen: the whole picture, and the frame put there. [originalPath] is then what the frame cut
  /// out; another photo size cuts it from the whole picture again.
  final String? wholePath;
  final CropResult? frame;
  final UploadStatus status;
  final double progress;
  final UploadedInfo? uploaded;
  final PrintSettings settings;
  final PhotoRender? photo;

  /// Set for a legal document (no local file).
  final DraftSealed? sealed;

  bool get isImage => kind == DraftFileKind.image;

  DraftFile copyWith({
    String? name,
    String? mimeType,
    String? localPath,
    String? originalPath,
    String? wholePath,
    CropResult? frame,
    Object? size = _keep,
    Object? width = _keep,
    Object? height = _keep,
    UploadStatus? status,
    double? progress,
    Object? error = _keep,
    Object? uploaded = _keep,
    PrintSettings? settings,
    Object? photo = _keep,
    Object? sealed = _keep,
  }) =>
      DraftFile(
        key: key,
        kind: kind,
        name: name ?? this.name,
        mimeType: mimeType ?? this.mimeType,
        localPath: localPath ?? this.localPath,
        originalPath: originalPath ?? this.originalPath,
        wholePath: wholePath ?? this.wholePath,
        frame: frame ?? this.frame,
        size: identical(size, _keep) ? this.size : size as int?,
        width: identical(width, _keep) ? this.width : width as int?,
        height: identical(height, _keep) ? this.height : height as int?,
        status: status ?? this.status,
        progress: progress ?? this.progress,
        error: identical(error, _keep) ? this.error : error as String?,
        uploaded: identical(uploaded, _keep) ? this.uploaded : uploaded as UploadedInfo?,
        settings: settings ?? this.settings,
        photo: identical(photo, _keep) ? this.photo : photo as PhotoRender?,
        sealed: identical(sealed, _keep) ? this.sealed : sealed as DraftSealed?,
      );

  Json toJson() => {
        'key': key,
        'kind': kind.name,
        'name': name,
        'mimeType': mimeType,
        'size': size,
        'localUri': localPath,
        'originalUri': originalPath,
        'wholeUri': wholePath,
        'frame': frame?.toJson(),
        'width': width,
        'height': height,
        'status': status.name,
        'progress': progress,
        'error': error,
        'uploaded': uploaded?.toJson(),
        'settings': settings.toJson(),
        'photo': photo?.toJson(),
        'sealed': sealed?.toJson(),
      };

  factory DraftFile.fromJson(Json json) => DraftFile(
        key: asString(json['key']) ?? '',
        kind: DraftFileKind.from(json['kind']),
        name: asString(json['name']) ?? 'File',
        mimeType: asString(json['mimeType']) ?? '',
        size: asInt(json['size']),
        localPath: asString(json['localUri']) ?? '',
        originalPath: asString(json['originalUri']),
        wholePath: asString(json['wholeUri']),
        frame: json['frame'] is Map ? CropResult.fromJson(json['frame']) : null,
        width: asInt(json['width']),
        height: asInt(json['height']),
        status: UploadStatus.from(json['status']),
        progress: asDouble(json['progress']) ?? 0,
        error: asString(json['error']),
        uploaded: json['uploaded'] is Map ? UploadedInfo.fromJson(asJson(json['uploaded'])) : null,
        settings: PrintSettings.fromJson(asJson(json['settings'])),
        photo: json['photo'] is Map ? PhotoRender.fromJson(asJson(json['photo'])) : null,
        sealed: DraftSealed.fromJson(json['sealed']),
      );
}

class DraftVendor {
  const DraftVendor({required this.id, required this.name});
  final String id, name;

  Json toJson() => {'id': id, 'name': name};
  factory DraftVendor.fromJson(Json json) => DraftVendor(id: asString(json['id']) ?? '', name: asString(json['name']) ?? 'Print shop');
}

/// What is known about a payment Checkout was opened for (lib/checkout/pending-payment.ts):
/// `checking` nothing yet, so it may be paid; `paid` the order isn't placed yet; `unpaid` no money so far (still
/// watched, as a UPI payment can arrive late).
enum PendingPaymentState {
  checking,
  paid,
  unpaid;

  static PendingPaymentState from(Object? value) => values.firstWhere((s) => s.name == value, orElse: () => checking);
}

/// A Razorpay order Checkout was opened for, kept until its order or refund is known, also across app restarts.
class PendingPayment {
  const PendingPayment({
    required this.paymentId,
    required this.razorpayOrderId,
    required this.amount,
    required this.vendorId,
    required this.vendorName,
    required this.startedAt,
    required this.state,
    required this.draftId,
    required this.signature,
    required this.idempotencyKey,
  });

  final String paymentId, razorpayOrderId, vendorId, vendorName, signature, idempotencyKey;
  final double amount;

  /// Milliseconds since the epoch.
  final int startedAt;
  final PendingPaymentState state;

  /// The draft it pays for: that draft is cleared when the order exists, a newer one isn't.
  final String? draftId;

  PendingPayment withState(PendingPaymentState next) => PendingPayment(
        paymentId: paymentId,
        razorpayOrderId: razorpayOrderId,
        amount: amount,
        vendorId: vendorId,
        vendorName: vendorName,
        startedAt: startedAt,
        state: next,
        draftId: draftId,
        signature: signature,
        idempotencyKey: idempotencyKey,
      );

  Json toJson() => {
        'paymentId': paymentId,
        'razorpayOrderId': razorpayOrderId,
        'amount': amount,
        'vendorId': vendorId,
        'vendorName': vendorName,
        'startedAt': startedAt,
        'state': state.name,
        'draftId': draftId,
        'signature': signature,
        'idempotencyKey': idempotencyKey,
      };

  /// Older saves had neither the state nor the signature: the app was closed since, so ask the server again.
  factory PendingPayment.fromJson(Json json) => PendingPayment(
        paymentId: asString(json['paymentId']) ?? '',
        razorpayOrderId: asString(json['razorpayOrderId']) ?? '',
        amount: asDouble(json['amount']) ?? 0,
        vendorId: asString(json['vendorId']) ?? '',
        vendorName: asString(json['vendorName']) ?? '',
        startedAt: asInt(json['startedAt']) ?? 0,
        state: PendingPaymentState.from(json['state']),
        draftId: asString(json['draftId']),
        signature: asString(json['signature']) ?? '',
        idempotencyKey: asString(json['idempotencyKey']) ?? '',
      );
}

/// True while a payment may have gone through without its order being known: paying again has to wait.
bool isPaymentUnresolved(PendingPayment? payment) => payment != null && payment.state != PendingPaymentState.unpaid;

/// The shop the customer last ordered from (expoPrintbotApp discovery-store `lastShop`).
class LastShop {
  const LastShop({required this.id, required this.name, required this.serviceType});
  final String id, name, serviceType;

  Json toJson() => {'id': id, 'name': name, 'serviceType': serviceType};
  static LastShop? fromJson(Json json) {
    final id = asString(json['id']);
    final service = asString(json['serviceType']);
    if (id == null || service == null) return null;
    return LastShop(id: id, name: asString(json['name']) ?? 'Print shop', serviceType: service);
  }
}
