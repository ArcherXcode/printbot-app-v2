import 'package:flutter/material.dart';

import '../../../ui/ui.dart';

/// One child of [AnimatedItems], identified by [id] across rebuilds.
class KeyedItem {
  const KeyedItem(this.id, this.child);
  final String id;
  final Widget child;
}

/// A column of cards spaced [gap] apart whose children come and go smoothly: the first set staggers in
/// ([StaggeredIn]), an order that arrives later grows and fades in, one that leaves (accepted into the next stage,
/// rejected, collected) fades and folds away in 220 ms. Instant with Reduce Motion.
class AnimatedItems extends StatefulWidget {
  const AnimatedItems({super.key, required this.items, this.gap = 12});
  final List<KeyedItem> items;
  final double gap;

  @override
  State<AnimatedItems> createState() => _AnimatedItemsState();
}

class _Entry {
  _Entry(this.item, this.controller, {this.initial = false});
  KeyedItem item;
  final AnimationController controller;
  final bool initial;
  bool leaving = false;
}

class _AnimatedItemsState extends State<AnimatedItems> with TickerProviderStateMixin {
  static const _duration = Duration(milliseconds: 220);
  final _entries = <_Entry>[];

  @override
  void initState() {
    super.initState();
    for (final item in widget.items) {
      _entries.add(_Entry(item, AnimationController(vsync: this, duration: _duration, value: 1), initial: true));
    }
  }

  @override
  void didUpdateWidget(AnimatedItems old) {
    super.didUpdateWidget(old);
    final reduced = Motion.reduced(context);
    final next = {for (final item in widget.items) item.id: item};
    final byId = {for (final entry in _entries) entry.item.id: entry};

    // Leaving: keep in place while it folds away.
    for (final entry in _entries) {
      if (!next.containsKey(entry.item.id) && !entry.leaving) {
        entry.leaving = true;
        if (reduced) {
          entry.controller.value = 0;
        } else {
          entry.controller.reverse();
        }
        entry.controller.addStatusListener((status) {
          if (status == AnimationStatus.dismissed && entry.leaving && mounted && _entries.contains(entry)) {
            setState(() => _entries.remove(entry));
            entry.controller.dispose();
          }
        });
      }
    }

    // The new order, with leaving entries kept at their old positions.
    final merged = <_Entry>[];
    for (final item in widget.items) {
      final existing = byId[item.id];
      if (existing != null && !existing.leaving) {
        existing.item = item;
        merged.add(existing);
      } else if (existing != null && existing.leaving) {
        // Came back before it finished leaving.
        existing.leaving = false;
        existing.item = item;
        existing.controller.forward();
        merged.add(existing);
      } else {
        final controller = AnimationController(vsync: this, duration: _duration, value: reduced ? 1 : 0);
        if (!reduced) controller.forward();
        merged.add(_Entry(item, controller));
      }
    }
    for (var i = 0; i < _entries.length; i++) {
      final entry = _entries[i];
      if (entry.leaving && !merged.contains(entry)) merged.insert(i.clamp(0, merged.length), entry);
    }
    _entries
      ..clear()
      ..addAll(merged);
  }

  @override
  void dispose() {
    for (final entry in _entries) {
      entry.controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    var visibleIndex = 0;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (var i = 0; i < _entries.length; i++)
        () {
          final entry = _entries[i];
          final curve = CurvedAnimation(parent: entry.controller, curve: Motion.ease, reverseCurve: Curves.easeInCubic);
          final child = Padding(padding: EdgeInsets.only(top: i == 0 ? 0 : widget.gap), child: entry.item.child);
          final index = visibleIndex++;
          return KeyedSubtree(
            key: ValueKey(entry.item.id),
            child: SizeReveal(
              sizeFactor: curve,
              alignment: Alignment.topCenter,
              child: FadeTransition(opacity: curve, child: entry.initial ? StaggeredIn(index: index, child: child) : child),
            ),
          );
        }(),
    ]);
  }
}
