import '../../core/theme/app_theme.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_error.dart';
import '../../core/theme/tokens.dart';
import '../../features/auth/auth_api.dart';
import '../../ui/ui.dart';
import 'code_input.dart';

/// Proof of each address verified in this sign-up, so a refused signup (a taken username, say) can be sent again
/// without a new code while the server still accepts the token (30 minutes; kept 25 here).
final _verified = <String, ({String token, DateTime until})>{};

/// The verified-email token for [email]: a code is emailed and checked in a sheet first (signup can't run without
/// it). Null when the sheet is closed. The code request's own refusals (an address with an account, too many
/// codes) are thrown as [ApiError], for the form to show like any other signup error.
Future<String?> verifySignupEmail(BuildContext context, WidgetRef ref, String email) async {
  final key = email.trim().toLowerCase();
  final known = _verified[key];
  if (known != null && known.until.isAfter(DateTime.now())) return known.token;

  final api = ref.read(authApiProvider);
  final first = await api.sendSignupEmailCode(email.trim());
  if (!context.mounted) return null;
  final token = await showPbSheet<String>(
    context,
    title: 'Check your email',
    builder: (sheetContext) => _EmailCodeBody(email: email.trim(), first: first),
  );
  if (token != null) _verified[key] = (token: token, until: DateTime.now().add(const Duration(minutes: 25)));
  return token;
}

/// After the account exists its token is spent: forget it.
void forgetVerifiedSignupEmail(String email) => _verified.remove(email.trim().toLowerCase());

/// Tests start without remembered addresses.
@visibleForTesting
void resetVerifiedSignupEmails() => _verified.clear();

/// Six code boxes that check the code as the last digit goes in; "Send a new code" once the wait is over.
class _EmailCodeBody extends ConsumerStatefulWidget {
  const _EmailCodeBody({required this.email, required this.first});
  final String email;
  final SignupEmailCode first;

  @override
  ConsumerState<_EmailCodeBody> createState() => _EmailCodeBodyState();
}

class _EmailCodeBodyState extends ConsumerState<_EmailCodeBody> {
  late SignupEmailCode _sent = widget.first;
  late DateTime _resendAt = DateTime.now().add(widget.first.resendAfter);
  Timer? _tick;
  String _code = '';
  String? _error;
  String? _note;
  bool _busy = false;
  int _shake = 0;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  int get _wait => _resendAt.difference(DateTime.now()).inSeconds.clamp(0, 3600);

  Future<void> _check([String? value]) async {
    final code = value ?? _code;
    if (_busy || code.length != 6) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final token = await ref.read(authApiProvider).verifySignupEmailCode(_sent.verificationId, code);
      Haptics.success();
      if (mounted) Navigator.of(context).pop(token);
    } on ApiError catch (error) {
      if (!mounted) return;
      Haptics.error();
      setState(() {
        _code = '';
        _error = error.message;
        _shake++;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resend() async {
    if (_busy || _wait > 0) return;
    setState(() {
      _busy = true;
      _error = null;
      _note = null;
    });
    try {
      final sent = await ref.read(authApiProvider).sendSignupEmailCode(widget.email);
      if (!mounted) return;
      setState(() {
        _sent = sent;
        _resendAt = DateTime.now().add(sent.resendAfter);
        _code = '';
        _note = 'We sent a new code. The earlier one no longer works.';
      });
    } on ApiError catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: context.gutter,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          PbText('We sent a 6-digit code to ${widget.email}. Enter it to confirm the address and create your account.',
              variant: TextVariant.callout, tone: TextTone.textSecondary),
          const SizedBox(height: 20),
          Shake(
            trigger: _shake,
            child: CodeInput(value: _code, onChanged: (value) => setState(() => _code = value), onComplete: _check, error: _error != null, autofocus: true),
          ),
          if (_error != null) ...[const SizedBox(height: 12), PbBanner(tone: BannerTone.danger, text: _error!)],
          if (_note != null && _error == null) ...[const SizedBox(height: 12), PbBanner(tone: BannerTone.info, text: _note!)],
          const SizedBox(height: 20),
          PbButton(label: 'Verify email', size: ButtonSize.lg, fullWidth: true, loading: _busy, onPressed: _code.length == 6 ? _check : null),
          const SizedBox(height: 8),
          PbButton(
            label: _wait > 0 ? 'Send a new code in $_wait s' : 'Send a new code',
            variant: ButtonVariant.plain,
            fullWidth: true,
            onPressed: _wait > 0 || _busy ? null : _resend,
          ),
          const SizedBox(height: 4),
          const PbText("Can't find it? Check spam, or close this and correct the email address.",
              variant: TextVariant.footnote, tone: TextTone.textTertiary, align: TextAlign.center),
        ]),
      );
}
