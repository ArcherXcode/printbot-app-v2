import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/json.dart';
import '../../core/config.dart';

/// The four policies (expoPrintbotApp lib/legal/policies.ts), converted to assets/legal/policies.json. Terms and
/// Privacy are summaries; the full text on the website is the version that applies.

/// A list item: plain text, or a bold lead followed by text.
class PolicyListItem {
  const PolicyListItem(this.text, {this.lead});
  final String? lead;
  final String text;
}

sealed class PolicyBlock {
  const PolicyBlock();

  static PolicyBlock? fromJson(Json json) => switch (json['kind']) {
        'paragraph' => PolicyParagraph(asString(json['text']) ?? ''),
        'list' => PolicyList(
            [
              for (final item in json['items'] as List? ?? const [])
                if (item is Map) PolicyListItem(asString(item['text']) ?? '', lead: asString(item['lead'])) else PolicyListItem('$item'),
            ],
            ordered: json['ordered'] == true,
          ),
        'table' => PolicyTable(
            head: (json['head'] as List? ?? const []).map((cell) => '$cell').followedBy(const ['', '']).take(2).toList(),
            rows: [
              for (final row in json['rows'] as List? ?? const [])
                if (row is List) (row.isNotEmpty ? '${row[0]}' : '', row.length > 1 ? '${row[1]}' : ''),
            ],
          ),
        'contact' => const PolicyContact(),
        _ => null,
      };
}

class PolicyParagraph extends PolicyBlock {
  const PolicyParagraph(this.text);
  final String text;
}

class PolicyList extends PolicyBlock {
  const PolicyList(this.items, {this.ordered = false});
  final List<PolicyListItem> items;
  final bool ordered;
}

class PolicyTable extends PolicyBlock {
  const PolicyTable({required this.head, required this.rows});

  /// The two column names.
  final List<String> head;
  final List<(String, String)> rows;
}

/// PrintBot's support contact (email, phone, hours, office).
class PolicyContact extends PolicyBlock {
  const PolicyContact();
}

class PolicySection {
  const PolicySection(this.heading, this.blocks);
  final String heading;
  final List<PolicyBlock> blocks;
}

class Policy {
  const Policy({required this.title, required this.websitePath, required this.summary, required this.intro, required this.sections});
  final String title;

  /// Where the full policy lives on the website ("/privacy-policy").
  final String websitePath;

  /// True when this is a summary of the website's policy (Terms, Privacy).
  final bool summary;
  final List<String> intro;
  final List<PolicySection> sections;

  factory Policy.fromJson(Json json) => Policy(
        title: asString(json['title']) ?? '',
        websitePath: asString(json['websitePath']) ?? asString(json['website_path']) ?? '',
        summary: json['summary'] == true,
        intro: (json['intro'] as List? ?? const []).whereType<String>().toList(),
        sections: [
          for (final section in asJsonList(json['sections']))
            PolicySection(asString(section['heading']) ?? '', asJsonList(section['blocks']).map(PolicyBlock.fromJson).whereType<PolicyBlock>().toList()),
        ],
      );

  /// The full policy on the website (opened in the in-app browser).
  Uri get websiteUri => Uri.parse('${AppConfig.websiteUrl.replaceAll(RegExp(r'/+$'), '')}$websitePath');
}

class SupportContact {
  const SupportContact({required this.email, required this.phone, required this.hours, required this.office});
  final String email, phone, hours, office;
}

class PolicyLibrary {
  const PolicyLibrary({required this.lastUpdated, required this.support, required this.policies});
  final String lastUpdated;
  final SupportContact support;

  /// By route key: terms, privacy, refund, pickup.
  final Map<String, Policy> policies;

  factory PolicyLibrary.fromJson(Json json) {
    final support = asJson(json['support']);
    return PolicyLibrary(
      lastUpdated: asString(json['last_updated']) ?? '',
      support: SupportContact(
        email: asString(support['email']) ?? '',
        phone: asString(support['phone']) ?? '',
        hours: asString(support['hours']) ?? '',
        office: asString(support['office']) ?? '',
      ),
      policies: {for (final entry in asJson(json['policies']).entries) entry.key: Policy.fromJson(asJson(entry.value))},
    );
  }
}

/// Loaded once from the bundled asset.
final policyLibraryProvider = FutureProvider<PolicyLibrary>(
  (ref) async => PolicyLibrary.fromJson(asJson(jsonDecode(await rootBundle.loadString('assets/legal/policies.json')))),
);

/// The website path for each route key, to pick the title icon before the text has loaded.
const policyPaths = {'terms': '/terms-of-service', 'privacy': '/privacy-policy', 'refund': '/return-refund-policy', 'pickup': '/shipping-policy'};

/// "1. Pickup only, no shipping" → "Pickup only, no shipping" (the screen numbers sections itself).
String headingText(String heading) => heading.replaceFirst(RegExp(r'^\s*\d+[.)]\s*'), '');

/// Minutes to read at ~200 words a minute (intro, headings, paragraphs, lists and tables), at least 1.
int readingMinutes(Policy policy) {
  final parts = <String>[...policy.intro];
  for (final section in policy.sections) {
    parts.add(section.heading);
    for (final block in section.blocks) {
      switch (block) {
        case PolicyParagraph(:final text):
          parts.add(text);
        case PolicyList(:final items):
          parts.addAll(items.map((item) => item.lead == null ? item.text : '${item.lead} ${item.text}'));
        case PolicyTable(:final rows):
          for (final (label, value) in rows) {
            parts
              ..add(label)
              ..add(value);
          }
        case PolicyContact():
          break;
      }
    }
  }
  final words = parts.join(' ').split(RegExp(r'\s+')).where((word) => word.isNotEmpty).length;
  final minutes = (words / 200 + 0.5).floor(); // JS Math.round
  return minutes < 1 ? 1 : minutes;
}
