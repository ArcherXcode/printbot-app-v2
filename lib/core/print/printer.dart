import 'package:flutter/services.dart';

/// Android's own print screen for a PDF made in the app (PdfPrinter.kt): any printer the phone can print to.
const printChannel = MethodChannel('cloud.printbot.app/print');

/// Opens the print screen with the paper set to [widthMm] × [heightMm]. True once the job is on its way to a printer,
/// false when the person closed the screen without printing.
Future<bool> printPdf(Uint8List pdf, {required String name, required double widthMm, required double heightMm, int pages = 1}) async =>
    await printChannel.invokeMethod<bool>('print', {
      'pdf': pdf,
      'name': name,
      'pages': pages,
      // Thousandths of an inch, as Android counts paper.
      'width': (widthMm / 25.4 * 1000).round(),
      'height': (heightMm / 25.4 * 1000).round(),
    }) ??
    false;
