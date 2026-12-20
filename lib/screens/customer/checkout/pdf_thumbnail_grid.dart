import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../../core/config.dart';
import '../../../core/theme/app_theme.dart';

/// Tap-to-select PDF page thumbnails rendered with pdf.js inside a WebView (expoPrintbotApp
/// components/checkout/PdfThumbnailGrid.tsx). The page runs under the API's origin, so fetching `preview_url` with the
/// bearer token is same-origin; the token only ever goes to the API.

const _pdfjsVersion = '3.11.174';
const _pdfjsBase = 'https://cdnjs.cloudflare.com/ajax/libs/pdf.js/$_pdfjsVersion';
// Subresource-integrity hashes published by cdnjs for pdf.js 3.11.174.
const _pdfjsSri = 'sha512-q+4liFwdPC/bNdhUpZx6aXDx/h77yEQtn4I1slHydcbZK34nLaR3cAeYSJshoxIOq3mjEf7xJE8YWIUHMn+oCQ==';
const _pdfjsWorkerSha512 = 'BbrZ76UNZq5BhH7LL7pn9A4TKQpQeNCHOo65/akfelcIBbcVvYWOFQKPXIrykE3qZxYjmDX573oa4Ywsc7rpTw==';

String _hex(Color c) => '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';
String _scriptJson(Object value) => jsonEncode(value).replaceAll('<', r'<').replaceAll(' ', r' ').replaceAll(' ', r' ');

String _html(Map<String, Object> config, {required Color bg, required Color fg, required Color border, required Color primary}) => '''<!doctype html>
<html>
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no" />
<style>
  html, body { margin: 0; padding: 0; background: ${_hex(bg)}; color: ${_hex(fg)};
    font-family: -apple-system, BlinkMacSystemFont, Roboto, sans-serif; -webkit-user-select: none; user-select: none; }
  #grid { display: grid; grid-template-columns: repeat(3, 1fr); gap: 12px; padding: 8px 16px 16px; }
  .page { position: relative; border-radius: 10px; border: 2px solid ${_hex(border)}; background: #fff; overflow: hidden;
    aspect-ratio: 1 / 1.414; display: flex; align-items: center; justify-content: center; -webkit-tap-highlight-color: transparent;
    transition: border-color 150ms ease-out, transform 150ms ease-out; }
  .page:active { transform: scale(0.98); }
  .page.sel { border-color: ${_hex(primary)}; }
  .page canvas { max-width: 100%; max-height: 100%; transition: opacity 150ms ease-out; }
  .page:not(.sel) canvas { opacity: 0.4; }
  .num { position: absolute; bottom: 6px; left: 6px; font-size: 12px; font-weight: 600; background: rgba(0,0,0,0.65);
    color: #fff; border-radius: 999px; padding: 2px 8px; font-variant-numeric: tabular-nums; }
  .check { position: absolute; top: 6px; right: 6px; width: 22px; height: 22px; border-radius: 11px; background: ${_hex(primary)};
    color: #fff; display: none; align-items: center; justify-content: center; font-size: 14px; font-weight: 700; }
  .page.sel .check { display: flex; }
  .spinner { width: 18px; height: 18px; border: 2px solid #ccc; border-top-color: ${_hex(primary)}; border-radius: 50%;
    animation: spin 0.8s linear infinite; }
  @keyframes spin { to { transform: rotate(360deg); } }
</style>
<script src="$_pdfjsBase/pdf.min.js" integrity="$_pdfjsSri" crossorigin="anonymous" referrerpolicy="no-referrer"></script>
</head>
<body>
<div id="grid"></div>
<script>
(function () {
  var CONFIG = ${_scriptJson(config)};
  var selected = new Set(CONFIG.selected);
  var grid = document.getElementById('grid');

  function post(message) {
    if (window.PrintBotPages) PrintBotPages.postMessage(JSON.stringify(message));
  }
  function sortedSelection() {
    return Array.from(selected).sort(function (a, b) { return a - b; });
  }
  function paint() {
    var tiles = grid.querySelectorAll('.page');
    for (var i = 0; i < tiles.length; i++) {
      tiles[i].classList.toggle('sel', selected.has(Number(tiles[i].getAttribute('data-page'))));
    }
  }
  window.__setSelection = function (pages) { selected = new Set(pages); paint(); };

  function toBase64(buffer) {
    var bytes = new Uint8Array(buffer), binary = '';
    for (var i = 0; i < bytes.length; i++) binary += String.fromCharCode(bytes[i]);
    return btoa(binary);
  }

  // Load the worker only after checking its SHA-512 against the published SRI hash.
  async function setupWorker() {
    var lib = window.pdfjsLib;
    if (window.crypto && window.crypto.subtle) {
      var response = await fetch(CONFIG.workerUrl, { mode: 'cors', credentials: 'omit' });
      var buffer = await response.arrayBuffer();
      var digest = await window.crypto.subtle.digest('SHA-512', buffer);
      if (toBase64(digest) !== CONFIG.workerSha512) throw new Error('pdf.js worker failed its integrity check');
      var blobUrl = URL.createObjectURL(new Blob([buffer], { type: 'text/javascript' }));
      lib.GlobalWorkerOptions.workerPort = new Worker(blobUrl);
      return;
    }
    if (CONFIG.allowUnverifiedWorker) {
      lib.GlobalWorkerOptions.workerSrc = CONFIG.workerUrl; // development over plain http only
      return;
    }
    throw new Error('Secure context unavailable for thumbnails');
  }

  async function main() {
    var lib = window.pdfjsLib;
    if (!lib) throw new Error('pdf.js failed to load');
    await setupWorker();

    var pdf = await lib.getDocument({
      url: CONFIG.url,
      httpHeaders: { Authorization: 'Bearer ' + CONFIG.token },
      withCredentials: false,
      isEvalSupported: false,
      disableAutoFetch: true,
    }).promise;

    post({ type: 'ready', numPages: pdf.numPages });

    var observer = new IntersectionObserver(function (entries) {
      entries.forEach(function (entry) {
        if (!entry.isIntersecting) return;
        observer.unobserve(entry.target);
        renderTile(entry.target);
      });
    }, { rootMargin: '400px 0px' });

    function renderTile(tile) {
      var number = Number(tile.getAttribute('data-page'));
      pdf.getPage(number).then(function (page) {
        var base = page.getViewport({ scale: 1 });
        var width = tile.clientWidth || 110;
        var scale = (width * Math.min(window.devicePixelRatio || 1, 2)) / base.width;
        var viewport = page.getViewport({ scale: scale });
        var canvas = document.createElement('canvas');
        canvas.width = Math.floor(viewport.width);
        canvas.height = Math.floor(viewport.height);
        return page.render({ canvasContext: canvas.getContext('2d'), viewport: viewport }).promise.then(function () {
          var spinner = tile.querySelector('.spinner');
          if (spinner) spinner.remove();
          tile.insertBefore(canvas, tile.firstChild);
        });
      }).catch(function () {
        var spinner = tile.querySelector('.spinner');
        if (spinner) spinner.remove();
      });
    }

    for (var n = 1; n <= pdf.numPages; n++) {
      var tile = document.createElement('div');
      tile.className = 'page';
      tile.setAttribute('data-page', String(n));
      tile.innerHTML = '<div class="spinner"></div><span class="num">' + n + '</span><span class="check">\\u2713</span>';
      tile.addEventListener('click', (function (pageNumber) {
        return function () {
          if (selected.has(pageNumber)) selected.delete(pageNumber); else selected.add(pageNumber);
          paint();
          post({ type: 'selection', pages: sortedSelection() });
        };
      })(n));
      grid.appendChild(tile);
      observer.observe(tile);
    }
    paint();
  }

  main().catch(function (error) {
    post({ type: 'error', message: String((error && error.message) || error) });
  });
})();
</script>
</body>
</html>''';

