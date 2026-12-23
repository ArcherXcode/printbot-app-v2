import 'dart:ui' show DisplayFeature, DisplayFeatureState, DisplayFeatureType;

import 'package:flutter/material.dart';

import '../core/theme/app_theme.dart';
import '../core/theme/tokens.dart';

/// Phones, tablets and foldables (Material window size classes): compact < 600 dp, medium 600–839, expanded ≥ 840.
/// Compact keeps the bottom tab bar; medium and expanded get a side rail, and list–detail screens show both panes on
/// expanded windows or across a vertical fold. Content never sits under a hinge that hides pixels.
enum WindowSize { compact, medium, expanded }

const double compactMaxWidth = 600, mediumMaxWidth = 840;

/// The reading column of single-pane screens (PbScreen, PageHeader).
const double contentMaxWidth = 720;

WindowSize windowSizeOf(BuildContext context) {
  final width = MediaQuery.sizeOf(context).width;
  if (width < compactMaxWidth) return WindowSize.compact;
  if (width < mediumMaxWidth) return WindowSize.medium;
  return WindowSize.expanded;
}

/// A fold or hinge running top to bottom (a book-style foldable held open: Pixel Fold, Galaxy Z Fold), in this
/// view's coordinates; null when there is none.
DisplayFeature? verticalFoldOf(BuildContext context) {
  final size = MediaQuery.sizeOf(context);
  for (final feature in MediaQuery.displayFeaturesOf(context)) {
    if (feature.type != DisplayFeatureType.fold && feature.type != DisplayFeatureType.hinge) continue;
    final b = feature.bounds;
    if (b.top <= 0 && b.bottom >= size.height && b.left > 0 && b.right < size.width) return feature;
  }
  return null;
}

/// A fold running side to side while half open (table-top posture), or null.
DisplayFeature? tableTopFoldOf(BuildContext context) {
  final size = MediaQuery.sizeOf(context);
  for (final feature in MediaQuery.displayFeaturesOf(context)) {
    if (feature.type != DisplayFeatureType.fold && feature.type != DisplayFeatureType.hinge) continue;
    final b = feature.bounds;
    final horizontal = b.left <= 0 && b.right >= size.width && b.top > 0 && b.bottom < size.height;
    if (horizontal && (feature.type == DisplayFeatureType.hinge || feature.state == DisplayFeatureState.postureHalfOpened)) return feature;
  }
  return null;
}

/// [child] laid out as its own window of [size]: window-size decisions inside it see the pane, not the screen, and
/// folds are already accounted for by whoever made the pane.
Widget asPane(BuildContext context, Size size, Widget child) =>
    MediaQuery(data: MediaQuery.of(context).copyWith(size: size, displayFeatures: const []), child: child);

/// Keeps a single-pane child off a hinge that hides pixels (dual-screen devices): the child gets the larger side. A
/// flat fold (Pixel Fold, Galaxy Z Fold opened) hides nothing, so content may span it.
class HingeSafe extends StatelessWidget {
  const HingeSafe({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final fold = verticalFoldOf(context);
    if (fold == null || fold.type != DisplayFeatureType.hinge || fold.bounds.width <= 0) return child;
    final size = MediaQuery.sizeOf(context);
    final leftWidth = fold.bounds.left, rightWidth = size.width - fold.bounds.right;
    final onLeft = leftWidth >= rightWidth;
    final paneWidth = onLeft ? leftWidth : rightWidth;
    return Stack(children: [
      Positioned(
        top: 0,
        bottom: 0,
        left: onLeft ? 0 : fold.bounds.right,
        width: paneWidth,
        child: asPane(context, Size(paneWidth, size.height), child),
      ),
    ]);
  }
}

/// List–detail (Material canonical layout). Compact and medium windows show [list] only, and opening an item pushes
/// its route as before. Expanded windows, and any window split by a vertical fold, show the list beside the open item:
/// the list pane ends at the fold, or is 360–420 dp wide; [detail] is the selected item, or [placeholder].
class ListDetail extends StatelessWidget {
  const ListDetail({super.key, required this.list, required this.detail, required this.placeholder});
  final Widget list;
  final Widget? detail;
  final Widget placeholder;

  /// Whether this window shows both panes (list items then select instead of navigating).
  static bool showsBoth(BuildContext context) =>
      windowSizeOf(context) == WindowSize.expanded || (verticalFoldOf(context) != null && MediaQuery.sizeOf(context).width >= compactMaxWidth);

  @override
  Widget build(BuildContext context) {
    if (!showsBoth(context)) return list;
    final divider = Theme.of(context).dividerColor;
    final size = MediaQuery.sizeOf(context);
    final fold = verticalFoldOf(context);
    final double listWidth = fold != null ? fold.bounds.left : (size.width * 0.4).clamp(360.0, 420.0);
    final double gap = fold != null && fold.bounds.width > 0 ? fold.bounds.width : 1;
    final detailWidth = size.width - listWidth - gap;
    return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SizedBox(width: listWidth, child: asPane(context, Size(listWidth, size.height), list)),
      if (gap > 1) SizedBox(width: gap) else VerticalDivider(width: 1, thickness: 1, color: divider),
      SizedBox(width: detailWidth, child: DetailPane(child: asPane(context, Size(detailWidth, size.height), detail ?? placeholder))),
    ]);
  }
}

/// Marks the detail pane of a [ListDetail]: screens inside it drop their back arrow (the list stays beside them).
class DetailPane extends InheritedWidget {
  const DetailPane({super.key, required super.child});

  static bool of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<DetailPane>() != null;

  @override
  bool updateShouldNotify(DetailPane oldWidget) => false;
}

/// The detail pane of a [ListDetail] before anything is chosen. Its top is a page header's bar (surface, the bottom
/// border), so the list's header runs on across the pane.
class ListDetailPlaceholder extends StatelessWidget {
  const ListDetailPlaceholder({super.key, required this.empty});

  /// Usually an EmptyState ("Choose an order").
  final Widget empty;

  @override
  Widget build(BuildContext context) {
    final p = Theme.of(context).extension<PbTheme>()!.palette;
    return ColoredBox(
      color: p.canvas,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(
          height: MediaQuery.viewPaddingOf(context).top + Layout.headerHeight,
          decoration: BoxDecoration(color: p.surface, border: Border(bottom: BorderSide(color: p.border))),
        ),
        Expanded(child: Center(child: Padding(padding: const EdgeInsets.all(24), child: empty))),
      ]),
    );
  }
}
