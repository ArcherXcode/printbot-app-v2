import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_theme.dart';
import '../../core/theme/tokens.dart';
import '../../ui/ui.dart';
import 'auth_art.dart';

/// What the screens inside an [AuthScaffold] need to know to fit in one view: whether the keyboard is open, and whether
/// the screen is short.
class AuthFrame extends InheritedWidget {
  const AuthFrame({super.key, required this.typing, required this.compact, required super.child});
  final bool typing, compact;

  static AuthFrame? _of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AuthFrame>();
  static bool typingOf(BuildContext context) => _of(context)?.typing ?? false;

  /// The space between a form's fields.
  static double gapOf(BuildContext context) => _of(context)?.compact ?? false ? 12 : 16;

  @override
  bool updateShouldNotify(AuthFrame old) => typing != old.typing || compact != old.compact;
}

/// Something the person doesn't need while typing (other ways in, links to other screens): gone while the keyboard is
/// open, so the fields and the button stay in view. It keeps its place among its siblings, so no field loses its focus.
class WhileNotTyping extends StatelessWidget {
  const WhileNotTyping({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => AuthFrame.typingOf(context) ? const SizedBox.shrink() : child;
}

/// The frame of every signed-out screen, always one view without scrolling: the brand colour with the back arrow (or the
/// wordmark) and the sign-up progress at the top, and a white card at the bottom, within reach of the thumb and only as
/// tall as its form and footer, the title just above it and a picture ([AuthArt]) in the room left over. With the keyboard open the card sits on the keyboard and the
/// footer goes; when little room is left the title moves up beside the back arrow. Only when even that can't fit (very
/// large text, a phone on its side) does the card scroll.
class AuthScaffold extends StatelessWidget {
  const AuthScaffold({
    super.key,
    required this.children,
    required this.title,
    this.subtitle,
    this.footer = const [],
    this.back = false,
    this.onBack,
    this.progress,
    this.keepSubtitle = false,
    this.scene = AuthScene.prints,
  });

  final List<Widget?> children;
  final String title;
  final String? subtitle;
  final List<Widget> footer;
  final bool back;

  /// The line under the title says what to type (a code): it stays while typing, if there is
  /// room.
  final bool keepSubtitle;
  final VoidCallback? onBack;
  final AuthScene scene;

  /// Segmented sign-up progress: (current, total), 1-based.
  final (int, int)? progress;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final media = MediaQuery.of(context);
    final typing = media.viewInsets.bottom > 0;
    final height = media.size.height - media.viewInsets.bottom;
    final compact = typing || height < 720;
    final top = media.viewPadding.top;
    final bottom = typing ? 0.0 : media.viewPadding.bottom;
    // The title beside the back arrow: a small phone with the keyboard open.
    final inline = typing && height <= 420;
    final showSubtitle = subtitle != null && (!typing || (keepSubtitle && height > 420));
    Widget column(Widget child) => Align(alignment: Alignment.topCenter, heightFactor: 1, child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 480), child: child));

