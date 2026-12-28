import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/sealed/sealed.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/tokens.dart';
import '../../features/checkout/catalog.dart';
import '../../features/checkout/checkout_state.dart';
import '../../features/checkout/rules.dart';
import '../../ui/ui.dart';
import '../secure/legal/actions.dart';
import '../secure/legal/checkout.dart';
import '../secure/legal/documents.dart';
import '../secure/legal/memory.dart';
import '../secure/legal/pdf.dart';
import '../secure/widgets/device_gate.dart';
import 'checkout/checkout_header.dart';
import 'checkout/receipt.dart' show EncryptedBanner;

/// Step 2 for Legal documents (expoPrintbotApp app/(private)/(checkout)/your-document.tsx): write the document in the
/// app or upload a PDF. It's encrypted on this phone for the customer's and the shop's devices before it's saved, so
/// this phone must be set up first (inline).
class YourDocumentScreen extends ConsumerStatefulWidget {
  const YourDocumentScreen({super.key});

  @override
  ConsumerState<YourDocumentScreen> createState() => _YourDocumentScreenState();
}

class _YourDocumentScreenState extends ConsumerState<YourDocumentScreen> {
  String? _busy;
  String? _error;

  PrintSettings _settingsFor(String vendorId, {String? paper}) {
    final catalog = ref.read(checkoutCatalogProvider(vendorId)).value;
    final service = findService(catalog, 'LEGAL_DOCUMENTS');
    final defaults = catalog != null && service != null ? defaultSettings(catalog, service, DraftFileKind.document) : fallbackLegalSettings;
    return paper != null ? defaults.copyWith(pageSize: paper) : defaults;
  }

  Future<void> _write(DraftVendor vendor, bool ready, SealedKind kind) async {
    if (ready) {
      final pdf = kind == SealedKind.pdf;
      final ok = await confirmAction(
        context,
        title: pdf ? 'Write a document instead?' : 'Start a new document?',
        message: 'When you save the new one, ${pdf ? 'your uploaded PDF' : 'the document you saved'} is deleted.',
        confirmLabel: pdf ? 'Write instead' : 'Start new',
      );
      if (!ok || !mounted) return;
    }
    context.push(Uri(path: '/document-editor', queryParameters: {'vendorId': vendor.id, 'vendorName': vendor.name}).toString());
  }

