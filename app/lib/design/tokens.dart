// EPISTO design tokens. Every colour, size, radius and duration used by the
// interface comes from here; screens never hard-code visual values.
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart';

/// Monochrome palette with one reserved colour: green means "online now".
@immutable
class EpPalette extends ThemeExtension<EpPalette> {
  const EpPalette({
    required this.ground,
    required this.surface,
    required this.raised,
    required this.bubbleIn,
    required this.bubbleOut,
    required this.onBubbleOut,
    required this.bubbleMetaOut,
    required this.hairline,
    required this.border,
    required this.ink,
    required this.secondary,
    required this.tertiary,
    required this.online,
    required this.onlineText,
    required this.offline,
    required this.danger,
    required this.bar,
  });

  final Color ground;
  final Color surface;
  final Color raised;
  final Color bubbleIn;
  final Color bubbleOut;
  final Color onBubbleOut;
  final Color bubbleMetaOut;
  final Color hairline;
  final Color border;
  final Color ink;
  final Color secondary;
  final Color tertiary;
  final Color online;
  final Color onlineText;
  final Color offline;
  final Color danger;
  final Color bar;

  static const dark = EpPalette(
    ground: Color(0xFF000000),
    surface: Color(0xFF161618),
    raised: Color(0xFF232326),
    bubbleIn: Color(0xFF262629),
    bubbleOut: Color(0xFFFFFFFF),
    onBubbleOut: Color(0xFF000000),
    bubbleMetaOut: Color(0xFF6C6C70),
    hairline: Color(0xFF1F1F22),
    border: Color(0xFF3A3A3E),
    ink: Color(0xFFFFFFFF),
    secondary: Color(0xFF8E8E93),
    tertiary: Color(0xFFC7C7CC),
    online: Color(0xFF30D158),
    onlineText: Color(0xFF30D158),
    offline: Color(0xFF636366),
    danger: Color(0xFFE5484D),
    bar: Color(0xFF0B0B0C),
  );

  static const light = EpPalette(
    ground: Color(0xFFFFFFFF),
    surface: Color(0xFFF2F2F4),
    raised: Color(0xFFE9E9EB),
    bubbleIn: Color(0xFFE9E9EB),
    bubbleOut: Color(0xFF000000),
    onBubbleOut: Color(0xFFFFFFFF),
    bubbleMetaOut: Color(0xFFAEAEB2),
    hairline: Color(0xFFE5E5EA),
    border: Color(0xFFC7C7CC),
    ink: Color(0xFF000000),
    secondary: Color(0xFF6C6C70),
    tertiary: Color(0xFF3A3A3C),
    online: Color(0xFF34C759),
    onlineText: Color(0xFF1E7D36),
    offline: Color(0xFFAEAEB2),
    danger: Color(0xFFC62828),
    bar: Color(0xFFF7F7F8),
  );

  static EpPalette of(BuildContext context) => Theme.of(context).extension<EpPalette>() ?? dark;

  @override
  EpPalette copyWith() => this;

  @override
  EpPalette lerp(covariant ThemeExtension<EpPalette>? other, double t) {
    if (other is! EpPalette) return this;
    return t < 0.5 ? this : other;
  }
}

/// 8-point spacing scale.
abstract final class EpSpace {
  static const double xs = 4;
  static const double s = 8;
  static const double m = 12;
  static const double l = 16;
  static const double xl = 20;
  static const double xxl = 24;
  static const double xxxl = 32;
  static const double huge = 40;
}

abstract final class EpRadius {
  static const double small = 10;
  static const double medium = 14;
  static const double large = 20;
  static const double pill = 999;
  static const double bubble = 20;
  static const double bubbleTail = 6;
}

abstract final class EpSize {
  static const double touch = 48;
  static const double avatarS = 32;
  static const double avatarM = 44;
  static const double avatarL = 54;
  static const double avatarXL = 84;
  static const double navHeight = 64;
  static const double maxContentWidth = 640;
}

abstract final class EpMotion {
  static const Duration quick = Duration(milliseconds: 160);
  static const Duration standard = Duration(milliseconds: 260);
  static const Duration storySegment = Duration(seconds: 6);
  static const Curve curve = Curves.easeOutCubic;

  /// Honours the system "remove animations" setting.
  static Duration of(BuildContext context, Duration d) =>
      MediaQuery.disableAnimationsOf(context) ? Duration.zero : d;
}

/// Type scale (Inter, with Roboto as the platform fallback).
abstract final class EpType {
  static const String family = 'Inter';
  static const List<String> fallback = ['Roboto', 'sans-serif'];

  static const TextStyle largeTitle = TextStyle(fontSize: 32, fontWeight: FontWeight.w700, letterSpacing: -0.6, height: 1.1);
  static const TextStyle title = TextStyle(fontSize: 22, fontWeight: FontWeight.w600, letterSpacing: -0.3, height: 1.2);
  static const TextStyle headline = TextStyle(fontSize: 17, fontWeight: FontWeight.w600, height: 1.3);
  static const TextStyle name = TextStyle(fontSize: 16, fontWeight: FontWeight.w600, height: 1.3);
  static const TextStyle body = TextStyle(fontSize: 16, fontWeight: FontWeight.w400, height: 1.35);
  static const TextStyle callout = TextStyle(fontSize: 15, fontWeight: FontWeight.w400, height: 1.4);
  static const TextStyle subhead = TextStyle(fontSize: 14, fontWeight: FontWeight.w400, height: 1.35);
  static const TextStyle footnote = TextStyle(fontSize: 13, fontWeight: FontWeight.w400, height: 1.35);
  static const TextStyle caption = TextStyle(fontSize: 12, fontWeight: FontWeight.w500, height: 1.3);
  static const TextStyle meta = TextStyle(fontSize: 11, fontWeight: FontWeight.w400, height: 1.2);
}

/// Avatar backgrounds: neutral greys picked from a stable hash of the id.
abstract final class EpAvatarTones {
  static const dark = [Color(0xFF3A3A3E), Color(0xFF48484C), Color(0xFF2E2E32), Color(0xFF3F3F44), Color(0xFF2A2A2E), Color(0xFF4C4C50)];
  static const light = [Color(0xFFD1D1D6), Color(0xFFC7C7CC), Color(0xFFE0E0E5), Color(0xFFBDBDC2), Color(0xFFD8D8DD), Color(0xFFCACACF)];

  static Color forId(String id, Brightness b) {
    var h = 0;
    for (final c in id.codeUnits) {
      h = (h * 31 + c) & 0x7fffffff;
    }
    final list = b == Brightness.dark ? dark : light;
    return list[h % list.length];
  }
}
