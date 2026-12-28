import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../ui/private_screen.dart';
import '../../core/auth/jwt.dart';
import '../../core/auth/session.dart';
import '../../core/sealed/sealed.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/tokens.dart';
import '../../ui/ui.dart';
import 'legal/actions.dart';
import 'legal/api.dart';
import 'legal/devices.dart';
import 'legal/documents.dart';
import 'legal/memory.dart';
import 'widgets/device_gate.dart';
import 'widgets/legal_document_item.dart' show formatDateTimeOf;
import 'widgets/pdf_document_view.dart';
import 'widgets/text_document_preview.dart';

/// Opens a legal document on this device (expoPrintbotApp app/(private)/(more)/sealed/[id].tsx): verifies who saved
/// it, decrypts it, and shows it (written documents natively; PDFs in a WebView on iOS, a note on Android). From here:
/// Edit (written) or Replace PDF, while it can still be changed.
class SealedScreen extends ConsumerWidget {
  const SealedScreen({super.key, required this.fileId});
  final String fileId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ready = ref.watch(deviceOverviewProvider).value?.thisDevice != null;
    if (ready) return _Viewer(fileId: fileId);
    return const PbScreen(
      navBar: NavBarStyle.brand,
      title: 'Legal document',
      brandHeader: _LockedHero(),
      children: [
        DeviceGate(message: 'Legal documents open only on devices that are set up for them. Set this phone up once with your password.'),
      ],
    );
  }
}

/// Hero while the document isn't open (setting up, opening, or it couldn't be opened).
class _LockedHero extends StatelessWidget implements PageHeaderSource {
  const _LockedHero();
  static const _hero = BrandHero(icon: LucideIcons.lock_keyhole, eyebrow: 'End-to-end encrypted', title: 'Legal document');

  @override
  PageHeaderParts pageHeader({bool? back, VoidCallback? onBack}) => _hero.pageHeader(back: back, onBack: onBack);

  @override
  Widget build(BuildContext context) => _hero;
}

String _savedByLine(OpenedDocument opened, String viewerSide) {
  final saved = opened.savedBy;
  final when = formatDateTimeOf(opened.file.editedAt ?? opened.file.createdAt);
  if (saved == null) return when != null ? 'Saved $when' : '';
  final who = saved.side == viewerSide
      ? (saved.thisDevice ? 'you on this phone' : 'you on ${saved.deviceLabel}')
      : (saved.side == 'shop' ? 'the shop (${saved.deviceLabel})' : 'the customer (${saved.deviceLabel})');
  return 'Saved by $who${when != null ? ' · $when' : ''}${saved.newDevice ? '. This phone has not seen that device before.' : ''}';
}

class _Viewer extends ConsumerStatefulWidget {
  const _Viewer({required this.fileId});
  final String fileId;

  @override
  ConsumerState<_Viewer> createState() => _ViewerState();
}

