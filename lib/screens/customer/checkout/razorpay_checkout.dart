import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../../../core/config.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../ui/ui.dart';

/// Razorpay Standard Checkout in a WebView (expoPrintbotApp components/checkout/RazorpayCheckout.tsx). Results come back
/// through a JavaScript channel; the server never trusts them: the Pay screen confirms with `POST /payments/confirm` and
/// asks for the order. In debug builds the script comes from `AppConfig.checkoutScriptUrl` (a local stand-in), so local
/// runs never reach Razorpay.

class RazorpaySuccess {
  const RazorpaySuccess({required this.paymentId, required this.orderId, required this.signature});
  final String paymentId, orderId, signature;
}

class RazorpayFailure {
  const RazorpayFailure({this.code, this.description, this.reason});
  final String? code, description, reason;
}

class RazorpayOptions {
  const RazorpayOptions({required this.keyId, required this.orderId, required this.amountPaise, required this.currency, required this.description, this.prefill = const {}});
  final String keyId, orderId, currency, description;
  final int amountPaise;
  final Map<String, dynamic> prefill;
}

String _hex(Color c) => '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

/// JSON for a <script> block (no `</script>` break-out).
String _scriptJson(Object value) => jsonEncode(value).replaceAll('<', r'<').replaceAll(' ', r' ').replaceAll(' ', r' ');

String _checkoutHtml(RazorpayOptions options, {required Color bg, required Color fg, required Color primary}) {
  final config = {
    'key': options.keyId,
    'order_id': options.orderId,
    'amount': options.amountPaise,
    'currency': options.currency,
    'name': 'PrintBot',
    'description': options.description,
    'prefill': {
      for (final key in const ['name', 'email', 'contact'])
        if (options.prefill[key] is String && (options.prefill[key] as String).isNotEmpty) key: options.prefill[key],
    },
    'theme': {'color': _hex(primary)},
    // Razorpay's switch for offering installed UPI apps inside an Android WebView.
    if (defaultTargetPlatform == TargetPlatform.android) 'webview_intent': true,
  };
  return '''<!doctype html>
<html>
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1" />
<style>
  html, body { margin: 0; height: 100%; background: ${_hex(bg)}; color: ${_hex(fg)};
    font-family: -apple-system, BlinkMacSystemFont, Roboto, sans-serif; }
  #status { position: absolute; top: 45%; width: 100%; text-align: center; font-size: 15px; opacity: 0.8; }
</style>
</head>
<body>
<div id="status">Opening secure checkout…</div>
<script>
  function __post(message) {
    if (window.PrintBotCheckout) PrintBotCheckout.postMessage(JSON.stringify(message));
  }
  // A blank pop-up that a bank form is then posted into can't be shown: report it as blocked, so the bank page opens in
  // this window instead. Pop-ups with an address still work.
  var __open = window.open;
  window.open = function (url) {
    return !url || url === 'about:blank' ? null : __open.apply(window, arguments);
  };
</script>
<script src="${AppConfig.checkoutScriptUrl}" onerror="__post({ type: 'load_error' })"></script>
<script>
(function () {
  var OPTIONS = ${_scriptJson(config)};
  var opened = false;
  function start() {
    if (opened) return;
    if (!window.Razorpay) { __post({ type: 'load_error' }); return; }
    opened = true;
    OPTIONS.handler = function (response) {
      __post({
        type: 'success',
        razorpay_payment_id: response.razorpay_payment_id,
        razorpay_order_id: response.razorpay_order_id,
        razorpay_signature: response.razorpay_signature
      });
    };
    OPTIONS.modal = {
      ondismiss: function () { __post({ type: 'dismiss' }); },
      escape: false,
      confirm_close: true
    };
    var checkout = new window.Razorpay(OPTIONS);
    checkout.on('payment.failed', function (response) {
      var error = (response && response.error) || {};
      __post({ type: 'failed', error: { code: error.code || null, description: error.description || null, reason: error.reason || null } });
    });
    document.getElementById('status').textContent = '';
    checkout.open();
    __post({ type: 'opened' });
  }
  if (document.readyState === 'complete') start(); else window.addEventListener('load', start);
})();
</script>
</body>
</html>''';
}

