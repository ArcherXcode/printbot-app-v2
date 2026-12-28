import 'dart:math' as math;

import '../../core/api/json.dart';

/// The shapes photos are cut to, and where the cut goes. The server prints by the same rules (nestPrintbotBackend
/// `pb-print/src/render.rs`: `apply_edit`, `centre_crop`, `photo_dims`, `effective_dpi`), as does the web app's `photo-crop.ts`.

/// Below this many dots per inch a print looks soft; the shop's Print view warns at the same limit.
const lowResolutionDpi = 150.0;

/// The shape of a print size: its upright width:height (35:45), its size in mm when known, and whether it lies down
/// for a landscape picture (4×6, 5×7 and A4 do; passport and stamp photos always stand up).
class PhotoShape {
  const PhotoShape(this.width, this.height, {this.landscape = false, this.mm});
  final int width, height;
  final bool landscape;
  final (double, double)? mm;

  /// "35:45", to compare and store a crop ratio.
  String get key => '$width:$height';

  bool _lying(int w, int h) => landscape && w > h && width < height;

  /// The ratio to cut a [w]×[h] picture (already turned) to.
  (int, int) ratioFor(int w, int h) => _lying(w, h) ? (height, width) : (width, height);

  /// The print's dots per inch from a [w]×[h] picture (already turned); null when the size in mm isn't known.
  double? dpiFor(int w, int h) {
    final size = mm;
    if (size == null || size.$1 <= 0 || size.$2 <= 0) return null;
    final (width, height) = _lying(w, h) ? (size.$2, size.$1) : size;
    return math.min(w / width, h / height) * 25.4;
  }

  bool looksSoft(int? w, int? h) => w != null && h != null && w > 0 && h > 0 && (dpiFor(w, h) ?? lowResolutionDpi) < lowResolutionDpi;
}

/// Where the crop screen put the frame: a rectangle in the picture's pixels after turning it [rotation] degrees.
class CropResult {
  const CropResult({required this.rotation, required this.left, required this.top, required this.width, required this.height});
  final int rotation, left, top, width, height;

  Json toJson() => {'rotation': rotation, 'left': left, 'top': top, 'width': width, 'height': height};

  @override
  bool operator ==(Object other) => other is CropResult && (other.rotation, other.left, other.top, other.width, other.height) == (rotation, left, top, width, height);
  @override
  int get hashCode => Object.hash(rotation, left, top, width, height);

  static CropResult? fromJson(Object? json) {
    final map = asJson(json);
    final width = asInt(map['width']) ?? 0, height = asInt(map['height']) ?? 0;
    if (width <= 0 || height <= 0) return null;
    return CropResult(rotation: asInt(map['rotation']) ?? 0, left: asInt(map['left']) ?? 0, top: asInt(map['top']) ?? 0, width: width, height: height);
  }
}

/// How the customer turned, framed and mirrored a photo. The photo itself is uploaded once, whole: this goes to the server
/// as the `photo_edit` setting ([toPayload]), which cuts the photo when it draws the print (`pb-pricing/photo_edit.rs`).
class PhotoEdit {
  const PhotoEdit({this.rotation = 0, this.flip = false, this.frame});

  /// Clockwise degrees: 0, 90, 180 or 270.
  final int rotation;

  /// Mirrored left to right, after turning and cutting.
  final bool flip;

  /// Where the customer put the frame, in the picture turned by [rotation]. Null: the middle. Kept as it was put, for
  /// whatever size: each size cuts around the same spot ([refitFrame]), so changing sizes never adds up.
  final CropResult? frame;

  bool get isNone => rotation == 0 && !flip && frame == null;

  /// What prints of a picture of [size] in [shape], in pixels of the turned picture; the whole of it without a shape.
  CropResult cutFor((int, int) size, PhotoShape? shape) {
    final (w, h) = rotatedSize(size.$1, size.$2, rotation);
    final put = frame;
    if (shape != null && put != null) return refitFrame(put, size, shape);
    final rect = shape == null ? null : centerCropRect(w, h, shape.ratioFor(w, h));
    return CropResult(rotation: rotation, left: rect?.x ?? 0, top: rect?.y ?? 0, width: rect?.width ?? w, height: rect?.height ?? h);
  }

