import 'package:material_ui/material_ui.dart';

/// Grow-lamp violet on cool mist, or on night indigo. Green is deliberately absent
/// from the chrome so that "healthy" is never confused with decoration.
ThemeData buildTheme(Brightness brightness) {
  final light = brightness == Brightness.light;
  final scheme = ColorScheme.fromSeed(seedColor: const Color(0xFF5B45C9), brightness: brightness).copyWith(
    primary: light ? const Color(0xFF5B45C9) : const Color(0xFFB7A8FF),
    surface: light ? const Color(0xFFEEF0F6) : const Color(0xFF12152A),
    surfaceContainerLowest: light ? Colors.white : const Color(0xFF1C2036),
    onSurface: light ? const Color(0xFF1B2038) : const Color(0xFFE8E9F5),
    onSurfaceVariant: light ? const Color(0xFF545A75) : const Color(0xFFA9AEC9),
    outlineVariant: light ? const Color(0xFFD5D8E6) : const Color(0xFF323757),
  );
  return ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    appBarTheme: AppBarTheme(backgroundColor: scheme.surface, scrolledUnderElevation: 0, centerTitle: false),
    cardTheme: CardThemeData(
      color: scheme.surfaceContainerLowest,
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    inputDecorationTheme: const InputDecorationTheme(border: OutlineInputBorder()),
    navigationBarTheme: NavigationBarThemeData(backgroundColor: scheme.surfaceContainerLowest),
  );
}

const tabular = [FontFeature.tabularFigures()];
