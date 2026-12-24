import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/preferences.dart';

/// Settings → Scrolling: whether the tab bar and the page header slide away while scrolling down. Both on unless
/// switched off. Kept on the phone like the appearance, and not cleared at sign-out.
typedef HideBars = ({bool tabBar, bool header});

class HideBarsController extends Notifier<HideBars> {
  static const tabBarKey = 'printbot.hide-tab-bar', headerKey = 'printbot.hide-header';

  @override
  HideBars build() {
    final saved = ref.read(preferencesProvider);
    return (tabBar: saved.getBool(tabBarKey) ?? true, header: saved.getBool(headerKey) ?? true);
  }

  void setTabBar(bool hide) {
    state = (tabBar: hide, header: state.header);
    ref.read(preferencesProvider).setBool(tabBarKey, hide);
  }

  void setHeader(bool hide) {
    state = (tabBar: state.tabBar, header: hide);
    ref.read(preferencesProvider).setBool(headerKey, hide);
  }
}

final hideBarsProvider = NotifierProvider<HideBarsController, HideBars>(HideBarsController.new);