  Future<void> _upload(DraftVendor vendor, bool ready, String? fileId, SealedKind kind) async {
    setState(() => _error = null);
    if (ready && fileId != null && kind == SealedKind.pdf) {
      await LegalDocActions.edit(context, fileId, SealedKind.pdf);
      return;
    }
    if (ready && kind == SealedKind.text) {
      final ok = await confirmAction(
        context,
        title: 'Upload a PDF instead?',
        message: 'When the PDF is saved, the document you wrote is deleted.',
        confirmLabel: 'Upload instead',
      );
      if (!ok || !mounted) return;
    }
    PickedPdf? picked;
    try {
      picked = await pickLegalPdf();
    } catch (cause) {
      if (mounted) await notify(context, "Couldn't use that file", cause is PdfPickError ? cause.message : 'Please try again.');
      return;
    }
    if (picked == null || !mounted) return;
    setState(() => _busy = 'Encrypting and saving your PDF…');
    // Read now: the screen may be closed before the document is saved.
    final settings = _settingsFor(vendor.id);
    final container = ProviderScope.containerOf(context, listen: false);
    try {
      final saved = await container
          .read(legalDocsProvider)
          .saveNewDocument(
            vendorId: vendor.id,
            document: PdfDocument(name: picked.name, bytes: picked.bytes),
            pageCount: picked.pageCount,
          );
      container.read(legalDocNamesProvider.notifier).remember(saved.fileId, picked.name);
      container.read(legalCheckoutProvider).attach(saved, settings, vendorId: vendor.id);
      Haptics.success();
    } catch (cause) {
      Haptics.error();
      if (mounted) setState(() => _error = container.read(legalDocsProvider).mapError(cause).message);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _remove(DraftFile draft) async {
    final ok = await confirmAction(
      context,
      title: 'Delete this document?',
      message: "It's deleted from PrintBot now. You can write or upload another.",
      confirmLabel: 'Delete',
      destructive: true,
    );
    if (!ok || !mounted) return;
    await ref.read(legalCheckoutProvider).discard(draft);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final checkout = ref.watch(checkoutProvider);
    final vendor = checkout.vendor;
    final serviceType = checkout.serviceType;
    if (vendor == null || serviceType != 'LEGAL_DOCUMENTS') {
      return PbScreen(
        title: 'Your legal document',
        children: [
          EmptyState(
            icon: LucideIcons.store,
            title: 'No order in progress.',
            message: 'Pick a print shop to start an order.',
            actionLabel: 'Find a shop',
            onAction: () => context.go('/home'),
          ),
        ],
      );
    }

    final catalogQuery = ref.watch(checkoutCatalogProvider(vendor.id));
    final sealedRefs = ref.watch(legalDraftProvider);
    final draft = legalDraftFile(checkout.files);
    final names = ref.watch(legalDocNamesProvider);
    final replacingId = ref.watch(legalReplacingProvider);

    final fileId = draft?.uploaded?.fileId;
    final expired = draft != null && draft.status != UploadStatus.uploaded;
    final ready = draft != null && fileId != null && !expired;
    final kind = (draft != null ? sealedRefs[draft.key]?.kind : null) ?? SealedKind.text;
    final name = (fileId != null ? names[fileId] : null) ?? 'Legal document';
    final pages = draft?.uploaded?.pageCount ?? 0;
    final working = _busy != null || replacingId != null;
    final tint = context.service(ServiceKey.legal);
    final isPdf = kind == SealedKind.pdf;

    List<Widget> gated(_) => [
      if (_error != null) PbBanner(inset: true, tone: BannerTone.danger, text: _error!),
      if (expired)
        PbBanner(
          inset: true,
          tone: BannerTone.warning,
          title: 'Your document was deleted',
          text: "Legal documents are deleted 24 hours after they're saved. Write or upload it again.",
          actionLabel: 'Remove it',
          onAction: () => ref.read(legalCheckoutProvider).discard(draft),
        ),
      if (ready)
        FadeSlideIn(
          child: PbCard(
            child: CardColumn(
              children: [
                Row(
                  children: [
                    Container(
                      width: 56,
                      height: 64,
                      decoration: BoxDecoration(color: tint.bg, borderRadius: BorderRadius.circular(context.radii.tile)),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(isPdf ? LucideIcons.file_text : LucideIcons.file_pen, size: 26, color: tint.fg),
                          const SizedBox(height: 2),
                          Text(
                            isPdf ? 'PDF' : 'TEXT',
                            style: PbText.styleOf(
                              context,
                              TextVariant.captionStrong,
                              color: tint.fg,
                            ).copyWith(fontSize: 10, height: 12 / 10, letterSpacing: 0.4),
                            textScaler: TextScaler.noScaling,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          PbText(name, variant: TextVariant.headline, maxLines: 2),
                          PbText(
                            '${isPdf ? 'PDF' : 'Written document'} · $pages ${pages == 1 ? 'page' : 'pages'}',
                            variant: TextVariant.footnote,
                            tone: TextTone.textSecondary,
                            tabular: true,
                          ),
                          Container(
                            margin: const EdgeInsets.only(top: 6),
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(color: p.successSubtle, borderRadius: BorderRadius.circular(999)),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(LucideIcons.lock_keyhole, size: 12, color: p.successText),
                                const SizedBox(width: 4),
                                const PbText('Encrypted and saved', variant: TextVariant.captionStrong, tone: TextTone.successText),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                Row(
                  children: [
                    Expanded(
                      child: PbButton(
                        label: 'Open',
                        icon: LucideIcons.eye,
                        variant: ButtonVariant.tinted,
                        fullWidth: true,
                        onPressed: working ? null : () => LegalDocActions.open(context, fileId),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: PbButton(
                        label: isPdf ? 'Replace PDF' : 'Edit',
                        icon: isPdf ? LucideIcons.replace : LucideIcons.file_pen,
                        variant: ButtonVariant.tinted,
                        fullWidth: true,
                        loading: replacingId == fileId,
                        onPressed: working ? null : () => LegalDocActions.edit(context, fileId, kind),
                      ),
                    ),
                  ],
                ),
                Container(height: 0.6, color: p.border),
                Center(
                  child: PbButton(
                    label: 'Delete document',
                    icon: LucideIcons.trash,
                    variant: ButtonVariant.plain,
                    size: ButtonSize.sm,
                    onPressed: working ? null : () => _remove(draft),
                  ),
                ),
              ],
            ),
          ),
        ),
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(header: true, child: PbText(ready ? 'Or start again' : 'How do you want to add it?', variant: TextVariant.headline)),
                if (ready) ...[
                  const SizedBox(height: 2),
                  const PbText('Starting again deletes the document above.', variant: TextVariant.footnote, tone: TextTone.textSecondary),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),
          StaggeredIn(
            index: 0,
            child: _ChoiceCard(
              icon: LucideIcons.file_pen,
              title: 'Write a document',
              body: 'Agreements, affidavits, letters. Type it here and we lay it out for printing.',
              meta: 'Times, page numbers',
              disabled: working,
              onPressed: () => _write(vendor, ready, kind),
            ),
          ),
          const SizedBox(height: 12),
          StaggeredIn(
            index: 1,
            child: _ChoiceCard(
              icon: LucideIcons.file_up,
              title: ready && isPdf ? 'Upload a different PDF' : 'Upload a PDF',
              body: 'Already have the document? It prints exactly as it is.',
              meta: 'PDF up to 20 MB',
              busy: _busy != null,
              disabled: working,
              onPressed: () => _upload(vendor, ready, fileId, kind),
            ),
          ),
        ],
      ),
    ];

    return CheckoutScaffold(
      shopName: vendor.name,
      serviceType: serviceType,
      footer: BottomBar(
        hint: working
            ? (_busy ?? 'Encrypting and saving…')
            : (ready ? 'Next you choose paper, colour and copies.' : 'Write or upload your document to continue.'),
        children: [
          PbButton(size: ButtonSize.lg, label: 'Continue', fullWidth: true, onPressed: !ready || working ? null : () => context.push('/checkout/options')),
        ],
      ),
      children: [
        CheckoutStepHeader(
          step: 2,
          serviceType: serviceType,
          title: ready ? 'Your document' : 'Add your document',
          note: ready ? 'Saved and encrypted. You can open, edit or replace it.' : 'Write it here or upload a PDF you already have.',
        ),
        EncryptedBanner(shopName: vendor.name),
        SmoothSwitcher(
          child: catalogQuery.isLoading && !catalogQuery.hasValue
              ? const SkeletonRows(key: ValueKey('loading'), count: 2, withLeading: true)
              : DeviceGate(
                  key: const ValueKey('gate'),
                  message:
                      'Your document is encrypted on this phone so that only you and ${vendor.name} can open it. Set it up once with your PrintBot password.',
                  builder: gated,
                ),
        ),
      ],
    );
  }
}

/// One way to add the document: a tile in the Legal documents colour, a title, one line and a small fact.
class _ChoiceCard extends StatelessWidget {
  const _ChoiceCard({
    required this.icon,
    required this.title,
    required this.body,
    required this.meta,
    required this.onPressed,
    this.busy = false,
    this.disabled = false,
  });
  final IconData icon;
  final String title, body, meta;
  final bool busy, disabled;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final tint = context.service(ServiceKey.legal);
    return Padding(
      padding: context.gutter,
      child: PressableScale(
        semanticLabel: '$title. $body $meta',
        excludeChildSemantics: true,
        onPressed: disabled
            ? null
            : () {
                Haptics.select();
                onPressed();
              },
        child: Opacity(
          opacity: disabled && !busy ? 0.5 : 1,
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: Depth.raised(context),
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(color: tint.bg, borderRadius: BorderRadius.circular(context.radii.tile)),
                    child: busy
                        ? SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.2, color: tint.fg))
                        : Icon(icon, size: 22, color: tint.fg),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        PbText(title, variant: TextVariant.headline),
                        PbText(body, variant: TextVariant.subhead, tone: TextTone.textSecondary),
                        const SizedBox(height: 6),
                        PbText(meta, variant: TextVariant.caption, tone: TextTone.textTertiary),
                      ],
                    ),
                  ),
                  const SizedBox(width: 14),
                  Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [Icon(LucideIcons.chevron_right, size: 18, color: p.textTertiary)],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
