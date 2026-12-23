import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_theme.dart';

/// Small pieces the checkout screens share that the kit doesn't have.

/// RN's `marginTop: -n` on a screen child: the gap above it is [by] smaller (see CheckoutScaffold / [checkoutChildren]).
class PullUp extends StatelessWidget {
  const PullUp({super.key, required this.by, required this.child});
  final double by;
  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

/// Screen children 12 dp apart (the voltrack page gap), with [PullUp]s closer.
List<Widget> checkoutChildren(Iterable<Widget?> children, {double gap = 12}) {
  final list = children.whereType<Widget>().toList();
  return [
    for (var i = 0; i < list.length; i++) ...[
      if (i > 0) SizedBox(height: math.max(0, gap - (list[i] is PullUp ? (list[i] as PullUp).by : 0))),
      list[i],
    ],
  ];
}

/// A thin hairline (RN `StyleSheet.hairlineWidth` rule).
class Hairline extends StatelessWidget {
  const Hairline({super.key});
  @override
  Widget build(BuildContext context) => Container(height: 0.6, color: context.pb.border);
}

/// RN `router.dismissTo(path)`: back to [path] if it's underneath, else to it in place of this screen.
void dismissTo(BuildContext context, String path) {
  final router = GoRouter.of(context);
  final matches = router.routerDelegate.currentConfiguration.matches;
  final index = matches.lastIndexWhere((match) => match.matchedLocation == path || (match is ImperativeRouteMatch && match.matches.uri.path == path));
  if (index >= 0 && index < matches.length - 1) {
    for (var i = matches.length - 1; i > index && router.canPop(); i--) {
      router.pop();
    }
    return;
  }
  router.pushReplacement(path);
}

/// The route's query parameter [name] (screens opened with `?key=…`).
String? queryParam(BuildContext context, String name) {
  try {
    return GoRouterState.of(context).uri.queryParameters[name];
  } catch (_) {
    return null;
  }
}
