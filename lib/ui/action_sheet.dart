import 'package:flutter/material.dart';

import '../core/theme/tokens.dart';
import 'containers.dart';
import 'foundation.dart';
import 'sheet.dart';

class SheetOption {
  const SheetOption(this.label, this.onPressed, {this.destructive = false});
  final String label;
  final VoidCallback onPressed;
  final bool destructive;
}

/// A row's secondary actions (expoPrintbotApp lib/actionSheet.ts on Android, drawn by components/ActionSheetHost.tsx):
/// a sheet with the message and every option as a row, Cancel in the header. Back and a tap outside close it without
/// choosing; an option closes the sheet first, then runs (so a sheet or dialog it opens isn't stacked on this one).
Future<void> showActionSheet(BuildContext context, {String? title, String? message, required List<SheetOption> options}) async {
  if (options.isEmpty) return;
  final chosen = await showPbSheet<SheetOption>(
    context,
    title: title,
    builder: (sheetContext) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
      if (message != null && message.isNotEmpty) Padding(padding: const EdgeInsets.symmetric(horizontal: 20), child: PbText(message, variant: TextVariant.subhead, tone: TextTone.textSecondary)),
      ListSection(children: [
        for (final option in options) ListRow(title: option.label, destructive: option.destructive, chevron: false, onPressed: () => Navigator.of(sheetContext).pop(option)),
      ]),
    ], 24)),
  );
  chosen?.onPressed();
}