class _ViewerState extends ConsumerState<_Viewer> {
  OpenedDocument? _opened;
  LegalDocError? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (widget.fileId.isEmpty) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await ref.read(legalDocsProvider).openLegalDocument(widget.fileId);
      if (!mounted) return;
      ref.read(legalDocNamesProvider.notifier).remember(widget.fileId, documentDisplayName(result.document));
      setState(() => _opened = result);
    } catch (cause) {
      if (!mounted) return;
      setState(() {
        _opened = null;
        _error = ref.read(legalDocsProvider).mapError(cause);
      });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => PrivateScreen(child: _content(context));

  Widget _content(BuildContext context) {
    final p = context.pb;
    final side = ref.watch(sessionProvider.select((s) => s.role)) == Role.vendor ? 'shop' : 'customer';
    final meta = ref.watch(legalFileProvider(widget.fileId));
    final replacingId = ref.watch(legalReplacingProvider);
    final opened = _opened;

    // Saved again (here, in the editor, or a replaced PDF): show the new version.
    ref.listen(legalFileProvider(widget.fileId), (previous, next) {
      final latest = next.value?.version;
      final current = _opened;
      if (current != null && latest != null && latest > current.version && !_loading) _load();
    });

    if (_loading && opened == null) {
      return const PbScreen(
        navBar: NavBarStyle.brand,
        title: 'Legal document',
        brandHeader: _LockedHero(),
        children: [
          SkeletonRows(count: 4),
          PbText('Opening securely…', variant: TextVariant.subhead, tone: TextTone.textSecondary, align: TextAlign.center),
        ],
      );
    }

    if (_error != null || opened == null) {
      final code = _error?.code;
      final notFound = code == LegalDocErrorCode.notFound;
      return PbScreen(
        navBar: NavBarStyle.brand,
        title: 'Legal document',
        onRefresh: _load,
        brandHeader: const _LockedHero(),
        children: [
          EmptyState(
            card: true,
            icon: code == LegalDocErrorCode.badSignature ? LucideIcons.shield_exclamation_point : LucideIcons.lock_keyhole,
            tone: code == LegalDocErrorCode.badSignature ? TileTone.danger : TileTone.warning,
            title: switch (code) {
              LegalDocErrorCode.noKey => "This phone can't open this version yet",
              LegalDocErrorCode.badSignature => "This document couldn't be verified and wasn't opened",
              LegalDocErrorCode.notFound => 'This document is gone',
              _ => "Couldn't open this document",
            },
            message: _error?.message ?? 'Please try again.',
            actionLabel: notFound ? null : 'Try again',
            onAction: notFound ? null : _load,
          ),
        ],
      );
    }

    final file = meta.value ?? opened.file;
    final document = opened.document;
    final title = documentDisplayName(document);
    final canEdit = file.canEdit;
    final otherSide = side == 'customer' ? (file.vendorName ?? 'the shop') : 'the customer';
    final isPdf = document is PdfDocument;
    final pages = '${opened.pageCount} ${opened.pageCount == 1 ? 'page' : 'pages'}';
    final paid = file.paidPages;

    final hero = BrandHero(
      icon: isPdf ? LucideIcons.file_text : LucideIcons.file_pen,
      eyebrow: 'Legal document',
      title: title,
      subtitle: '${document is TextDocument ? 'Written document · ${document.paper.wire}' : 'PDF'} · $pages',
      children: const [
        BrandChipRow(children: [BrandChip(icon: LucideIcons.shield_check, label: 'Signature checked')]),
      ],
    );

    return PbScreen(
      navBar: NavBarStyle.brand,
      title: title,
      onRefresh: _load,
      brandHeader: hero,
      children: [
        PbCard(
          child: CardColumn(children: [
            PbText(_savedByLine(opened, side), variant: TextVariant.subheadStrong),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Padding(padding: const EdgeInsets.only(top: 2), child: Icon(LucideIcons.lock_keyhole, size: 14, color: p.textTertiary)),
              const SizedBox(width: 6),
              Expanded(child: PbText('End-to-end encrypted: only you and $otherSide can open it. Deleted after 24 hours.', variant: TextVariant.footnote, tone: TextTone.textTertiary)),
            ]),
            if (canEdit)
              PbButton(
                label: isPdf ? 'Replace PDF' : 'Edit',
                icon: isPdf ? LucideIcons.replace : LucideIcons.file_pen,
                variant: ButtonVariant.tinted,
                loading: replacingId == widget.fileId,
                fullWidth: true,
                onPressed: () => LegalDocActions.edit(context, widget.fileId, document.kind),
              ),
          ]),
        ),
        if (!canEdit && file.orderId != null && file.lockReason != null) PbBanner(inset: true, tone: BannerTone.info, icon: LucideIcons.shield_check, text: file.lockReason!),
        if (side == 'shop')
          const PbBanner(
            inset: true,
            tone: BannerTone.info,
            icon: LucideIcons.monitor_smartphone,
            title: 'Printing',
            text: 'Print it from the PrintBot web app on the shop computer: open this order there, then Print.',
          ),
        if (paid != null && canEdit)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: PbText('Paid for $paid ${paid == 1 ? 'page' : 'pages'}: edits must fit in ${paid == 1 ? 'it' : 'them'}.', variant: TextVariant.footnote, tone: TextTone.textTertiary),
          ),
        switch (document) {
          TextDocument() => TextDocumentPreview(document: document, pageCount: opened.pageCount),
          PdfDocument() => PdfDocumentView(bytes: document.bytes, pageCount: opened.pageCount),
        },
      ],
    );
  }
}
