import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../features/checkout/checkout_state.dart';
import '../../../features/checkout/rules.dart';
import '../../../ui/ui.dart';
import 'extras.dart';

const _thumb = 52.0;

/// One added file as its own card (expoPrintbotApp components/checkout/FileCard.tsx): thumbnail (photo) or type tile
/// (PDF / DOC in the service colour), name, pages and size, a remove button, and the upload state — a progress bar while
/// uploading, a danger ring with Retry when it failed, a green tick when it's ready. The state changes cross-fade.
class FileCard extends StatelessWidget {
  const FileCard({super.key, required this.file, required this.serviceType, required this.problem, required this.onRetry, required this.onRemove, required this.onEditPhoto});
  final DraftFile file;
  final String? serviceType;

  /// Validation problem once uploaded (e.g. a page range that no longer fits).
  final String? problem;
  final VoidCallback onRetry, onRemove, onEditPhoto;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final pages = file.uploaded?.pageCount;
    final isPdf = file.mimeType == 'application/pdf';
    final uploading = file.status == UploadStatus.uploading;
    // A legal document (`sealed`) has no file on the phone to upload again.
    final failed = file.status == UploadStatus.failed && file.sealed == null;
    final percent = (file.progress * 100).round();
    final size = formatBytes(file.uploaded?.size ?? file.size);
    final facts = [file.kind == DraftFileKind.document ? (pages == null ? null : (pages == 1 ? '1 page' : '$pages pages')) : 'Photo', size.isEmpty ? null : size].whereType<String>().join(' · ');
    final status = uploading ? 'Uploading, $percent%' : (failed ? file.error ?? 'Upload failed' : problem ?? 'Uploaded');
    final wrong = failed || problem != null;

    final Widget state;
    if (uploading) {
      state = Padding(
        key: const ValueKey('uploading'),
        padding: const EdgeInsets.only(right: 8),
        child: Semantics(
          liveRegion: true,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Semantics(
              value: '$percent%',
              child: ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: Container(
                  height: 6,
                  color: p.surfaceSunken,
                  alignment: Alignment.centerLeft,
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(end: (percent < 4 ? 4 : percent) / 100),
                    duration: Motion.of(context, const Duration(milliseconds: 200)),
                    curve: Motion.ease,
                    builder: (context, value, _) => FractionallySizedBox(
                      widthFactor: value,
                      child: Container(height: 6, decoration: BoxDecoration(color: p.accent, borderRadius: BorderRadius.circular(3))),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 6),
            PbText('Uploading · $percent%', variant: TextVariant.footnote, tone: TextTone.textSecondary, tabular: true),
          ]),
        ),
      );
    } else if (wrong) {
      state = Row(key: ValueKey('wrong:${failed ? file.error : problem}'), crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.only(top: 2), child: Icon(LucideIcons.circle_exclamation_point, size: 14, color: p.dangerText)),
        const SizedBox(width: 5),
        Flexible(
          child: Semantics(liveRegion: true, child: PbText(failed ? file.error ?? 'Upload failed' : problem!, variant: TextVariant.footnote, tone: TextTone.dangerText)),
        ),
      ]);
    } else {
      state = Row(key: const ValueKey('ok'), crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: Motion.reduced(context) ? 1 : 0.4, end: 1),
            duration: Motion.of(context, const Duration(milliseconds: 220)),
            curve: Motion.ease,
            builder: (context, scale, child) => Transform.scale(scale: scale, child: child),
            child: Icon(LucideIcons.circle_check, size: 14, color: p.successText),
          ),
        ),
        const SizedBox(width: 5),
        Flexible(child: PbText(facts.isEmpty ? 'Uploaded' : facts, variant: TextVariant.footnote, tone: TextTone.textSecondary, tabular: true)),
      ]);
    }

    final showActions = failed || (file.isImage && !uploading);
    // A file that stops uploading shakes once (with the error haptic), so the failure is noticed.
    return Padding(
      padding: context.gutter,
      child: Shake(
        trigger: wrong ? '${file.status.name}:${file.error}:$problem' : null,
        child: AnimatedContainer(
        duration: Motion.of(context, Motion.press),
        padding: const EdgeInsets.fromLTRB(12, 12, 4, 12),
        decoration: BoxDecoration(
          color: p.surface,
          borderRadius: BorderRadius.circular(context.radii.card),
          boxShadow: Depth.raisedShadow(context),
          border: wrong ? Border.all(color: p.danger, width: 1.5) : (context.isDark ? Border.all(color: p.border, width: 1.5) : Border.all(color: Colors.transparent, width: 1.5)),
        ),
        child: SurfaceScope(
          level: SurfaceLevel.surface,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              FileThumb(file: file, serviceType: serviceType, size: _thumb, tag: file.kind == DraftFileKind.document ? (isPdf ? 'PDF' : 'DOC') : null),
              const SizedBox(width: 12),
              Expanded(
                child: Semantics(
                  container: true,
                  label: [file.name, facts, status].where((s) => s.isNotEmpty).join(', '),
                  excludeSemantics: true,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      PbText(file.name, variant: TextVariant.bodyStrong, maxLines: 2),
                      const SizedBox(height: 4),
                      AnimatedSwitcher(
                        duration: Motion.of(context, const Duration(milliseconds: 200)),
                        switchInCurve: Motion.ease,
                        layoutBuilder: (current, previous) => Stack(alignment: Alignment.centerLeft, children: [...previous, ?current]),
                        child: state,
                      ),
                    ]),
                  ),
                ),
              ),
              Transform.translate(
                offset: const Offset(0, -4),
                child: Align(alignment: Alignment.topCenter, heightFactor: 1, child: PbIconButton(icon: LucideIcons.x, label: 'Remove ${file.name}', size: 20, onPressed: onRemove)),
              ),
            ]),
            AnimatedSize(
              duration: Motion.of(context, const Duration(milliseconds: 200)),
              curve: Motion.ease,
              alignment: Alignment.topCenter,
              child: showActions
                  ? Padding(
                      padding: const EdgeInsets.only(left: _thumb + 12, right: 12, top: 10),
                      child: Wrap(spacing: 8, runSpacing: 8, children: [
                        if (failed) PbButton(label: 'Retry upload', icon: LucideIcons.rotate_ccw, variant: ButtonVariant.tinted, size: ButtonSize.sm, onPressed: onRetry),
                        if (file.isImage && !uploading) PbButton(label: 'Crop and rotate', icon: LucideIcons.crop, variant: ButtonVariant.secondary, size: ButtonSize.sm, onPressed: onEditPhoto),
                      ]),
                    )
                  : const SizedBox(width: double.infinity),
            ),
          ]),
        ),
        ),
      ),
    );
  }
}
