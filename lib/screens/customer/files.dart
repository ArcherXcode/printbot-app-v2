import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/config.dart';
import '../../core/format.dart';
import '../../core/share/shared_files.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/tokens.dart';
import '../../data/models.dart';
import '../../features/checkout/catalog.dart';
import '../../features/checkout/checkout_state.dart';
import '../../features/checkout/pickers.dart';
import '../../features/checkout/quote.dart';
import '../../features/checkout/rules.dart';
import '../../features/device/app_settings.dart';
import '../../ui/ui.dart';
import 'checkout/add_files.dart';
import 'checkout/checkout_header.dart';
import 'checkout/common.dart';
import 'checkout/crop_screen.dart';
import 'checkout/file_card.dart';

/// Step 2 — Files (expoPrintbotApp app/(private)/(checkout)/files.tsx): an inviting drop zone (choose files / photo
/// library / camera, accepted formats), then one card per file with its upload progress; photo prints open the editor.
/// Sticky Continue with the running total.
class FilesScreen extends ConsumerStatefulWidget {
  const FilesScreen({super.key});

  @override
  ConsumerState<FilesScreen> createState() => _FilesScreenState();
}

class _FilesScreenState extends ConsumerState<FilesScreen> {
  /// "document" | "library" | "camera" while a picker is open.
  String? _picking;
  bool _takingShared = false;

  CheckoutController get _checkout => ref.read(checkoutProvider.notifier);

  /// Adds files to the order they were chosen for, also when this screen was left while they were being prepared; not to
  /// another order started since. Taken before the wait: a closed screen has no `ref`.
  bool Function(PickResult result) _adder() {
    final container = ProviderScope.containerOf(context, listen: false);
    final draftId = container.read(checkoutProvider).draftId;
    return (result) {
      if (container.read(checkoutProvider).draftId != draftId) return false;
      final checkout = container.read(checkoutProvider.notifier);
      for (final file in result.files) {
        checkout.addFile(file);
        unawaited(checkout.startUpload(file.key));
      }
      return true;
    };
  }

  void _tellSkipped(PickResult result, String skippedTitle) {
    if (result.skipped.isNotEmpty && mounted) notify(context, skippedTitle, result.skipped.join('\n'));
  }

  Future<void> _addDocuments(CheckoutCatalog catalog, CatalogService service) async {
    Haptics.tap();
    setState(() => _picking = 'document');
    final add = _adder();
    try {
      final result = await pickDocuments(defaultSettings(catalog, service, DraftFileKind.document));
      add(result);
      _tellSkipped(result, 'Some files were skipped');
    } catch (_) {
      if (mounted) await notify(context, "Couldn't open your files", 'Please try again.');
    } finally {
      if (mounted) setState(() => _picking = null);
    }
  }

  Future<void> _addPhotos(String source, CheckoutCatalog catalog, CatalogService service, bool photoPrints) async {
    Haptics.tap();
    setState(() => _picking = source);
    final add = _adder();
    try {
      final settings = defaultSettings(catalog, service, DraftFileKind.image);
      final aspect = photoPrints ? aspectOfSize(catalog, settings.photoSize) : null;
      final label = catalog.photoSizes.where((size) => size.key == settings.photoSize).firstOrNull?.label;
      // Photo prints: frame the photo to the print size first (Android's crop screen in the Expo app).
      final result = await pickPhotos(
        source,
        settings,
        aspect,
        crop: (path, size, ratio) async => mounted ? CropScreen.open(context, path: path, size: size, aspect: ratio, label: label) : null,
      );
      add(result);
      _tellSkipped(result, 'Some files were skipped');
      // Photo prints: open the editor right away (crop to size, rotate, flip).
      if (photoPrints && result.files.isNotEmpty && mounted) context.push('/checkout/photo?key=${result.files.first.key}');
    } on CameraAccessDenied {
      // Expo's two-button alert (lib/checkout/pickers.ts): Not now · Open Settings.
      if (!mounted) return;
      final open = await confirmAction(context, title: 'Camera access is off', message: 'Allow camera access for PrintBot in Settings to take a photo.', confirmLabel: 'Open Settings', cancelLabel: 'Not now');
      if (open) await openAppSettings();
    } catch (_) {
      if (mounted) await notify(context, "Couldn't open your photos", 'Please try again.');
    } finally {
      if (mounted) setState(() => _picking = null);
    }
  }

