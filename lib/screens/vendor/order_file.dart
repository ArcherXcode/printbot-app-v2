import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../ui/private_screen.dart';
import '../../core/script_json.dart';
import '../../core/api/json.dart';
import '../../core/format.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/tokens.dart';
import '../../ui/ui.dart';
import 'data/shop_files.dart';
import 'data/vendor_api.dart';

/// Where printing happens (the print ticket says the same).
const printOnComputerNote = 'To print, open this order in the PrintBot web dashboard on the shop computer.';

/// Under a new order's files on its ticket: they can be checked before the order is accepted.
const checkBeforeAcceptNote = 'Open the files to check them before you accept. Then accept the order, or reject it with a reason: the customer gets a full refund.';

/// Under a new order's file on the file screen.
const checkThenDecideNote = 'Check it, then accept or reject the order on its ticket.';

/// A new order refused by an API from before view sessions on new orders (it serves files once the order is accepted).
const acceptToSeeFiles = 'Accept the order to see its files.';

/// What the file screen says when a file can't be shown.
typedef ShopFileProblemCopy = ({String title, String message, IconData icon, TileTone tone, bool retry});

String _wait(int? seconds) {
  if (seconds == null || seconds <= 0) return 'a few minutes';
  final minutes = (seconds / 60).ceil();
  return minutes <= 1 ? 'a minute' : '$minutes minutes';
}

/// The wording for each reason a file can't be shown. [orderStatus] (the order as last loaded) tells "accept it first"
/// (a new order on an API from before view sessions on new orders) from "it's done" for `ORDER_NOT_PRINTABLE`.
ShopFileProblemCopy shopFileProblemCopy(ShopFileProblem problem, {Object? orderStatus}) {
  switch (problem.issue) {
    case ShopFileIssue.notPrintable:
      final status = '${orderStatus ?? ''}'.toUpperCase();
      if (status == 'PAID') {
        return (title: acceptToSeeFiles, message: "Its files open here once you've accepted it, until it's ready for pickup.", icon: LucideIcons.eye_off, tone: TileTone.warning, retry: false);
      }
      if (const {'READY', 'COMPLETED', 'UNCOLLECTED'}.contains(status)) {
        return (title: 'This order is printed.', message: 'Files close once an order is ready for pickup.', icon: LucideIcons.lock, tone: TileTone.neutral, retry: false);
      }
      return (title: 'This order is closed.', message: "Its files can't be opened any more.", icon: LucideIcons.lock, tone: TileTone.neutral, retry: false);
    case ShopFileIssue.sealed:
      return (
        title: 'This is a legal document.',
        message: "It's end-to-end encrypted: open it from its card on the print ticket, on a set-up device. Print it from the PrintBot web app on the shop computer.",
        icon: LucideIcons.file_lock,
        tone: TileTone.legal,
        retry: false,
      );
    case ShopFileIssue.needsPdf:
      return (title: "This Word file can't be shown.", message: 'Ask the customer for a PDF.', icon: LucideIcons.file_type, tone: TileTone.warning, retry: false);
    case ShopFileIssue.conversionFailed:
      return (title: "This Word file couldn't be converted.", message: 'Ask the customer for a PDF.', icon: LucideIcons.file_x, tone: TileTone.warning, retry: false);
    case ShopFileIssue.conversionBusy:
      return (title: 'Still converting this Word file.', message: 'PrintBot is converting other files right now. Try again in a minute.', icon: LucideIcons.hourglass, tone: TileTone.neutral, retry: true);
    case ShopFileIssue.wordFile:
      return (title: "This phone can't show Word files.", message: 'Open it in the web dashboard.', icon: LucideIcons.file_type, tone: TileTone.neutral, retry: false);
    case ShopFileIssue.fileExpired:
      return (title: 'File deleted after 24 hours.', message: "Customers' files are deleted for privacy, so this one can't be opened any more.", icon: LucideIcons.file_clock, tone: TileTone.warning, retry: false);
    case ShopFileIssue.rateLimited:
      return (
        title: 'Too many files opened.',
        message: "To keep customers' files private, they can be opened only so often. Try again in ${_wait(problem.retryAfterSeconds)}.",
        icon: LucideIcons.timer,
        tone: TileTone.warning,
        retry: true,
      );
    case ShopFileIssue.offline:
      return (title: "You're offline.", message: 'Check your connection and try again.', icon: LucideIcons.wifi_off, tone: TileTone.danger, retry: true);
    case ShopFileIssue.slow:
      return (title: 'This is taking too long.', message: 'Check your connection and try again.', icon: LucideIcons.hourglass, tone: TileTone.danger, retry: true);
    case ShopFileIssue.notApproved:
      return (title: "Your shop isn't approved.", message: 'Files open only while your shop is approved. Questions? Write to support@printbot.cloud.', icon: LucideIcons.store, tone: TileTone.warning, retry: false);
    case ShopFileIssue.notFound:
      return (title: "Couldn't find this file.", message: "It isn't on this order any more, or the order isn't one of yours.", icon: LucideIcons.file_search, tone: TileTone.neutral, retry: false);
    case ShopFileIssue.failed:
      return (
        title: "Couldn't open this file here.",
        message: 'It may have been deleted, or the connection dropped. You can also open it from this order in the PrintBot web dashboard.',
        icon: LucideIcons.file_x,
        tone: TileTone.danger,
        retry: true,
      );
  }
}

