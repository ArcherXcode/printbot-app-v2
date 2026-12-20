import 'package:flutter/widgets.dart';

/// Whether a screen is in front, like expo-router's `useIsFocused` (and TanStack Query's background rule): its tab is
/// the selected one, no screen is pushed over it (sheets and dialogs don't count, as RN modals don't), and the app is
/// open. Polling timers check it on every tick.
bool isInFront(BuildContext context) {
  if (!context.mounted || !TickerMode.valuesOf(context).enabled) return false;
  final lifecycle = WidgetsBinding.instance.lifecycleState;
  if (lifecycle != null && lifecycle != AppLifecycleState.resumed) return false;
  if (_covered(ModalRoute.of(context))) return false;
  // A tab's screen sits in its branch navigator: the shell page around it may be covered on the root navigator.
  final navigator = Navigator.maybeOf(context);
  if (navigator != null && navigator.context.mounted && _covered(ModalRoute.of(navigator.context))) return false;
  return true;
}

/// A page pushed on top drives the route's secondary animation; popup routes (sheets, dialogs) don't.
bool _covered(ModalRoute<dynamic>? route) {
  if (route == null) return false;
  final secondary = route.secondaryAnimation;
  return !route.isCurrent && secondary != null && secondary.status != AnimationStatus.dismissed;
}
