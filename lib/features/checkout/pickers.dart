import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';

import 'draft.dart';
import 'photo.dart';
import '../../core/share/shared_files.dart';

/// expoPrintbotApp lib/checkout/pickers.ts: documents from the system picker, photos from the photo picker or the
/// camera, as draft files ready to upload.

const maxUploadBytes = 50 * 1024 * 1024;
const docxMime = 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
const documentMimeTypes = ['application/pdf', docxMime];

class PickResult {
  const PickResult(this.files, this.skipped);
  final List<DraftFile> files;
  final List<String> skipped;
  static const empty = PickResult([], []);
}

/// The camera can't be used: access was turned off for PrintBot.
class CameraAccessDenied implements Exception {
  const CameraAccessDenied();
}

String? guessDocumentMime(String name, String? provided) {
  final lower = name.toLowerCase();
  if (provided != null && documentMimeTypes.contains(provided)) return provided;
  if (lower.endsWith('.pdf')) return 'application/pdf';
  if (lower.endsWith('.docx')) return docxMime;
  return null;
}

/// The name the shop sees for a picked photo: pickers name their copies "scaled_26.jpg", "image_picker…" or a random
/// id, so those become "Photo" (or "Photo 2"…), as in the Expo app.
String photoName(String given, int index, int count) {
  final base = given.replaceFirst(RegExp(r'\.[^.]+$'), '');
  final random = RegExp(r'^(scaled_|image_picker|IMG-)|^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$|^\d+$', caseSensitive: false).hasMatch(base);
  final ext = RegExp(r'\.[A-Za-z0-9]+$').firstMatch(given)?.group(0) ?? '.jpg';
  return random ? 'Photo${count > 1 ? ' ${index + 1}' : ''}$ext' : given;
}

/// [name] with another extension ("Photo.jpg" → "Photo.png").
String withExtension(String name, String ext) => '${name.replaceFirst(RegExp(r'\.[^.]+$'), '')}$ext';

DraftFile _draft({
  required DraftFileKind kind,
  required String name,
  required String mimeType,
  required String path,
  required PrintSettings settings,
  int? size,
  String? originalPath,
  String? wholePath,
  CropResult? frame,
  int? width,
  int? height,
  PhotoRender? photo,
}) =>
    DraftFile(
      key: const Uuid().v4(),
      kind: kind,
      name: name,
      mimeType: mimeType,
      localPath: path,
      originalPath: originalPath,
      wholePath: wholePath,
      frame: frame,
      size: size,
      width: width,
      height: height,
      settings: settings,
      photo: photo,
    );

/// PDF / DOCX from the system document picker (no storage permission needed).
Future<PickResult> pickDocuments(PrintSettings settings) async {
  final picked = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: const ['pdf', 'docx']);
  final files = <DraftFile>[];
  final skipped = <String>[];
  for (final asset in picked) {
    final mime = guessDocumentMime(asset.name, asset.xFile.mimeType);
    if (mime == null) {
      skipped.add('${asset.name}: only PDF and Word (.docx) files are supported');
      continue;
    }
    final size = asset.lengthSync() ?? await asset.length();
    if (size != null && size > maxUploadBytes) {
      skipped.add('${asset.name}: larger than 50 MB');
      continue;
    }
    files.add(_draft(kind: DraftFileKind.document, name: asset.name, mimeType: mime, path: asset.path ?? asset.xFile.path, size: size, settings: settings));
  }
  return PickResult(files, skipped);
}

/// Asks the customer where to crop: the picture (already upright), its size and the ratio to keep. Null when they
/// cancel.
typedef CropAsk = Future<CropResult?> Function(String path, (int, int) size, PhotoShape aspect);

