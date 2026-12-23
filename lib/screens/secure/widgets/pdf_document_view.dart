import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../ui/ui.dart';
import '../legal/pdf.dart';
import 'device_gate.dart';

/// Android can't show a PDF inline without writing it to disk; say where to view it.
const pdfElsewhere = "Open it on the shop's computer or the web app to view or print it.";

/// The page's origin. Never contacted (the page is loaded from a string, `.invalid` never resolves); it only gives the
/// page a real origin for the blob URL it creates.
const _viewerOrigin = 'https://legal-document.invalid/';

/// A decrypted PDF (expoPrintbotApp components/legal-docs/PdfDocumentView.tsx). iOS: shown in a WebView from a base64
/// `data:` URL turned into an in-memory blob (nothing is written to disk, nothing loads from the network). Android: a
/// note on where to view it instead, as the Expo app does.
class PdfDocumentView extends StatefulWidget {
  const PdfDocumentView({super.key, required this.bytes, required this.pageCount});
  final Uint8List bytes;
  final int pageCount;

  @override
  State<PdfDocumentView> createState() => _PdfDocumentViewState();
}

class _PdfDocumentViewState extends State<PdfDocumentView> {
  WebViewController? _controller;

  String get _pages => '${widget.pageCount} ${widget.pageCount == 1 ? 'page' : 'pages'}';

  @override
  void initState() {
    super.initState();
    if (Platform.isIOS) _controller = _makeController(widget.bytes);
  }

  @override
  void didUpdateWidget(PdfDocumentView old) {
    super.didUpdateWidget(old);
    if (Platform.isIOS && !identical(old.bytes, widget.bytes)) _controller = _makeController(widget.bytes);
  }

  WebViewController _makeController(Uint8List bytes) => WebViewController()
    ..setJavaScriptMode(JavaScriptMode.unrestricted)
    ..setBackgroundColor(const Color(0x00000000))
    // Only the page itself and the blob it creates: links in the PDF don't open, nothing loads from the network.
    ..setNavigationDelegate(NavigationDelegate(
      onNavigationRequest: (request) => request.url == _viewerOrigin || request.url == 'about:blank' || request.url.startsWith('blob:${_viewerOrigin.substring(0, _viewerOrigin.length - 1)}/')
          ? NavigationDecision.navigate
          : NavigationDecision.prevent,
    ))
    ..loadHtmlString(_pdfViewerHtml(pdfDataUrl(bytes)), baseUrl: _viewerOrigin);

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final controller = _controller;
    if (controller == null) {
      return PbCard(
        child: CardColumn(children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const IconTile(LucideIcons.monitor_smartphone, tone: TileTone.legal, size: 40),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                PbText('PDF · $_pages', variant: TextVariant.bodyStrong),
                const SizedBox(height: 4),
                const PbText("It opened and its signature checks out, but this phone can't show PDFs here. $pdfElsewhere", variant: TextVariant.subhead, tone: TextTone.textSecondary),
              ]),
            ),
          ]),
        ]),
      );
    }
    return Padding(
      padding: context.gutter,
      child: Semantics(
        label: 'PDF document, $_pages',
        child: Container(
          height: 560,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(color: p.surfaceSunken, borderRadius: BorderRadius.circular(context.radii.tile), border: Border.all(color: p.border, width: 0.6)),
          child: WebViewWidget(controller: controller),
        ),
      ),
    );
  }
}

/// A page that shows the PDF from a data URL as a blob in a full-size frame (no network, no disk).
String _pdfViewerHtml(String dataUrl) => '''<!doctype html><html><head><meta name="viewport" content="width=device-width, initial-scale=1">
<style>html,body{margin:0;height:100%;background:transparent}iframe{border:0;width:100%;height:100%;display:block}</style></head><body><script>
fetch(${jsonEncode(dataUrl)}).then(function (r) { return r.blob(); }).then(function (b) {
  var f = document.createElement("iframe");
  f.title = "PDF document";
  f.src = URL.createObjectURL(new Blob([b], { type: "application/pdf" }));
  document.body.appendChild(f);
});
</script></body></html>''';
