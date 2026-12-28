import 'dart:async';
import 'dart:isolate';

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../ui/private_screen.dart';
import '../../core/auth/jwt.dart';
import '../../core/auth/session.dart';
import '../../core/sealed/sealed.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/tokens.dart';
import '../../features/checkout/catalog.dart';
import '../../features/checkout/checkout_state.dart';
import '../../features/checkout/rules.dart';
import '../../ui/ui.dart';
import 'legal/api.dart';
import 'legal/checkout.dart';
import 'legal/devices.dart';
import 'legal/documents.dart';
import 'legal/memory.dart';
import 'widgets/device_gate.dart';
import 'widgets/device_setup_sheet.dart';
import 'widgets/document_editor_form.dart';
import 'widgets/text_document_preview.dart';

/// The print layout's page count, on a background isolate (a long document takes a moment to lay out).
Future<int> countPagesInBackground(TextDocument doc) => Isolate.run(() => layoutTextDocument(doc).pages.length);

/// Write or edit a legal document (expoPrintbotApp app/(private)/(more)/document-editor.tsx). New (from checkout,
/// `?vendorId=&vendorName=`): sealed for the customer's and the shop's devices and added to the order. Existing
/// (`?fileId=`): opened on this device, then saved as the next version — by the customer before ordering, by either
/// side until the shop starts printing, within the pages paid for.
class DocumentEditorScreen extends ConsumerStatefulWidget {
  const DocumentEditorScreen({super.key, this.fileId, this.vendorId, this.vendorName});

  /// Read from the route's query (`/document-editor?fileId=…`) when not given.
  final String? fileId, vendorId, vendorName;

  @override
  ConsumerState<DocumentEditorScreen> createState() => _DocumentEditorScreenState();
}

class _DocumentEditorScreenState extends ConsumerState<DocumentEditorScreen> {
  // Once there's text on screen the editor stays, even if this phone stops being a secure device: saving then asks to
  // set it up again, instead of losing what was written.
  bool _editing = false;

  String? _param(String name, String? given) {
    if (given != null && given.isNotEmpty) return given;
    String? value;
    try {
      value = GoRouterState.of(context).uri.queryParameters[name];
    } catch (_) {
      value = null; // Not opened through the router (tests).
    }
    return value == null || value.isEmpty ? null : value;
  }

  @override
  Widget build(BuildContext context) {
    final fileId = _param('fileId', widget.fileId);
    final ready = ref.watch(deviceOverviewProvider).value?.thisDevice != null;
    final title = fileId != null ? 'Edit document' : 'Write a document';
    if (ready || _editing) {
      return _EditorBody(
        title: title,
        fileId: fileId,
        vendorId: _param('vendorId', widget.vendorId),
        vendorName: _param('vendorName', widget.vendorName),
        onEditing: (editing) {
          if (editing != _editing) setState(() => _editing = editing);
        },
      );
    }
    return PbScreen(title: title, children: const [
      DeviceGate(message: "Legal documents are encrypted on this phone before they're saved. Set it up once with your password."),
    ]);
  }
}

enum _Mode { write, preview }

class _EditorBody extends ConsumerStatefulWidget {
  const _EditorBody({required this.title, required this.fileId, required this.vendorId, required this.vendorName, required this.onEditing});
  final String title;
  final String? fileId, vendorId, vendorName;
  final ValueChanged<bool> onEditing;

  @override
  ConsumerState<_EditorBody> createState() => _EditorBodyState();
}

class _EditorBodyState extends ConsumerState<_EditorBody> {
  EditorState? _state;
  ({int baseVersion, SealedFile file})? _loaded;
  LegalDocError? _loadError, _saveError;
  bool _saving = false, _dirty = false, _leaving = false;
  _Mode _mode = _Mode.write;
  int? _pages;
  int _countRun = 0;
  Timer? _debounce;
  int _shake = 0;

  String? get _fileId => widget.fileId;