  Future<void> _remove(DraftFile file) async {
    final ok = await confirmAction(context, title: 'Remove this file?', message: file.name, confirmLabel: 'Remove', destructive: true);
    if (!ok) return;
    _checkout.cancelUpload(file.key);
    _checkout.removeFile(file.key);
  }

  /// Files shared from another app and handed to this order (the share screen): added like picked ones.
  Future<void> _takeShared(CheckoutCatalog catalog, CatalogService service, String serviceType) async {
    if (_takingShared) return;
    _takingShared = true;
    final add = _adder();
    final shared = ref.read(sharedFilesProvider).files;
    // Taken at once, so a second Files screen underneath can't add them again.
    ref.read(sharedFilesProvider.notifier).clear();
    final imageSettings = serviceAccepts(service, DraftFileKind.image) ? defaultSettings(catalog, service, DraftFileKind.image) : null;
    final result = await sharedToDrafts(
      shared,
      (kind) => kind == DraftFileKind.image ? imageSettings : (serviceAccepts(service, kind) ? defaultSettings(catalog, service, kind) : null),
    );
    final added = add(result);
    if (added && result.files.isNotEmpty) Toasts.success('Added ${pluralize(result.files.length, 'file')} you shared');
    if (!mounted) return;
    _takingShared = false;
    if (result.skipped.isNotEmpty) await notify(context, 'Some files were left out', result.skipped.join('\n'));
    if (isPhotoService(serviceType) && result.files.isNotEmpty && mounted) context.push('/checkout/photo?key=${result.files.first.key}');
  }

