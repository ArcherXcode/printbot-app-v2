import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../features/offline/offline.dart';
import '../../../ui/ui.dart';
import 'label.dart';
import 'label_printing.dart';

/// Rolls label printers are sold with, width × height in mm (the web app's list).
const _sizes = [(50.0, 25.0), (38.0, 25.0), (40.0, 30.0), (50.0, 50.0), (58.0, 40.0), (62.0, 29.0), (75.0, 50.0), (100.0, 50.0), (100.0, 150.0)];

String _mm(double value) => value == value.roundToDouble() ? '${value.round()}' : '$value';

/// Settings → Pickup labels: whether the shop has a label printer, its label size with a preview, whether this phone
/// prints when an order is ready, and a test label. The size is the shop's, shared with the web app.
class PickupLabelsScreen extends ConsumerStatefulWidget {
  const PickupLabelsScreen({super.key});

  @override
  ConsumerState<PickupLabelsScreen> createState() => _PickupLabelsScreenState();
}

class _PickupLabelsScreenState extends ConsumerState<PickupLabelsScreen> {
  final _width = TextEditingController(), _height = TextEditingController();
  bool _custom = false, _testing = false, _saving = false;
  String? _sizeError;

  @override
  void dispose() {
    _width.dispose();
    _height.dispose();
    super.dispose();
  }

  Future<void> _save(LabelSettings next) async {
    setState(() => _saving = true);
    await ref.read(labelSettingsProvider.notifier).save(next);
    if (mounted) setState(() => _saving = false);
  }

  void _openCustom(LabelSettings settings) {
    _width.text = _mm(settings.widthMm);
    _height.text = _mm(settings.heightMm);
    setState(() => _custom = true);
  }

  Future<void> _saveCustom(LabelSettings settings) async {
    final width = double.tryParse(_width.text.replaceAll(',', '.')), height = double.tryParse(_height.text.replaceAll(',', '.'));
    final ok = width != null &&
        height != null &&
        width >= LabelSettings.minWidth &&
        width <= LabelSettings.maxWidth &&
        height >= LabelSettings.minHeight &&
        height <= LabelSettings.maxHeight;
    setState(() => _sizeError = ok ? null : 'Width 25–210 mm, height 15–300 mm.');
    if (!ok) return;
    FocusManager.instance.primaryFocus?.unfocus();
    await _save(settings.copyWith(widthMm: width, heightMm: height));
    if (mounted) Toasts.success('Label size saved');
  }

  Future<void> _test(LabelSettings settings) async {
    setState(() => _testing = true);
    await printTestLabel(settings);
    if (mounted) setState(() => _testing = false);
  }

