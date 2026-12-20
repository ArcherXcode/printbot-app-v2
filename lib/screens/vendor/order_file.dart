import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../core/api/json.dart';
import '../../core/auth/session.dart';
import '../../core/config.dart';
import '../../core/theme/app_theme.dart';
import '../../ui/ui.dart';
import 'data/vendor_api.dart';
import 'vendor_order.dart';

/// A file on one of the shop's orders, opened from its print ticket (expoPrintbotApp app/(private)/(more)/order-file/
/// [id].tsx). The path holds the item's `file_id`, the query its order (`/order-file/<file id>?orderId=<order id>`).
/// The PDF or photo is drawn read-only with pinch to zoom; if it can't be shown, an error with "Try again".
class OrderFileScreen extends ConsumerStatefulWidget {
  const OrderFileScreen({super.key, required this.itemId});

  /// The item's `file_id`.
  final String itemId;

  @override
  ConsumerState<OrderFileScreen> createState() => _OrderFileScreenState();
}

enum _ViewState { loading, ready, failed }

class _OrderFileScreenState extends ConsumerState<OrderFileScreen> {
  _ViewState _state = _ViewState.loading;
  int _attempt = 0;

  String get _orderId => GoRouterState.of(context).uri.queryParameters['orderId'] ?? '';

