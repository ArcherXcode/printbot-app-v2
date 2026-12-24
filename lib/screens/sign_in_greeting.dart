import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/auth/session.dart';
import '../core/theme/app_theme.dart';
import '../core/theme/tokens.dart';
import '../ui/ui.dart';
import 'shell.dart' show SignalPainter;

/// The moment after signing in, whichever way (password, code, passkey, Google, a new account): the robot pops up on
/// the brand blue, hops with its antennas signalling, winks and says hello by name; then the blue opens from the robot
/// outwards onto the account's home, which has loaded underneath. About two seconds; a tap skips to the opening. Not
/// when the app opens already signed in (the splash plays then), and not with Reduce Motion. Goes over the navigator
/// (main.dart).
class SignInGreeting extends ConsumerStatefulWidget {
  const SignInGreeting({super.key, required this.child});
  final Widget child;

  static const duration = Duration(milliseconds: 2200);

  @override
  ConsumerState<SignInGreeting> createState() => _SignInGreetingState();
}

class _SignInGreetingState extends ConsumerState<SignInGreeting> with SingleTickerProviderStateMixin {
  static const _robot = 112.0, _covered = 0.07, _open = 0.76;
  late final _play = AnimationController(vsync: this, duration: SignInGreeting.duration);
  String? _name;
  Completer<void>? _cover;
  late final SignInMoment _moment = ref.read(signInMomentProvider);

  Animation<double> _phase(double begin, double end, Curve curve) => CurvedAnimation(parent: _play, curve: Interval(begin, end, curve: curve));

  late final _in = _phase(0, _covered, Curves.easeOut);
  late final _pop = _phase(0.03, 0.24, Curves.easeOutBack);
  late final _hop = TweenSequence<double>([
    TweenSequenceItem(tween: ConstantTween(0.0), weight: 27),
    TweenSequenceItem(tween: Tween(begin: 0.0, end: -26.0).chain(CurveTween(curve: Curves.easeOutCubic)), weight: 10),
    TweenSequenceItem(tween: Tween(begin: -26.0, end: 0.0).chain(CurveTween(curve: Curves.easeInCubic)), weight: 8),
    TweenSequenceItem(tween: ConstantTween(0.0), weight: 55),
  ]).animate(_play);
  late final _squash = TweenSequence<double>([
    TweenSequenceItem(tween: ConstantTween(1.0), weight: 22),
    TweenSequenceItem(tween: Tween(begin: 1.0, end: 0.9).chain(CurveTween(curve: Curves.easeOut)), weight: 5),
    TweenSequenceItem(tween: Tween(begin: 0.9, end: 1.05).chain(CurveTween(curve: Curves.easeOut)), weight: 6),
    TweenSequenceItem(tween: Tween(begin: 1.05, end: 1.0), weight: 12),
    TweenSequenceItem(tween: Tween(begin: 1.0, end: 0.93).chain(CurveTween(curve: Curves.easeOut)), weight: 3),
    TweenSequenceItem(tween: Tween(begin: 0.93, end: 1.0).chain(CurveTween(curve: Curves.easeOutBack)), weight: 7),
    TweenSequenceItem(tween: ConstantTween(1.0), weight: 45),
  ]).animate(_play);
  late final _signal = _phase(0.3, 0.62, Curves.easeOut);
  late final _eyes = TweenSequence<double>([
    TweenSequenceItem(tween: ConstantTween(1.0), weight: 54),
    TweenSequenceItem(tween: Tween(begin: 1.0, end: 0.08), weight: 3),
    TweenSequenceItem(tween: Tween(begin: 0.08, end: 1.0), weight: 5),
    TweenSequenceItem(tween: ConstantTween(1.0), weight: 38),
  ]).animate(_play);
  late final _hello = _phase(0.3, 0.46, Curves.easeOutCubic);
  late final _leave = _phase(_open, 0.87, Curves.easeOut);
  late final _reveal = _phase(_open, 1, Curves.easeInOutCubic);

