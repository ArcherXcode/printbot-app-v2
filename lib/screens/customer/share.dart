import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/format.dart';
import '../../core/share/shared_files.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/tokens.dart';
import '../../features/checkout/catalog.dart';
import '../../features/checkout/checkout_state.dart';
import '../../features/checkout/rules.dart';
import '../../ui/ui.dart';
import 'checkout/begin_order.dart';
import 'checkout/common.dart';

/// "2 PDFs · 1 photo"
String _summary(List<SharedFile> files) {
  final documents = files.where((f) => !f.isImage).length;
  final photos = files.length - documents;
  return [if (documents > 0) pluralize(documents, 'document'), if (photos > 0) pluralize(photos, 'photo')].join(' · ');
}

/// "Print shared files" (expoPrintbotApp app/(private)/share.tsx): what another app shared to PrintBot
/// (lib/core/share/shared_files.dart) and where to print it — the order in progress, the last shop again, or a shop
/// nearby. The Files step of that order adds the files (uploaded there, like picked files) and clears them. Leaving
/// without choosing drops them.
class ShareScreen extends ConsumerStatefulWidget {
  const ShareScreen({super.key});

  @override
  ConsumerState<ShareScreen> createState() => _ShareScreenState();
}

class _ShareScreenState extends ConsumerState<ShareScreen> {
  /// "paper" | "photos".
  String _printAs = 'paper';
  bool _waited = false;
  bool _handedOff = false;
  Timer? _wait;
  late final SharedFilesController _shared;

