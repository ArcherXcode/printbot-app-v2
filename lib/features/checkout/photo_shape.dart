import 'dart:math' as math;

import '../../core/api/json.dart';

/// The shapes photos are cut to, and where the cut goes. The server prints by the same rules (nestPrintbotBackend
/// `pb-print/src/render.rs`: `centre_crop`, `photo_dims`, `effective_dpi`), as does the web app's `photo-crop.ts`.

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

  static CropResult? fromJson(Object? json) {
    final map = asJson(json);
    final width = asInt(map['width']) ?? 0, height = asInt(map['height']) ?? 0;
    if (width <= 0 || height <= 0) return null;
    return CropResult(rotation: asInt(map['rotation']) ?? 0, left: asInt(map['left']) ?? 0, top: asInt(map['top']) ?? 0, width: width, height: height);
  }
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
