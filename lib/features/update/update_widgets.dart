import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/format.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/tokens.dart';
import '../../ui/ui.dart';
import 'app_update.dart';

/// Settings → App: the version, and the update when there is one. Checks when Settings opens.
class AppVersionSection extends ConsumerStatefulWidget {
  const AppVersionSection({super.key});

  @override
  ConsumerState<AppVersionSection> createState() => _AppVersionSectionState();
}

class _AppVersionSectionState extends ConsumerState<AppVersionSection> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    final updates = ref.read(appUpdateProvider.notifier);
    _lifecycle = AppLifecycleListener(onResume: () => unawaited(updates.resumed()));
    unawaited(Future.microtask(updates.check));
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  void _open() {
    final phase = ref.read(appUpdateProvider).phase;
    if (phase == UpdatePhase.current || phase == UpdatePhase.failed || phase == UpdatePhase.idle) unawaited(ref.read(appUpdateProvider.notifier).check(force: true));
    showUpdateSheet(context);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(appUpdateProvider);
    final update = state.update;
    final supported = state.phase != UpdatePhase.unsupported;
    return ListSection(header: 'App', headerIcon: LucideIcons.smartphone, children: [
      ListRow(
        icon: LucideIcons.smartphone,
        iconTone: update != null ? TileTone.brand : TileTone.neutral,
        title: 'App version',
        subtitle: update != null ? 'PrintBot ${update.version} is ready to install' : (supported ? 'Tap to check for updates' : null),
        value: appVersion,
        chevron: supported,
        onPressed: supported ? _open : null,
      ),
    ]);
  }
}

/// The update, over whatever is showing (Settings → App version, and a tap on the "Update available" notification).
Future<void> showUpdateSheet(BuildContext context) => showPbSheet<void>(context, title: 'App update', cancelLabel: 'Close', builder: (_) => const UpdateBody());

String _megabytes(int bytes) => '${(bytes / (1024 * 1024)).round()} MB';

class UpdateBody extends ConsumerWidget {
  const UpdateBody({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(appUpdateProvider);
    final updates = ref.read(appUpdateProvider.notifier);
    final update = state.update;
    Widget head(IconData icon, TileTone tone, String title, String text) => Semantics(
          liveRegion: true,
          container: true,
          child: Row(children: [
            IconTile(icon, tone: tone, size: 44, iconSize: 22),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                PbText(title, variant: TextVariant.headline),
                const SizedBox(height: 2),
                PbText(text, variant: TextVariant.subhead, tone: TextTone.textSecondary),
              ]),
            ),
          ]),
        );
    Widget button(String label, VoidCallback onPressed, {ButtonVariant variant = ButtonVariant.primary}) =>
        PbButton(label: label, size: ButtonSize.lg, fullWidth: true, variant: variant, onPressed: onPressed);

    final ready = update == null ? null : head(LucideIcons.download, TileTone.brand, 'PrintBot ${update.version}', 'You have $appVersion · ${_megabytes(state.file!.size)} download');
    final children = switch (state.phase) {
      UpdatePhase.idle || UpdatePhase.checking => [head(LucideIcons.refresh_cw, TileTone.neutral, 'Checking for updates…', 'You have PrintBot $appVersion.')],
      UpdatePhase.unsupported || UpdatePhase.current => [
          head(LucideIcons.circle_check, TileTone.success, 'PrintBot is up to date', 'You have the newest version, $appVersion.'),
          button('Check again', () => unawaited(updates.check(force: true)), variant: ButtonVariant.secondary),
        ],
      UpdatePhase.failed => [
          ?ready,
          PbBanner(tone: BannerTone.danger, text: state.error ?? 'Something went wrong. Try again.'),
          button('Try again', () => unawaited(update == null ? updates.check(force: true) : updates.install())),
        ],
      UpdatePhase.available || UpdatePhase.installing => [
          ?ready,
          if (update!.notes.isNotEmpty)
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
              const PbText("What's new", variant: TextVariant.subheadStrong),
              for (final note in update.notes) PbText('•  $note', variant: TextVariant.subhead, tone: TextTone.textSecondary),
            ], 6)),
          button('Update now', () => unawaited(updates.install())),
          const PbText('You stay signed in. Android asks you to confirm.', variant: TextVariant.footnote, tone: TextTone.textTertiary, align: TextAlign.center),
        ],
      UpdatePhase.downloading => [
          ?ready,
          Semantics(
            label: 'Downloading, ${(state.progress * 100).round()} percent',
            excludeSemantics: true,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: LinearProgressIndicator(value: state.progress, minHeight: 6, color: context.pb.accent, backgroundColor: context.pb.surfaceSunken),
              ),
              const SizedBox(height: 8),
              PbText('Downloading… ${(state.progress * 100).round()}%', variant: TextVariant.footnote, tone: TextTone.textSecondary, tabular: true),
            ]),
          ),
          button('Cancel', updates.cancelDownload, variant: ButtonVariant.secondary),
        ],
      UpdatePhase.permission => [
          ?ready,
          const PbBanner(tone: BannerTone.info, title: 'One switch first', text: 'Android needs your OK once: turn on “Allow from this source” for PrintBot, then come back here.'),
          button('Open the setting', () => unawaited(updates.openPermission())),
        ],
    };
    return Padding(
      padding: context.gutter,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced(children, 16)),
    );
  }
}
