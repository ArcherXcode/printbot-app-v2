import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/theme/tokens.dart';
import '../../features/checkout/catalog.dart';
import '../../features/checkout/checkout_state.dart';
import '../../features/checkout/photo.dart';
import '../../features/checkout/rules.dart';
import '../../ui/ui.dart';
import 'checkout/common.dart';
import 'checkout/crop_screen.dart';

/// Photo editor (expoPrintbotApp app/(private)/(checkout)/photo.tsx), opened with `?key=<file key>`: crop to the chosen
/// size's ratio, rotate, flip. Opens on the edits the uploaded photo was made with, and always works from the picked
/// photo, so edits never add up. The preview follows each edit at once; the picture is made (with dart:ui) when saved.
class PhotoScreen extends ConsumerStatefulWidget {
  const PhotoScreen({super.key});

  @override
  ConsumerState<PhotoScreen> createState() => _PhotoScreenState();
}

class _PhotoScreenState extends ConsumerState<PhotoScreen> {
  String _key = '';
  bool _started = false;
  int _rotation = 0;
  bool _flip = false, _cropWanted = true, _rendering = false;
  String? _error;
  (int, int)? _sourceSize;
  String? _sizedSource;

  /// Framed again on the crop screen, not saved yet: the cut, the whole picture and the frame put on it.
  ({String path, String whole, CropResult frame})? _framed;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _key = queryParam(context, 'key') ?? '';
    final saved = ref.read(checkoutProvider).file(_key)?.photo ?? unedited.copyWith(aspect: null);
    _rotation = saved.rotation;
    _flip = saved.flipHorizontal;
    _cropWanted = saved.crop;
  }

  /// Reads the picked photo's size once (for the preview's shape).
  void _measure(String source) {
    if (_sizedSource == source) return;
    _sizedSource = source;
    photoSize(source).then((size) {
      if (mounted && _sizedSource == source) setState(() => _sourceSize = size);
    }).catchError((Object _) {
      if (mounted) setState(() => _error = "Couldn't edit this photo. Try picking it again.");
    });
  }

  /// The crop screen on the whole picture, starting where the frame was: drag and zoom to choose what prints.
  Future<void> _adjust(DraftFile file, PhotoShape aspect, String label) async {
    final whole = _framed?.whole ?? file.wholePath ?? file.originalPath ?? file.localPath;
    final frame = _framed?.frame ?? file.frame;
    try {
      final size = await photoSize(whole);
      if (!mounted) return;
      final result = await CropScreen.open(
        context,
        path: whole,
        size: size,
        aspect: aspect,
        label: label,
        start: frame != null && _rotation == 0 ? refitFrame(frame, size, aspect) : null,
        rotation: (frame?.rotation ?? 0) + _rotation,
      );
      if (result == null || !mounted) return;
      setState(() {
        _rendering = true;
        _error = null;
      });
      final cut = await cropPhoto(whole, result);
      if (!mounted) return;
      setState(() {
        _rendering = false;
        _framed = (path: cut.path, whole: whole, frame: result);
        _sizedSource = cut.path;
        _sourceSize = (cut.width, cut.height);
        // The cut is already turned.
        _rotation = 0;
        _cropWanted = true;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _rendering = false;
          _error = "Couldn't edit this photo. Try picking it again.";
        });
      }
    }
  }

  Future<void> _save(DraftFile file, PhotoRender saved, bool unchanged, PhotoShape? aspect, bool cropToSize) async {
    if (unchanged && file.status != UploadStatus.failed) {
      Navigator.of(context).maybePop();
      return;
    }
    final controller = ref.read(checkoutProvider.notifier);
    final framed = _framed;
    final source = framed?.path ?? file.originalPath ?? file.localPath;
    setState(() {
      _rendering = true;
      _error = null;
    });
    try {
      final (width, height) = _sourceSize!;
      // Nothing to turn or cut (the frame gave it its shape): the picture is used as it is.
      final plain = _rotation == 0 && !_flip && (!cropToSize || centerCropRect(width, height, aspect!.ratioFor(width, height)) == null);
      final result = plain ? null : await renderPhoto(source, PhotoEdits(rotation: _rotation, flipHorizontal: _flip, aspect: cropToSize ? aspect : null));
      if (!mounted) return;
      // Upload the edited picture in place of the previous one.
      controller.stopPhotoCrop(file.key);
      final photo = PhotoRender(rotation: _rotation, flipHorizontal: _flip, crop: _cropWanted, aspect: cropToSize ? aspect?.key : null);
      controller.updateFile(
        file.key,
        (f) => result == null
            ? f.copyWith(originalPath: source, wholePath: framed?.whole, frame: framed?.frame, localPath: source, mimeType: 'image/jpeg', width: _sourceSize?.$1, height: _sourceSize?.$2, photo: photo)
            : f.copyWith(originalPath: source, wholePath: framed?.whole, frame: framed?.frame, localPath: result.path, mimeType: 'image/jpeg', width: result.width, height: result.height, photo: photo),
      );
      unawaited(controller.startUpload(file.key));
      Haptics.success();
      if (mounted) Navigator.of(context).maybePop();
    } catch (_) {
      if (mounted) {
        setState(() {
          _rendering = false;
          _error = "Couldn't edit this photo. Try picking it again.";
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final file = ref.watch(checkoutProvider.select((s) => s.file(_key)));
    final serviceType = ref.watch(checkoutProvider.select((s) => s.serviceType));
    final vendorId = ref.watch(checkoutProvider.select((s) => s.vendor?.id));
    final catalog = vendorId == null ? null : ref.watch(checkoutCatalogProvider(vendorId)).value;

    if (file == null || file.kind != DraftFileKind.image) {
      return PbScreen(title: 'Edit photo', children: [
        EmptyState(icon: LucideIcons.image_off, title: 'Photo not found.', message: 'Go back to your files.', actionLabel: 'Back', onAction: () => Navigator.of(context).maybePop()),
      ]);
    }

    final size = catalog?.photoSizes.where((s) => s.key == file.settings.photoSize).firstOrNull;
    final aspect = isPhotoService(serviceType) ? (catalog == null ? photoAspect(file.settings.photoSize) : aspectOfSize(catalog, file.settings.photoSize)) : null;
    final cropToSize = _cropWanted && aspect != null;
    final aspectKey = aspect?.key;
    final saved = file.photo ?? unedited.copyWith(aspect: null);
    final source = _framed?.path ?? file.originalPath ?? file.localPath;
    _measure(source);

    final unchanged = _framed == null && _rotation == saved.rotation && _flip == saved.flipHorizontal && (cropToSize ? aspectKey : null) == saved.aspect;
    final isUnedited = _framed == null && _rotation == 0 && !_flip && _cropWanted;
    final sizeLabel = size?.label ?? 'photo size';
    final ready = _sourceSize != null;
    final (turnedWidth, turnedHeight) = ready ? rotatedSize(_sourceSize!.$1, _sourceSize!.$2, _rotation) : (0, 0);
    final ratio = aspect?.ratioFor(turnedWidth, turnedHeight);
    final ratioLabel = ratio == null ? '' : '${ratio.$1}:${ratio.$2}';

    return PbScreen(
      titleWidget: NavTitle(title: 'Edit photo', subtitle: aspect != null ? sizeLabel : file.name),
      footer: BottomBar(
        hint: _rendering ? 'Updating the preview…' : (!unchanged ? 'Your edits replace the uploaded photo.' : null),
        children: [
          PbButton(
            label: unchanged ? 'Done' : 'Save photo',
            size: ButtonSize.lg,
            fullWidth: true,
            loading: _rendering,
            onPressed: !ready || _rendering ? null : () => _save(file, saved, unchanged, aspect, cropToSize),
          ),
        ],
      ),
      children: [
        Padding(
          padding: context.gutter,
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: Depth.raised(context),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Container(
                constraints: const BoxConstraints(minHeight: 320),
                padding: const EdgeInsets.all(16),
                alignment: Alignment.center,
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(color: p.surfaceSunken, borderRadius: BorderRadius.circular(context.radii.tile)),
                child: Stack(alignment: Alignment.center, children: [
                  // Until the photo is measured the overlay below is the only child: this gives the Stack a size (it
                  // sits in a scroll view, so it has no height of its own to fill).
                  if (_sourceSize == null) const SizedBox(width: double.infinity, height: 320 - 2 * 16),
                  if (_sourceSize != null)
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 420),
                      child: AnimatedSwitcher(
                        duration: Motion.of(context, const Duration(milliseconds: 220)),
                        switchInCurve: Motion.ease,
                        switchOutCurve: Curves.easeInCubic,
                        transitionBuilder: (child, animation) => FadeTransition(
                          opacity: animation,
                          child: ScaleTransition(scale: Tween<double>(begin: 0.96, end: 1).animate(animation), child: child),
                        ),
                        child: _Preview(
                          key: ValueKey('$_rotation-$_flip-$cropToSize-$aspectKey-$source'),
                          path: source,
                          size: _sourceSize!,
                          rotation: _rotation,
                          flip: _flip,
                          aspect: cropToSize ? aspect : null,
                        ),
                      ),
                    ),
                  if (_rendering || (_sourceSize == null && _error == null))
                    Positioned.fill(
                      child: FadeSlideIn(
                        offset: 0,
                        child: ColoredBox(
                          color: p.overlay,
                          child: Center(
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                              decoration: BoxDecoration(color: p.surface, borderRadius: BorderRadius.circular(999)),
                              child: Row(mainAxisSize: MainAxisSize.min, children: [
                                SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: p.accent)),
                                const SizedBox(width: 8),
                                const PbText('Updating', variant: TextVariant.footnoteStrong),
                              ]),
                            ),
                          ),
                        ),
                      ),
                    ),
                ]),
              ),
              const SizedBox(height: 12),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: AnimatedSize(
                  duration: Motion.of(context, Motion.press),
                  alignment: Alignment.topLeft,
                  child: Wrap(spacing: 6, runSpacing: 6, children: [
                    if (aspect != null)
                      _MetaPill(label: cropToSize ? 'Cropped to $ratioLabel' : 'Full photo', service: true),
                    if (_rotation != 0) _MetaPill(label: 'Rotated $_rotation°'),
                    if (_flip) const _MetaPill(label: 'Flipped'),
                  ]),
                ),
              ),
            ]),
          ),
        ),
        if (_error != null) PbBanner(inset: true, tone: BannerTone.danger, text: _error!),
        if (aspect?.looksSoft(turnedWidth, turnedHeight) ?? false)
          const PbBanner(inset: true, tone: BannerTone.warning, text: softPhotoText),
        if (aspect != null)
          ListSection(
            footer: 'Prints at $ratioLabel. Adjust the photo to choose the part that prints.',
            children: [
              ListRow(
                icon: LucideIcons.move,
                iconTone: TileTone.photos,
                title: 'Adjust photo',
                subtitle: 'Move and zoom inside the frame',
                onPressed: !ready || _rendering ? null : () => _adjust(file, aspect, sizeLabel),
              ),
              ListRow(
                icon: LucideIcons.crop,
                iconTone: TileTone.photos,
                title: 'Crop to $sizeLabel',
                trailing: PbSwitch(semanticLabel: 'Crop to $sizeLabel', value: cropToSize, onChanged: (value) => setState(() => _cropWanted = value)),
              ),
            ],
          ),
        Padding(
          padding: context.gutter,
          child: Container(
            padding: const EdgeInsets.all(8),
            decoration: Depth.raised(context),
            child: Row(children: [
              Expanded(child: _Tool(icon: LucideIcons.rotate_ccw, label: 'Rotate left', onPressed: () => setState(() => _rotation = (_rotation + 270) % 360))),
              const SizedBox(width: 4),
              Expanded(child: _Tool(icon: LucideIcons.rotate_cw, label: 'Rotate right', onPressed: () => setState(() => _rotation = (_rotation + 90) % 360))),
              const SizedBox(width: 4),
              Expanded(child: _Tool(icon: LucideIcons.triangles_centerline_dashed_horizontal, label: 'Flip', active: _flip, onPressed: () => setState(() => _flip = !_flip))),
              const SizedBox(width: 4),
              Expanded(
                child: _Tool(
                  icon: LucideIcons.undo_2,
                  label: 'Reset',
                  onPressed: isUnedited
                      ? null
                      : () => setState(() {
                            _framed = null;
                            _rotation = 0;
                            _flip = false;
                            _cropWanted = true;
                          }),
                ),
              ),
            ]),
          ),
        ),
      ],
    );
  }
}