  /// Asking for the order first also renews an expired session, whose token the page needs.
  Future<void> _retry() async {
    final orderId = _orderId;
    if (orderId.isNotEmpty) await ref.refresh(vendorOrderProvider(orderId).future).then<void>((_) {}, onError: (_) {});
    if (mounted) {
      setState(() {
        _state = _ViewState.loading;
        _attempt++;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final orderId = _orderId;
    final orderQuery = orderId.isEmpty ? null : ref.watch(vendorOrderProvider(orderId));
    final item = asJsonList(orderQuery?.value?['items']).where((entry) => entry['file_id'] == widget.itemId).firstOrNull;
    final kind = item != null ? viewableKind(item) : null;
    final orderLoading = orderQuery != null && orderQuery.isLoading && !orderQuery.hasValue;
    final token = ref.watch(sessionProvider.select((s) => s.accessToken));
    final failed = _state == _ViewState.failed || kIsWeb || (!orderLoading && kind == null);
    final title = asString(item?['original_name']) ?? 'File';

    if (failed) {
      return PbScreen(title: title, children: [
        EmptyState(
          icon: LucideIcons.file_x,
          tone: TileTone.danger,
          title: "Couldn't open this file here.",
          message: 'It may have been deleted, or the connection dropped. You can also open it from this order in the PrintBot web dashboard.',
          actionLabel: 'Try again',
          onAction: _retry,
        ),
      ]);
    }

    final p = context.pb;
    return Scaffold(
      backgroundColor: p.canvas,
      appBar: PbNavBar(title: title),
      body: Stack(children: [
        if (item != null && kind != null && token != null)
          AnimatedOpacity(
            opacity: _state == _ViewState.ready ? 1 : 0,
            duration: Motion.of(context, const Duration(milliseconds: 220)),
            child: OrderFileView(
              key: ValueKey('${widget.itemId}-$_attempt'),
              fileId: widget.itemId,
              accessToken: token,
              kind: kind,
              background: p.canvas,
              onReady: () {
                if (mounted) setState(() => _state = _ViewState.ready);
              },
              onError: (message) {
                if (kDebugMode) debugPrint("[order-file] couldn't show the file: $message");
                if (mounted) setState(() => _state = _ViewState.failed);
              },
            ),
          ),
        if (_state == _ViewState.loading)
          IgnorePointer(child: Center(child: SizedBox(width: 36, height: 36, child: CircularProgressIndicator(strokeWidth: 3, color: p.textTertiary)))),
      ]),
    );
  }
}

// The same pdf.js build and integrity hashes as the Expo app (components/vendor/OrderFileView.tsx).
const _pdfjsBase = 'https://cdnjs.cloudflare.com/ajax/libs/pdf.js/3.11.174';
const _pdfjsSri = 'sha512-q+4liFwdPC/bNdhUpZx6aXDx/h77yEQtn4I1slHydcbZK34nLaR3cAeYSJshoxIOq3mjEf7xJE8YWIUHMn+oCQ==';
const _pdfjsWorkerSha512 = 'BbrZ76UNZq5BhH7LL7pn9A4TKQpQeNCHOo65/akfelcIBbcVvYWOFQKPXIrykE3qZxYjmDX573oa4Ywsc7rpTw==';

/// Pure origin (`scheme://host[:port]`) of the API: the page's base URL, so its requests to the API are same-origin.
String get apiPageOrigin => RegExp(r'^(https?://[^/?#]+)', caseSensitive: false).firstMatch(AppConfig.apiOrigin)?.group(1) ?? AppConfig.apiOrigin;

/// A customer's PDF or photo, read-only, with pinch to zoom. `GET /files/:id` needs the bearer token, so a page whose
/// origin is the API's fetches it and draws it from memory: nothing is saved on the phone. Only this page may load in
/// the top frame (links in the file don't open). The token is the one the page started with, so a renewed session
/// doesn't reload the file mid-read.
class OrderFileView extends StatefulWidget {
  const OrderFileView({super.key, required this.fileId, required this.accessToken, required this.kind, required this.background, required this.onReady, required this.onError});
  final String fileId, accessToken;

  /// `pdf` or `image`.
  final String kind;
  final Color background;
  final VoidCallback onReady;
  final ValueChanged<String> onError;

  @override
  State<OrderFileView> createState() => _OrderFileViewState();
}

class _OrderFileViewState extends State<OrderFileView> {
  late final WebViewController _web;

  @override
  void initState() {
    super.initState();
    final origin = apiPageOrigin;
    _web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(widget.background)
      ..enableZoom(true)
      ..addJavaScriptChannel('PrintBotFile', onMessageReceived: (message) => message.message == 'ready' ? widget.onReady() : widget.onError(message.message))
      ..setNavigationDelegate(NavigationDelegate(
        onNavigationRequest: (request) {
          final url = request.url;
          final allowed = url == 'about:blank' || url == origin || url == '$origin/' || url.startsWith('blob:');
          return allowed ? NavigationDecision.navigate : NavigationDecision.prevent;
        },
        onWebResourceError: (error) {
          if (error.isForMainFrame ?? false) widget.onError('The page failed to load');
        },
      ))
      ..loadHtmlString(_buildHtml(), baseUrl: origin);
  }

  String _buildHtml() {
    final config = jsonEncode({
      'url': AppConfig.resolveApiUrl('/files/${Uri.encodeComponent(widget.fileId)}'),
      'token': widget.accessToken,
      'kind': widget.kind,
      'workerUrl': '$_pdfjsBase/pdf.worker.min.js',
      'workerSha512': _pdfjsWorkerSha512,
      'allowUnverifiedWorker': kDebugMode,
    }).replaceAll('<', r'<');
    final c = widget.background;
    final background = 'rgb(${(c.r * 255).round()}, ${(c.g * 255).round()}, ${(c.b * 255).round()})';
    final pdfjs = widget.kind == 'pdf' ? '<script src="$_pdfjsBase/pdf.min.js" integrity="$_pdfjsSri" crossorigin="anonymous" referrerpolicy="no-referrer"></script>' : '';
    return '''<!doctype html>
<html>
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=6" />
<style>
  html, body { margin: 0; background: $background; }
  #pages { padding: 12px 12px 32px; }
  .page { margin: 0 0 12px; background: #fff; overflow: hidden; }
  .page canvas, img { display: block; width: 100%; height: auto; }
</style>
$pdfjs
</head>
<body>
<div id="pages"></div>
<script>
(function () {
  var CONFIG = $config;
  var box = document.getElementById('pages');
  var headers = { Authorization: 'Bearer ' + CONFIG.token };
  function post(text) { if (window.PrintBotFile) window.PrintBotFile.postMessage(text); }

  async function showImage() {
    var response = await fetch(CONFIG.url, { headers: headers });
    if (!response.ok) throw new Error('HTTP ' + response.status);
    var img = new Image();
    img.src = URL.createObjectURL(await response.blob());
    await img.decode();
    box.appendChild(img);
  }

  // Load the worker only after verifying its SHA-512 against the published SRI hash.
  async function setupWorker(lib) {
    if (window.crypto && window.crypto.subtle) {
      var buffer = await (await fetch(CONFIG.workerUrl, { mode: 'cors', credentials: 'omit' })).arrayBuffer();
      var bytes = new Uint8Array(await window.crypto.subtle.digest('SHA-512', buffer)), binary = '';
      for (var i = 0; i < bytes.length; i++) binary += String.fromCharCode(bytes[i]);
      if (btoa(binary) !== CONFIG.workerSha512) throw new Error('pdf.js worker failed its integrity check');
      lib.GlobalWorkerOptions.workerPort = new Worker(URL.createObjectURL(new Blob([buffer], { type: 'text/javascript' })));
    } else if (CONFIG.allowUnverifiedWorker) {
      lib.GlobalWorkerOptions.workerSrc = CONFIG.workerUrl; // dev over plain http only
    } else {
      throw new Error('Secure context unavailable');
    }
  }

  async function showPdf() {
    var lib = window.pdfjsLib;
    if (!lib) throw new Error('pdf.js failed to load');
    await setupWorker(lib);
    var pdf = await lib.getDocument({ url: CONFIG.url, httpHeaders: headers, withCredentials: false, isEvalSupported: false, disableAutoFetch: true }).promise;
    var first = (await pdf.getPage(1)).getViewport({ scale: 1 });

    // Pages are drawn as they come near the screen and dropped again once far away, so long files fit in memory.
    var observer = new IntersectionObserver(function (entries) {
      entries.forEach(function (entry) {
        if (entry.isIntersecting) draw(entry.target);
        else entry.target.textContent = '';
      });
    }, { rootMargin: '1200px 0px' });

    function draw(holder) {
      if (holder.firstChild) return;
      var canvas = document.createElement('canvas');
      holder.appendChild(canvas);
      pdf.getPage(Number(holder.getAttribute('data-page'))).then(function (page) {
        var base = page.getViewport({ scale: 1 });
        holder.style.aspectRatio = base.width + ' / ' + base.height;
        var viewport = page.getViewport({ scale: (holder.clientWidth * Math.min((window.devicePixelRatio || 1) * 1.5, 3)) / base.width });
        canvas.width = Math.floor(viewport.width);
        canvas.height = Math.floor(viewport.height);
        return page.render({ canvasContext: canvas.getContext('2d'), viewport: viewport }).promise;
      }).catch(function () {});
    }

    for (var n = 1; n <= pdf.numPages; n++) {
      var holder = document.createElement('div');
      holder.className = 'page';
      holder.setAttribute('data-page', String(n));
      holder.style.aspectRatio = first.width + ' / ' + first.height;
      box.appendChild(holder);
      observer.observe(holder);
    }
  }

  (CONFIG.kind === 'image' ? showImage() : showPdf()).then(function () { post('ready'); }, function (error) {
    post(String((error && error.message) || error));
  });
})();
</script>
</body>
</html>''';
  }

  @override
  Widget build(BuildContext context) => WebViewWidget(controller: _web);
}
