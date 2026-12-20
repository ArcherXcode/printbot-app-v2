import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_error.dart';
import '../../../core/api/json.dart';
import '../../../core/format.dart';
import '../../../core/sealed/sealed.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../features/orders/common.dart' show screenIsLive;
import '../../../ui/ui.dart';
import '../../customer/orders/order_format.dart' show describeItemSettings;
import '../legal/actions.dart';
import '../legal/api.dart';

const legalItemTitle = 'Legal document · end-to-end encrypted';

/// "24 Oct, 3:42 pm" from an ISO date, or null (expoPrintbotApp lib/format.ts `formatDateTime`).
String? formatDateTimeOf(String? raw) {
  final parsed = raw == null ? null : DateTime.tryParse(raw);
  return parsed == null ? null : formatDateTime(parsed);
}

/// "Last edited by the shop 24 Oct, 3:42 pm" from the viewer's side.
String? editedLine(String? editedBy, String? editedAt, String audience) {
  final when = formatDateTimeOf(editedAt);
  if (editedBy == null || when == null) return null;
  if (editedBy == (audience == 'customer' ? 'customer' : 'shop')) return 'Last edited by you $when';
  return 'Last edited by ${editedBy == 'shop' ? 'the shop' : 'the customer'} $when';
}

/// A legal document on an order (customer's order screen or the shop's print ticket) (expoPrintbotApp
/// components/legal-docs/LegalDocumentItem.tsx): what's printed, who edited it last, Open, and Edit / Replace PDF while
/// it can still change (otherwise why not). Lives in a ListSection (or a card on the ticket, [framed]); the content is
/// never shown here, only after it's opened on a set-up device. While it can change, it checks every 20 s.
class LegalDocumentItem extends ConsumerStatefulWidget {
  const LegalDocumentItem({super.key, required this.item, required this.audience, this.separator = false, this.framed = false});

  /// The order item (`OrderItem`): `file_id`, `file_available`, `page_count`, `settings`, `sealed_kind`.
  final Json item;

  /// "customer" or "shop".
  final String audience;
  final bool separator, framed;

  @override
  ConsumerState<LegalDocumentItem> createState() => _LegalDocumentItemState();
}

class _LegalDocumentItemState extends ConsumerState<LegalDocumentItem> {
  Timer? _poll;

  String? get _fileId => asString(widget.item['file_id']);
  bool get _available => widget.item['file_available'] != false && _fileId != null;

  @override
  void initState() {
    super.initState();
    // On an order, the other side may edit it while it's still editable: keep "last edited" fresh.
    _poll = Timer.periodic(const Duration(seconds: 20), (_) {
      final id = _fileId;
      if (!mounted || id == null || !_available || !screenIsLive(context)) return;
      if (ref.read(legalFileProvider(id)).value?.canEdit == true) ref.invalidate(legalFileProvider(id));
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final item = widget.item;
    final fileId = _fileId;
    final meta = _available && fileId != null ? ref.watch(legalFileProvider(fileId)) : null;
    final file = meta?.value;
    final replacingId = ref.watch(legalReplacingProvider);
    final settings = describeItemSettings(item['settings'], item['page_count'], true);
    final kind = file?.kind ?? (item['sealed_kind'] == 'pdf' ? SealedKind.pdf : SealedKind.text);
    final metaError = meta?.error;
    final gone = !_available || (metaError is ApiError && metaError.status == 404);
    final edited = file != null ? editedLine(file.editedBy, file.editedAt, widget.audience) : null;
    final pages = asInt(item['page_count']);
    final notes = asString(asJson(item['settings'])['notes']);

    Widget inline(IconData icon, String text, TextTone tone, {double size = 14}) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: const EdgeInsets.only(top: 2), child: Icon(icon, size: size, color: tone.of(p))),
          const SizedBox(width: 6),
          Expanded(child: PbText(text, variant: TextVariant.footnote, tone: tone)),
        ]);

    final List<Widget?> status;
    if (gone) {
      status = [
        inline(
          LucideIcons.triangle_exclamation_point,
          widget.audience == 'shop' && _available ? "You can't open it any more: the order has moved on." : 'Deleted for privacy after 24 hours (or once the order was done).',
          TextTone.warningText,
          size: 16,
        ),
      ];
    } else if (meta != null && meta.isLoading && file == null) {
      status = [Align(alignment: Alignment.centerLeft, child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: p.textTertiary)))];
    } else {
      status = [
        if (edited != null) PbText(edited, variant: TextVariant.footnote, tone: TextTone.textSecondary),
        Row(children: [
          Expanded(
            child: PbButton(
              label: 'Open',
              icon: LucideIcons.eye,
              variant: ButtonVariant.tinted,
              fullWidth: true,
              onPressed: fileId == null ? null : () => LegalDocActions.open(context, fileId),
            ),
          ),
          if (file?.canEdit == true) ...[
            const SizedBox(width: 8),
            Expanded(
              child: PbButton(
                label: kind == SealedKind.pdf ? 'Replace PDF' : 'Edit',
                icon: kind == SealedKind.pdf ? LucideIcons.replace : LucideIcons.file_pen,
                variant: ButtonVariant.tinted,
                fullWidth: true,
                loading: replacingId == fileId,
                onPressed: () => LegalDocActions.edit(context, fileId!, kind, onSaved: () => ref.invalidate(legalFileProvider(fileId))),
              ),
            ),
          ],
        ]),
        if (file != null && !file.canEdit && file.lockReason != null) inline(LucideIcons.lock_keyhole, file.lockReason!, TextTone.textTertiary),
        if (file != null && file.canEdit && file.paidPages != null)
          PbText('Edits must fit in the ${pluralize(file.paidPages!, 'page')} paid for.', variant: TextVariant.footnote, tone: TextTone.textTertiary),
      ];
    }

    final body = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
      Row(children: [
        const IconTile(LucideIcons.file_lock, tone: TileTone.legal, size: 40),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const PbText(legalItemTitle, variant: TextVariant.bodyStrong),
            PbText([kind == SealedKind.pdf ? 'PDF' : 'Written document', if (pages != null && pages > 0) pluralize(pages, 'page')].join(' · '), variant: TextVariant.footnote, tone: TextTone.textSecondary),
          ]),
        ),
      ]),
      if (settings.isNotEmpty)
        Semantics(
          container: true,
          label: 'Print settings: ${settings.join(', ')}',
          excludeSemantics: true,
          child: Wrap(spacing: 6, runSpacing: 6, children: [
            for (final part in settings)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(color: p.surfaceSunken, borderRadius: BorderRadius.circular(8)),
                child: PbText(part, variant: TextVariant.footnoteStrong, tabular: true),
              ),
          ]),
        ),
      if (notes != null && notes.isNotEmpty) PbText('Note: $notes', variant: TextVariant.footnote, tone: TextTone.textSecondary),
      ...status,
      if (widget.audience == 'shop' && !gone) inline(LucideIcons.monitor_smartphone, 'Print it from the PrintBot web app on the shop computer.', TextTone.textTertiary),
    ], 10));

    return ColoredBox(
      color: widget.framed ? Colors.transparent : p.surface,
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(padding: widget.framed ? EdgeInsets.zero : const EdgeInsets.symmetric(horizontal: 16, vertical: 14), child: body),
        if (widget.separator) Container(height: 0.6, margin: const EdgeInsets.only(left: 16), color: p.border),
      ]),
    );
  }
}
