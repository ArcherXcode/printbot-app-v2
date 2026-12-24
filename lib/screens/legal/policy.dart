import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/theme/app_theme.dart';
import '../../core/theme/tokens.dart';
import '../../features/legal/policies.dart';
import '../../ui/ui.dart';

/// Title-block icon per policy (by its website path; presentation only).
const _policyIcons = {
  '/privacy-policy': LucideIcons.shield_check,
  '/terms-of-service': LucideIcons.scroll_text,
  '/shipping-policy': LucideIcons.package_check,
  '/return-refund-policy': LucideIcons.rotate_ccw,
};

const _hairline = 0.6;

/// Opens the full policy on the website in the in-app browser (Custom Tabs), or the browser.
Future<void> _openFullPolicy(Uri url) async {
  try {
    if (await launchUrl(url, mode: LaunchMode.inAppBrowserView)) return;
  } catch (_) {
    // Falls through to the browser.
  }
  try {
    await launchUrl(url, mode: LaunchMode.externalApplication);
  } catch (_) {
    // Nothing to open it with.
  }
}

/// A policy screen (expoPrintbotApp app/(legal)/*.tsx + components/legal/PolicyDocument.tsx, v4). A cobalt hero runs
/// on from the cobalt nav bar with the policy's icon, its title, the date and reading time; then an "Overview" card
/// overlapping the hero, an "On this page" list that jumps to a section, the numbered section cards and a card linking
/// to the full policy on printbot.cloud (the source of truth). The title appears once: the nav bar only shows it after
/// the hero scrolls away. [policyKey]: terms, privacy, refund or pickup.
class PolicyScreen extends ConsumerStatefulWidget {
  const PolicyScreen({super.key, required this.policyKey});
  final String policyKey;

  @override
  ConsumerState<PolicyScreen> createState() => _PolicyScreenState();
}

class _PolicyScreenState extends ConsumerState<PolicyScreen> {
  final _scroll = ScrollController();
  final _sectionKeys = <int, GlobalKey>{};

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  GlobalKey _sectionKey(int index) => _sectionKeys.putIfAbsent(index, GlobalKey.new);

  /// Scrolls a section's card to just below the nav bar.
  void _jumpTo(int index) {
    final box = _sectionKeys[index]?.currentContext?.findRenderObject();
    if (box == null || !_scroll.hasClients) return;
    final viewport = RenderAbstractViewport.maybeOf(box);
    if (viewport == null) return;
    Haptics.select();
    final position = _scroll.position;
    final target = (viewport.getOffsetToReveal(box, 0).offset - 12 - HeaderInset.of(_sectionKeys[index]!.currentContext!)).clamp(position.minScrollExtent, position.maxScrollExtent);
    _scroll.animateTo(target, duration: Motion.of(context, const Duration(milliseconds: 450)), curve: Curves.easeInOutCubic);
  }

  @override
  Widget build(BuildContext context) {
    final library = ref.watch(policyLibraryProvider);
    final policy = library.value?.policies[widget.policyKey];
    final icon = _policyIcons[policy?.websitePath ?? policyPaths[widget.policyKey]] ?? LucideIcons.scroll_text;

    if (policy == null) {
      final failed = library.hasError || library.hasValue;
      return PbScreen(
        navBar: NavBarStyle.brand,
        gap: 16,
        brandHeader: BrandHero(icon: icon, eyebrow: 'PrintBot policies', title: ''),
        children: [
          failed
              ? const EmptyState(tone: TileTone.danger, icon: LucideIcons.scroll_text, title: "Couldn't open this policy.")
              : const SkeletonRows(count: 6),
        ],
      );
    }

    final minutes = readingMinutes(policy);
    final support = library.value!.support;
    var stagger = 0;
    Widget enter(Widget child) => StaggeredIn(index: stagger++, child: child);

    return PbScreen(
      title: policy.title,
      navBar: NavBarStyle.brand,
      controller: _scroll,
      gap: 16,
      brandHeader: BrandHero(
        icon: icon,
        eyebrow: 'PrintBot policies',
        title: policy.title,
        subtitle: 'Updated ${library.value!.lastUpdated}',
        children: [
          BrandChipRow(children: [
            BrandChip(icon: LucideIcons.clock, label: '$minutes min read'),
            BrandChip(icon: policy.summary ? LucideIcons.sparkles : LucideIcons.book_open_text, label: policy.summary ? 'Key points' : 'Full policy'),
          ]),
        ],
      ),
      children: [
        if (policy.intro.isNotEmpty)
          enter(PbCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
              const _CardLabel(icon: LucideIcons.sparkles, label: 'Overview'),
              for (var i = 0; i < policy.intro.length; i++)
                Semantics(
                  container: true,
                  child: PbText(policy.intro[i], variant: i == 0 ? TextVariant.callout : TextVariant.subhead, tone: i == 0 ? TextTone.text : TextTone.textSecondary),
                ),
            ], 12)),
          )),
        if (policy.sections.length > 2) enter(_Contents(sections: policy.sections, onJump: _jumpTo)),
        for (var i = 0; i < policy.sections.length; i++)
          enter(KeyedSubtree(
            key: _sectionKey(i),
            child: PbCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
                Row(children: [
                  _SectionNumber(i + 1),
                  const SizedBox(width: 12),
                  Expanded(child: Semantics(header: true, child: PbText(headingText(policy.sections[i].heading), variant: TextVariant.headline))),
                ]),
                for (final block in policy.sections[i].blocks) _Block(block: block, support: support),
              ], 12)),
            ),
          )),
        enter(PbCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              const IconTile(LucideIcons.globe, tone: TileTone.brand, size: 40, iconSize: 20),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  PbText(policy.summary ? 'The full policy' : 'Also on printbot.cloud', variant: TextVariant.headline),
                  PbText(
                    policy.summary
                        ? 'This page sums up the key points. The full ${policy.title} on printbot.cloud is the version that applies.'
                        : 'The same ${policy.title} is published on printbot.cloud.',
                    variant: TextVariant.footnote,
                    tone: TextTone.textSecondary,
                  ),
                ]),
              ),
            ]),
            const SizedBox(height: 12),
            PbButton(
              label: policy.summary ? 'Read the full policy' : 'Open on printbot.cloud',
              variant: policy.summary ? ButtonVariant.primary : ButtonVariant.secondary,
              icon: LucideIcons.external_link,
              fullWidth: true,
              onPressed: () => _openFullPolicy(policy.websiteUri),
            ),
          ]),
        )),
      ],
    );
  }
}