  @override
  Widget build(BuildContext context) {
    final query = ref.watch(labelSettingsProvider);
    final settings = query.value;
    final online = isOnline(ref);
    final listed = settings != null && _sizes.contains((settings.widthMm, settings.heightMm));
    final custom = settings != null && (_custom || !listed);
    if (custom && !_custom && _width.text.isEmpty) {
      _width.text = _mm(settings.widthMm);
      _height.text = _mm(settings.heightMm);
    }
    return PbScreen(
      navBar: NavBarStyle.brand,
      title: 'Pickup labels',
      header: const PageHeader(title: 'Pickup labels', subtitle: 'The pickup code on a sticker'),
      onRefresh: () async => ref.refresh(labelSettingsProvider.future).then<void>((_) {}, onError: (_) {}),
      children: [
        if (settings == null && query.hasError)
          EmptyState(
            card: true,
            tone: TileTone.danger,
            title: "Couldn't load your label settings.",
            message: 'Check your connection and try again.',
            actionLabel: 'Try again',
            onAction: () => ref.invalidate(labelSettingsProvider),
          )
        else if (settings == null)
          const SkeletonRows(count: 3, withLeading: true)
        else ...[
          ListSection(children: [
            ListRow(
              icon: LucideIcons.tag,
              iconTone: settings.enabled ? TileTone.brand : TileTone.neutral,
              title: 'We have a label printer',
              subtitle: 'A sticker for every packed order, so you find it when the customer says the code',
              trailing: PbSwitch(semanticLabel: 'We have a label printer', value: settings.enabled, onChanged: !online || _saving ? null : (on) => _save(settings.copyWith(enabled: on))),
            ),
            if (settings.enabled)
              ListRow(
                icon: LucideIcons.package_check,
                iconTone: TileTone.success,
                title: 'Print when an order is ready',
                subtitle: 'This phone opens its print screen when you mark an order ready',
                trailing: PbSwitch(semanticLabel: 'Print when an order is ready', value: ref.watch(labelAfterReadyProvider), onChanged: ref.read(labelAfterReadyProvider.notifier).set),
              ),
          ]),
          if (settings.enabled) ...[
            PbCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
                Semantics(header: true, child: const PbText('Label size', variant: TextVariant.calloutStrong)),
                ChipGroup(children: [
                  for (final (width, height) in _sizes)
                    PbChip(
                      label: '${_mm(width)} × ${_mm(height)} mm',
                      selected: !custom && settings.widthMm == width && settings.heightMm == height,
                      onPressed: !online || _saving
                          ? null
                          : () {
                              setState(() {
                                _custom = false;
                                _sizeError = null;
                              });
                              _save(settings.copyWith(widthMm: width, heightMm: height));
                            },
                    ),
                  PbChip(label: 'Another size', selected: custom, onPressed: online ? () => _openCustom(settings) : null),
                ]),
                if (custom) ...[
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    for (final (index, field) in [('Width (mm)', _width), ('Height (mm)', _height)].indexed) ...[
                      if (index > 0) const SizedBox(width: 12),
                      Expanded(
                        child: PbTextField(
                          label: field.$1,
                          controller: field.$2,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          inputFormatters: [FilteringTextInputFormatter.allow(RegExp('[0-9.,]')), LengthLimitingTextInputFormatter(5)],
                          onSubmitted: (_) => _saveCustom(settings),
                        ),
                      ),
                    ],
                  ]),
                  if (_sizeError != null) PbText(_sizeError!, variant: TextVariant.footnote, tone: TextTone.dangerText),
                  PbButton(label: 'Save size', variant: ButtonVariant.tinted, fullWidth: true, loading: _saving, onPressed: online ? () => _saveCustom(settings) : null),
                ],
                LabelPreview(settings: settings),
                PbButton(label: 'Print a test label', icon: LucideIcons.printer, variant: ButtonVariant.secondary, fullWidth: true, loading: _testing, onPressed: () => _test(settings)),
              ], 16)),
            ),
            const PbBanner(
              inset: true,
              tone: BannerTone.info,
              icon: LucideIcons.printer,
              title: 'Printing from this phone',
              text: "Choose your label printer and its label size on Android's print screen. Is it not listed there? Open the order, choose Share label and print the picture from the printer's own app.",
            ),
          ],
        ],
      ],
    );
  }
}

/// The label as it prints, to scale, on the sunken surface.
class LabelPreview extends StatelessWidget {
  const LabelPreview({super.key, required this.settings, this.label = LabelContent.sample});
  final LabelSettings settings;
  final LabelContent label;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    return Semantics(
      label: 'Example label: order ${label.ref}, ${label.customer}, pickup code ${label.code.split('').join(' ')}',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: p.surfaceSunken, borderRadius: BorderRadius.circular(context.radii.tile)),
        alignment: Alignment.center,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 300, maxHeight: 240),
          child: AspectRatio(
            aspectRatio: settings.widthMm / settings.heightMm,
            child: DecoratedBox(
              decoration: const BoxDecoration(boxShadow: [BoxShadow(color: Color(0x33101828), blurRadius: 3, offset: Offset(0, 1))]),
              child: CustomPaint(painter: LabelPainter(label, widthMm: settings.widthMm, heightMm: settings.heightMm)),
            ),
          ),
        ),
      ),
    );
  }
}

/// Settings → Shop → Pickup labels.
class PickupLabelsRow extends ConsumerWidget {
  const PickupLabelsRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(labelSettingsProvider).value;
    return ListRow(
      icon: LucideIcons.tag,
      iconTone: TileTone.brand,
      title: 'Pickup labels',
      subtitle: 'The pickup code on a sticker for each package',
      value: settings == null ? null : (settings.enabled ? 'On' : 'Off'),
      onPressed: () => context.push('/pickup-labels'),
    );
  }
}