  @override
  void initState() {
    super.initState();
    _moment.greet = _greet;
    _play.addListener(() {
      if (_play.value >= _covered) _covers();
    });
    _play.addStatusListener((status) {
      if (status == AnimationStatus.completed && mounted) setState(() => _name = null);
    });
  }

  /// Ends once the blue covers the sign-in page.
  Future<void> _greet(String firstName) {
    if (!mounted || Motion.reduced(context)) return Future.value();
    _covers();
    final cover = _cover = Completer<void>();
    setState(() => _name = firstName.trim());
    _play.forward(from: 0);
    return cover.future;
  }

  void _covers() {
    _cover?.complete();
    _cover = null;
  }

  @override
  void dispose() {
    _moment.greet = null;
    _covers();
    _play.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final name = _name;
    return Stack(children: [widget.child, if (name != null) Positioned.fill(child: _greeting(context, name))]);
  }

  Widget _greeting(BuildContext context, String name) {
    final p = context.pb;
    final hello = name.isEmpty ? 'Welcome' : 'Hi, $name';
    return AnnotatedRegion(
      value: brandStatusBar(context, darkBottom: true),
      child: Semantics(
        liveRegion: true,
        label: '$hello. You are signed in.',
        excludeSemantics: true,
        child: AnimatedBuilder(
          animation: _play,
          builder: (context, _) {
            final squash = _squash.value;
            return IgnorePointer(
              // Taps go through to the home screen as it appears.
              ignoring: _play.value >= _open,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  if (_play.value < _open) _play.forward(from: _open);
                },
                child: Opacity(
                  opacity: _in.value,
                  child: ClipPath(
                    clipper: _OpeningClipper(_reveal.value),
                    child: ColoredBox(
                      color: p.brandSurface,
                      child: Opacity(
                        opacity: 1 - _leave.value,
                        child: Center(
                          child: Column(mainAxisSize: MainAxisSize.min, children: [
                            Transform.translate(
                              offset: Offset(0, _hop.value),
                              child: Transform.scale(
                                scale: 0.6 + 0.4 * _pop.value + 0.12 * _leave.value,
                                child: Opacity(
                                  opacity: _pop.value.clamp(0.0, 1.0),
                                  child: Stack(alignment: Alignment.center, clipBehavior: Clip.none, children: [
                                    CustomPaint(size: const Size.square(_robot), painter: SignalPainter(_signal.value)),
                                    Transform(
                                      alignment: Alignment.bottomCenter,
                                      transform: Matrix4.diagonal3Values(2 - squash, squash, 1),
                                      child: RobotMark(size: _robot, color: p.onBrand, eyesOpen: _eyes.value),
                                    ),
                                  ]),
                                ),
                              ),
                            ),
                            const SizedBox(height: 28),
                            Transform.translate(
                              offset: Offset(0, 14 * (1 - _hello.value)),
                              child: Opacity(
                                opacity: _hello.value,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 32),
                                  // Above the navigator there is no Material to set the text's defaults.
                                  child: DefaultTextStyle(
                                    style: const TextStyle(decoration: TextDecoration.none),
                                    child: PbText(hello, variant: TextVariant.largeTitle, color: p.onBrand, align: TextAlign.center, maxLines: 2, maxScale: 1.4),
                                  ),
                                ),
                              ),
                            ),
                          ]),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Everything but a circle that grows from the middle until nothing is left.
class _OpeningClipper extends CustomClipper<Path> {
  const _OpeningClipper(this.progress);
  final double progress;

  @override
  Path getClip(Size size) {
    final all = Path()..addRect(Offset.zero & size);
    if (progress <= 0) return all;
    final centre = size.center(const Offset(0, -30));
    final radius = progress * math.sqrt(math.pow(size.width / 2, 2) + math.pow(size.height / 2 + 30, 2));
    return all
      ..fillType = PathFillType.evenOdd
      ..addOval(Rect.fromCircle(center: centre, radius: radius));
  }

  @override
  bool shouldReclip(_OpeningClipper old) => old.progress != progress;
}
