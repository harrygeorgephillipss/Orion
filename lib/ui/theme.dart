import 'package:flutter/material.dart';

/// EIDOS visual identity, shared by Android and iOS.
///
/// Obsidian and porcelain with a single cobalt signal colour and a brass
/// accent for progress. Platform fonts (SF Pro on iPhone, Roboto on Android)
/// keep each platform feeling native; sizes, weights, colours, shapes and the
/// mark are identical, so it is one product on both.
class EidosColors {
  static const obsidian = Color(0xFF0B0C0F);
  static const graphite = Color(0xFF15171C);
  static const slate = Color(0xFF1E2128);
  static const line = Color(0xFF2B2F38);
  static const porcelain = Color(0xFFECEEF2);
  static const mist = Color(0xFF8C92A1);

  static const paper = Color(0xFFF4F5F7);
  static const ink = Color(0xFF12141A);
  static const inkMute = Color(0xFF5D6371);
  static const lineLight = Color(0xFFDDE0E6);

  static const cobalt = Color(0xFF7D98FF);
  static const cobaltDeep = Color(0xFF3B5BDB);
  static const brass = Color(0xFFD9B26F);
  static const ember = Color(0xFFFF6B6B);
}

class EidosTheme {
  static ThemeData dark() => _build(Brightness.dark);
  static ThemeData light() => _build(Brightness.light);

  static ThemeData _build(Brightness b) {
    final dark = b == Brightness.dark;
    final bg = dark ? EidosColors.obsidian : EidosColors.paper;
    final surface = dark ? EidosColors.graphite : Colors.white;
    final surface2 = dark ? EidosColors.slate : const Color(0xFFECEEF2);
    final ink = dark ? EidosColors.porcelain : EidosColors.ink;
    final mute = dark ? EidosColors.mist : EidosColors.inkMute;
    final line = dark ? EidosColors.line : EidosColors.lineLight;
    final primary = dark ? EidosColors.cobalt : EidosColors.cobaltDeep;

    final scheme = ColorScheme(
      brightness: b,
      primary: primary,
      onPrimary: dark ? EidosColors.obsidian : Colors.white,
      secondary: EidosColors.brass,
      onSecondary: EidosColors.obsidian,
      error: EidosColors.ember,
      onError: EidosColors.obsidian,
      surface: surface,
      onSurface: ink,
      onSurfaceVariant: mute,
      outline: line,
      outlineVariant: line,
      surfaceContainerLowest: bg,
      surfaceContainerLow: surface,
      surfaceContainer: surface,
      surfaceContainerHigh: surface2,
      surfaceContainerHighest: surface2,
    );

    final base = ThemeData(
      useMaterial3: true,
      brightness: b,
      colorScheme: scheme,
      scaffoldBackgroundColor: bg,
      canvasColor: bg,
      dividerColor: line,
    );

    final t = base.textTheme;
    return base.copyWith(
      textTheme: t.copyWith(
        displaySmall: t.displaySmall?.copyWith(fontWeight: FontWeight.w600, letterSpacing: -0.8, color: ink),
        headlineMedium: t.headlineMedium?.copyWith(fontWeight: FontWeight.w600, letterSpacing: -0.6, color: ink),
        headlineSmall: t.headlineSmall?.copyWith(fontWeight: FontWeight.w600, letterSpacing: -0.4, color: ink),
        titleLarge: t.titleLarge?.copyWith(fontWeight: FontWeight.w600, letterSpacing: -0.3, color: ink),
        titleMedium: t.titleMedium?.copyWith(fontWeight: FontWeight.w600, color: ink),
        bodyLarge: t.bodyLarge?.copyWith(height: 1.5, color: ink),
        bodyMedium: t.bodyMedium?.copyWith(height: 1.45, color: ink),
        bodySmall: t.bodySmall?.copyWith(color: mute),
        labelLarge: t.labelLarge?.copyWith(fontWeight: FontWeight.w600),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: bg,
        foregroundColor: ink,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surface2,
        hintStyle: TextStyle(color: mute),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: primary, width: 1.4),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: surface,
        indicatorColor: primary.withValues(alpha: 0.18),
        surfaceTintColor: Colors.transparent,
        height: 68,
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: surface,
        indicatorColor: primary.withValues(alpha: 0.18),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(44, 48),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(44, 48),
          side: BorderSide(color: line),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        ),
      ),
      listTileTheme: ListTileThemeData(iconColor: mute, contentPadding: const EdgeInsets.symmetric(horizontal: 16)),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: ink,
        contentTextStyle: TextStyle(color: bg),
      ),
    );
  }
}
