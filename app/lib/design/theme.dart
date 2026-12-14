import 'package:flutter/material.dart';

import 'page_transitions.dart';
import 'tokens.dart';

abstract final class EpTheme {
  static ThemeData dark() => _build(Brightness.dark, EpPalette.dark);
  static ThemeData light() => _build(Brightness.light, EpPalette.light);

  static ThemeData _build(Brightness brightness, EpPalette p) {
    final scheme = ColorScheme(
      brightness: brightness,
      primary: p.ink,
      onPrimary: p.ground,
      secondary: p.secondary,
      onSecondary: p.ground,
      error: p.danger,
      onError: const Color(0xFFFFFFFF),
      surface: p.ground,
      onSurface: p.ink,
      surfaceContainerLowest: p.ground,
      surfaceContainerLow: p.surface,
      surfaceContainer: p.surface,
      surfaceContainerHigh: p.raised,
      surfaceContainerHighest: p.raised,
      onSurfaceVariant: p.secondary,
      outline: p.border,
      outlineVariant: p.hairline,
    );

    TextStyle t(TextStyle s, [Color? c]) => s.copyWith(color: c ?? p.ink, fontFamily: EpType.family, fontFamilyFallback: EpType.fallback);

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: p.ground,
      canvasColor: p.ground,
      fontFamily: EpType.family,
      fontFamilyFallback: EpType.fallback,
      splashFactory: InkRipple.splashFactory,
      extensions: [p],
      textTheme: TextTheme(
        displaySmall: t(EpType.largeTitle),
        headlineSmall: t(EpType.title),
        titleLarge: t(EpType.title),
        titleMedium: t(EpType.headline),
        titleSmall: t(EpType.name),
        bodyLarge: t(EpType.body),
        bodyMedium: t(EpType.callout),
        bodySmall: t(EpType.footnote, p.secondary),
        labelLarge: t(EpType.name),
        labelMedium: t(EpType.caption),
        labelSmall: t(EpType.meta, p.secondary),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: p.ground,
        foregroundColor: p.ink,
        surfaceTintColor: const Color(0x00000000),
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: t(EpType.headline),
      ),
      dividerTheme: DividerThemeData(color: p.hairline, thickness: 1, space: 1),
      iconTheme: IconThemeData(color: p.ink, size: 24),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: p.surface,
        hintStyle: t(EpType.body, p.secondary),
        contentPadding: const EdgeInsets.symmetric(horizontal: EpSpace.l, vertical: EpSpace.m),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(EpRadius.medium), borderSide: BorderSide.none),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(EpRadius.medium), borderSide: BorderSide.none),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(EpRadius.medium),
          borderSide: BorderSide(color: p.ink, width: 1),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: p.ink,
          foregroundColor: p.ground,
          disabledBackgroundColor: p.raised,
          disabledForegroundColor: p.secondary,
          minimumSize: const Size(64, 52),
          textStyle: t(EpType.name),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(EpRadius.medium + 2)),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(foregroundColor: p.ink, textStyle: t(EpType.callout).copyWith(fontWeight: FontWeight.w600)),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: p.ink,
          side: BorderSide(color: p.border),
          minimumSize: const Size(64, 48),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(EpRadius.medium)),
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? p.ground : p.secondary),
        trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? p.ink : p.raised),
        trackOutlineColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? p.ink : p.border),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: p.raised,
        contentTextStyle: t(EpType.callout),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(EpRadius.medium)),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: p.surface,
        surfaceTintColor: const Color(0x00000000),
        showDragHandle: true,
        dragHandleColor: p.border,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(EpRadius.large + 4))),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(color: p.ink, linearTrackColor: p.raised),
      listTileTheme: ListTileThemeData(
        iconColor: p.ink,
        textColor: p.ink,
        contentPadding: const EdgeInsets.symmetric(horizontal: EpSpace.l),
        minVerticalPadding: EpSpace.m,
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: p.ink,
        foregroundColor: p.ground,
        elevation: 4,
        shape: const CircleBorder(),
      ),
      // Slide over with the screen behind easing aside and dimming; a swipe
      // to the right from anywhere goes back (lib/design/page_transitions.dart).
      pageTransitionsTheme: const PageTransitionsTheme(builders: {
        TargetPlatform.android: EpPageTransitionsBuilder(),
        TargetPlatform.iOS: EpPageTransitionsBuilder(),
      }),
    );
  }
}
