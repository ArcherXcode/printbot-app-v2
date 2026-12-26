import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../../../core/theme/tokens.dart';
import '../../../features/checkout/photo.dart';
import '../../../ui/ui.dart';

/// The crop step for photo prints: the Flutter version of the Android crop screen the Expo app opens when a photo is
/// picked for a print size (lib/checkout/pickers.ts, `allowsEditing` with the size's `aspect`). The frame keeps the
/// size's ratio (passport 35:45, stamp 20:25, 4×6, 5×7, A4…); drag to move the photo, pinch (or double-tap) to zoom,
/// turn it in 90° steps, then Done or Cancel. The photo always covers the frame. The cut itself is made afterwards with
/// the `image` package (features/checkout/photo.dart `cropPhoto`).
class CropScreen extends StatefulWidget {
  const CropScreen({super.key, required this.path, required this.size, required this.aspect, this.label, this.start, this.rotation = 0});

  /// An upright picture (no orientation tag) and its size in pixels.
  final String path;
  final (int, int) size;

  /// The print's shape; for sizes that can lie down the frame follows the picture as it's turned.
  final PhotoShape aspect;

  /// The print size's name, e.g. "Passport photo (35×45 mm)".
  final String? label;

  /// Where the frame was put before (in this shape); without one the photo starts centred, turned by [rotation].
  final CropResult? start;
  final int rotation;

  /// Opens the crop screen over everything (rising like a sheet); the frame chosen, or null when cancelled.
  static Future<CropResult?> open(BuildContext context, {required String path, required (int, int) size, required PhotoShape aspect, String? label, CropResult? start, int rotation = 0}) =>
      Navigator.of(context, rootNavigator: true).push<CropResult>(
        MaterialPageRoute(fullscreenDialog: true, builder: (_) => CropScreen(path: path, size: size, aspect: aspect, label: label, start: start, rotation: rotation)),
      );

  @override
  State<CropScreen> createState() => _CropScreenState();
}

/// The crop screen is dark in both themes, so the photo is what stands out.
const _d = Palette.dark;

class _CropScreenState extends State<CropScreen> with SingleTickerProviderStateMixin {
  late int _turns = normalizeRotation(widget.start?.rotation ?? widget.rotation) ~/ 90;
  double _scale = 1;

  /// The photo's centre, from the frame's centre, in screen points.
  Offset _center = Offset.zero;
  Rect _frame = Rect.zero;
  String? _fittedFor;
  bool _interacting = false;
  late CropResult? _start = widget.start;

  double _startScale = 1;
  Offset _startCenter = Offset.zero, _startFocal = Offset.zero;

  late final AnimationController _settle = AnimationController(vsync: this, duration: const Duration(milliseconds: 220));
  Animation<double>? _scaleTween;
  Animation<Offset>? _centerTween;

  @override
  void initState() {
    super.initState();
    _settle.addListener(() {
      setState(() {
        if (_scaleTween != null) _scale = _scaleTween!.value;
        if (_centerTween != null) _center = _centerTween!.value;
      });
    });
  }

  @override
  void dispose() {
    _settle.dispose();
    super.dispose();
  }

  /// The photo's size after turning it, in pixels.
  Size get _image {
    final (w, h) = rotatedSize(widget.size.$1, widget.size.$2, _turns * 90);
    return Size(w.toDouble(), h.toDouble());
  }

  (int, int) get _ratio => widget.aspect.ratioFor(_image.width.toInt(), _image.height.toInt());

  double get _minScale => math.max(_frame.width / _image.width, _frame.height / _image.height);
  double get _maxScale => _minScale * 6;

  Offset _clamp(Offset center, double scale) {
    final maxDx = math.max(0.0, (_image.width * scale - _frame.width) / 2);
    final maxDy = math.max(0.0, (_image.height * scale - _frame.height) / 2);
    return Offset(center.dx.clamp(-maxDx, maxDx), center.dy.clamp(-maxDy, maxDy));
  }

  void _animateTo(double scale, Offset center) {
    if (Motion.reduced(context)) {
      setState(() {
        _scale = scale;
        _center = center;
      });
      return;
    }
    final curve = CurvedAnimation(parent: _settle, curve: Motion.ease);
    _scaleTween = Tween(begin: _scale, end: scale).animate(curve);
    _centerTween = Tween(begin: _center, end: center).animate(curve);
    _settle.forward(from: 0);
  }

  /// Fits the frame to the space and the photo to the frame (first layout, after turning it).
  void _layout(Size area) {
    final available = Size(math.max(1, area.width - 48), math.max(1, area.height - 48));
    final ratio = _ratio.$1 / _ratio.$2;
    final width = math.min(available.width, available.height * ratio);
    final height = width / ratio;
    _frame = Rect.fromCenter(center: area.center(Offset.zero), width: width, height: height);
    final key = '${area.width.round()}x${area.height.round()}:$_turns';
    if (_fittedFor == key) return;
    _fittedFor = key;
    _settle.stop();
    _scale = _minScale;
    _center = Offset.zero;
    if (_start case final start?) {
      _start = null;
      final image = _image;
      _scale = (_frame.width / start.width).clamp(_minScale, _maxScale);
      _center = _clamp(Offset(image.width / 2 - start.left - start.width / 2, image.height / 2 - start.top - start.height / 2) * _scale, _scale);
    }
  }