/// The edited photo as it will be made: rotated, then flipped, then centre-cropped to [aspect].
class _Preview extends StatelessWidget {
  const _Preview({super.key, required this.path, required this.size, required this.rotation, required this.flip, required this.aspect});
  final String path;
  final (int, int) size;
  final int rotation;
  final bool flip;
  final PhotoShape? aspect;

  @override
  Widget build(BuildContext context) {
    final (width, height) = size;
    final (outWidth, outHeight) = rotatedSize(width, height, rotation);
    final crop = aspect != null ? centerCropRect(outWidth, outHeight, aspect!.ratioFor(outWidth, outHeight)) : null;
    final ratio = crop != null ? crop.width / crop.height : outWidth / outHeight;
    final pixels = (MediaQuery.sizeOf(context).width * MediaQuery.devicePixelRatioOf(context)).round();
    return Semantics(
      image: true,
      label: 'Edited photo preview',
      child: AspectRatio(
        aspectRatio: ratio,
        child: ClipRect(
          child: FittedBox(
            fit: crop != null ? BoxFit.cover : BoxFit.contain,
            child: SizedBox(
              width: outWidth.toDouble(),
              height: outHeight.toDouble(),
              child: Transform.flip(
                flipX: flip,
                child: RotatedBox(
                  quarterTurns: normalizeRotation(rotation) ~/ 90,
                  child: Image.file(File(path), width: width.toDouble(), height: height.toDouble(), fit: BoxFit.fill, cacheWidth: pixels, gaplessPlayback: true),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MetaPill extends StatelessWidget {
  const _MetaPill({required this.label, this.service = false});
  final String label;
  final bool service;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final colors = context.service(ServiceKey.photos);
    return FadeSlideIn(
      offset: 4,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(color: service ? colors.bg : p.surfaceSunken, borderRadius: BorderRadius.circular(999)),
        child: AnimatedSwitcher(
          duration: Motion.of(context, Motion.press),
          child: PbText(label, key: ValueKey(label), variant: TextVariant.captionStrong, color: service ? colors.fg : null, tone: TextTone.textSecondary, maxLines: 1),
        ),
      ),
    );
  }
}

class _Tool extends StatelessWidget {
  const _Tool({required this.icon, required this.label, required this.onPressed, this.active = false});
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final duration = Motion.of(context, Motion.press);
    return Pressable(
      semanticLabel: label,
      excludeChildSemantics: true,
      selected: active,
      onPressed: onPressed == null
          ? null
          : () {
              Haptics.select();
              onPressed!();
            },
      builder: (context, pressed) => AnimatedOpacity(
        duration: duration,
        opacity: onPressed == null ? 0.4 : 1,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 100),
          constraints: const BoxConstraints(minHeight: 72),
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 2),
          decoration: BoxDecoration(color: pressed ? p.surfaceSunken : Colors.transparent, borderRadius: BorderRadius.circular(context.radii.tile)),
          child: Column(children: [
            AnimatedContainer(
              duration: duration,
              curve: Motion.ease,
              width: 44,
              height: 44,
              decoration: BoxDecoration(color: active ? p.accent : p.accentSubtle, shape: BoxShape.circle),
              child: Icon(icon, size: 20, color: active ? p.onAccent : p.accentText),
            ),
            const SizedBox(height: 6),
            PbText(label, variant: TextVariant.caption, tone: active ? TextTone.accentText : TextTone.textSecondary, align: TextAlign.center, maxLines: 1),
          ]),
        ),
      ),
    );
  }
}
