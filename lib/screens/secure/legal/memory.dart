import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/session.dart';
import '../../../core/sealed/sealed.dart';

/// Document names known on this phone during this app run (a written document's title or a PDF's file name), so
/// checkout can say "Rental agreement" instead of "Legal document" (expoPrintbotApp lib/legal-docs/memory.ts). In
/// memory only: names are part of the encrypted document, so they are never persisted or sent. Cleared when the
/// session ends.
class LegalDocNames extends Notifier<Map<String, String>> {
  @override
  Map<String, String> build() {
    ref.listen(sessionProvider.select((s) => s.status), (previous, next) {
      if (previous == SessionStatus.signedIn && next != SessionStatus.signedIn) state = const {};
    });
    return const {};
  }

  void remember(String fileId, String? name) {
    final clean = name?.trim() ?? '';
    if (clean.isEmpty) return;
    state = {...state, fileId: clean};
  }

  void clear() => state = const {};
}

final legalDocNamesProvider = NotifierProvider<LegalDocNames, Map<String, String>>(LegalDocNames.new);

/// What to call a document on screen: its name, else its first title or heading, else "Legal document".
String documentDisplayName(SealedDocument doc) {
  switch (doc) {
    case PdfDocument():
      final name = doc.name.trim();
      return name.isEmpty ? 'Legal document' : name;
    case TextDocument():
      final heading = doc.blocks.where((b) => (b.type == BlockType.title || b.type == BlockType.heading) && b.text.trim().isNotEmpty).firstOrNull;
      final title = doc.title.trim();
      final name = title.isNotEmpty ? title : (heading != null ? heading.text.trim().split('\n').first : '');
      final display = name.isEmpty ? 'Legal document' : name;
      return display.length > 120 ? display.substring(0, 120) : display;
  }
}
