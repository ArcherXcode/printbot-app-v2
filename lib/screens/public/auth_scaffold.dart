import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_theme.dart';
import '../../core/theme/tokens.dart';
import '../../ui/ui.dart';

const _defaultBrandTitle = 'Print from your phone. Collect in minutes.';

/// v4 auth frame (expoPrintbotApp components/auth/AuthScaffold.tsx): a full-bleed brand top with the white wordmark, a
/// headline and (hero) the pickup-ticket motif; a white card with 28 pt top corners rising over it with the form.
/// Sign-up steps keep the frame with a progress indicator.
class AuthScaffold extends StatefulWidget {
  const AuthScaffold({
    super.key,
    required this.children,
    this.title,
    this.subtitle,
    this.footer = const [],
    this.back = false,
    this.onBack,
    this.step,
    this.progress,
    this.hero = false,
    this.brandTitle,
    this.brandSubtitle,
  });

  final List<Widget?> children;
  final String? title, subtitle, step, brandTitle, brandSubtitle;
  final List<Widget> footer;
  final bool back, hero;
  final VoidCallback? onBack;

  /// Segmented sign-up progress: (current, total), 1-based.
  final (int, int)? progress;

  @override
  State<AuthScaffold> createState() => _AuthScaffoldState();
}

class _AuthScaffoldState extends State<AuthScaffold> {
  final _brandKey = GlobalKey();
  double _brandHeight = 0, _innerMin = 0;

  /// The brand top's height, measured after layout, so the card can fill the rest of the screen (its footer sits at
  /// the bottom on short forms, like RN's `marginTop: "auto"`).
  void _measure() {
    final box = _brandKey.currentContext?.findRenderObject() as RenderBox?;
    if (box != null && box.hasSize && box.size.height != _brandHeight) setState(() => _brandHeight = box.size.height);
  }