/// Hosts the checkout page itself may navigate to (bank pages open in the overlay instead).
bool _isCheckoutHost(String url) {
  final uri = Uri.tryParse(url);
  final host = uri?.host.toLowerCase() ?? '';
  if (url.toLowerCase().startsWith('https://') && (host == 'razorpay.com' || host.endsWith('.razorpay.com'))) return true;
  // The local stand-in, in debug builds only.
  final mock = Uri.tryParse(AppConfig.checkoutScriptUrl);
  return kDebugMode && mock != null && mock.host != 'checkout.razorpay.com' && url.startsWith('${mock.scheme}://${mock.authority}/');
}

/// The page built here, or one of Razorpay's.
bool _isCheckoutPage(String url) {
  final origin = AppConfig.checkoutPageOrigin;
  return url == 'about:blank' || url == origin || url.startsWith('$origin/') || _isCheckoutHost(url);
}

/// Web pages a WebView may load itself; javascript:/data: navigations are never allowed.
bool _isWebUrl(String url) => RegExp(r'^(https?:|about:|blob:)', caseSensitive: false).hasMatch(url);
bool _isScriptUrl(String url) => RegExp(r'^(javascript|data):', caseSensitive: false).hasMatch(url);

/// `intent://pay?…#Intent;scheme=upi;package=…;end` → `upi://pay?…` (plus the browser fallback, if any).
({String? primary, String? fallback}) parseAndroidIntent(String url) {
  const marker = '#Intent;';
  final hash = url.indexOf(marker);
  final body = url.substring('intent://'.length, hash == -1 ? null : hash);
  final extras = hash == -1 ? const <String>[] : url.substring(hash + marker.length).split(';');
  final scheme = extras.where((part) => part.startsWith('scheme=')).firstOrNull?.substring('scheme='.length);
  final fallbackRaw = extras.where((part) => part.startsWith('S.browser_fallback_url=')).firstOrNull?.substring('S.browser_fallback_url='.length);
  String? fallback;
  if (fallbackRaw != null) {
    try {
      fallback = Uri.decodeComponent(fallbackRaw);
    } catch (_) {
      fallback = null;
    }
  }
  return (primary: scheme != null ? '$scheme://$body' : null, fallback: fallback);
}

class RazorpayCheckout extends StatefulWidget {
  const RazorpayCheckout({super.key, required this.options, required this.onSuccess, required this.onDismiss, required this.onLoadError});
  final RazorpayOptions options;
  final ValueChanged<RazorpaySuccess> onSuccess;

  /// The customer closed Checkout. The failure is set when a payment try failed before closing.
  final ValueChanged<RazorpayFailure?> onDismiss;

  /// A page didn't load. True: after Checkout was on screen, so something may have been paid.
  final ValueChanged<bool> onLoadError;

  @override
  State<RazorpayCheckout> createState() => RazorpayCheckoutState();
}

class RazorpayCheckoutState extends State<RazorpayCheckout> {
  late final WebViewController _web;
  WebViewController? _bank;
  String? _popupUrl;
  RazorpayFailure? _lastFailure;
  bool _finished = false, _opened = false, _asking = false, _loaded = false;

  /// The bank's page replaced the checkout page (a form was posted to it), so it stays in this window until done.
  bool _atBank = false;

  @override
  void initState() {
    super.initState();
    _web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..addJavaScriptChannel('PrintBotCheckout', onMessageReceived: (message) => _onMessage(message.message))
      ..setNavigationDelegate(NavigationDelegate(
        onNavigationRequest: _onCheckoutNavigation,
        // Android loads a posted form without asking: a page that isn't Razorpay's starting means the bank took over.
        onPageStarted: (url) {
          if (RegExp(r'^https?:', caseSensitive: false).hasMatch(url) && !_isCheckoutPage(url)) _atBank = true;
        },
        onWebResourceError: (error) {
          if ((error.isForMainFrame ?? false) && !_finished) {
            _finished = true;
            widget.onLoadError(_opened);
          }
        },
      ));
    _acceptThirdPartyCookies(_web);
  }

