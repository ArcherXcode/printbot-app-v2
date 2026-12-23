import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../core/theme/app_theme.dart';
import '../core/theme/tokens.dart';
import 'foundation.dart';

class SheetAction {
  const SheetAction({required this.label, required this.onPressed, this.loading = false, this.disabled = false, this.destructive = false});
  final String label;
  final VoidCallback onPressed;
  final bool loading, disabled, destructive;
}

/// Sheet for focused tasks (expoPrintbotApp components/ui/Sheet.tsx, the Android bottom sheet): white, 20 pt top
/// radius, grabber, a nav-bar style header (Cancel · title · action), a scrolling body with 24 pt gaps and a pinned
/// footer. Opens in 250 ms ease-out, closes in 160 ms; instant with Reduce Motion.
///
/// [builder] is the body; [footer] (the primary button) and [action] are built apart from it, and [listenable] (the
/// form's state) rebuilds the body, the header and the footer whenever it notifies, so a footer button can show the
/// save in progress. [titleListenable] is a title that changes while the sheet is open (it cross-fades).
///
/// [onClose] is RN's `onClose`: it replaces closing on Cancel, Back and a tap outside, so the sheet can ask before
/// discarding edits; it gets the sheet's context to close it with `Navigator.pop`. Such a sheet can't be dragged away
/// (RN's Android sheet has no drag at all). A sheet that isn't [dismissable] has no Cancel and ignores Back and a tap
/// outside.
Future<T?> showPbSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  String? title,
  ValueListenable<String>? titleListenable,
  SheetAction? Function(BuildContext context)? action,
  WidgetBuilder? footer,
  Listenable? listenable,
  void Function(BuildContext sheetContext)? onClose,
  bool dismissable = true,
  String cancelLabel = 'Cancel',
  bool expand = false,
}) {
  Widget frame(BuildContext sheetContext) => PbSheet(
        title: title,
        titleListenable: titleListenable,
        cancelLabel: cancelLabel,
        dismissable: dismissable,
        action: action?.call(sheetContext),
        footer: footer == null ? null : Builder(builder: footer),
        onClose: onClose == null ? null : () => onClose(sheetContext),
        expand: expand,
        children: [Builder(builder: builder)],
      );
  return openPbSheet<T>(
    context,
    (sheetContext) => listenable == null ? Builder(builder: frame) : ListenableBuilder(listenable: listenable, builder: (context, _) => frame(context)),
    guarded: onClose != null || !dismissable,
  );
}

/// Opens a sheet route whose [builder] returns the whole sheet, a [PbSheet] (for sheets that are stateful widgets
/// themselves, so their title, Cancel label, header action and footer follow their own state). [guarded] sheets (that
/// ask before closing, or can't be closed) can't be dragged away.
Future<T?> openPbSheet<T>(BuildContext context, WidgetBuilder builder, {bool guarded = false}) {
  final reduced = Motion.reduced(context);
  return showModalBottomSheet<T>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    enableDrag: !guarded,
    backgroundColor: Colors.transparent,
    barrierColor: context.pb.overlay,
    elevation: 0,
    sheetAnimationStyle: AnimationStyle(
      duration: reduced ? Duration.zero : Motion.sheet,
      reverseDuration: reduced ? Duration.zero : const Duration(milliseconds: 160),
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    ),
    builder: builder,
  );
}

/// The sheet itself (see [showPbSheet]): grabber, Cancel · title · action, a body whose [children] are 24 pt apart
/// (20 pt above, 32 pt below), a pinned [footer]; at most 90 % of the screen and 640 pt wide.
class PbSheet extends StatelessWidget {
  const PbSheet({
    super.key,
    required this.children,
    this.title,
    this.titleListenable,
    this.cancelLabel = 'Cancel',
    this.action,
    this.footer,
    this.onClose,
    this.dismissable = true,
    this.expand = false,
  });

  final List<Widget?> children;
  final String? title;

  /// A title that changes while the sheet is open; wins over [title].
  final ValueListenable<String>? titleListenable;
  final String cancelLabel;
  final SheetAction? action;
  final Widget? footer;

  /// Replaces closing on Cancel, Back and a tap outside (to ask before discarding edits).
  final VoidCallback? onClose;
  final bool dismissable;

  /// Fills the 90 % height even when the body is shorter.
  final bool expand;

  void _close(BuildContext context) => onClose != null ? onClose!() : Navigator.of(context).maybePop();

