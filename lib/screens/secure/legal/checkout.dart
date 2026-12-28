
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/api/json.dart';
import '../../../core/sealed/sealed.dart';
import '../../../features/checkout/checkout_state.dart';
import '../../../features/checkout/rules.dart' show isLegalService;
import 'api.dart';
import 'documents.dart';

// expoPrintbotApp lib/legal-docs/checkout.ts: the order's legal document in the checkout draft.
//
// The draft file carries the document's kind and version (`DraftFile.sealed`, saved with the draft as in the Expo store).
// The document itself goes into the checkout draft as an uploaded file through the checkout controller's public calls
// (`addFile`, `updateFile`, `removeFile`), so quote and checkout price it by its page count, as in the Expo app.

/// What every order screen and the API call it (the real name is inside the encrypted document).
const legalDocumentName = 'Legal document';

class SealedDraftRef {
  const SealedDraftRef({required this.kind, required this.version});
  final SealedKind kind;
  final int version;

  Json toJson() => {'kind': kind.wire, 'version': version};
  static SealedDraftRef? fromJson(Object? json) {
    final map = asJson(json);
    final kind = SealedKind.fromWire(map['kind']);
    return kind == null ? null : SealedDraftRef(kind: kind, version: asInt(map['version']) ?? 1);
  }
}

/// Draft-file key → its legal document's kind and version, read from the draft's files (`DraftFile.sealed`).
final legalDraftProvider = Provider<Map<String, SealedDraftRef>>((ref) => {
      for (final file in ref.watch(checkoutProvider.select((draft) => draft.files)))
        if (file.sealed case final sealed?)
          if (SealedKind.fromWire(sealed.kind) case final kind?) file.key: SealedDraftRef(kind: kind, version: sealed.version),
    });

/// Default print settings when the shop's catalog isn't loaded (the Expo fallback).
const fallbackLegalSettings = PrintSettings(color: 'bw', copies: 1, sides: 'single');

UploadedInfo _uploaded(SealedFile file) => UploadedInfo(
      fileId: file.fileId,
      fileType: 'pdf',
      mimeType: 'application/pdf',
      originalName: legalDocumentName,
      size: file.size,
      pageCount: file.pageCount,
      previewUrl: '',
      expiresAt: file.expiresAt,
    );

/// Puts a saved legal document into the checkout draft (or updates the one there after an edit), like an uploaded
/// file: its id goes to quote and checkout, its page count prices it. A different document replaces the draft's.
///
/// A new document is saved for one shop ([vendorId]). When the customer has moved on to another order meanwhile, it isn't
/// put in that one (nothing else can print it) but deleted.
void attachLegalDocument(Ref ref, SealedFile file, PrintSettings settings, {String? vendorId}) {
  final checkout = ref.read(checkoutProvider.notifier);
  final order = ref.read(checkoutProvider);
  if (vendorId != null && (order.vendor?.id != vendorId || !isLegalService(order.serviceType))) {
    ref.read(legalDocsProvider).deleteQuietly(file.fileId);
    return;
  }
  final existing = legalDraftFile(ref.read(checkoutProvider).files);
  final uploaded = _uploaded(file);
  final sealed = DraftSealed(kind: file.kind.wire, version: file.version);
  // A written document prints on the paper it's laid out for, also after an edit that changed it.
  PrintSettings kept(PrintSettings before) => file.kind == SealedKind.text && settings.pageSize != null ? before.copyWith(pageSize: settings.pageSize) : before;

  if (existing != null && existing.uploaded?.fileId == file.fileId) {
    checkout.updateFile(existing.key, (f) => f.copyWith(uploaded: uploaded, size: file.size, status: UploadStatus.uploaded, error: null, progress: 1, sealed: sealed, settings: kept(f.settings)));
    return;
  }
  if (existing != null) {
    // One legal document per order: a new one replaces (and deletes) the one saved before.
    checkout.removeFile(existing.key);
    final previousId = existing.uploaded?.fileId;
    if (previousId != null) ref.read(legalDocsProvider).deleteQuietly(previousId);
  }
  final key = const Uuid().v4();
  checkout.addFile(DraftFile(
    key: key,
    kind: DraftFileKind.document,
    name: legalDocumentName,
    mimeType: 'application/pdf',
    size: file.size,
    localPath: '',
    status: UploadStatus.uploaded,
    progress: 1,
    uploaded: uploaded,
    settings: existing == null ? settings : kept(existing.settings),
    sealed: sealed,
  ));
}

/// Takes the legal document out of the draft and deletes it on the server (a draft nobody ordered).
Future<void> discardLegalDocument(Ref ref, DraftFile draft) async {
  ref.read(checkoutProvider.notifier).removeFile(draft.key);
  final fileId = draft.uploaded?.fileId;
  if (fileId != null) await ref.read(legalDocsProvider).deleteQuietly(fileId);
}

/// [attachLegalDocument] and [discardLegalDocument] from a widget.
final legalCheckoutProvider = Provider<LegalCheckout>((ref) => LegalCheckout(ref));

class LegalCheckout {
  LegalCheckout(this.ref);
  final Ref ref;

  DraftFile? get draftFile => legalDraftFile(ref.read(checkoutProvider).files);
  SealedDraftRef? sealedOf(DraftFile file) => ref.read(legalDraftProvider)[file.key];
  void attach(SealedFile file, PrintSettings settings, {String? vendorId}) => attachLegalDocument(ref, file, settings, vendorId: vendorId);
  Future<void> discard(DraftFile draft) => discardLegalDocument(ref, draft);
}
