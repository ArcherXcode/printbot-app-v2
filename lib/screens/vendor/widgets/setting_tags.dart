import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../ui/ui.dart';

/// Every setting as a tag so it reads at the counter (sunken fill, footnote strong, tabular).
class SettingTags extends StatelessWidget {
  const SettingTags({super.key, required this.settings, this.radius = Radii.control - 2});
  final List<String> settings;
  final double radius;

  @override
  Widget build(BuildContext context) => Semantics(
        container: true,
        label: 'Print settings: ${settings.join(', ')}',
        excludeSemantics: true,
        child: Wrap(spacing: 6, runSpacing: 6, children: [
          for (final part in settings)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(color: context.pb.surfaceSunken, borderRadius: BorderRadius.circular(radius)),
              child: PbText(part, variant: TextVariant.footnoteStrong, tabular: true),
            ),
        ]),
      );
}