  /// Expo's WebViews set `thirdPartyCookiesEnabled` (Razorpay and bank 3-D Secure pages need it on Android) and
  /// deliberately not `sharedCookiesEnabled`: no app cookie is shared with the page.
  static void _acceptThirdPartyCookies(WebViewController controller) {
    final platform = controller.platform;
    if (platform is AndroidWebViewController) {
      AndroidWebViewCookieManager(const PlatformWebViewCookieManagerCreationParams()).setAcceptThirdPartyCookies(platform, true);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loaded) return;
    _loaded = true;
    final p = context.pb;
    _web.setBackgroundColor(p.canvas);
    _web.loadHtmlString(_checkoutHtml(widget.options, bg: p.canvas, fg: p.text, primary: p.accent), baseUrl: AppConfig.checkoutPageOrigin);
  }

  void _onMessage(String raw) {
    final Map<String, Object?> data;
    try {
      data = (jsonDecode(raw) as Map).cast<String, Object?>();
    } catch (_) {
      return;
    }
    if (_finished) return;
    String? text(Object? value) => value is String && value.isNotEmpty ? value : null;
    switch (data['type']) {
      case 'success':
        final paymentId = text(data['razorpay_payment_id']), orderId = text(data['razorpay_order_id']), signature = text(data['razorpay_signature']);
        if (paymentId == null || orderId == null || signature == null) return;
        _finished = true;
        widget.onSuccess(RazorpaySuccess(paymentId: paymentId, orderId: orderId, signature: signature));
      case 'opened':
        _opened = true;
      case 'failed':
        // Checkout stays open so the customer can try another method.
        final error = data['error'] is Map ? (data['error'] as Map).cast<String, Object?>() : const <String, Object?>{};
        _lastFailure = RazorpayFailure(code: text(error['code']), description: text(error['description']), reason: text(error['reason']));
      case 'dismiss':
        _finished = true;
        widget.onDismiss(_lastFailure);
      case 'load_error':
        _finished = true;
        widget.onLoadError(_opened);
    }
  }

  /// Frames (Razorpay's iframe, a bank's 3-D Secure frame) load freely; the top frame stays on Razorpay — a link to any
  /// other page opens in the bank overlay, payment apps open via the OS, and a page posted to by a form stays in place.
  NavigationDecision _onCheckoutNavigation(NavigationRequest request) {
    final url = request.url;
    if (_isScriptUrl(url)) return NavigationDecision.prevent;
    if (!_isWebUrl(url)) {
      _openExternal(url);
      return NavigationDecision.prevent;
    }
    if (!request.isMainFrame || _isCheckoutPage(url) || _atBank) return NavigationDecision.navigate;
    if (RegExp(r'^https?:', caseSensitive: false).hasMatch(url)) _showBank(url);
    return NavigationDecision.prevent;
  }

  void _showBank(String url) {
    final bank = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(context.pb.canvas)
      ..setNavigationDelegate(NavigationDelegate(onNavigationRequest: (request) {
        // Bank pages may go anywhere on the web; payment apps open via the OS.
        if (_isWebUrl(request.url)) return NavigationDecision.navigate;
        if (!_isScriptUrl(request.url)) _openExternal(request.url);
        return NavigationDecision.prevent;
      }));
    _acceptThirdPartyCookies(bank);
    bank.loadRequest(Uri.parse(url));
    setState(() {
      _bank = bank;
      _popupUrl = url;
    });
  }

  void _closeBank() => setState(() {
        _bank = null;
        _popupUrl = null;
      });

