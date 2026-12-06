import 'package:flutter/material.dart';

/// Motion shared by EIDOS: one ease, short durations, transform and opacity only.
const kEase = Cubic(0.2, 0.8, 0.2, 1);
const kQuick = Duration(milliseconds: 180);
const kCalm = Duration(milliseconds: 260);

/// EIDOS visual identity, shared by Android and iOS.
///
/// Obsidian and porcelain, monochrome: things at rest are grey and the chosen
/// one lights up white (ink in the light theme). Brass is kept only for
/// small progress and status marks. Platform fonts (SF Pro on iPhone, Roboto on Android)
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
    // No blue anywhere: the signal colour is the ink itself.
    final primary = ink;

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

    // Minimal surfaces: no ripples, no highlight boxes, no selection
    // indicators. Selection is shown with colour and a small dot instead.
    final base = ThemeData(
      useMaterial3: true,
      brightness: b,
      colorScheme: scheme,
      scaffoldBackgroundColor: bg,
      canvasColor: bg,
      dividerColor: line.withValues(alpha: 0.5),
      splashFactory: NoSplash.splashFactory,
      splashColor: Colors.transparent,
      highlightColor: Colors.transparent,
      hoverColor: Colors.transparent,
      focusColor: Colors.transparent,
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
        // Tool icons rest in grey; what is chosen is drawn in the ink colour.
        iconTheme: IconThemeData(color: mute),
        actionsIconTheme: IconThemeData(color: mute),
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
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: bg,
        indicatorColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        height: 68,
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: bg,
        indicatorColor: Colors.transparent,
      ),
      // Soft pills: tinted, borderless, no elevation.
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(44, 44),
          elevation: 0,
          backgroundColor: primary.withValues(alpha: dark ? 0.12 : 0.08),
          foregroundColor: primary,
          disabledBackgroundColor: surface2,
          shape: const StadiumBorder(),
          padding: const EdgeInsets.symmetric(horizontal: 18),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(44, 44),
          side: BorderSide.none,
          backgroundColor: surface2,
          foregroundColor: ink,
          shape: const StadiumBorder(),
          padding: const EdgeInsets.symmetric(horizontal: 18),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(foregroundColor: mute, shape: const StadiumBorder()),
      ),
      iconButtonTheme: IconButtonThemeData(style: IconButton.styleFrom(highlightColor: Colors.transparent)),
      checkboxTheme: CheckboxThemeData(shape: const CircleBorder(), side: BorderSide(color: mute, width: 1.6)),
      sliderTheme: SliderThemeData(
        trackHeight: 3,
        activeTrackColor: primary,
        inactiveTrackColor: surface2,
        thumbColor: primary,
        overlayColor: Colors.transparent,
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(color: primary, linearTrackColor: surface2),
      dividerTheme: DividerThemeData(color: line.withValues(alpha: 0.5), thickness: 0.6, space: 1),
      bottomSheetTheme: BottomSheetThemeData(backgroundColor: surface, surfaceTintColor: Colors.transparent, showDragHandle: true),
      dialogTheme: DialogThemeData(backgroundColor: surface, surfaceTintColor: Colors.transparent),
      popupMenuTheme: PopupMenuThemeData(color: surface2, surfaceTintColor: Colors.transparent),
      listTileTheme: ListTileThemeData(
        iconColor: mute,
        contentPadding: const EdgeInsets.symmetric(horizontal: 20),
        selectedTileColor: Colors.transparent,
        tileColor: Colors.transparent,
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: ink,
        contentTextStyle: TextStyle(color: bg, fontWeight: FontWeight.w600),
        shape: const StadiumBorder(),
        elevation: 0,
      ),
      pageTransitionsTheme: const PageTransitionsTheme(builders: {
        TargetPlatform.android: _FadeRise(),
        TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
      }),
    );
  }
}

/// Android page transition: a short fade with a slight rise. Cheap to draw,
/// so it stays smooth on mid-range phones (no blur, no scaling of the page).
class _FadeRise extends PageTransitionsBuilder {
  const _FadeRise();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final a = CurvedAnimation(parent: animation, curve: kEase, reverseCurve: Curves.easeIn);
    return FadeTransition(
      opacity: a,
      child: SlideTransition(
        position: Tween<Offset>(begin: const Offset(0, 0.03), end: Offset.zero).animate(a),
        child: child,
      ),
    );
  }
}