  /// A quarter turn of what the customer sees; the frame keeps its spot.
  PhotoEdit turn({required bool clockwise, required (int, int) size}) {
    // Turning a mirrored picture clockwise turns the picture underneath the other way.
    final steps = clockwise != flip ? 1 : 3;
    var put = frame;
    for (var i = 0; put != null && i < steps; i++) {
      final (_, h) = rotatedSize(size.$1, size.$2, put.rotation);
      put = CropResult(rotation: normalizeRotation(put.rotation + 90), left: h - put.top - put.height, top: put.left, width: put.height, height: put.width);
    }
    return PhotoEdit(rotation: normalizeRotation(rotation + 90 * steps), flip: flip, frame: put);
  }

  /// The `photo_edit` setting for a picture of [size]; null when the server does the same without it. Crop numbers are
  /// parts of the picture as it's seen after turning and mirroring.
  Json? toPayload((int, int)? size, PhotoShape? shape, {required bool cut}) {
    final put = !cut || size == null || frame == null ? null : (shape == null ? frame : refitFrame(frame!, size, shape));
    if (rotation == 0 && !flip && put == null) return null;
    double part(int value, int whole) => (value / whole * 1e6).round() / 1e6;
    final (w, h) = size == null ? (1, 1) : rotatedSize(size.$1, size.$2, rotation);
    return {
      'rotation': rotation,
      'flip': flip,
      if (put != null) 'crop': {'x': part(flip ? w - put.left - put.width : put.left, w), 'y': part(put.top, h), 'width': part(put.width, w), 'height': part(put.height, h)},
    };
  }

  Json toJson() => {'rotation': rotation, 'flip': flip, 'frame': frame?.toJson()};

  static PhotoEdit fromJson(Object? json) {
    final map = asJson(json);
    return PhotoEdit(rotation: normalizeRotation(asInt(map['rotation']) ?? 0), flip: asBool(map['flip']) ?? false, frame: map['frame'] is Map ? CropResult.fromJson(map['frame']) : null);
  }

  @override
  bool operator ==(Object other) => other is PhotoEdit && other.rotation == rotation && other.flip == flip && other.frame == frame;
  @override
  int get hashCode => Object.hash(rotation, flip, frame);
}

/// The centred crop of a [width]×[height] picture to [aspect], or null when it already has that shape. Floored so the
/// rectangle stays inside the picture.
({int x, int y, int width, int height})? centerCropRect(int width, int height, (int, int) aspect) {
  final target = aspect.$1 / aspect.$2;
  final current = width / height;
  if (!target.isFinite || target <= 0 || (current - target).abs() < 0.005) return null;
  if (current > target) {
    final cropWidth = (height * target).floor();
    return (x: ((width - cropWidth) / 2).floor(), y: 0, width: cropWidth, height: height);
  }
  final cropHeight = (width / target).floor();
  return (x: 0, y: ((height - cropHeight) / 2).floor(), width: width, height: cropHeight);
}

/// Normalises a rotation to 0, 90, 180 or 270.
int normalizeRotation(int degrees) => ((degrees % 360) + 360) % 360;

/// The picture's size after rotating it.
(int, int) rotatedSize(int width, int height, int rotation) {
  final r = normalizeRotation(rotation);
  return r == 90 || r == 270 ? (height, width) : (width, height);
}

/// The customer's [frame] for another print size: around the same spot of the [whole] picture and as far zoomed in.
CropResult refitFrame(CropResult frame, (int, int) whole, PhotoShape shape) {
  final (w, h) = rotatedSize(whole.$1, whole.$2, frame.rotation);
  (int, int) largest((int, int) ratio) {
    final rect = centerCropRect(w, h, ratio);
    return rect == null ? (w, h) : (rect.width, rect.height);
  }

  final zoom = math.max(1.0, largest((frame.width, frame.height)).$1 / frame.width);
  final full = largest(shape.ratioFor(w, h));
  final width = (full.$1 / zoom).round().clamp(1, w);
  final height = (full.$2 / zoom).round().clamp(1, h);
  return CropResult(
    rotation: frame.rotation,
    left: (frame.left + frame.width / 2 - width / 2).round().clamp(0, w - width),
    top: (frame.top + frame.height / 2 - height / 2).round().clamp(0, h - height),
    width: width,
    height: height,
  );
}
