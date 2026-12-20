import 'package:flutter/widgets.dart';

/// The router's root navigator, for app-level dialogs that aren't owned by one screen (the biometric offer after
/// sign-in). Passed to GoRouter in router.dart.
final rootNavigatorKey = GlobalKey<NavigatorState>(debugLabel: 'root');
