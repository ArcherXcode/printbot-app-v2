import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

/// Photo edits (expoPrintbotApp lib/checkout/imageProcessing.ts) with the pure-Dart `image` package, off the UI thread:
/// decode once with the orientation fixed, downscale to the long-edge cap, rotate, flip, crop, and always re-encode as
/// JPEG (so any format the phone gives becomes one the server takes). Location and other EXIF data are dropped.

class PhotoEdits {
  const PhotoEdits({this.rotation = 0, this.flipHorizontal = false, this.aspect});

  /// Clockwise degrees, a multiple of 90.
  final int rotation;
  final bool flipHorizontal;

  /// Centre-crop to this width:height ratio (portrait), e.g. (35, 45) for passport photos.
  final (int, int)? aspect;
}

class ProcessedPhoto {
  const ProcessedPhoto({required this.path, required this.width, required this.height});
  final String path;
  final int width, height;
}

/// Where the crop screen put the frame: a rectangle in the picture's pixels after turning it [rotation] degrees.
class CropResult {
  const CropResult({required this.rotation, required this.left, required this.top, required this.width, required this.height});
  final int rotation, left, top, width, height;
}

/// Long edge cap: plenty for 300 dpi A4 prints while keeping uploads reasonable.
const maxPhotoLongEdge = 4096;
const _jpegQuality = 92;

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

/// The image type of a picture file, from its name.
String imageMimeOf(String path, [String? reported]) {
  if (reported != null && reported.startsWith('image/')) return reported;
  return switch (path.split('.').last.toLowerCase()) {
    'png' => 'image/png',
    'webp' => 'image/webp',
    _ => 'image/jpeg',
  };
}

/// Normalises a rotation to 0, 90, 180 or 270.
int normalizeRotation(int degrees) => ((degrees % 360) + 360) % 360;

/// The picture's size after rotating it.
(int, int) rotatedSize(int width, int height, int rotation) {
  final r = normalizeRotation(rotation);
  return r == 90 || r == 270 ? (height, width) : (width, height);
}

/// The size of a picture file as decoded (the files made here carry no orientation tag).
Future<(int, int)> photoSize(String path) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(await File(path).readAsBytes());
  final descriptor = await ui.ImageDescriptor.encoded(buffer);
  final size = (descriptor.width, descriptor.height);
  descriptor.dispose();
  buffer.dispose();
  return size;
}

/// [folder]: where to write (the cache folder by default).
Future<String> _target([String? folder]) async => '${folder ?? (await getTemporaryDirectory()).path}/printbot-photo-${const Uuid().v4()}.jpg';

/// Applies rotate → flip → centre-crop to the picture at [sourcePath] (always the one picked, so edits never add up)
/// and writes a JPEG to the cache folder.
Future<ProcessedPhoto> renderPhoto(String sourcePath, PhotoEdits edits, {String? folder}) async {
  final job = (
    source: sourcePath,
    target: await _target(folder),
    rotation: normalizeRotation(edits.rotation),
    flip: edits.flipHorizontal,
    aspectWidth: edits.aspect?.$1,
    aspectHeight: edits.aspect?.$2,
  );
  final result = await compute(_render, job);
  return ProcessedPhoto(path: result.path, width: result.width, height: result.height);
}

/// Cuts out what the crop screen framed (after turning the picture) and writes a JPEG to the cache folder.
Future<ProcessedPhoto> cropPhoto(String sourcePath, CropResult crop, {String? folder}) async {
  final job = (source: sourcePath, target: await _target(folder), rotation: normalizeRotation(crop.rotation), x: crop.left, y: crop.top, width: crop.width, height: crop.height);
  final result = await compute(_crop, job);
  return ProcessedPhoto(path: result.path, width: result.width, height: result.height);
}

typedef _Result = ({String path, int width, int height});

img.Image _decode(String path) {
  final decoded = img.decodeImage(File(path).readAsBytesSync());
  if (decoded == null) throw const FormatException('This picture could not be read');
  // Decode once with the orientation fixed; nothing of the EXIF data is kept (no location goes to the shop).
  final baked = img.bakeOrientation(decoded);
  baked.exif = img.ExifData();
  return baked;
}

img.Image _capped(img.Image image) {
  final longEdge = math.max(image.width, image.height);
  if (longEdge <= maxPhotoLongEdge) return image;
  return image.width >= image.height
      ? img.copyResize(image, width: maxPhotoLongEdge, interpolation: img.Interpolation.average)
      : img.copyResize(image, height: maxPhotoLongEdge, interpolation: img.Interpolation.average);
}

_Result _write(img.Image image, String target) {
  File(target).writeAsBytesSync(img.encodeJpg(image, quality: _jpegQuality), flush: true);
  return (path: target, width: image.width, height: image.height);
}

_Result _render(({String source, String target, int rotation, bool flip, int? aspectWidth, int? aspectHeight}) job) {
  // Downscale first so rotating a 48 MP photo doesn't work on a full-size buffer.
  var image = _capped(_decode(job.source));
  if (job.rotation != 0) image = img.copyRotate(image, angle: job.rotation);
  if (job.flip) image = img.flipHorizontal(image);
  if (job.aspectWidth != null && job.aspectHeight != null) {
    final rect = centerCropRect(image.width, image.height, (job.aspectWidth!, job.aspectHeight!));
    if (rect != null) image = img.copyCrop(image, x: rect.x, y: rect.y, width: rect.width, height: rect.height);
  }
  return _write(image, job.target);
}

_Result _crop(({String source, String target, int rotation, int x, int y, int width, int height}) job) {
  var image = _decode(job.source);
  if (job.rotation != 0) image = img.copyRotate(image, angle: job.rotation);
  final x = job.x.clamp(0, image.width - 1);
  final y = job.y.clamp(0, image.height - 1);
  image = img.copyCrop(image, x: x, y: y, width: job.width.clamp(1, image.width - x), height: job.height.clamp(1, image.height - y));
  return _write(_capped(image), job.target);
}