class PdfThumbnailGrid extends StatefulWidget {
  const PdfThumbnailGrid({super.key, required this.previewUrl, required this.accessToken, required this.selected, required this.onSelectionChange, required this.onError, this.onReady});
  final String previewUrl, accessToken;
  final List<int> selected;
  final ValueChanged<List<int>> onSelectionChange;
  final ValueChanged<String> onError;
  final ValueChanged<int>? onReady;

  @override
  State<PdfThumbnailGrid> createState() => PdfThumbnailGridState();
}

class PdfThumbnailGridState extends State<PdfThumbnailGrid> {
  late final WebViewController _web;
  bool _loaded = false;

  /// The bearer token only ever goes to the API.
  bool get _trusted => widget.previewUrl.startsWith('${AppConfig.apiOrigin}/');

  @override
  void initState() {
    super.initState();
    _web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..addJavaScriptChannel('PrintBotPages', onMessageReceived: (message) => _onMessage(message.message))
      ..setNavigationDelegate(NavigationDelegate(
        // Only the first document may load in the top frame; never navigate away (look-alike hosts don't match).
        onNavigationRequest: (request) {
          final origin = AppConfig.apiOrigin;
          final url = request.url;
          final allowed = url == 'about:blank' || url == origin || url.startsWith('$origin/') || url.startsWith('blob:');
          return allowed || !request.isMainFrame ? NavigationDecision.navigate : NavigationDecision.prevent;
        },
        onWebResourceError: (error) {
          if (error.isForMainFrame ?? false) widget.onError('Preview failed to load');
        },
      ));
    if (!_trusted) WidgetsBinding.instance.addPostFrameCallback((_) => widget.onError('Preview unavailable'));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loaded || !_trusted) return;
    _loaded = true;
    final p = context.pb;
    _web.setBackgroundColor(p.canvas);
    // The first selection is in the HTML; later changes go through setSelection. The token is read once: a refreshed one
    // would reload the page and undo the selection.
    _web.loadHtmlString(
      _html(
        {
          'url': widget.previewUrl,
          'token': widget.accessToken,
          'selected': widget.selected,
          'workerUrl': '$_pdfjsBase/pdf.worker.min.js',
          'workerSha512': _pdfjsWorkerSha512,
          'allowUnverifiedWorker': kDebugMode,
        },
        bg: p.canvas,
        fg: p.text,
        border: p.border,
        primary: p.accent,
      ),
      baseUrl: AppConfig.apiOrigin,
    );
  }

  void _onMessage(String raw) {
    final Map<String, Object?> data;
    try {
      data = (jsonDecode(raw) as Map).cast<String, Object?>();
    } catch (_) {
      return;
    }
    switch (data['type']) {
      case 'ready':
        final pages = data['numPages'];
        if (pages is! num) return;
        setSelection(widget.selected);
        widget.onReady?.call(pages.toInt());
      case 'selection':
        final pages = data['pages'];
        if (pages is List) widget.onSelectionChange(pages.whereType<num>().map((n) => n.toInt()).toList());
      case 'error':
        widget.onError(data['message'] is String ? data['message'] as String : 'Preview failed');
    }
  }

  /// Shows [pages] as selected (typed in the range field).
  void setSelection(List<int> pages) => _web.runJavaScript('window.__setSelection && window.__setSelection(${jsonEncode(pages)}); true;');

  @override
  Widget build(BuildContext context) => _trusted ? WebViewWidget(controller: _web) : const SizedBox.expand();
}
