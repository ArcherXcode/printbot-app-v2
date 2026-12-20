import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api/api_error.dart';
import '../../core/api/json.dart';
import '../../core/auth/session.dart';
import '../../core/config.dart';
import '../../core/theme/app_theme.dart';
import '../../core/format.dart';
import '../../ui/ui.dart';

const _kindLabels = {'sale': 'Tax invoice', 'sale_credit': 'Credit note', 'fees': 'Fees invoice', 'fees_credit': 'Fees credit note'};

/// Opens a GST document's PDF (expoPrintbotApp lib/assetHooksApis/invoices/hooks.ts `useOpenInvoice`): every tap asks
/// for a fresh signed link (`POST /invoices/:id/link`, valid 5 minutes, so the token never leaves the app) and opens
/// it in the in-app browser, whose viewer has its own Share and Save. For every role (the customer's order, the shop's
/// ticket and payouts, admin).
Future<void> openInvoice(WidgetRef ref, String invoiceId) async {
  try {
    final data = asJson(await ref.read(apiClientProvider).post('/invoices/${Uri.encodeComponent(invoiceId)}/link'));
    final link = Uri.parse(AppConfig.resolveApiUrl(asString(data['url']) ?? ''));
    final opened = await launchUrl(link, mode: LaunchMode.inAppBrowserView).catchError((_) => false) || await launchUrl(link, mode: LaunchMode.externalApplication).catchError((_) => false);
    if (!opened) Toasts.error("Couldn't open the invoice", description: ApiError.fallbackMessage);
  } catch (error) {
    Toasts.error("Couldn't open the invoice", description: asApiError(error).message);
  }
}

/// One GST document (expoPrintbotApp components/invoices/InvoiceRows.tsx `InvoiceRow`): what it is, its number, date
/// and total. Tapping opens the PDF.
class InvoiceRow extends StatelessWidget {
  const InvoiceRow({super.key, required this.invoice, required this.opening, required this.onOpen, this.subtitle, this.format});
  final Json invoice;
  final bool opening;
  final ValueChanged<String> onOpen;

  /// Replaces the "date · total" line (payout rows have neither).
  final String? subtitle;
  final String Function(Object? value)? format;

  @override
  Widget build(BuildContext context) {
    final kind = asString(invoice['kind']) ?? '';
    final label = _kindLabels[kind] ?? 'GST document';
    final number = asString(invoice['number']) ?? '';
    final meta = subtitle ??
        [formatDate(invoice['issued_at']), invoice['total'] != null ? (format ?? formatPrice)(invoice['total']) : null].whereType<String>().join(' · ');
    return ListRow(
      icon: kind.endsWith('_credit') ? LucideIcons.file_minus : LucideIcons.receipt_indian_rupee,
      iconTone: TileTone.neutral,
      title: label,
      subtitle: meta.isEmpty ? null : meta,
      value: number,
      monoValue: true,
      trailing: opening ? SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: context.pb.textTertiary)) : null,
      chevron: opening ? false : null,
      onPressed: () => onOpen(asString(invoice['id']) ?? ''),
      semanticLabel: [label, number, if (meta.isNotEmpty) meta].join(', '),
      semanticHint: 'Opens the PDF',
    );
  }
}

/// An order's sale invoice and any credit note, one row each (nothing until the order is collected).
class InvoiceSection extends ConsumerStatefulWidget {
  const InvoiceSection({super.key, required this.invoices, this.footer, this.format});
  final List<Json> invoices;
  final String? footer;
  final String Function(Object? value)? format;

  @override
  ConsumerState<InvoiceSection> createState() => _InvoiceSectionState();
}

class _InvoiceSectionState extends ConsumerState<InvoiceSection> {
  String? _opening;

  Future<void> _open(String invoiceId) async {
    if (_opening != null) return;
    setState(() => _opening = invoiceId);
    await openInvoice(ref, invoiceId);
    if (mounted) setState(() => _opening = null);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.invoices.isEmpty) return const SizedBox.shrink();
    return ListSection(header: 'GST invoice', footer: widget.footer, children: [
      for (final invoice in widget.invoices)
        InvoiceRow(key: ValueKey(invoice['id']), invoice: invoice, format: widget.format, opening: _opening == asString(invoice['id']), onOpen: _open),
    ]);
  }
}
