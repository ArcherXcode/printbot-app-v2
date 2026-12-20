import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../../../core/sealed/pdf_pages.dart';
import '../../../core/sealed/sealed.dart';

// expoPrintbotApp lib/legal-docs/pdf.ts.

/// PDFs up to 20 MB (the API accepts that plus the encryption overhead).
const maxPdfBytes = 20 * 1024 * 1024;

typedef PickedPdf = ({String name, Uint8List bytes, int pageCount});

class PdfPickError implements Exception {
  const PdfPickError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The picker copies the file into the app's cache; don't leave a plain copy of a legal document behind. Only a copy
/// inside the app's own cache is deleted, never the person's original.
Future<void> _discardCopy(String? path) async {
  if (path == null) return;
  try {
    final cache = (await getTemporaryDirectory()).resolveSymbolicLinksSync();
    final file = File(path);
    if (!file.existsSync()) return;
    if (file.resolveSymbolicLinksSync().startsWith('$cache${Platform.pathSeparator}')) file.deleteSync();
  } catch (_) {
    // Already gone.
  }
}

/// pdf-lib's page count, on a background isolate (a 20 MB PDF takes a moment to read).
Future<int?> _countPages(Uint8List bytes) => Isolate.run(() => countPdfPagesSync(bytes));

/// Picks one PDF and checks it (a real PDF, readable, at most 20 MB). Null when the person cancels.
Future<PickedPdf?> pickLegalPdf() async {
  final asset = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: const ['pdf']);
  if (asset == null) return null;
  try {
    final size = asset.lengthSync();
    if (size != null && size > maxPdfBytes) throw const PdfPickError('This PDF is larger than 20 MB. Try a smaller file.');
    Uint8List bytes;
    try {
      bytes = await asset.readAsBytes();
    } catch (_) {
      throw const PdfPickError("Couldn't read that file. Try again or pick another one.");
    }
    if (bytes.length > maxPdfBytes) throw const PdfPickError('This PDF is larger than 20 MB. Try a smaller file.');
    if (!looksLikePdf(bytes)) throw const PdfPickError("That file isn't a PDF. Pick a PDF document.");
    final pageCount = await _countPages(bytes);
    if (pageCount == null || pageCount == 0) throw const PdfPickError("This PDF couldn't be read. It may be damaged or password-protected.");
    return (name: asset.name.isEmpty ? 'document.pdf' : asset.name, bytes: bytes, pageCount: pageCount);
  } finally {
    await _discardCopy(asset.path);
  }
}

/// A `data:` URL for showing a decrypted PDF in a WebView without writing it to disk.
String pdfDataUrl(Uint8List bytes) {
  final standard = toBase64Url(bytes).replaceAll('-', '+').replaceAll('_', '/');
  final padding = standard.length % 4 == 0 ? '' : '=' * (4 - standard.length % 4);
  return 'data:application/pdf;base64,$standard$padding';
}