/// Small icon + label at the top of a card ("Overview", "On this page").
class _CardLabel extends StatelessWidget {
  const _CardLabel({required this.icon, required this.label});
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    return Row(children: [
      Icon(icon, size: 16, color: p.link),
      const SizedBox(width: 6),
      Flexible(child: PbText(label, variant: TextVariant.footnoteStrong, color: p.link)),
    ]);
  }
}

/// Number in a brand-tinted circle: section cards and the "On this page" list.
class _SectionNumber extends StatelessWidget {
  const _SectionNumber(this.value);
  final int value;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    return ExcludeSemantics(
      child: Container(
        width: 28,
        height: 28,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: p.accentSubtle, shape: BoxShape.circle),
        child: PbText('$value', variant: TextVariant.footnoteStrong, color: p.accentText, tabular: true, maxScale: 1.4),
      ),
    );
  }
}

/// "On this page": every section as a row that scrolls to it.
class _Contents extends StatelessWidget {
  const _Contents({required this.sections, required this.onJump});
  final List<PolicySection> sections;
  final ValueChanged<int> onJump;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    return PbCard(
      padded: false,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(context.radii.card),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Padding(padding: EdgeInsets.fromLTRB(16, 16, 16, 6), child: _CardLabel(icon: LucideIcons.list_ordered, label: 'On this page')),
          for (var i = 0; i < sections.length; i++)
            Pressable(
              semanticLabel: 'Section ${i + 1}: ${headingText(sections[i].heading)}',
              semanticHint: 'Scrolls to this section',
              excludeChildSemantics: true,
              onPressed: () => onJump(i),
              builder: (context, pressed) => AnimatedContainer(
                duration: const Duration(milliseconds: 100),
                color: pressed ? p.surfaceSunken : p.surface,
                padding: const EdgeInsets.only(left: 16),
                child: Row(children: [
                  _SectionNumber(i + 1),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 48),
                      padding: const EdgeInsets.fromLTRB(0, 10, 16, 10),
                      decoration: BoxDecoration(border: i < sections.length - 1 ? Border(bottom: BorderSide(color: p.border, width: _hairline)) : null),
                      child: Row(children: [
                        Expanded(child: PbText(headingText(sections[i].heading), variant: TextVariant.subhead, maxLines: 2)),
                        const SizedBox(width: 8),
                        Icon(LucideIcons.chevron_right, size: 16, color: p.textTertiary),
                      ]),
                    ),
                  ),
                ]),
              ),
            ),
        ]),
      ),
    );
  }
}

class _Block extends StatelessWidget {
  const _Block({required this.block, required this.support});
  final PolicyBlock block;
  final SupportContact support;

  @override
  Widget build(BuildContext context) => switch (block) {
        PolicyParagraph(:final text) => Semantics(container: true, child: PbText(text, tone: TextTone.textSecondary)),
        PolicyList(:final items, :final ordered) => _ListBlock(items: items, ordered: ordered),
        PolicyTable(:final head, :final rows) => _TableBlock(head: head, rows: rows),
        PolicyContact() => _ContactBlock(support: support),
      };
}