  void _onScaleStart(ScaleStartDetails details) {
    _settle.stop();
    _startScale = _scale;
    _startCenter = _center;
    _startFocal = details.localFocalPoint - _frame.center;
    setState(() => _interacting = true);
  }

  void _onScaleUpdate(ScaleUpdateDetails details) {
    final scale = (_startScale * details.scale).clamp(_minScale, _maxScale);
    final focal = details.localFocalPoint - _frame.center;
    // The point under the fingers stays under them.
    final center = focal - (_startFocal - _startCenter) * (scale / _startScale);
    setState(() {
      _scale = scale;
      _center = _clamp(center, scale);
    });
  }

  void _onScaleEnd(ScaleEndDetails details) => setState(() => _interacting = false);

  void _onDoubleTap(TapDownDetails details) {
    Haptics.select();
    if (_scale > _minScale * 1.05) {
      _animateTo(_minScale, Offset.zero);
      return;
    }
    final scale = math.min(_minScale * 2.5, _maxScale);
    final focal = details.localPosition - _frame.center;
    _animateTo(scale, _clamp(focal - (focal - _center) * (scale / _scale), scale));
  }

  void _turn(int delta) {
    Haptics.select();
    setState(() {
      _turns = (_turns + delta) % 4;
      _fittedFor = null;
    });
  }

  void _reset() {
    Haptics.select();
    if (_turns != 0) {
      setState(() {
        _turns = 0;
        _fittedFor = null;
      });
    } else {
      _animateTo(_minScale, Offset.zero);
    }
  }