  @override
  void initState() {
    super.initState();
    _shared = ref.read(sharedFilesProvider.notifier);
    // Opened before the files have arrived: give them a moment.
    _wait = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _waited = true);
    });
  }

  @override
  void dispose() {
    _wait?.cancel();
    // Closed without choosing a shop (Back): the files are dropped (after the tree has settled).
    if (!_handedOff) {
      final shared = _shared;
      Future.microtask(() {
        try {
          shared.clear();
        } catch (_) {
          // The app is closing: nothing to drop.
        }
      });
    }
    super.dispose();
  }

  void _handOff() {
    _handedOff = true;
    ref.read(sharedFilesProvider.notifier).handOff();
  }

  /// Back to the order's first step if it's open underneath, else to it in place of this screen.
  void _toFilesStep(String serviceType) {
    _handOff();
    dismissTo(context, firstCheckoutStep(serviceType));
  }

  @override
  Widget build(BuildContext context) {
    final shared = ref.watch(sharedFilesProvider);
    final files = shared.files;
    final skipped = shared.skipped;
    final draftVendor = ref.watch(checkoutProvider.select((s) => s.vendor));
    final draftService = ref.watch(checkoutProvider.select((s) => s.serviceType));
    final lastShop = ref.watch(lastShopProvider);

    final imagesOnly = files.isNotEmpty && files.every((f) => f.isImage);
    final service = imagesOnly && _printAs == 'photos' ? 'PASSPORT_PHOTOS' : 'NORMAL_PRINT';

    // The order in progress can take these files if its service prints them.
    final draftCatalog = draftVendor == null ? null : ref.watch(checkoutCatalogProvider(draftVendor.id)).value;
    final draftTakes = draftVendor != null &&
        draftService != null &&
        files.any((f) => serviceAccepts(findService(draftCatalog, draftService), f.isImage ? DraftFileKind.image : DraftFileKind.document));
    // The last shop, if it offers the service and isn't the order in progress.
    final lastCatalog = lastShop == null ? null : ref.watch(checkoutCatalogProvider(lastShop.id)).value;
    final lastOffers = lastShop != null && !(draftTakes && draftVendor.id == lastShop.id && draftService == service) && findService(lastCatalog, service) != null;

    final single = files.length == 1 ? files.first : null;
    final hero = BrandHero(
      icon: LucideIcons.share_2,
      eyebrow: 'Shared to PrintBot',
      title: single != null ? (single.isImage ? 'Print this photo' : 'Print this document') : (files.isNotEmpty ? 'Print ${files.length} files' : 'Print shared files'),
      subtitle: files.isNotEmpty ? 'Choose where to print, then the paper and copies.' : null,
      children: [if (files.isNotEmpty) BrandChipRow(children: [BrandChip(label: _summary(files))])],
    );

    if (files.isEmpty) {
      return PbScreen(
        navBar: NavBarStyle.brand,
        title: 'Print shared files',
        brandHeader: hero,
        children: [
          SmoothSwitcher(
            child: !_waited && skipped.isEmpty
                ? const Column(key: ValueKey('waiting'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    SkeletonRows(count: 2, withLeading: true),
                    SizedBox(height: 24),
                    PbText('Getting your files…', variant: TextVariant.subhead, tone: TextTone.textSecondary, align: TextAlign.center),
                  ])
                : EmptyState(
                    key: const ValueKey('empty'),
                    card: true,
                    icon: LucideIcons.share_2,
                    title: 'Nothing to print here.',
                    message: skipped.isNotEmpty ? skipped.join('\n') : 'Share a PDF, Word document or photo to PrintBot from WhatsApp, Mail, Files or Photos.',
                    actionLabel: 'Go to Shops',
                    onAction: () => context.go('/home'),
                  ),
          ),
        ],
      );
    }

    final p = context.pb;
    return PbScreen(
      navBar: NavBarStyle.brand,
      title: 'Print shared files',
      brandHeader: hero,
      children: [
        ListSection(children: [
          for (var i = 0; i < files.length; i++)
            ListRow(
              key: ValueKey(files[i].path),
              leading: files[i].isImage
                  ? ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        width: 40,
                        height: 40,
                        color: p.surfaceSunken,
                        child: Image.file(
                          File(files[i].path),
                          fit: BoxFit.cover,
                          cacheWidth: (40 * MediaQuery.devicePixelRatioOf(context)).round(),
                          errorBuilder: (context, _, _) => Icon(LucideIcons.image, size: 18, color: p.textTertiary),
                        ),
                      ),
                    )
                  : const IconTile(LucideIcons.file_text, tone: TileTone.documents, size: 40, iconSize: 20),
              leadingWidth: 40,
              title: files[i].name,
              subtitle: [
                files[i].isImage ? 'Photo' : (files[i].mimeType == 'application/pdf' ? 'PDF' : 'Word document'),
                formatBytes(files[i].size),
              ].where((s) => s.isNotEmpty).join(' · '),
            ),
        ]),
        if (skipped.isNotEmpty) PbBanner(inset: true, tone: BannerTone.warning, title: "Some files can't be printed", text: skipped.join('\n')),
        if (imagesOnly)
          PbCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const PbText('Print as', variant: TextVariant.headline),
              const SizedBox(height: 12),
              SegmentedControl<String>(
                semanticLabel: 'Print as',
                segments: const [Segment('paper', 'On paper'), Segment('photos', 'Photo prints')],
                value: _printAs,
                onChanged: (next) => setState(() => _printAs = next),
              ),
              const SizedBox(height: 12),
              AnimatedSwitcher(
                duration: Motion.of(context, Motion.press),
                child: PbText(
                  _printAs == 'paper' ? 'Printed on A4 or another paper size, like a document.' : 'Printed on photo paper, in passport or another photo size.',
                  key: ValueKey(_printAs),
                  variant: TextVariant.footnote,
                  tone: TextTone.textSecondary,
                ),
              ),
            ]),
          ),
        ListSection(
          header: 'Where to print',
          footer: 'Nothing is uploaded until you choose a shop.',
          children: [
            if (draftTakes)
              ListRow(
                icon: LucideIcons.shopping_bag,
                iconTone: TileTone.brand,
                title: 'Add to your order',
                subtitle: '${serviceLabel(draftService)} at ${draftVendor.name}',
                onPressed: () => _toFilesStep(draftService),
              ),
            if (lastShop != null && lastOffers)
              ListRow(
                icon: LucideIcons.rotate_ccw_clock,
                iconTone: TileTone.brand,
                title: 'Print at ${lastShop.name}',
                subtitle: '${serviceLabel(service)} · your last shop',
                onPressed: () => beginOrder(context, ref, vendor: DraftVendor(id: lastShop.id, name: lastShop.name), serviceType: service, onReady: () => _toFilesStep(service)),
              ),
            ListRow(
              icon: LucideIcons.map_pin,
              iconTone: TileTone.brand,
              title: 'Choose a shop near you',
              subtitle: service == 'PASSPORT_PHOTOS' ? 'See shops near you that print photos' : 'See which shops are close and open',
              onPressed: () {
                _handOff();
                context.go('/home?service=$service');
              },
            ),
          ],
        ),
      ],
    );
  }
}