class _ListBlock extends StatelessWidget {
  const _ListBlock({required this.items, required this.ordered});
  final List<PolicyListItem> items;
  final bool ordered;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final body = PbText.styleOf(context, TextVariant.body, color: p.textSecondary);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: spaced([
      for (var i = 0; i < items.length; i++)
        Semantics(
          container: true,
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 18),
              child: ordered ? PbText('${i + 1}.', tone: TextTone.textTertiary, tabular: true) : const ExcludeSemantics(child: PbText('•', tone: TextTone.textTertiary)),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: items[i].lead == null
                  ? PbText(items[i].text, tone: TextTone.textSecondary)
                  : Text.rich(
                      TextSpan(children: [
                        TextSpan(text: items[i].lead, style: PbText.styleOf(context, TextVariant.bodyStrong)),
                        TextSpan(text: ' ${items[i].text}'),
                      ]),
                      style: body,
                      textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.8),
                    ),
            ),
          ]),
        ),
    ], 8));
  }
}

/// Two-column table inside the section card: header row on `surfaceSunken`, hairline rows, radius 12. At the largest
/// text sizes the columns stack per row so nothing gets squeezed.
class _TableBlock extends StatelessWidget {
  const _TableBlock({required this.head, required this.rows});
  final List<String> head;
  final List<(String, String)> rows;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final stacked = MediaQuery.textScalerOf(context).scale(1) > 1.35;
    Widget cells(Widget label, Widget value) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(flex: 10, child: label),
          const SizedBox(width: 12),
          Expanded(flex: 12, child: value),
        ]);
    return Container(
      decoration: BoxDecoration(border: Border.all(color: p.border, width: _hairline), borderRadius: BorderRadius.circular(context.radii.tile)),
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ExcludeSemantics(
          child: Container(
            color: p.surfaceSunken,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: stacked
                ? PbText('${head[0]} · ${head[1]}', variant: TextVariant.captionStrong, tone: TextTone.textSecondary)
                : cells(
                    PbText(head[0], variant: TextVariant.captionStrong, tone: TextTone.textSecondary),
                    PbText(head[1], variant: TextVariant.captionStrong, tone: TextTone.textSecondary),
                  ),
          ),
        ),
        for (final (label, value) in rows)
          Semantics(
            container: true,
            label: '${head[0]}: $label. ${head[1]}: $value',
            excludeSemantics: true,
            child: Container(
              decoration: BoxDecoration(border: Border(top: BorderSide(color: p.border, width: _hairline))),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: stacked
                  ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      PbText(label, variant: TextVariant.subheadStrong),
                      const SizedBox(height: 2),
                      PbText(value, variant: TextVariant.subhead, tone: TextTone.textSecondary),
                    ])
                  : cells(PbText(label, variant: TextVariant.subheadStrong), PbText(value, variant: TextVariant.subhead, tone: TextTone.textSecondary)),
            ),
          ),
      ]),
    );
  }
}

/// Support contact as a bordered group inside the section card: tile, label above value (email and phone tappable).
class _ContactBlock extends StatelessWidget {
  const _ContactBlock({required this.support});
  final SupportContact support;

  @override
  Widget build(BuildContext context) {
    final p = context.pb;
    final lines = [
      (LucideIcons.mail, TileTone.brand, 'Email', support.email, () => _open(Uri(scheme: 'mailto', path: support.email.trim()))),
      (LucideIcons.phone, TileTone.brand, 'Phone', support.phone, () => _open(Uri(scheme: 'tel', path: support.phone.replaceAll(RegExp(r'[^\d+]'), '')))),
      (LucideIcons.clock, TileTone.neutral, 'Hours', support.hours, null),
      (LucideIcons.map_pin, TileTone.neutral, 'Office', support.office, null),
    ];
    return Container(
      decoration: BoxDecoration(border: Border.all(color: p.border, width: _hairline), borderRadius: BorderRadius.circular(context.radii.tile)),
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (var i = 0; i < lines.length; i++)
          Builder(builder: (context) {
            final (icon, tone, label, value, onPressed) = lines[i];
            Widget content(bool pressed) => AnimatedContainer(
                  duration: const Duration(milliseconds: 100),
                  constraints: const BoxConstraints(minHeight: 56),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: pressed ? p.surfaceSunken : p.surface,
                    border: i > 0 ? Border(top: BorderSide(color: p.border, width: _hairline)) : null,
                  ),
                  child: Row(children: [
                    IconTile(icon, tone: tone, size: 36, iconSize: 18),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        PbText(label, variant: TextVariant.footnote, tone: TextTone.textSecondary),
                        PbText(value, tone: onPressed != null ? TextTone.link : TextTone.text),
                      ]),
                    ),
                  ]),
                );
            if (onPressed == null) return Semantics(container: true, label: '$label, $value', excludeSemantics: true, child: content(false));
            return Pressable(
              semanticLabel: '$label, $value',
              excludeChildSemantics: true,
              onPressed: () {
                Haptics.select();
                onPressed();
              },
              builder: (context, pressed) => content(pressed),
            );
          }),
      ]),
    );
  }

  static Future<void> _open(Uri uri) async {
    try {
      await launchUrl(uri);
    } catch (_) {
      // No mail or phone app set up.
    }
  }
}
