import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/preferences.dart';
import '../../core/theme/tokens.dart';
import '../../ui/ui.dart';
import 'auth_scaffold.dart';

const _steps = [
  ('Upload and choose', 'Add a PDF, Word file or photo. The usual settings are picked for you.', LucideIcons.file_up, TileTone.documents),
  ('Pay securely', "Full refund if the shop can't print it in time.", LucideIcons.shield_check, TileTone.success),
  ('Collect with your code', 'Show the 6-digit pickup code at the counter.', LucideIcons.ticket, TileTone.brand),
];

/// First launch (expoPrintbotApp app/(public)/gettingStarted.tsx): what PrintBot does in three steps, then sign up
/// or sign in. Leaving it either way marks it seen, so later launches open on sign-in.
class WelcomeScreen extends ConsumerWidget {
  const WelcomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => AuthScaffold(
        hero: true,
        brandTitle: 'Print at a shop near you.',
        brandSubtitle: 'Send the file from your phone, pay in the app and collect it in minutes.',
        title: 'How it works',
        footer: const [LegalNote()],
        children: [
          Column(children: [
            for (var i = 0; i < _steps.length; i++) ...[
              if (i > 0) const SizedBox(height: 18),
              StaggeredIn(
                index: i,
                child: Semantics(
                  container: true,
                  label: 'Step ${i + 1}: ${_steps[i].$1}. ${_steps[i].$2}',
                  excludeSemantics: true,
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    IconTile(_steps[i].$3, tone: _steps[i].$4, size: 44, iconSize: 22),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        PbText(_steps[i].$1, variant: TextVariant.headline),
                        const SizedBox(height: 2),
                        PbText(_steps[i].$2, variant: TextVariant.subhead, tone: TextTone.textSecondary),
                      ]),
                    ),
                  ]),
                ),
              ),
            ],
          ]),
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              PbButton(
                label: 'Create an account',
                size: ButtonSize.lg,
                fullWidth: true,
                onPressed: () {
                  ref.read(welcomeSeenProvider.notifier).markSeen();
                  context.push('/signup');
                },
              ),
              const SizedBox(height: 10),
              PbButton(
                label: 'Sign in',
                size: ButtonSize.lg,
                variant: ButtonVariant.secondary,
                fullWidth: true,
                onPressed: () {
                  ref.read(welcomeSeenProvider.notifier).markSeen();
                  context.go('/login');
                },
              ),
            ]),
          ),
        ],
      );
}