  List<Widget?> get children => widget.children;
  String? get title => widget.title;
  String? get subtitle => widget.subtitle;
  String? get step => widget.step;
  String? get brandTitle => widget.brandTitle;
  String? get brandSubtitle => widget.brandSubtitle;
  List<Widget> get footer => widget.footer;
  bool get back => widget.back;
  bool get hero => widget.hero;
  VoidCallback? get onBack => widget.onBack;
  (int, int)? get progress => widget.progress;

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
    final p = context.pb;
    final top = MediaQuery.viewPaddingOf(context).top;
    final bottom = MediaQuery.viewPaddingOf(context).bottom;
    final headline = hero ? (brandTitle ?? _defaultBrandTitle) : (title ?? '');
    final headlineSub = hero ? brandSubtitle : subtitle;
    Widget column(Widget child) => Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 480), child: child));

    final brandTop = Container(
      key: _brandKey,
      color: p.brandSurface,
      padding: EdgeInsets.fromLTRB(20, top + 4, 20, hero ? 0 : 52),
      child: column(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            back
                ? Transform.translate(
                    offset: const Offset(-6, 0),
                    child: PbIconButton(icon: LucideIcons.chevron_left, tone: IconButtonTone.onBrand, label: 'Back', onPressed: onBack ?? () => context.canPop() ? context.pop() : context.go('/login')),
                  )
                : const Wordmark(onBrand: true),
            if (step != null) PbText(step!, variant: TextVariant.footnoteStrong, tone: TextTone.onBrandSecondary),
          ]),
        ),
        if (progress != null) ...[
          const SizedBox(height: 12),
          Semantics(
            label: 'Step ${progress!.$1} of ${progress!.$2}',
            child: Row(children: [
              for (var i = 0; i < progress!.$2; i++) ...[
                if (i > 0) const SizedBox(width: 6),
                Expanded(
                  child: AnimatedContainer(
                    duration: Motion.of(context, Motion.sheet),
                    height: 4,
                    decoration: BoxDecoration(color: i < progress!.$1 ? p.onBrand : p.brandOverlay, borderRadius: BorderRadius.circular(2)),
                  ),
                ),
              ],
            ]),
          ),
        ],
        const SizedBox(height: 20),
        // A new title cross-fades in (the next sign-up step, "Check your email").
        AnimatedSwitcher(
          duration: Motion.of(context, const Duration(milliseconds: 220)),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          layoutBuilder: (current, previous) => Stack(alignment: Alignment.topLeft, children: [...previous, ?current]),
          child: Column(key: ValueKey('$headline\n$headlineSub'), mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Semantics(header: true, child: PbText(headline, variant: TextVariant.title1, tone: TextTone.onBrand)),
            if (headlineSub != null) ...[const SizedBox(height: 8), PbText(headlineSub, variant: TextVariant.callout, tone: TextTone.onBrandSecondary)],
          ]),
        ),
        if (hero)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 24, 8, 0),
            child: ClipRect(
              child: SizedBox(
                height: 172,
                child: OverflowBox(
                  alignment: Alignment.topCenter,
                  maxHeight: double.infinity,
                  child: PickupTicket(
                    preview: true,
                    inset: false,
                    shopName: 'Your print shop',
                    status: 'READY',
                    code: '482913',
                    reference: '#A41C07',
                    meta: const ['2 files', '₹48'],
                    notchColor: p.brandSurface,
                  ),
                ),
              ),
            ),
          ),
      ])),
    );

    // Hero: a dark translucent radial scrim (the modal backdrop's ink) where the card rises over the ticket, so the two
    // white surfaces read as separate layers while the code above stays crisp.
    final brand = hero
        ? Stack(children: [
            brandTop,
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: 112,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: Alignment.bottomCenter,
                      radius: 1.0,
                      transform: const _WideEllipse(),
                      colors: [const Color(0xFF121826).withValues(alpha: 0.24), const Color(0xFF121826).withValues(alpha: 0.08), const Color(0x00121826)],
                      stops: const [0, 0.5, 1],
                    ),
                  ),
                ),
              ),
            ),
          ])
        : brandTop;

    Widget card(double minHeight) => Container(
          constraints: BoxConstraints(minHeight: minHeight),
          decoration: BoxDecoration(
            color: p.surface,
            borderRadius: BorderRadius.vertical(top: Radius.circular(context.radii.hero)),
            border: context.isDark ? Border(top: BorderSide(color: p.border)) : null,
          ),
          padding: EdgeInsets.fromLTRB(20, 28, 20, bottom + 20),
          child: SurfaceScope(
            level: SurfaceLevel.surface,
            // Form on top, footer at the bottom when there's room (RN `marginTop: "auto"`).
            child: column(ConstrainedBox(constraints: BoxConstraints(minHeight: _innerMin), child: Column(mainAxisAlignment: MainAxisAlignment.spaceBetween, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (hero && (title != null || subtitle != null)) ...[
                  if (title != null) Semantics(header: true, child: PbText(title!, variant: TextVariant.title1)),
                  if (subtitle != null) ...[const SizedBox(height: 6), PbText(subtitle!, variant: TextVariant.callout, tone: TextTone.textSecondary)],
                  const SizedBox(height: 24),
                ],
                ...spaced(children, 16),
              ]),
              if (footer.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 32),
                  child: Column(children: spaced(footer.map((w) => Center(child: w)), 12)),
                ),
            ]))),
          ),
        );

    return AnnotatedRegion(
      value: brandStatusBar(context),
      child: Scaffold(
        backgroundColor: p.surface,
        // The card fills the rest of the screen on short forms and scrolls with the brand top on tall ones. It rises
        // over the brand top (painted, not laid out, so the column never clips it).
        body: LayoutBuilder(
          builder: (context, constraints) {
            final overlap = hero ? 40.0 : 28.0;
            final cardMin = _brandHeight == 0 ? 0.0 : (constraints.maxHeight - _brandHeight + overlap).clamp(0.0, double.infinity);
            _innerMin = (cardMin - 28 - (bottom + 20)).clamp(0.0, double.infinity);
            final scroll = SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                brand,
                // Painted over the brand top's bottom edge; the column gives the overlap back at the end.
                Transform.translate(
                  offset: Offset(0, -overlap),
                  child: card(cardMin),
                ),
                SizedBox(height: 0, child: OverflowBox(maxHeight: 0, child: SizedBox(height: overlap))),
              ]),
            );
            // A brand strip behind the status bar, so text scrolled up (with the keyboard open) never runs under the
            // clock. Unscrolled it is the same colour as the brand top, so it can't be seen.
            return Stack(children: [
              scroll,
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: MediaQuery.viewPaddingOf(context).top,
                child: IgnorePointer(child: ColoredBox(color: p.brandSurface)),
              ),
            ]);
          },
        ),
      ),
    );
  }
}

/// Stretches a radial gradient sideways so it spreads across the full width as a wide, low ellipse.
class _WideEllipse extends GradientTransform {
  const _WideEllipse();

  @override
  Matrix4 transform(Rect bounds, {TextDirection? textDirection}) {
    final scaleX = bounds.width / bounds.height * 0.75;
    return Matrix4.identity()
      ..translateByDouble(bounds.center.dx, bounds.bottom, 0, 1)
      ..scaleByDouble(scaleX, 1, 1, 1)
      ..translateByDouble(-bounds.center.dx, -bounds.bottom, 0, 1);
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