    final heading = AnimatedSwitcher(
      // A new title cross-fades in (the next sign-up step, "Check your email").
      duration: Motion.of(context, const Duration(milliseconds: 220)),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      layoutBuilder: (current, previous) => Stack(alignment: Alignment.bottomLeft, children: [
        for (final child in previous) Positioned(left: 0, right: 0, bottom: 0, child: child),
        ?current,
      ]),
      child: Column(key: ValueKey('$title\n$subtitle'), mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(header: true, child: PbText(title, variant: TextVariant.title1, tone: TextTone.onBrand)),
        if (showSubtitle) ...[const SizedBox(height: 6), PbText(subtitle!, variant: TextVariant.callout, tone: TextTone.onBrandSecondary)],
      ]),
    );

    final bar = Padding(
      padding: EdgeInsets.fromLTRB(20, top + (typing ? 4 : Layout.headerTop), 20, 0),
      child: column(ConstrainedBox(
        constraints: const BoxConstraints(minHeight: touchTarget),
        child: Row(children: [
          if (back)
            Transform.translate(
              offset: const Offset(-6, 0),
              child: PbIconButton(icon: LucideIcons.chevron_left, tone: IconButtonTone.onBrand, label: 'Back', onPressed: onBack ?? () => context.canPop() ? context.pop() : context.go('/login')),
            )
          else if (!inline)
            const Wordmark(onBrand: true),
          if (inline) ...[
            if (back) const SizedBox(width: 8),
            Expanded(child: Semantics(header: true, child: PbText(title, variant: TextVariant.title3, tone: TextTone.onBrand, maxLines: 1))),
          ] else if (progress case (final current, final total)) ...[
            const SizedBox(width: 12),
            Expanded(child: _Progress(current: current, total: total)),
          ],
        ]),
      )),
    );

    final gap = compact ? 12.0 : 16.0;
    final padTop = typing ? 12.0 : (compact ? 16.0 : 28.0);
    final padBottom = bottom + (typing ? 8 : (compact ? 12 : 20));
    final card = Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(context.radii.hero)),
        border: context.isDark ? Border(top: BorderSide(color: p.border)) : null,
      ),
      child: SurfaceScope(
        level: SurfaceLevel.surface,
        // The next step's card grows or shrinks to its own height.
        child: AnimatedSize(
          duration: Motion.of(context, Motion.sheet),
          curve: Motion.ease,
          alignment: Alignment.topCenter,
          child: SingleChildScrollView(
            // Nothing to scroll when it fits: a drag does nothing.
            physics: const ClampingScrollPhysics(),
            child: Padding(
              padding: EdgeInsets.fromLTRB(20, padTop, 20, padBottom),
              child: column(Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced(children, gap)),
                if (footer.isNotEmpty && !typing)
                  Padding(
                    padding: EdgeInsets.only(top: gap),
                    child: Column(children: spaced(footer.map((w) => Center(child: w)), 4)),
                  ),
              ])),
            ),
          ),
        ),
      ),
    );

    return AuthFrame(
      typing: typing,
      compact: compact,
      child: AnnotatedRegion(
        value: brandStatusBar(context),
        child: Scaffold(
          backgroundColor: p.brandSurface,
          body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SurfaceScope(level: SurfaceLevel.brand, child: bar),
            Expanded(
              child: CustomMultiChildLayout(delegate: _AuthLayout(), children: [
                LayoutId(id: _Part.art, child: AuthArt(scene: scene)),
                LayoutId(
                  id: _Part.heading,
                  child: inline
                      ? const SizedBox(height: 6)
                      : SurfaceScope(
                          level: SurfaceLevel.brand,
                          child: Padding(padding: EdgeInsets.fromLTRB(20, typing ? 2 : 6, 20, typing ? 10 : (compact ? 16 : 24)), child: column(heading)),
                        ),
                ),
                LayoutId(id: _Part.card, child: card),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

enum _Part { art, heading, card }

/// The card at the bottom, as tall as it needs; the title on it; the picture in what is left above.
class _AuthLayout extends MultiChildLayoutDelegate {
  @override
  void performLayout(Size size) {
    final heading = layoutChild(_Part.heading, BoxConstraints(minWidth: size.width, maxWidth: size.width, maxHeight: size.height)).height;
    final card = layoutChild(_Part.card, BoxConstraints(minWidth: size.width, maxWidth: size.width, maxHeight: math.max(0, size.height - heading))).height;
    final left = math.max(0.0, size.height - heading - card);
    layoutChild(_Part.art, BoxConstraints.tight(Size(size.width, left)));
    positionChild(_Part.art, Offset.zero);
    positionChild(_Part.heading, Offset(0, left));
    positionChild(_Part.card, Offset(0, left + heading));
  }

  @override
  bool shouldRelayout(_AuthLayout old) => false;
}

/// The sign-up steps as short bars, the done ones white.
class _Progress extends StatelessWidget {
  const _Progress({required this.current, required this.total});
  final int current, total;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    return Semantics(
      label: 'Step $current of $total',
      child: Row(children: [
        for (var i = 0; i < total; i++) ...[
          if (i > 0) const SizedBox(width: 5),
          Expanded(
            child: AnimatedContainer(
              duration: Motion.of(context, Motion.sheet),
              height: 4,
              decoration: BoxDecoration(color: i < current ? p.onBrand : p.brandOverlay, borderRadius: BorderRadius.circular(2)),
            ),
          ),
        ],
      ]),
    );
  }
}

/// "By continuing, you agree to PrintBot's Terms and Privacy policy." (expoPrintbotApp components/auth/LegalNote.tsx)
class LegalNote extends StatefulWidget {
  const LegalNote({super.key});

  @override
  State<LegalNote> createState() => _LegalNoteState();
}

class _LegalNoteState extends State<LegalNote> {
  late final _terms = TapGestureRecognizer()..onTap = () => context.push('/legal/terms');
  late final _privacy = TapGestureRecognizer()..onTap = () => context.push('/legal/privacy');

  @override
  void dispose() {
    _terms.dispose();
    _privacy.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final link = PbText.styleOf(context, TextVariant.caption, color: p.link);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 320),
      child: Text.rich(
        TextSpan(children: [
          const TextSpan(text: "By continuing, you agree to PrintBot's "),
          TextSpan(text: 'Terms', style: link, recognizer: _terms),
          const TextSpan(text: ' and '),
          TextSpan(text: 'Privacy policy', style: link, recognizer: _privacy),
          const TextSpan(text: '.'),
        ]),
        textAlign: TextAlign.center,
        style: PbText.styleOf(context, TextVariant.caption, color: p.textTertiary),
      ),
    );
  }
}

/// A text link (RN `Pressable` + link-coloured `Text`) with a touch area at least 48 dp tall (Android's minimum).
class TextLink extends StatelessWidget {
  const TextLink(this.label, {super.key, required this.onPressed, this.variant = TextVariant.bodyStrong, this.minHeight = touchTarget});
  final String label;
  final VoidCallback onPressed;
  final TextVariant variant;

  /// Taller than 48 dp if asked; never shorter.
  final double minHeight;

  @override
  Widget build(BuildContext context) => Pressable(
        semanticLabel: label,
        excludeChildSemantics: true,
        onPressed: onPressed,
        builder: (context, pressed) => Opacity(
          opacity: pressed ? 0.5 : 1,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: math.max(minHeight, touchTarget)),
            child: Center(widthFactor: 1, child: PbText(label, variant: variant, tone: TextTone.link)),
          ),
        ),
      );
}