  @override
  Widget build(BuildContext context) {
    final draft = ref.watch(checkoutProvider);
    final vendor = draft.vendor;
    final serviceType = draft.serviceType;
    if (vendor == null || serviceType == null) {
      return PbScreen(title: 'Add files', children: [
        EmptyState(icon: LucideIcons.store, title: 'No order in progress.', message: 'Pick a print shop to start an order.', actionLabel: 'Find a shop', onAction: () => context.go('/home')),
      ]);
    }

    final catalogAsync = ref.watch(checkoutCatalogProvider(vendor.id));
    final quote = ref.watch(draftQuoteProvider);

    if (catalogAsync.isLoading && !catalogAsync.hasValue) {
      return CheckoutScaffold(shopName: vendor.name, serviceType: serviceType, children: [
        CheckoutStepHeader(step: 2, serviceType: serviceType),
        const SkeletonRows(count: 3, withLeading: true),
      ]);
    }
    final catalog = catalogAsync.value;
    final service = findService(catalog, serviceType);
    if (catalog == null || service == null) {
      return CheckoutScaffold(shopName: vendor.name, serviceType: serviceType, children: [
        CheckoutStepHeader(step: 2, serviceType: serviceType),
        EmptyState(
          tone: TileTone.danger,
          title: "This service isn't available.",
          message: 'The shop may have changed what it offers. Go back and pick another service.',
          actionLabel: 'Try again',
          onAction: () => ref.invalidate(checkoutCatalogProvider(vendor.id)),
        ),
      ]);
    }

    // Files shared from another app, handed to this order.
    final shared = ref.watch(sharedFilesProvider);
    if (shared.handedOff && shared.files.isNotEmpty && !_takingShared) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _takeShared(catalog, service, serviceType);
      });
    }

    final files = draft.files;
    final acceptsDocuments = serviceAccepts(service, DraftFileKind.document);
    final acceptsImages = serviceAccepts(service, DraftFileKind.image);
    final photoPrints = isPhotoService(serviceType);
    final problems = [for (final file in files) fileProblem(file)];
    final uploading = files.where((f) => f.status == UploadStatus.uploading).length;
    final failed = files.where((f) => f.status == UploadStatus.failed && f.sealed == null).length;
    final canContinue = files.isNotEmpty && problems.every((problem) => problem == null);
    final hasFiles = files.isNotEmpty;
    final tile = serviceInfo(serviceType);

    final actions = [
      if (acceptsDocuments && !photoPrints)
        AddAction(key: 'document', label: hasFiles ? 'Files' : 'Choose files', icon: LucideIcons.file_up, onPress: () => _addDocuments(catalog, service), loading: _picking == 'document'),
      if (acceptsImages)
        AddAction(
          key: 'library',
          label: photoPrints && !hasFiles ? 'Choose a photo' : (hasFiles ? 'Library' : 'Photo library'),
          icon: LucideIcons.image_plus,
          onPress: () => _addPhotos('library', catalog, service, photoPrints),
          loading: _picking == 'library',
        ),
      if (acceptsImages)
        AddAction(key: 'camera', label: hasFiles ? 'Camera' : 'Take a photo', icon: LucideIcons.camera, onPress: () => _addPhotos('camera', catalog, service, photoPrints), loading: _picking == 'camera'),
    ];
    final formats = [
      if (acceptsDocuments && !photoPrints) 'PDF',
      if (acceptsDocuments && !photoPrints) 'Word (.docx)',
      if (acceptsImages) photoPrints ? 'Any photo from your phone' : 'Photos',
      if (acceptsDocuments && !photoPrints) 'Up to ${AppConfig.maxUploadMb} MB each',
    ];

    final pages = files.fold<int>(0, (sum, f) => sum + (f.kind == DraftFileKind.document ? f.uploaded?.pageCount ?? 0 : 0));
    final photos = files.where((f) => f.isImage).length;
    final countLine = [
      if (files.length > photos) pluralize(files.length - photos, 'file'),
      if (photos > 0) pluralize(photos, 'photo'),
      if (pages > 0) pluralize(pages, 'page'),
    ].join(' · ');
    final total = quote.quote != null && quote.payload != null ? formatMoney(quote.quote!.total) : null;
    final hint = uploading > 0
        ? 'Uploading ${pluralize(uploading, 'file')}…'
        : failed > 0
            ? "Retry or remove the files that didn't upload."
            : hasFiles
                ? countLine
                : (photoPrints ? 'Add a photo to continue.' : 'Add at least one file to continue.');

    final p = context.pb;
    return CheckoutScaffold(
      shopName: vendor.name,
      serviceType: serviceType,
      footer: BottomBar(value: total, hint: hint, children: [
        PbButton(label: 'Continue', size: ButtonSize.lg, fullWidth: true, onPressed: canContinue ? () => context.push('/checkout/options') : null),
      ]),
      children: withStepHeader(
        CheckoutStepHeader(
          step: 2,
          serviceType: serviceType,
          title: hasFiles ? (photoPrints ? 'Your photos' : 'Your files') : null,
          note: hasFiles ? (photoPrints ? 'Tap Crop and rotate to fit the print size.' : 'Next you choose paper, colour and copies.') : null,
        ),
        [
          SmoothSwitcher(
            child: hasFiles
                ? Column(key: const ValueKey('files'), crossAxisAlignment: CrossAxisAlignment.stretch, children: checkoutChildren([
                    AnimatedSize(
                      duration: Motion.of(context, const Duration(milliseconds: 200)),
                      curve: Motion.ease,
                      alignment: Alignment.topCenter,
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
                        for (var i = 0; i < files.length; i++)
                          StaggeredIn(
                            key: ValueKey(files[i].key),
                            index: i,
                            child: FileCard(
                              file: files[i],
                              serviceType: serviceType,
                              problem: files[i].status == UploadStatus.uploaded ? problems[i] : null,
                              onRetry: () => _checkout.startUpload(files[i].key),
                              onRemove: () => _remove(files[i]),
                              onEditPhoto: () => context.push('/checkout/photo?key=${files[i].key}'),
                            ),
                          ),
                      ], 12)),
                    ),
                    if (failed > 0) const PbBanner(inset: true, tone: BannerTone.danger, text: "Some files didn't upload. Check your connection, then tap Retry upload."),
                    AddMoreBar(actions: actions, disabled: _picking != null, label: photoPrints ? 'Add another photo' : 'Add more'),
                  ]))
                : DropZone(
                    key: const ValueKey('empty'),
                    tone: tile.tone,
                    icon: photoPrints ? LucideIcons.image_plus : LucideIcons.file_up,
                    title: photoPrints ? 'Add your photo' : 'Add the files to print',
                    message: photoPrints
                        ? 'Use a clear, front-facing photo on a plain background. You can crop, rotate and flip it next.'
                        : 'Choose them from your phone. You pick paper, colour and copies next.',
                    actions: actions,
                    formats: formats,
                    disabled: _picking != null,
                  ),
          ),
          PullUp(
            by: 4,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Padding(padding: const EdgeInsets.only(top: 1), child: Icon(LucideIcons.shield_check, size: 16, color: p.textTertiary)),
                const SizedBox(width: 8),
                Flexible(child: PbText('${photoPrints ? 'Photos' : 'Files'} are deleted automatically within 24 hours.', variant: TextVariant.footnote, tone: TextTone.textTertiary)),
              ]),
            ),
          ),
        ],
      ),
    );
  }
}