  void _done() {
    Haptics.tap();
    final image = _image;
    final left = _frame.center.dx + _center.dx - image.width * _scale / 2;
    final top = _frame.center.dy + _center.dy - image.height * _scale / 2;
    final x = ((_frame.left - left) / _scale).round().clamp(0, image.width.toInt() - 1);
    final y = ((_frame.top - top) / _scale).round().clamp(0, image.height.toInt() - 1);
    Navigator.of(context).pop(CropResult(
      rotation: _turns * 90,
      left: x,
      top: y,
      width: (_frame.width / _scale).round().clamp(1, image.width.toInt() - x),
      height: (_frame.height / _scale).round().clamp(1, image.height.toInt() - y),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.viewPaddingOf(context).top;
    final bottom = MediaQuery.viewPaddingOf(context).bottom;
    final ratio = '${_ratio.$1}:${_ratio.$2}';
    return AnnotatedRegion(
      value: brandStatusBar(context, darkBottom: true),
      child: Scaffold(
        backgroundColor: _d.canvas,
        body: Column(children: [
          // Header like a sheet's: Cancel · title · Done.
          Container(
            padding: EdgeInsets.fromLTRB(8, top + 4, 8, 4),
            constraints: BoxConstraints(minHeight: top + 56),
            child: Row(children: [
              Expanded(child: Align(alignment: Alignment.centerLeft, child: _HeaderButton(label: 'Cancel', onPressed: () => Navigator.of(context).maybePop()))),
              Semantics(header: true, child: PbText('Crop photo', variant: TextVariant.headline, color: const Color(0xFFFFFFFF), maxScale: 1.4)),
              Expanded(child: Align(alignment: Alignment.centerRight, child: _HeaderButton(label: 'Done', strong: true, onPressed: _done))),
            ]),
          ),
          Expanded(
            child: LayoutBuilder(builder: (context, constraints) {
              _layout(constraints.biggest);
              final image = _image;
              final pixels = math.min(widget.size.$1, (MediaQuery.sizeOf(context).width * MediaQuery.devicePixelRatioOf(context) * 2.5).round());
              return Semantics(
                label: 'Photo in the crop frame. Drag to move, pinch to zoom.',
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onScaleStart: _onScaleStart,
                  onScaleUpdate: _onScaleUpdate,
                  onScaleEnd: _onScaleEnd,
                  onDoubleTapDown: _onDoubleTap,
                  onDoubleTap: () {},
                  child: ClipRect(
                    child: Stack(children: [
                      Positioned(
                        left: _frame.center.dx + _center.dx - image.width * _scale / 2,
                        top: _frame.center.dy + _center.dy - image.height * _scale / 2,
                        width: image.width * _scale,
                        height: image.height * _scale,
                        child: AnimatedSwitcher(
                          duration: Motion.of(context, const Duration(milliseconds: 200)),
                          child: RotatedBox(
                            key: ValueKey(_turns),
                            quarterTurns: _turns,
                            child: Image.file(File(widget.path), fit: BoxFit.fill, cacheWidth: pixels, filterQuality: FilterQuality.medium, gaplessPlayback: true),
                          ),
                        ),
                      ),
                      Positioned.fill(child: IgnorePointer(child: CustomPaint(painter: _FramePainter(frame: _frame)))),
                      Positioned.fill(
                        child: IgnorePointer(
                          child: AnimatedOpacity(
                            opacity: _interacting ? 1 : 0,
                            duration: Motion.of(context, Motion.press),
                            child: CustomPaint(painter: _GridPainter(frame: _frame)),
                          ),
                        ),
                      ),
                    ]),
                  ),
                ),
              );
            }),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(16, 8, 16, (bottom > 12 ? bottom : 12) + 8),
            child: Column(children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                decoration: BoxDecoration(color: _d.brandOverlay, borderRadius: BorderRadius.circular(999)),
                child: PbText(widget.label != null ? '${widget.label} · $ratio' : ratio, variant: TextVariant.captionStrong, color: const Color(0xFFFFFFFF), maxLines: 1),
              ),
              const SizedBox(height: 8),
              PbText('Drag to move, pinch to zoom.', variant: TextVariant.footnote, color: _d.textSecondary, align: TextAlign.center),
              const SizedBox(height: 12),
              Row(children: [
                Expanded(child: _Tool(icon: LucideIcons.rotate_ccw, label: 'Rotate left', onPressed: () => _turn(3))),
                Expanded(child: _Tool(icon: LucideIcons.rotate_cw, label: 'Rotate right', onPressed: () => _turn(1))),
                Expanded(child: _Tool(icon: LucideIcons.undo_2, label: 'Reset', onPressed: _turns == 0 && (_scale - _minScale).abs() < 0.001 && _center == Offset.zero ? null : _reset)),
              ]),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _HeaderButton extends StatelessWidget {
  const _HeaderButton({required this.label, required this.onPressed, this.strong = false});
  final String label;
  final VoidCallback onPressed;
  final bool strong;

  @override
  Widget build(BuildContext context) => Pressable(
        semanticLabel: label,
        excludeChildSemantics: true,
        onPressed: onPressed,
        builder: (context, pressed) => Opacity(
          opacity: pressed ? 0.6 : 1,
          child: Container(
            constraints: const BoxConstraints(minHeight: 44),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            // As wide as its text, so Cancel and Done stay at the screen's edges.
            child: Center(
              widthFactor: 1,
              heightFactor: 1,
              child: PbText(label, variant: strong ? TextVariant.headline : TextVariant.body, color: strong ? _d.link : const Color(0xFFFFFFFF), maxScale: 1.4),
            ),
          ),
        ),
      );
}

class _Tool extends StatelessWidget {
  const _Tool({required this.icon, required this.label, required this.onPressed});
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Pressable(
        semanticLabel: label,
        excludeChildSemantics: true,
        onPressed: onPressed,
        builder: (context, pressed) => AnimatedOpacity(
          duration: Motion.of(context, Motion.press),
          opacity: onPressed == null ? 0.4 : (pressed ? 0.6 : 1),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(color: _d.brandOverlay, shape: BoxShape.circle),
                child: Icon(icon, size: 20, color: const Color(0xFFFFFFFF)),
              ),
              const SizedBox(height: 6),
              PbText(label, variant: TextVariant.caption, color: _d.textSecondary, maxLines: 1, align: TextAlign.center),
            ]),
          ),
        ),
      );
}

/// Dims what's outside the frame and draws the frame with corner marks.
class _FramePainter extends CustomPainter {
  _FramePainter({required this.frame});
  final Rect frame;

  @override
  void paint(Canvas canvas, Size size) {
    final scrim = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addRect(frame);
    canvas.drawPath(scrim, Paint()..color = const Color(0x99000000));
    canvas.drawRect(frame, Paint()
      ..color = const Color(0xE6FFFFFF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5);
    final corner = Paint()
      ..color = const Color(0xFFFFFFFF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.square;
    const l = 20.0;
    for (final (point, dx, dy) in [(frame.topLeft, 1.0, 1.0), (frame.topRight, -1.0, 1.0), (frame.bottomLeft, 1.0, -1.0), (frame.bottomRight, -1.0, -1.0)]) {
      canvas.drawPath(
        Path()
          ..moveTo(point.dx + dx * l, point.dy)
          ..lineTo(point.dx, point.dy)
          ..lineTo(point.dx, point.dy + dy * l),
        corner,
      );
    }
  }

  @override
  bool shouldRepaint(_FramePainter old) => old.frame != frame;
}

/// Rule-of-thirds lines while the photo is being moved.
class _GridPainter extends CustomPainter {
  _GridPainter({required this.frame});
  final Rect frame;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0x66FFFFFF)
      ..strokeWidth = 1;
    for (var i = 1; i < 3; i++) {
      final x = frame.left + frame.width * i / 3;
      final y = frame.top + frame.height * i / 3;
      canvas.drawLine(Offset(x, frame.top), Offset(x, frame.bottom), paint);
      canvas.drawLine(Offset(frame.left, y), Offset(frame.right, y), paint);
    }
  }

  @override
  bool shouldRepaint(_GridPainter old) => old.frame != frame;
}
