import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/session.dart';
import '../../core/config.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/tokens.dart';
import '../../features/checkout/checkout_state.dart';
import '../../data/page_selection.dart';
import '../../ui/ui.dart';
import 'checkout/common.dart';
import 'checkout/extras.dart';
import 'checkout/pdf_thumbnail_grid.dart';

/// Choose pages with real page previews (expoPrintbotApp app/(private)/(checkout)/pages.tsx, pdf.js thumbnails), opened
/// from the Options step with `?key=<file key>`. Without previews the page numbers are a tappable grid.
class PagesScreen extends ConsumerStatefulWidget {
  const PagesScreen({super.key});

  @override
  ConsumerState<PagesScreen> createState() => _PagesScreenState();
}

class _PagesScreenState extends ConsumerState<PagesScreen> {
  final _thumbnails = GlobalKey<PdfThumbnailGridState>();
  String _key = '';
  bool _started = false;
  List<int> _selected = const [];
  bool _thumbsFailed = false;

  /// What's typed isn't a valid range; the selection is still the one before it.
  bool _typedWrong = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _key = queryParam(context, 'key') ?? '';
    final file = ref.read(checkoutProvider).file(_key);
    final count = file?.uploaded?.pageCount ?? 0;
    final parsed = parsePageSelection(file?.settings.pageSelection, count < 1 ? 1 : count);
    _selected = parsed is PagesOk ? parsed.pages : const [];
  }

  String _selection(int pageCount) =>
      _selected.isEmpty ? '' : (_selected.length == pageCount ? 'all' : formatPageSelection(_selected, pageCount));

  void _fromSelector(String next, int pageCount) {
    final parsed = parsePageSelection(next, pageCount < 1 ? 1 : pageCount);
    setState(() => _typedWrong = parsed is PagesError);
    if (parsed is! PagesOk) return;
    setState(() => _selected = parsed.pages);
    _thumbnails.currentState?.setSelection(parsed.pages);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final file = ref.watch(checkoutProvider.select((s) => s.file(_key)));
    final serviceType = ref.watch(checkoutProvider.select((s) => s.serviceType));
    final token = ref.watch(sessionProvider.select((s) => s.accessToken));
    if (file == null || file.uploaded == null || file.kind != DraftFileKind.document) {
      return PbScreen(title: 'Choose pages', children: [
        EmptyState(icon: LucideIcons.file_x, title: 'File not found.', message: 'Go back to your files.', actionLabel: 'Back', onAction: () => Navigator.of(context).maybePop()),
      ]);
    }

    final pageCount = file.uploaded!.pageCount;
    final isPdf = file.uploaded!.fileType == 'pdf';
    final selection = _selection(pageCount);
    final valid = _selected.isNotEmpty && !_typedWrong;
    final showThumbs = isPdf && !_thumbsFailed && token != null;

    final card = PbCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
        Row(children: [
          FileThumb(file: file, serviceType: serviceType, size: 44, tag: isPdf ? 'PDF' : 'DOC'),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              MiddleText(file.name, variant: TextVariant.headline),
              const SizedBox(height: 2),
              PbText('$pageCount ${pageCount == 1 ? 'page' : 'pages'}', variant: TextVariant.footnote, tone: TextTone.textSecondary, tabular: true),
            ]),
          ),
          const SizedBox(width: 12),
          AnimatedContainer(
            duration: Motion.of(context, Motion.press),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(color: valid ? p.accentSubtle : p.dangerSubtle, borderRadius: BorderRadius.circular(999)),
            child: AnimatedSwitcher(
              duration: Motion.of(context, Motion.press),
              child: PbText('${_selected.length} of $pageCount', key: ValueKey('${_selected.length}-$valid'), variant: TextVariant.captionStrong, tone: valid ? TextTone.accentText : TextTone.dangerText, tabular: true),
            ),
          ),
        ]),
        PageSelector(key: ValueKey(showThumbs ? 'thumbs' : 'grid'), pageCount: pageCount, value: selection, onChange: (next) => _fromSelector(next, pageCount), showGrid: !showThumbs),
        if (_thumbsFailed && isPdf) const PbBanner(tone: BannerTone.info, text: "Page previews aren't available right now — tap the page numbers instead."),
        if (showThumbs) const PbText('Tap a page to include or skip it.', variant: TextVariant.footnote, tone: TextTone.textSecondary),
      ], 12)),
    );

    final footer = BottomBar(
      hint: valid ? describePageSelection(selection, pageCount) : (_typedWrong ? 'Check the pages you typed' : 'Choose at least one page'),
      children: [
        PbButton(
          label: 'Use these pages',
          size: ButtonSize.lg,
          fullWidth: true,
          onPressed: valid
              ? () {
                  ref.read(checkoutProvider.notifier).updateSettings(file.key, PrintSettings(pageSelection: selection));
                  Navigator.of(context).maybePop();
                }
              : null,
        ),
      ],
    );

    if (!showThumbs) return PbScreen(title: 'Choose pages', footer: footer, children: [card]);
    // Without the scroll view the card sits above the grid with its own spacing.
    return PbScreen(
      title: 'Choose pages',
      scroll: false,
      gap: 4,
      footer: footer,
      children: [
        Padding(padding: const EdgeInsets.only(top: 12), child: card),
        Expanded(
          child: FadeSlideIn(
            child: PdfThumbnailGrid(
              key: _thumbnails,
              previewUrl: AppConfig.resolveApiUrl(file.uploaded!.previewUrl),
              accessToken: token,
              selected: _selected,
              onSelectionChange: (pages) => setState(() {
                _typedWrong = false;
                _selected = [...pages]..sort();
              }),
              onError: (message) {
                if (mounted) setState(() => _thumbsFailed = true);
              },
            ),
          ),
        ),
      ],
    );
  }
}