  /// UPI / wallet links (upi://, intent://, tez://, phonepe://, paytmmp://…) go to the phone's apps.
  Future<void> _openExternal(String url) async {
    final candidates = <String>[];
    if (url.toLowerCase().startsWith('intent:')) {
      final parsed = parseAndroidIntent(url);
      if (parsed.primary != null) candidates.add(parsed.primary!);
      if (parsed.fallback != null && RegExp(r'^https?:', caseSensitive: false).hasMatch(parsed.fallback!)) candidates.add(parsed.fallback!);
    } else {
      candidates.add(url);
    }
    for (final candidate in candidates) {
      final uri = Uri.tryParse(candidate);
      if (uri == null) continue;
      try {
        if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
      } catch (_) {
        // the next one
      }
    }
    if (mounted) await notify(context, 'App not found', "We couldn't open that payment app. Choose another payment method in Checkout.");
  }

  Future<void> _close() async {
    if (_finished || _asking) return;
    _asking = true;
    final leave = await confirmAction(
      context,
      title: 'Leave the payment?',
      message: "If you've already paid, we check it before you can pay again.",
      confirmLabel: 'Leave',
      cancelLabel: 'Stay',
      destructive: true,
    );
    _asking = false;
    if (!leave || _finished) return;
    _finished = true;
    widget.onDismiss(_lastFailure);
  }

  /// Android's Back: closes the bank page first, then asks about leaving.
  void handleBack() => _popupUrl != null ? _closeBank() : _close();

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    return AnnotatedRegion(
      value: canvasStatusBar(context).copyWith(statusBarColor: Colors.transparent),
      child: Scaffold(
        backgroundColor: p.canvas,
        body: Stack(children: [
          Column(children: [
            _Bar(icon: LucideIcons.lock, tone: TileTone.success, title: 'Secure payment by Razorpay', closeLabel: 'Close payment', onClose: _close),
            Expanded(child: WebViewWidget(controller: _web)),
          ]),
          if (_bank != null)
            Positioned.fill(
              child: FadeSlideIn(
                offset: 24,
                duration: const Duration(milliseconds: 250),
                child: ColoredBox(
                  color: p.canvas,
                  child: Column(children: [
                    _Bar(icon: LucideIcons.landmark, tone: TileTone.neutral, title: 'Complete payment with your bank', closeLabel: 'Close bank page', onClose: _closeBank),
                    Expanded(child: WebViewWidget(key: ValueKey(_popupUrl), controller: _bank!)),
                  ]),
                ),
              ),
            ),
        ]),
      ),
    );
  }
}

/// v4 bar above the WebView: white surface (behind the status bar too) with a hairline under it.
class _Bar extends StatelessWidget {
  const _Bar({required this.icon, required this.tone, required this.title, required this.closeLabel, required this.onClose});
  final IconData icon;
  final TileTone tone;
  final String title, closeLabel;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final top = MediaQuery.viewPaddingOf(context).top;
    return Container(
      constraints: BoxConstraints(minHeight: top + 56),
      padding: EdgeInsets.fromLTRB(16, top + 8, 8, 8),
      decoration: BoxDecoration(color: p.surface, border: Border(bottom: BorderSide(color: p.border, width: 0.6))),
      child: Row(children: [
        IconTile(icon, tone: tone, size: 32, iconSize: 16),
        const SizedBox(width: 12),
        Expanded(child: Semantics(header: true, child: PbText(title, variant: TextVariant.headline, maxLines: 2))),
        const SizedBox(width: 12),
        Pressable(
          semanticLabel: closeLabel,
          excludeChildSemantics: true,
          onPressed: () {
            Haptics.select();
            onClose();
          },
          builder: (context, pressed) => SizedBox(
            width: touchTarget,
            height: touchTarget,
            child: Center(
              child: Opacity(
                opacity: pressed ? 0.6 : 1,
                child: Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(color: p.surfaceSunken, shape: BoxShape.circle),
                  child: Icon(LucideIcons.x, size: 18, color: p.textSecondary),
                ),
              ),
            ),
          ),
        ),
      ]),
    );
  }
}