/// A photo as a draft, made the way the Expo app makes it: an upright JPEG (centre-cropped to [aspect] for photo prints
/// unless [crop] already framed it), named `name.jpg`. Edits later start from the whole upright photo, or after the
/// crop screen from the framed part; the whole one is kept then too, for a change of photo size.
Future<DraftFile> _photoDraft(String path, String name, PrintSettings settings, PhotoShape? aspect, {CropResult? crop}) async {
  final ProcessedPhoto upright, processed;
  if (crop != null) {
    processed = upright = await cropPhoto(path, crop);
  } else {
    upright = await renderPhoto(path, const PhotoEdits());
    processed = aspect == null ? upright : await renderPhoto(upright.path, PhotoEdits(aspect: aspect));
  }
  return _draft(
    kind: DraftFileKind.image,
    name: withExtension(name, '.jpg'),
    mimeType: 'image/jpeg',
    path: processed.path,
    originalPath: upright.path,
    wholePath: crop == null ? null : path,
    frame: crop,
    width: processed.width,
    height: processed.height,
    settings: settings,
    photo: unedited.copyWith(aspect: aspect?.key),
  );
}

/// Photos from the system photo picker (several at a time, no media permission) or the camera. With an [aspect] (photo
/// prints) one photo is picked and [crop] asks where to frame it, locked to that ratio — the Flutter version of the
/// Android crop screen the Expo app opens; without [crop] it is centre-cropped. The photo editor then lets the customer
/// rotate, flip and re-crop.
Future<PickResult> pickPhotos(String source, PrintSettings settings, PhotoShape? aspect, {CropAsk? crop}) async {
  final picker = ImagePicker();
  final cropping = aspect != null && crop != null;
  final List<XFile> assets;
  try {
    assets = source == 'camera' || cropping
        ? [?await picker.pickImage(source: source == 'camera' ? ImageSource.camera : ImageSource.gallery, maxWidth: 4096, maxHeight: 4096, imageQuality: 100, requestFullMetadata: false)]
        // Cropping and choosing several are mutually exclusive.
        : await picker.pickMultiImage(maxWidth: 4096, maxHeight: 4096, imageQuality: 100, limit: 10, requestFullMetadata: false);
  } on PlatformException catch (error) {
    if (error.code == 'camera_access_denied' || error.code == 'photo_access_denied') throw const CameraAccessDenied();
    rethrow;
  }
  final files = <DraftFile>[];
  final skipped = <String>[];
  for (var i = 0; i < assets.length; i++) {
    final asset = assets[i];
    final name = photoName(asset.name, i, assets.length);
    try {
      if (cropping) {
        // Upright first, so the crop screen shows the photo as it will print.
        final upright = await renderPhoto(asset.path, const PhotoEdits());
        final framed = await crop(upright.path, (upright.width, upright.height), aspect);
        if (framed == null) return PickResult.empty;
        files.add(await _photoDraft(upright.path, name, settings, aspect, crop: framed));
      } else {
        files.add(await _photoDraft(asset.path, name, settings, aspect));
      }
    } catch (_) {
      skipped.add("${asset.name.isEmpty ? 'Photo' : asset.name}: couldn't be processed");
    }
  }
  return PickResult(files, skipped);
}

/// Files shared from another app as order files. [settingsFor] returns null for a kind the service doesn't take;
/// photos are prepared like picked ones (centre-cropped to [aspect] for photo prints).
Future<PickResult> sharedToDrafts(List<SharedFile> shared, PrintSettings? Function(DraftFileKind kind) settingsFor, PhotoShape? aspect) async {
  final files = <DraftFile>[];
  final skipped = <String>[];
  for (final file in shared) {
    final kind = file.isImage ? DraftFileKind.image : DraftFileKind.document;
    final settings = settingsFor(kind);
    if (settings == null) {
      skipped.add("${file.name}: this service doesn't print ${file.isImage ? 'photos' : 'documents'}");
      continue;
    }
    if (!file.isImage) {
      files.add(_draft(kind: DraftFileKind.document, name: file.name, mimeType: file.mimeType, path: file.path, size: file.size, settings: settings));
      continue;
    }
    try {
      files.add(await _photoDraft(file.path, file.name, settings, aspect));
    } catch (_) {
      skipped.add("${file.name}: couldn't be processed");
    }
  }
  return PickResult(files, skipped);
}
