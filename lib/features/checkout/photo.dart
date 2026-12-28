import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import 'photo_shape.dart';

export 'photo_shape.dart';

/// Photos made ready for uploading with the pure-Dart `image` package, off the UI thread: decoded once with the orientation
/// fixed, downscaled to the long-edge cap, and always re-encoded as JPEG (so any format the phone gives becomes one the
/// server takes). Location and other EXIF data are dropped. Turning and cutting is only a setting ([PhotoEdit]).

class ProcessedPhoto {
  const ProcessedPhoto({required this.path, required this.width, required this.height});
  final String path;
  final int width, height;
}

/// Long edge cap: plenty for 300 dpi A4 prints while keeping uploads reasonable.
const maxPhotoLongEdge = 4096;
const _jpegQuality = 92;

/// The image type of a picture file, from its name.
String imageMimeOf(String path, [String? reported]) {
  if (reported != null && reported.startsWith('image/')) return reported;
  return switch (path.split('.').last.toLowerCase()) {
    'png' => 'image/png',
    'webp' => 'image/webp',
    _ => 'image/jpeg',
  };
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

/// The picture at [sourcePath], whole and upright, as a JPEG in the cache folder ([folder] by default).
Future<ProcessedPhoto> uprightPhoto(String sourcePath, {String? folder}) async {
  final target = '${folder ?? (await getTemporaryDirectory()).path}/printbot-photo-${const Uuid().v4()}.jpg';
  final result = await compute(_upright, (source: sourcePath, target: target));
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

_Result _upright(({String source, String target}) job) {
  final image = _capped(_decode(job.source));
  File(job.target).writeAsBytesSync(img.encodeJpg(image, quality: _jpegQuality), flush: true);
  return (path: job.target, width: image.width, height: image.height);
}