  Widget _title(BuildContext context, String text) => AnimatedSwitcher(
        duration: Motion.of(context, Motion.press),
        child: PbText(text, key: ValueKey(text), variant: TextVariant.headline, maxLines: 1, align: TextAlign.center, maxScale: 1.4),
      );

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final media = MediaQuery.of(context);
    final bottom = media.viewPadding.bottom > 12 ? media.viewPadding.bottom : 12.0;
    final act = action;
    final body = children.whereType<Widget>().toList();
    final sheet = Container(
      constraints: BoxConstraints(maxHeight: (media.size.height - media.viewInsets.bottom) * 0.9, maxWidth: 640),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(context.radii.sheet)),
        border: Border(top: BorderSide(color: p.border, width: 0.6), left: BorderSide(color: p.border, width: 0.6), right: BorderSide(color: p.border, width: 0.6)),
        boxShadow: Depth.overlayShadow(context),
      ),
      padding: EdgeInsets.only(bottom: bottom),
      child: SurfaceScope(
        level: SurfaceLevel.surface,
        child: Column(mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Center(child: Container(margin: const EdgeInsets.only(top: 6), width: 36, height: 5, decoration: BoxDecoration(color: p.borderStrong, borderRadius: BorderRadius.circular(3)))),
          Container(
            margin: const EdgeInsets.only(top: 4),
            constraints: const BoxConstraints(minHeight: 56),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.border, width: 0.6))),
            // RN's header: two sides (flex 1, at least 72 pt) around the title, so the title is centred on the sheet.
            child: SizedBox(
              height: 56,
              child: CustomMultiChildLayout(delegate: _HeaderLayout(), children: [
                if (dismissable) LayoutId(id: _HeaderSlot.cancel, child: _HeaderButton(label: cancelLabel, onPressed: () => _close(context), variant: TextVariant.body)),
                LayoutId(
                  id: _HeaderSlot.title,
                  child: Semantics(
                    header: true,
                    child: titleListenable == null
                        ? _title(context, title ?? '')
                        : ValueListenableBuilder<String>(valueListenable: titleListenable!, builder: (context, value, _) => _title(context, value)),
                  ),
                ),
                if (act != null)
                  LayoutId(
                    id: _HeaderSlot.action,
                    child: act.loading
                        ? Padding(padding: const EdgeInsets.all(12), child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: p.link)))
                        : _HeaderButton(
                            label: act.label,
                            variant: TextVariant.headline,
                            tone: act.destructive ? TextTone.dangerText : TextTone.link,
                            onPressed: act.disabled
                                ? null
                                : () {
                                    Haptics.tap();
                                    act.onPressed();
                                  },
                          ),
                  ),
              ]),
            ),
          ),
          Flexible(
            fit: expand ? FlexFit.tight : FlexFit.loose,
            child: SingleChildScrollView(
              padding: const EdgeInsets.only(top: 20, bottom: 32),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced(body, 24)),
            ),
          ),
          if (footer != null) Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 0), child: footer),
        ]),
      ),
    );
    return PopScope(
      canPop: onClose == null && dismissable,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && dismissable) _close(context);
      },
      child: Padding(
        padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
        child: Align(alignment: Alignment.bottomCenter, heightFactor: 1, child: sheet),
      ),
    );
  }
}

enum _HeaderSlot { cancel, title, action }

/// The title at its natural width (at most the width less two 72 pt sides), centred; Cancel at the left and the action
/// at the right, each within its side.
class _HeaderLayout extends MultiChildLayoutDelegate {
  @override
  void performLayout(Size size) {
    const minSide = 72.0;
    final titleSize = hasChild(_HeaderSlot.title) ? layoutChild(_HeaderSlot.title, BoxConstraints.loose(Size(math.max(0, size.width - 2 * minSide), size.height))) : Size.zero;
    final side = (size.width - titleSize.width) / 2;
    final sideConstraints = BoxConstraints.loose(Size(side, size.height));
    if (hasChild(_HeaderSlot.cancel)) {
      final cancel = layoutChild(_HeaderSlot.cancel, sideConstraints);
      positionChild(_HeaderSlot.cancel, Offset(0, (size.height - cancel.height) / 2));
    }
    if (hasChild(_HeaderSlot.action)) {
      final action = layoutChild(_HeaderSlot.action, sideConstraints);
      positionChild(_HeaderSlot.action, Offset(size.width - action.width, (size.height - action.height) / 2));
    }
    if (hasChild(_HeaderSlot.title)) positionChild(_HeaderSlot.title, Offset(side, (size.height - titleSize.height) / 2));
  }

  @override
  bool shouldRelayout(_HeaderLayout oldDelegate) => false;
}

class _HeaderButton extends StatelessWidget {
  const _HeaderButton({required this.label, required this.onPressed, required this.variant, this.tone = TextTone.link});
  final String label;
  final VoidCallback? onPressed;
  final TextVariant variant;
  final TextTone tone;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        enabled: onPressed != null,
        label: label,
        excludeSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onPressed,
          child: AnimatedOpacity(
            duration: Motion.of(context, Motion.press),
            opacity: onPressed == null ? 0.35 : 1,
            // Sized to its label (RN `headerButton`: min 44 pt tall, 8 pt side padding).
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Center(
                  widthFactor: 1,
                  heightFactor: 1,
                  child: AnimatedSwitcher(duration: Motion.of(context, Motion.press), child: PbText(label, key: ValueKey(label), variant: variant, tone: tone)),
                ),
              ),
            ),
          ),
        ),
      );
}

/// What a sheet's body and its pinned footer share when they're built apart (see [showPbSheet]'s `listenable`): the
/// save in progress, the error to show and a counter that shakes the form when it's refused. Subclasses add the
/// fields. Safe to change after the sheet has closed (a request that finishes late changes nothing).
class SheetForm extends ChangeNotifier {
  bool saving = false;
  String? error;
  int shake = 0;
  bool _disposed = false;

  /// Changes the state and redraws the sheet; a no-op once the form is disposed.
  void update(VoidCallback change) {
    if (_disposed) return;
    change();
    notifyListeners();
  }

  /// Shows [message] above the form and shakes it.
  void fail(String message) => update(() {
        error = message;
        shake++;
      });

  /// Disposes a little after the sheet's future completes, so its closing animation still has the fields.
  void disposeLater() => Future<void>.delayed(const Duration(milliseconds: 400), dispose);

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
