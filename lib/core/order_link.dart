import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'auth/jwt.dart';
import 'auth/session.dart';

/// The app's own link scheme (expoPrintbotApp app.config.ts `scheme`), kept so links made for the Expo app (Live
/// Activities, notifications) open this one the same way.
const appLinkScheme = 'expoprintbotapp';

/// What an incoming link means.
sealed class AppLink {
  const AppLink();
}

/// `expoprintbotapp://order/<id>` (or `/order/<id>`): an order to open once someone is signed in.
class OrderLink extends AppLink {
  const OrderLink(this.orderId);
  final String orderId;
}

/// Any other app-scheme link, as the path it names (`expoprintbotapp://notifications` → `/notifications`); an iOS
/// share-extension link (`dataUrl=…`) goes to the share screen (expoPrintbotApp app/+native-intent.tsx).
class PathLink extends AppLink {
  const PathLink(this.path);
  final String path;
}

/// Reads a location the router was given. Null for an ordinary in-app path.
///
/// Flutter hands the router the whole URL for a link from outside (`expoprintbotapp://order/123`), where "order" is
/// the URL's host, so the path is rebuilt from host + path before matching.
AppLink? parseAppLink(Uri uri) {
  final String path;
  if (uri.scheme == appLinkScheme) {
    // Dart lower-cases a URL's host, so `dataUrl=` arrives as `dataurl=`.
    if (uri.toString().toLowerCase().contains('dataurl=')) return const PathLink('/share');
    path = '/${[uri.host, ...uri.pathSegments].where((part) => part.isNotEmpty).join('/')}';
  } else if (uri.pathSegments.length == 2 && uri.pathSegments.first == 'order') {
    path = uri.path;
  } else {
    return null;
  }
  final segments = path.split('/').where((part) => part.isNotEmpty).toList();
  if (segments.length == 2 && segments.first == 'order') return OrderLink(segments.last);
  return PathLink(path);
}

/// An order asked for from outside the app, waiting to be opened (Expo ui-store `orderLink`).
class OrderLinkController extends Notifier<String?> {
  @override
  String? build() => null;

  void set(String? orderId) => state = orderId;
}

final orderLinkProvider = NotifierProvider<OrderLinkController, String?>(OrderLinkController.new);

/// Opens the order a link asked for (expoPrintbotApp components/OrderLinkOpener.tsx): customers on the order above
/// their Orders list, shop owners on the print ticket, admins on the admin order. Waits for sign-in or unlock. Put once
/// at the root of the app.
class OrderLinkOpener extends ConsumerStatefulWidget {
  const OrderLinkOpener({super.key, required this.router, required this.child});
  final GoRouter router;
  final Widget child;

  @override
  ConsumerState<OrderLinkOpener> createState() => _OrderLinkOpenerState();
}

class _OrderLinkOpenerState extends ConsumerState<OrderLinkOpener> {
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _maybeOpen() {
    final orderId = ref.read(orderLinkProvider);
    final session = ref.read(sessionProvider);
    if (orderId == null || session.status != SessionStatus.signedIn) return;
    _timer?.cancel();
    // Let the redirect that led here settle before navigating on top of it.
    _timer = Timer(const Duration(milliseconds: 250), () {
      if (!mounted || ref.read(orderLinkProvider) != orderId) return;
      ref.read(orderLinkProvider.notifier).set(null);
      final router = widget.router;
      switch (ref.read(sessionProvider).role) {
        case Role.vendor:
          router.push('/vendor-order/$orderId');
        case Role.admin:
          router.push('/admin-order/$orderId');
        case Role.user || null:
          // In the Orders tab above the list, so Back returns to it.
          router.go('/orders/$orderId');
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(orderLinkProvider, (_, _) => _maybeOpen());
    ref.listen(sessionProvider.select((s) => s.status), (_, _) => _maybeOpen());
    return widget.child;
  }
}