/// Draws a file's bytes. Callbacks: [onReady] once it's on screen, [onError] if it can't be drawn.
typedef ShopFileRenderer = Widget Function(ShopFile file, {required Key key, required Color background, required VoidCallback onReady, required ValueChanged<String> onError});

/// The WebView with pdf.js; tests put a stand-in here.
final shopFileRendererProvider = Provider<ShopFileRenderer>(
  (ref) => (file, {required key, required background, required onReady, required onError}) =>
      ShopFileView(key: key, file: file, background: background, onReady: onReady, onError: onError),
);

/// A file on one of the shop's orders, opened from its print ticket (expoPrintbotApp app/(private)/(more)/order-file/
/// [id].tsx). The path holds the item's `file_id`, the query its order (`/order-file/<file id>?orderId=<order id>`).
///
/// The file comes through the order's view session (data/shop_files.dart) and is drawn read-only with pinch to zoom,
/// from memory. If it can't be shown, the screen says why and, where it can help, offers "Try again".
class OrderFileScreen extends ConsumerStatefulWidget {
  const OrderFileScreen({super.key, required this.itemId, required this.orderId});

  /// The item's `file_id`.
  final String itemId;
  final String orderId;

  @override
  ConsumerState<OrderFileScreen> createState() => _OrderFileScreenState();
}

class _OrderFileScreenState extends ConsumerState<OrderFileScreen> {
  /// The bytes, in memory for as long as the screen is open (a failed drawing tries again from them).
  ShopFile? _file;
  ShopFileProblem? _problem;
  bool _shown = false;

