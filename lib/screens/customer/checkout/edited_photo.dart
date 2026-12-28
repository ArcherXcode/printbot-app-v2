import 'dart:io';

import 'package:flutter/material.dart';

import '../../../features/checkout/photo_shape.dart';

/// A photo as it will print: turned, cut to [shape] around the customer's frame, then mirrored, as the server does it.
/// Drawn from the whole picture, so another size shows at once. Give it the cut's shape ([ratio]), or clip it.
class EditedPhoto extends StatelessWidget {
  const EditedPhoto({super.key, required this.path, required this.size, required this.edit, required this.shape, required this.width, this.fit = BoxFit.fill, this.error});
  final String path;

  /// The picture's size in pixels.
  final (int, int) size;
  final PhotoEdit edit;
  final PhotoShape? shape;

  /// Roughly how wide it's shown, for the size it's decoded at.
  final double width;
  final BoxFit fit;
  final WidgetBuilder? error;

  static double ratio((int, int) size, PhotoEdit edit, PhotoShape? shape) {
    final cut = edit.cutFor(size, shape);
    return cut.width / cut.height;
  }

  @override
  Widget build(BuildContext context) {
    final cut = edit.cutFor(size, shape);
    final (turnedWidth, turnedHeight) = rotatedSize(size.$1, size.$2, edit.rotation);
    final scale = width * MediaQuery.devicePixelRatioOf(context) / cut.width;
    return FittedBox(
      fit: fit,
      clipBehavior: Clip.hardEdge,
      child: Transform.flip(
        flipX: edit.flip,
        child: SizedBox(
          width: cut.width.toDouble(),
          height: cut.height.toDouble(),
          child: Stack(clipBehavior: Clip.hardEdge, children: [
            Positioned(
              left: -cut.left.toDouble(),
              top: -cut.top.toDouble(),
              width: turnedWidth.toDouble(),
              height: turnedHeight.toDouble(),
              child: RotatedBox(
                quarterTurns: edit.rotation ~/ 90,
                child: Image.file(
                  File(path),
                  fit: BoxFit.fill,
                  cacheWidth: (size.$1 * scale).ceil().clamp(1, size.$1),
                  gaplessPlayback: true,
                  frameBuilder: (context, child, frame, sync) =>
                      sync ? child : AnimatedOpacity(opacity: frame == null ? 0 : 1, duration: const Duration(milliseconds: 150), child: child),
                  errorBuilder: (context, _, _) => error?.call(context) ?? const SizedBox.shrink(),
                ),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}
