import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_theme.dart';
import '../../core/theme/tokens.dart';
import '../../features/auth/google_sign_in.dart';
import '../../ui/ui.dart';
import 'auth_scaffold.dart';

/// Create an account (expoPrintbotApp app/(public)/signupSelect.tsx): print, or register a print shop. After "Continue
/// with Google" on the sign-in screen for a Google account PrintBot doesn't know, it says the sign-up is with Google
/// (the next form has no password).
class SignupSelectScreen extends ConsumerWidget {
  const SignupSelectScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => AuthScaffold(
        back: true,
        agreeing: 'By signing up',
        title: 'Create your account',
        subtitle: 'How will you use PrintBot?',
        footer: [
          // Coming from Google, the notice above has the way back.
          if (freshGoogleSignup(ref) == null) Wrap(alignment: WrapAlignment.center, crossAxisAlignment: WrapCrossAlignment.center, spacing: 6, children: [
            const PbText('Already have an account?', variant: TextVariant.callout, tone: TextTone.textSecondary),
            TextLink('Sign in', variant: TextVariant.calloutStrong, onPressed: () => context.go('/login')),
          ]),
        ],
        children: [
          if (freshGoogleSignup(ref) != null) GoogleSignupNotice(onCancel: () => ref.read(googleSignupProvider.notifier).cancel(), choosing: true),
          StaggeredIn(
            index: 0,
            child: ChoiceCard(
              icon: LucideIcons.printer,
              tone: TileTone.documents,
              title: 'I want to print',
              body: 'Documents, photos and more at shops near you.',
              onPressed: () => context.push('/signup/user'),
            ),
          ),
          StaggeredIn(
            index: 1,
            child: ChoiceCard(
              icon: LucideIcons.store,
              tone: TileTone.brand,
              title: 'I own a print shop',
              body: 'Take orders from customers nearby. Takes about 5 minutes.',
              onPressed: () => context.push('/signup/vendor'),
            ),
          ),
        ],
      );
}

/// One choice card: icon tile, title, one line, chevron. Pressed, it takes the brand ring and tint.
class ChoiceCard extends StatelessWidget {
  const ChoiceCard({super.key, required this.icon, required this.tone, required this.title, required this.body, required this.onPressed});
  final IconData icon;
  final TileTone tone;
  final String title, body;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    return PressableScale(
      semanticLabel: '$title. $body',
      excludeChildSemantics: true,
      onPressed: () {
        Haptics.select();
        onPressed();
      },
      builder: (context, pressed, child) => AnimatedContainer(
        duration: const Duration(milliseconds: 100),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: pressed ? p.accentSubtle : p.surface,
          borderRadius: BorderRadius.circular(context.radii.card),
          border: Border.all(color: pressed ? p.accent : p.border, width: 1.5),
        ),
        child: child,
      ),
      child: Row(children: [
        IconTile(icon, tone: tone, size: 48, iconSize: 24),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            PbText(title, variant: TextVariant.headline),
            const SizedBox(height: 2),
            PbText(body, variant: TextVariant.subhead, tone: TextTone.textSecondary),
          ]),
        ),
        const SizedBox(width: 14),
        Icon(LucideIcons.chevron_right, size: 20, color: p.textTertiary),
      ]),
    );
  }
}

/// Above the sign-up form (and the choice before it) while a Google sign-up is being finished
/// (reactPrintbotDashboard GoogleSignup.tsx `GoogleSignupNotice`).
class GoogleSignupNotice extends StatelessWidget {
  const GoogleSignupNotice({super.key, required this.onCancel, this.choosing = false, this.email});
  final VoidCallback onCancel;

  /// The address Google vouches for, which the form doesn't ask for.
  final String? email;

  /// Before the customer-or-shop choice.
  final bool choosing;

  @override
  Widget build(BuildContext context) => PbBanner(
        tone: BannerTone.info,
        icon: LucideIcons.user_check,
        title: email == null ? 'Signing up with Google' : 'Signing up as $email',
        text: choosing
            ? 'Next, your details. No password needed.'
            : 'Fill in your details. No password needed.',
        actionLabel: 'Use a password instead',
        onAction: onCancel,
      );
}