  @override
  void initState() {
    super.initState();
    if (_fileId == null) {
      _state = starterEditorState();
      _schedulePages();
    }
    _load();
    WidgetsBinding.instance.addPostFrameCallback((_) => widget.onEditing(_state != null));
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  void _setState(EditorState? next) {
    _state = next;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onEditing(_state != null);
    });
  }

  Future<void> _load() async {
    final fileId = _fileId;
    if (fileId == null) return;
    setState(() {
      _loadError = null;
      _setState(null);
    });
    try {
      final opened = await ref.read(legalDocsProvider).openLegalDocument(fileId);
      if (!mounted) return;
      final document = opened.document;
      if (document is! TextDocument) {
        setState(() => _loadError = const LegalDocError(LegalDocErrorCode.failed, 'This is an uploaded PDF. Replace it with a new PDF instead of editing it here.'));
        return;
      }
      ref.read(legalDocNamesProvider.notifier).remember(fileId, documentDisplayName(document));
      setState(() {
        _loaded = (baseVersion: opened.version, file: opened.file);
        _setState(toEditorState(document));
        _dirty = false;
        _saveError = null;
      });
      _schedulePages();
    } catch (error) {
      if (mounted) setState(() => _loadError = ref.read(legalDocsProvider).mapError(error));
    }
  }

  /// Live page count, from the same layout the print uses (450 ms after the last change).
  void _schedulePages() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 450), () async {
      final state = _state;
      if (state == null || !mounted) return;
      final run = ++_countRun;
      try {
        final count = await countPagesInBackground(toTextDocument(state));
        if (mounted && run == _countRun) setState(() => _pages = count);
      } catch (_) {}
    });
  }

  void _change(EditorState next) {
    setState(() {
      _setState(next);
      _dirty = true;
      if (_saveError?.code == LegalDocErrorCode.tooManyPages) _saveError = null;
    });
    _schedulePages();
  }

  String get _shopId => widget.vendorId ?? _loaded?.file.vendorId ?? ref.read(checkoutProvider).vendor?.id ?? '';

  Future<void> _save(TextDocument document, bool hasText, String otherSide, int? paidPages) async {
    final fileId = _fileId;
    if (!hasText) {
      setState(() {
        _saveError = const LegalDocError(LegalDocErrorCode.failed, 'Write something before saving.');
        _shake++;
      });
      return;
    }
    final shopId = _shopId;
    if (fileId == null && shopId.isEmpty) {
      setState(() => _saveError = const LegalDocError(LegalDocErrorCode.failed, 'Pick a shop first.'));
      return;
    }
    setState(() {
      _saving = true;
      _saveError = null;
    });
    final container = ProviderScope.containerOf(context, listen: false);
    try {
      final pageCount = await countPagesInBackground(document);
      if (paidPages != null && pageCount > paidPages) {
        throw LegalDocError(
          LegalDocErrorCode.tooManyPages,
          'The order was paid for $paidPages ${paidPages == 1 ? 'page' : 'pages'}. Shorten the document to $paidPages or fewer to save it.',
        );
      }
      final docs = container.read(legalDocsProvider);
      final loaded = _loaded;
      final file = fileId != null && loaded != null
          ? await docs.saveNewVersion(fileId: fileId, baseVersion: loaded.baseVersion, document: document, pageCount: pageCount)
          : await docs.saveNewDocument(vendorId: shopId, document: document, pageCount: pageCount);
      container.read(legalDocNamesProvider.notifier).remember(file.fileId, documentDisplayName(document));

      // In checkout (a new document, or the draft's own document): put it in the order with fresh page count.
      final legalCheckout = container.read(legalCheckoutProvider);
      final draft = legalCheckout.draftFile;
      if (fileId == null || draft?.uploaded?.fileId == file.fileId) {
        final catalog = fileId == null && shopId.isNotEmpty ? container.read(checkoutCatalogProvider(shopId)).value : null;
        final service = findService(catalog, 'LEGAL_DOCUMENTS');
        final defaults = catalog != null && service != null ? defaultSettings(catalog, service, DraftFileKind.document) : fallbackLegalSettings;
        legalCheckout.attach(file, defaults.copyWith(pageSize: document.paper.wire), vendorId: fileId == null ? shopId : null);
      }

      Haptics.success();
      Toasts.success(fileId != null ? 'Changes saved' : 'Document saved', description: 'Encrypted for you and $otherSide.');
      if (!mounted) return;
      setState(() {
        _leaving = true;
        _dirty = false;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).maybePop();
      });
    } catch (error) {
      Haptics.error();
      final mapped = container.read(legalDocsProvider).mapError(error);
      if (!mounted) return;
      setState(() => _saveError = mapped);
      if (mapped.code == LegalDocErrorCode.deviceNotSetUp) _openSetup();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _openSetup() => showDeviceSetupSheet(
        context,
        reason: "This phone isn't one of your secure devices any more. Set it up again, then save: what you wrote is still here.",
        onDone: (_) {
          if (mounted) setState(() => _saveError = null);
        },
      );

  Future<void> _reopen() async {
    final ok = await confirmAction(
      context,
      title: 'Open the latest version?',
      message: 'Your unsaved changes here will be replaced by the version saved most recently.',
      confirmLabel: 'Open latest',
      destructive: true,
    );
    if (ok) _load();
  }

  Future<void> _confirmLeave() async {
    final ok = await confirmAction(
      context,
      title: 'Discard your changes?',
      message: "Your edits haven't been saved.",
      confirmLabel: 'Discard',
      cancelLabel: 'Keep editing',
      destructive: true,
    );
    if (!ok || !mounted) return;
    setState(() => _leaving = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).maybePop();
    });
  }

  @override
  Widget build(BuildContext context) => PrivateScreen(child: _content(context));

  Widget _content(BuildContext context) {
    final p = context.pb;
    // Who else can open it: the shop for a customer, the customer for a shop.
    final isShop = ref.watch(sessionProvider.select((s) => s.role)) == Role.vendor;
    final draftVendor = ref.watch(checkoutProvider.select((s) => s.vendor));
    final shopId = widget.vendorId ?? _loaded?.file.vendorId ?? draftVendor?.id ?? '';
    // The shop's catalog gives a new document its default print settings in checkout.
    if (_fileId == null && shopId.isNotEmpty) ref.watch(checkoutCatalogProvider(shopId));
    final shopName = _loaded?.file.vendorName ?? widget.vendorName ?? draftVendor?.name ?? 'the shop';
    final otherSide = isShop ? 'the customer' : shopName;

    final loadError = _loadError;
    if (loadError != null) {
      return PbScreen(title: widget.title, children: [
        EmptyState(
          tone: loadError.code == LegalDocErrorCode.badSignature ? TileTone.danger : TileTone.warning,
          icon: LucideIcons.lock_keyhole,
          title: switch (loadError.code) {
            LegalDocErrorCode.noKey => "This phone can't open this version yet",
            LegalDocErrorCode.badSignature => "Couldn't verify this document",
            _ => "Couldn't open this document",
          },
          message: loadError.message,
          actionLabel: 'Try again',
          onAction: _load,
        ),
      ]);
    }

    final state = _state;
    if (state == null) {
      return PbScreen(title: widget.title, children: const [
        PbText('Opening securely…', variant: TextVariant.subhead, tone: TextTone.textSecondary, align: TextAlign.center),
        SkeletonRows(count: 3),
      ]);
    }

    final document = toTextDocument(state);
    final unsupported = unsupportedCharacters(document);
    final hasRupee = document.blocks.any((block) => block.text.contains('₹'));
    final hasText = document.blocks.any((block) => block.type != BlockType.pageBreak && block.text.trim().isNotEmpty);
    final paidPages = _loaded?.file.paidPages;
    final pages = _pages;
    final overPaid = paidPages != null && pages != null && pages > paidPages;
    final locked = _loaded != null && !_loaded!.file.canEdit;
    final lockReason = _loaded?.file.lockReason ?? "This document can't be changed now.";
    String pagesWord(int n) => n == 1 ? 'page' : 'pages';
    final pageLabel = pages == null ? '…' : '$pages ${pagesWord(pages)}';
    final hint = locked
        ? lockReason
        : overPaid
            ? 'Paid for $paidPages ${pagesWord(paidPages)}. Shorten it to save.'
            : !hasText
                ? 'Write something to save.'
                : null;
    final saveError = _saveError;
    final conflict = saveError?.code == LegalDocErrorCode.versionConflict;

    return PopScope(
      canPop: !_dirty || _leaving,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmLeave();
      },
      child: PbScreen(
        title: widget.title,
        footer: BottomBar(
          value: pages == null ? '…' : '$pages',
          valueLabel: pages == 1 ? 'Page' : 'Pages',
          hint: hint,
          children: [
            PbButton(
              size: ButtonSize.lg,
              label: _fileId != null ? 'Save changes' : 'Save document',
              icon: LucideIcons.lock_keyhole,
              loading: _saving,
              fullWidth: true,
              onPressed: locked || overPaid || !hasText || (_fileId != null && !_dirty) ? null : () => _save(document, hasText, otherSide, paidPages),
            ),
          ],
        ),
        children: [
          Padding(
            padding: context.gutter,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              PbBanner(tone: BannerTone.info, icon: LucideIcons.lock_keyhole, text: 'End-to-end encrypted: only you and $otherSide can open it. Deleted after 24 hours.'),
              const SizedBox(height: 12),
              SegmentedControl<_Mode>(
                semanticLabel: 'Write or preview',
                segments: const [Segment(_Mode.write, 'Write'), Segment(_Mode.preview, 'Preview')],
                value: _mode,
                onChanged: (mode) => setState(() => _mode = mode),
              ),
            ]),
          ),
          if (locked) PbBanner(inset: true, tone: BannerTone.warning, text: lockReason),
          if (paidPages != null && !locked)
            PbBanner(
              inset: true,
              tone: overPaid ? BannerTone.warning : BannerTone.info,
              text: 'This order was paid for $paidPages ${pagesWord(paidPages)}. Edits must fit in ${paidPages == 1 ? 'it' : 'them'}.',
            ),
          if (saveError != null)
            Shake(
              trigger: _shake == 0 ? null : _shake,
              child: PbBanner(
                inset: true,
                tone: BannerTone.danger,
                title: conflict ? 'Someone else saved first' : null,
                text: conflict
                    ? "This document was changed on another device or by the other side, so your changes weren't saved. Open the latest version to continue."
                    : saveError.message,
                actionLabel: conflict ? 'Open latest version' : (saveError.code == LegalDocErrorCode.deviceNotSetUp ? 'Set up this phone' : null),
                onAction: conflict ? _reopen : (saveError.code == LegalDocErrorCode.deviceNotSetUp ? _openSetup : null),
              ),
            ),
          if (unsupported.isNotEmpty)
            PbBanner(
              inset: true,
              tone: BannerTone.warning,
              title: "Some characters can't be printed",
              text: 'These print as “?”: ${unsupported.take(12).join(' ')}${unsupported.length > 12 ? ' …' : ''}. Use English letters, numbers and common punctuation.'
                  '${hasRupee ? ' ₹ prints as “Rs.”.' : ''}',
            )
          else if (hasRupee)
            const PbBanner(inset: true, tone: BannerTone.info, text: "₹ prints as “Rs.” (the printer's fonts don't have the rupee sign)."),
          SmoothSwitcher(
            child: _mode == _Mode.write
                ? DocumentEditor(key: const ValueKey('write'), state: state, onChange: _change, readOnly: locked, otherSide: isShop ? 'the customer' : 'the shop')
                : Column(key: const ValueKey('preview'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Row(children: [
                        Icon(LucideIcons.eye, size: 16, color: p.textTertiary),
                        const SizedBox(width: 8),
                        Expanded(
                          child: PbText(
                            'How it reads. It prints in Times on ${document.paper.wire} paper, on $pageLabel${pages != null && pages > 1 ? ', with page numbers' : ''}.',
                            variant: TextVariant.footnote,
                            tone: TextTone.textSecondary,
                          ),
                        ),
                      ]),
                    ),
                    const SizedBox(height: 12),
                    TextDocumentPreview(document: document, pageCount: pages),
                    const SizedBox(height: 12),
                    Padding(
                      padding: context.gutter,
                      child: PbButton(label: 'Back to writing', icon: LucideIcons.pen_line, variant: ButtonVariant.tinted, onPressed: () => setState(() => _mode = _Mode.write)),
                    ),
                  ]),
          ),
        ],
      ),
    );
  }
}
