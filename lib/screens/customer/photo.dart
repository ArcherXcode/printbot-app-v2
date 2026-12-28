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
import 'checkout/edited_photo.dart';

/// Photo editor (expoPrintbotApp app/(private)/(checkout)/photo.tsx), opened with `?key=<file key>`: choose what prints at
/// the chosen size, rotate, flip. The preview follows each edit at once. Saving only changes the order's setting
/// ([PhotoEdit]): the photo itself was uploaded whole and isn't uploaded again.
class PhotoScreen extends ConsumerStatefulWidget {
  const PhotoScreen({super.key});

  @override
  ConsumerState<PhotoScreen> createState() => _PhotoScreenState();
}

class _PhotoScreenState extends ConsumerState<PhotoScreen> {
  String _key = '';
  bool _started = false;
  PhotoEdit _edit = const PhotoEdit();
  String? _error;

  /// The picture's size, read here for a draft that doesn't have it.
  (int, int)? _measured;
  String? _measuring;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _key = queryParam(context, 'key') ?? '';
    _edit = ref.read(checkoutProvider).file(_key)?.edit ?? const PhotoEdit();
  }

  void _measure(DraftFile file) {
    if (file.pixels != null || _measuring == file.localPath) return;
    _measuring = file.localPath;
    photoSize(file.localPath).then((size) {
      if (!mounted) return;
      ref.read(checkoutProvider.notifier).updateFile(_key, (f) => f.copyWith(width: size.$1, height: size.$2));
      setState(() => _measured = size);
    }).catchError((Object _) {
      if (mounted) setState(() => _error = "Couldn't open this photo. Remove it and add it again.");
    });
  }

  /// The crop screen on the whole picture, starting where the frame was: drag and zoom to choose what prints.
  Future<void> _adjust(DraftFile file, (int, int) size, PhotoShape aspect, String label) async {
    final frame = _edit.frame;
    final result = await CropScreen.open(
      context,
      path: file.localPath,
      size: size,
      aspect: aspect,
      label: label,
      start: frame == null ? null : refitFrame(frame, size, aspect),
      rotation: _edit.rotation,
    );
    if (result == null || !mounted) return;
    setState(() => _edit = PhotoEdit(rotation: result.rotation, flip: _edit.flip, frame: result));
  }

  void _save(bool unchanged) {
    if (!unchanged) {
      ref.read(checkoutProvider.notifier).updateFile(_key, (f) => f.copyWith(edit: _edit));
      Haptics.success();
    }
    Navigator.of(context).maybePop();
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
    _measure(file);
    final pixels = file.pixels ?? _measured;
    final unchanged = _edit == file.edit;
    final sizeLabel = size?.label ?? 'photo size';
    final cut = pixels == null ? null : _edit.cutFor(pixels, aspect);
    final ratio = cut == null ? null : aspect?.ratioFor(cut.width, cut.height);
    final ratioLabel = ratio == null ? '' : '${ratio.$1}:${ratio.$2}';

    return PbScreen(
      titleWidget: NavTitle(title: 'Edit photo', subtitle: aspect != null ? sizeLabel : file.name),
      footer: BottomBar(
        children: [
          PbButton(
            label: unchanged ? 'Done' : 'Save photo',
            size: ButtonSize.lg,
            fullWidth: true,
            onPressed: pixels == null ? null : () => _save(unchanged),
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
                  if (pixels == null) const SizedBox(width: double.infinity, height: 320 - 2 * 16),
                  if (pixels != null)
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
                        child: AspectRatio(
                          key: ValueKey('${_edit.toJson()}-${aspect?.key}'),
                          aspectRatio: EditedPhoto.ratio(pixels, _edit, aspect),
                          child: Semantics(
                            image: true,
                            label: 'Edited photo preview',
                            child: EditedPhoto(path: file.localPath, size: pixels, edit: _edit, shape: aspect, width: MediaQuery.sizeOf(context).width),
                          ),
                        ),
                      ),
                    ),
                  if (pixels == null && _error == null)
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
                    if (ratio != null)
                      _MetaPill(label: 'Cropped to $ratioLabel', service: true),
                    if (_edit.rotation != 0) _MetaPill(label: 'Rotated ${_edit.rotation}°'),
                    if (_edit.flip) const _MetaPill(label: 'Flipped'),
                  ]),
                ),
              ),
            ]),
          ),
        ),
        if (_error != null) PbBanner(inset: true, tone: BannerTone.danger, text: _error!),
        if (cut != null && (aspect?.looksSoft(cut.width, cut.height) ?? false))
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
                onPressed: pixels == null ? null : () => _adjust(file, pixels, aspect, sizeLabel),
              ),
            ],
          ),
        Padding(
          padding: context.gutter,
          child: Container(
            padding: const EdgeInsets.all(8),
            decoration: Depth.raised(context),
            child: Row(children: [
              Expanded(child: _Tool(icon: LucideIcons.rotate_ccw, label: 'Rotate left', onPressed: pixels == null ? null : () => setState(() => _edit = _edit.turn(clockwise: false, size: pixels)))),
              const SizedBox(width: 4),
              Expanded(child: _Tool(icon: LucideIcons.rotate_cw, label: 'Rotate right', onPressed: pixels == null ? null : () => setState(() => _edit = _edit.turn(clockwise: true, size: pixels)))),
              const SizedBox(width: 4),
              Expanded(child: _Tool(icon: LucideIcons.triangles_centerline_dashed_horizontal, label: 'Flip', active: _edit.flip, onPressed: () => setState(() => _edit = PhotoEdit(rotation: _edit.rotation, flip: !_edit.flip, frame: _edit.frame)))),
              const SizedBox(width: 4),
              Expanded(
                child: _Tool(
                  icon: LucideIcons.undo_2,
                  label: 'Reset',
                  onPressed: _edit.isNone ? null : () => setState(() => _edit = const PhotoEdit()),
                ),
              ),
            ]),
          ),
        ),
      ],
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