  /// Counts loads and drawings, so an answer for an earlier one is ignored and each drawing gets a fresh view.
  int _attempt = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load();
    });
  }

  Json? _itemOf(Json? order) => asJsonList(order?['items']).where((entry) => entry['file_id'] == widget.itemId).firstOrNull;

  Future<void> _load() async {
    final attempt = ++_attempt;
    setState(() {
      _file = null;
      _problem = null;
      _shown = false;
    });
    if (kIsWeb || widget.orderId.isEmpty) {
      setState(() => _problem = const ShopFileProblem(ShopFileIssue.failed));
      return;
    }
    Json? order;
    try {
      order = await ref.read(vendorOrderProvider(widget.orderId).future);
    } catch (_) {
      order = null; // the session answers for itself
    }
    if (!mounted || attempt != _attempt) return;
    ShopFileProblem? problem;
    ShopFile? file;
    try {
      file = await ref.read(shopFilesProvider).open(orderId: widget.orderId, fileId: widget.itemId, orderItem: _itemOf(order));
    } on ShopFileProblem catch (error) {
      problem = error;
    } catch (error) {
      if (kDebugMode) debugPrint("[order-file] couldn't open the file: $error");
      problem = const ShopFileProblem(ShopFileIssue.failed);
    }
    if (!mounted || attempt != _attempt) return;
    // The order has moved on (accepted, ready, cancelled) since it was loaded: show its status as it is now.
    if (problem?.issue == ShopFileIssue.notPrintable) ref.invalidate(vendorOrderProvider(widget.orderId));
    setState(() {
      _file = file;
      _problem = problem;
    });
  }

  /// After a failed drawing the bytes are still here: draw again. Otherwise ask the server again.
  void _retry() {
    final file = _file;
    if (file != null && _problem?.issue == ShopFileIssue.failed) {
      setState(() {
        _attempt++;
        _problem = null;
        _shown = false;
      });
      return;
    }
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final orderQuery = widget.orderId.isEmpty ? null : ref.watch(vendorOrderProvider(widget.orderId));
    final order = orderQuery?.value;
    final item = _itemOf(order);
    final title = asString(item?['original_name']) ?? 'File';
    final problem = _problem;

    if (problem != null) {
      final copy = shopFileProblemCopy(problem, orderStatus: order?['status']);
      return PbScreen(title: title, children: [
        EmptyState(
          icon: copy.icon,
          tone: copy.tone,
          title: copy.title,
          message: copy.message,
          actionLabel: copy.retry ? 'Try again' : null,
          onAction: copy.retry ? _retry : null,
        ),
      ]);
    }

    final p = context.pb;
    final file = _file;
    final render = ref.watch(shopFileRendererProvider);
    final pages = file?.pageCount;
    final what = file == null
        ? null
        : file.format == 'image'
            ? 'Photo'
            : (pages != null && pages > 0 ? 'PDF, ${pluralize(pages, 'page')}' : 'PDF');
    return Scaffold(
      backgroundColor: p.canvas,
      appBar: PbNavBar(title: title),
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(
          child: Stack(children: [
            if (file != null)
              Semantics(
                container: true,
                label: '$what, view only',
                child: AnimatedOpacity(
                  opacity: _shown ? 1 : 0,
                  duration: Motion.of(context, const Duration(milliseconds: 220)),
                  child: render(
                    file,
                    key: ValueKey('${widget.itemId}-$_attempt'),
                    background: p.canvas,
                    onReady: () {
                      if (mounted) setState(() => _shown = true);
                    },
                    onError: (message) {
                      if (kDebugMode) debugPrint("[order-file] couldn't show the file: $message");
                      if (mounted) setState(() => _problem = const ShopFileProblem(ShopFileIssue.failed));
                    },
                  ),
                ),
              ),
            if (!_shown)
              Semantics(
                label: 'Opening the file',
                child: IgnorePointer(child: Center(child: SizedBox(width: 36, height: 36, child: CircularProgressIndicator(strokeWidth: 3, color: p.textTertiary)))),
              ),
          ]),
        ),
        _ViewOnlyNote(convertedFromWord: file?.convertedFrom == 'docx', isNew: '${order?['status'] ?? ''}'.toUpperCase() == 'PAID'),
      ]),
    );
  }
}

