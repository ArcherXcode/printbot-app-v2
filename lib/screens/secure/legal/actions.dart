import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/sealed/sealed.dart';
import '../../../ui/ui.dart';
import 'checkout.dart';
import 'documents.dart';
import 'memory.dart';
import 'pdf.dart';

/// The PDF being replaced right now (its file id), for the spinner on its Replace PDF button.
class LegalReplacing extends Notifier<String?> {
  @override
  String? build() => null;
  void set(String? fileId) => state = fileId;
}

final legalReplacingProvider = NotifierProvider<LegalReplacing, String?>(LegalReplacing.new);

/// Open and Edit for a legal document, wherever it's listed (checkout, the order, the shop's ticket, the viewer)
/// (expoPrintbotApp lib/legal-docs/useLegalDocActions.ts). Edit opens the editor for a written document; an uploaded
/// PDF is edited by picking a new PDF to replace it.
abstract final class LegalDocActions {
  static void open(BuildContext context, String fileId) => context.push('/sealed/${Uri.encodeComponent(fileId)}');

  static Future<void> edit(BuildContext context, String fileId, SealedKind kind, {VoidCallback? onSaved}) async {
    if (kind == SealedKind.text) {
      context.push('/document-editor?fileId=${Uri.encodeComponent(fileId)}');
      return;
    }
    // The container, not the widget's ref: the replace goes on if the screen is left meanwhile.
    final ref = ProviderScope.containerOf(context, listen: false);
    PickedPdf? picked;
    try {
      picked = await pickLegalPdf();
    } catch (error) {
      if (context.mounted) await notify(context, "Couldn't use that file", error is PdfPickError ? error.message : 'Please try again.');
      return;
    }
    if (picked == null) return;
    final replacing = ref.read(legalReplacingProvider.notifier);
    replacing.set(fileId);
    try {
      final saved = await ref.read(legalDocsProvider).replaceLegalPdf(fileId, picked);
      ref.read(legalDocNamesProvider.notifier).remember(saved.fileId, picked.name);
      final legalCheckout = ref.read(legalCheckoutProvider);
      final draft = legalCheckout.draftFile;
      if (draft?.uploaded?.fileId == saved.fileId) legalCheckout.attach(saved, draft!.settings);
      Haptics.success();
      Toasts.success('PDF replaced', description: '${saved.pageCount} ${saved.pageCount == 1 ? 'page' : 'pages'}, encrypted and saved.');
      onSaved?.call();
    } catch (error) {
      Haptics.error();
      final mapped = ref.read(legalDocsProvider).mapError(error);
      if (context.mounted) await notify(context, mapped.code == LegalDocErrorCode.versionConflict ? 'Someone else saved first' : "Couldn't replace the PDF", mapped.message);
    } finally {
      replacing.set(null);
    }
  }
}
