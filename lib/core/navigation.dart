import 'package:flutter/widgets.dart';

/// The router's root navigator, for app-level dialogs that aren't owned by one screen (a notification
/// tapped anywhere, say). Passed to GoRouter in router.dart.
final rootNavigatorKey = GlobalKey<NavigatorState>(debugLabel: 'root');