/// Under the file: it's view only, and printing happens on the shop computer (a new order: check it, then decide).
class _ViewOnlyNote extends StatelessWidget {
  const _ViewOnlyNote({required this.convertedFromWord, required this.isNew});
  final bool convertedFromWord, isNew;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final text = [if (convertedFromWord) "Shown as a PDF made from the customer's Word file.", 'View only.', isNew ? checkThenDecideNote : printOnComputerNote].join(' ');
    return Container(
      decoration: BoxDecoration(color: p.surface, border: Border(top: BorderSide(color: p.border, width: 0.6))),
      padding: EdgeInsets.fromLTRB(20, 10, 20, 10 + MediaQuery.viewPaddingOf(context).bottom),
      child: Semantics(
        container: true,
        label: text,
        excludeSemantics: true,
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: const EdgeInsets.only(top: 2), child: Icon(isNew ? LucideIcons.eye : LucideIcons.monitor, size: 16, color: p.textTertiary)),
          const SizedBox(width: 8),
          Expanded(child: PbText(text, variant: TextVariant.footnote, tone: TextTone.textTertiary)),
        ]),
      ),
    );
  }
}

// The same pdf.js build and integrity hashes as the Expo app (components/vendor/OrderFileView.tsx).
const _pdfjsBase = 'https://cdnjs.cloudflare.com/ajax/libs/pdf.js/3.11.174';
const _pdfjsSri = 'sha512-q+4liFwdPC/bNdhUpZx6aXDx/h77yEQtn4I1slHydcbZK34nLaR3cAeYSJshoxIOq3mjEf7xJE8YWIUHMn+oCQ==';
const _pdfjsWorkerSha512 = 'BbrZ76UNZq5BhH7LL7pn9A4TKQpQeNCHOo65/akfelcIBbcVvYWOFQKPXIrykE3qZxYjmDX573oa4Ywsc7rpTw==';

/// The page's origin. Never contacted (the page is loaded from a string; `.invalid` never resolves): it gives the page
/// a secure origin of its own, apart from the API's, for its blob URLs and pdf.js's verified worker. The page holds no
/// token and makes no request to the API.
const _viewerOrigin = 'https://shop-file.invalid/';

/// Raw bytes per call into the page: 768 KB, 1 MB as base64.
const _chunkBytes = 3 * 256 * 1024;

String _cssColor(Color c) => 'rgb(${(c.r * 255).round()}, ${(c.g * 255).round()}, ${(c.b * 255).round()})';

/// A customer's PDF or photo, read-only, with pinch to zoom. The bytes are handed to the page in pieces and drawn
/// from memory (pdf.js for PDFs, a blob URL for photos): nothing is saved on the phone. Only this page may load in the
/// top frame (links in the file don't open), and the long-press menu is off.
class ShopFileView extends StatefulWidget {
  const ShopFileView({super.key, required this.file, required this.background, required this.onReady, required this.onError});
  final ShopFile file;
  final Color background;
  final VoidCallback onReady;
  final ValueChanged<String> onError;

  @override
  State<ShopFileView> createState() => _ShopFileViewState();
}

