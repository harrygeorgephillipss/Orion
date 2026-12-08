import 'package:flutter/widgets.dart';

import '../../design/tokens.dart';

/// Visual styles for text Stories. Stories are people's content, so they may
/// carry colour even though the interface itself is monochrome.
abstract final class StoryStyle {
  static const backgrounds = ['ink', 'ivory', 'copper', 'sand', 'moss', 'dusk'];
  static const fonts = ['serif', 'sans', 'mono'];

  static Color background(String id) => switch (id) {
        'ivory' => const Color(0xFFF2F2F4),
        'copper' => const Color(0xFF7A6252),
        'sand' => const Color(0xFFCBB9A5),
        'moss' => const Color(0xFF3B4A40),
        'dusk' => const Color(0xFF2E3A44),
        _ => const Color(0xFF111113),
      };

  static Color text(String id) => (id == 'ivory' || id == 'sand') ? const Color(0xFF000000) : const Color(0xFFFFFFFF);

  static TextStyle font(String id, double size, Color color) => switch (id) {
        'sans' => TextStyle(fontFamily: EpType.family, fontSize: size, fontWeight: FontWeight.w700, height: 1.2, color: color),
        'mono' => TextStyle(fontFamily: 'monospace', fontSize: size * 0.9, fontWeight: FontWeight.w500, height: 1.3, color: color),
        _ => TextStyle(fontFamily: 'serif', fontSize: size, fontWeight: FontWeight.w500, height: 1.25, color: color),
      };
}
