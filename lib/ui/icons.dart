import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// An icon drawn by a builder rather than a font glyph (for the few Lucide icons flutter_lucide lacks): its colour and
/// size. IconTile.glyph and PbTextField(glyph:) take one.
typedef IconGlyph = Widget Function(Color color, double size);

String _hex(Color c) => '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

/// Lucide `Building2` (GST details, the shop-name field). flutter_lucide 1.68 only has `building`, a different glyph, so
/// it's drawn from Lucide's SVG: 24 × 24, stroke 2, round caps and joins.
Widget building2Glyph(Color color, double size) => ExcludeSemantics(
      child: SvgPicture.string(
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="${_hex(color)}" stroke-opacity="${color.a}" '
        'stroke-width="2" stroke-linecap="round" stroke-linejoin="round">'
        '<path d="M10 12h4"/><path d="M10 8h4"/><path d="M14 21v-3a2 2 0 0 0-4 0v3"/>'
        '<path d="M6 10H4a2 2 0 0 0-2 2v7a2 2 0 0 0 2 2h16a2 2 0 0 0 2-2V9a2 2 0 0 0-2-2h-2"/>'
        '<path d="M6 21V5a2 2 0 0 1 2-2h8a2 2 0 0 1 2 2v16"/></svg>',
        width: size,
        height: size,
      ),
    );