class _ShopFileViewState extends State<ShopFileView> {
  late final WebViewController _web;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(widget.background)
      ..enableZoom(true)
      ..addJavaScriptChannel('PrintBotFile', onMessageReceived: (message) => _onMessage(message.message))
      ..setNavigationDelegate(NavigationDelegate(
        onNavigationRequest: (request) {
          final url = request.url;
          final allowed = url == 'about:blank' || url == _viewerOrigin || url.startsWith('blob:${_viewerOrigin.substring(0, _viewerOrigin.length - 1)}/');
          return allowed ? NavigationDecision.navigate : NavigationDecision.prevent;
        },
        onWebResourceError: (error) {
          if (error.isForMainFrame ?? false) widget.onError('The page failed to load');
        },
      ))
      ..loadHtmlString(_buildHtml(), baseUrl: _viewerOrigin);
  }

  /// The theme changed while the file is open: the page follows (its colour was set when it loaded).
  @override
  void didUpdateWidget(ShopFileView old) {
    super.didUpdateWidget(old);
    if (old.background == widget.background) return;
    final css = _cssColor(widget.background);
    _web.setBackgroundColor(widget.background).ignore();
    _web.runJavaScript("document.documentElement.style.background = document.body.style.background = '$css'").catchError((_) {});
  }

  void _onMessage(String message) {
    if (!mounted) return;
    if (message == 'page') {
      _send();
    } else if (message == 'ready') {
      widget.onReady();
    } else if (message.startsWith('log:')) {
      if (kDebugMode) debugPrint('[order-file] ${message.substring(4)}');
    } else {
      widget.onError(message);
    }
  }

  /// Hands the bytes to the page once it has loaded.
  Future<void> _send() async {
    if (_sending) return;
    _sending = true;
    final bytes = widget.file.bytes;
    try {
      await _web.runJavaScript('PrintBotView.begin(${bytes.length})');
      for (var start = 0; start < bytes.length; start += _chunkBytes) {
        if (!mounted) return;
        final piece = Uint8List.sublistView(bytes, start, math.min(start + _chunkBytes, bytes.length));
        await _web.runJavaScript("PrintBotView.add('${base64Encode(piece)}')");
      }
      if (mounted) await _web.runJavaScript('PrintBotView.end()');
    } catch (error) {
      if (mounted) widget.onError('Could not hand the file to the page: $error');
    }
  }

  String _buildHtml() {
    final config = scriptJson({
      'kind': widget.file.format,
      'workerUrl': '$_pdfjsBase/pdf.worker.min.js',
      'workerSha512': _pdfjsWorkerSha512,
      'allowUnverifiedWorker': kDebugMode,
      'debug': kDebugMode,
    });
    final background = _cssColor(widget.background);
    final pdfjs = widget.file.format == 'pdf' ? '<script src="$_pdfjsBase/pdf.min.js" integrity="$_pdfjsSri" crossorigin="anonymous" referrerpolicy="no-referrer"></script>' : '';
    return '''<!doctype html>
<html>
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=6" />
<style>
  html, body { margin: 0; background: $background; -webkit-user-select: none; user-select: none; -webkit-touch-callout: none; }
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
  function post(text) { if (window.PrintBotFile) window.PrintBotFile.postMessage(text); }
  function log(text) { if (CONFIG.debug) post('log:' + text); }
  // No long-press menu (save image, open in another app).
  document.addEventListener('contextmenu', function (event) { event.preventDefault(); });

  async function showImage(data) {
    var img = new Image();
    img.alt = 'Photo';
    img.draggable = false;
    img.src = URL.createObjectURL(new Blob([data]));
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
      log('pdf.js worker verified');
    } else if (CONFIG.allowUnverifiedWorker) {
      lib.GlobalWorkerOptions.workerSrc = CONFIG.workerUrl; // debug builds only
      log('pdf.js worker NOT verified (no secure context)');
    } else {
      throw new Error('Secure context unavailable');
    }
  }

  async function showPdf(data) {
    var lib = window.pdfjsLib;
    if (!lib) throw new Error('pdf.js failed to load');
    await setupWorker(lib);
    var pdf = await lib.getDocument({ data: data, isEvalSupported: false }).promise;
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
      holder.setAttribute('role', 'img');
      holder.setAttribute('aria-label', 'Page ' + n + ' of ' + pdf.numPages);
      holder.style.aspectRatio = first.width + ' / ' + first.height;
      box.appendChild(holder);
      observer.observe(holder);
    }
  }

  // The app hands the bytes over in base64 pieces (begin, add…, end); they live only in this page's memory.
  var buffer = null, filled = 0;
  window.PrintBotView = {
    begin: function (size) { buffer = new Uint8Array(size); filled = 0; },
    add: function (piece) {
      var text = atob(piece);
      for (var i = 0; i < text.length; i++) buffer[filled++] = text.charCodeAt(i);
    },
    end: function () {
      var data = buffer;
      buffer = null;
      (CONFIG.kind === 'image' ? showImage(data) : showPdf(data)).then(function () { post('ready'); }, function (error) {
        post(String((error && error.message) || error));
      });
    }
  };
  post('page');
})();
</script>
</body>
</html>''';
  }

  @override
  Widget build(BuildContext context) => PrivateScreen(child: WebViewWidget(controller: _web));
}
