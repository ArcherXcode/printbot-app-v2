import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_theme.dart';
import '../../core/theme/tokens.dart';
import '../../ui/ui.dart';

/// The line at the foot of the signed-out screens: "By signing in, you agree to our Terms of Service
/// and Privacy Policy.", each opening its page. [action] is what the person does by agreeing.
class LegalFooter extends StatefulWidget {
  const LegalFooter({super.key, required this.action});

  /// How the sentence starts: "By signing in".
  final String action;

  @override
  State<LegalFooter> createState() => _LegalFooterState();
}

class _LegalFooterState extends State<LegalFooter> {
  late final _terms = TapGestureRecognizer()..onTap = () => context.push('/legal/terms');
  late final _privacy = TapGestureRecognizer()..onTap = () => context.push('/legal/privacy');

  @override
  void dispose() {
    _terms.dispose();
    _privacy.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final link = PbText.styleOf(context, TextVariant.caption, color: p.link);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 320),
      child: Text.rich(
        TextSpan(children: [
          TextSpan(text: '${widget.action}, you agree to our '),
          // No-break spaces: a document's name stays on one line.
          TextSpan(text: 'Terms\u00A0of\u00A0Service', style: link, recognizer: _terms),
          const TextSpan(text: ' and '),
          TextSpan(text: 'Privacy\u00A0Policy', style: link, recognizer: _privacy),
          const TextSpan(text: '.'),
        ]),
        textAlign: TextAlign.center,
        style: PbText.styleOf(context, TextVariant.caption, color: p.textTertiary),
      ),
    );
  }
}

/// The last line of Settings.
class CopyrightLine extends StatelessWidget {
  const CopyrightLine({super.key});

  @override
  Widget build(BuildContext context) =>
      PbText('© ${DateTime.now().year} Madhusons Group. All rights reserved.', variant: TextVariant.caption, tone: TextTone.textTertiary, align: TextAlign.center);
}
