import 'package:flutter/widgets.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/json.dart';
import '../../../core/auth/jwt.dart' show Role;
import '../../../core/auth/session.dart';
import '../../../features/offline/offline.dart';
import '../../../features/orders/common.dart';
import '../../../ui/ui.dart';

/// Whether this account gets its news by email too (`email_enabled`, GET and PUT /notifications/preferences/me).
class EmailsEnabled extends AsyncNotifier<bool> {
  static const _path = '/notifications/preferences/me';

  bool _read(Object? answer) => asBool(asJson(answer)['email_enabled']) ?? true;

  @override
  Future<bool> build() async => _read(await ref.watch(apiClientProvider).get(_path));

  /// Shown at once, and taken back when the server refuses it.
  Future<void> set(bool on) async {
    final before = state;
    state = AsyncData(on);
    try {
      final saved = _read(await ref.read(apiClientProvider).put(_path, {'email_enabled': on}));
      if (ref.mounted) state = AsyncData(saved);
    } catch (error) {
      if (ref.mounted) state = before;
      toastApiError(error);
    }
  }
}

final emailsEnabledProvider = AsyncNotifierProvider<EmailsEnabled, bool>(EmailsEnabled.new);

/// Settings → Preferences → Emails. Emails about the account's security always go out.
class EmailsRow extends ConsumerWidget {
  const EmailsRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final on = ref.watch(emailsEnabledProvider).value;
    return ListRow(
      icon: LucideIcons.mail,
      iconTone: TileTone.brand,
      title: 'Emails',
      subtitle: '${ref.watch(sessionProvider).role == Role.vendor ? 'Orders, messages and payouts' : 'Orders, refunds and messages'}. Security emails always go out.',
      trailing: PbSwitch(semanticLabel: 'Emails', value: on ?? true, onChanged: on == null || !isOnline(ref) ? null : ref.read(emailsEnabledProvider.notifier).set),
    );
  }
}
