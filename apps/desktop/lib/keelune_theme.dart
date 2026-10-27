import 'package:flutter/material.dart';

/// Neutral macOS surfaces keep the vault content readable; accent is reserved
/// for selection, focus, and primary actions. Brand artwork has its own palette.
abstract final class KeepluneTheme {
  static const spacing = (xs: 4.0, sm: 8.0, md: 12.0, lg: 16.0, xl: 24.0);
  static const fallbackAccent = Color(0xFF2878D7);

  static ThemeData create(
    Brightness brightness, {
    Color accent = fallbackAccent,
    bool highContrast = false,
  }) {
    final dark = brightness == Brightness.dark;
    final surface = dark ? const Color(0xFF252528) : Colors.white;
    final scaffold = dark ? const Color(0xFF202023) : const Color(0xFFF5F5F7);
    final sidebar = dark ? const Color(0xFF2C2C30) : const Color(0xFFEDEEF1);
    final text = dark ? const Color(0xFFF5F5F7) : const Color(0xFF202127);
    final muted = highContrast
        ? (dark ? const Color(0xFFE6E6EA) : const Color(0xFF34353C))
        : (dark ? const Color(0xFFAFB0BA) : const Color(0xFF62646E));
    final outline = highContrast
        ? (dark ? const Color(0xFF9A9AA2) : const Color(0xFF8C8E98))
        : (dark ? const Color(0xFF4B4B50) : const Color(0xFFD6D7DD));
    final borderWidth = highContrast ? 2.0 : 1.0;
    final scheme =
        ColorScheme.fromSeed(
          seedColor: accent,
          brightness: brightness,
        ).copyWith(
          primary: accent,
          onPrimary: Colors.white,
          surface: surface,
          onSurface: text,
          surfaceContainerLowest: surface,
          surfaceContainerLow: scaffold,
          surfaceContainer: sidebar,
          surfaceContainerHigh: sidebar,
          surfaceContainerHighest: dark
              ? const Color(0xFF38383D)
              : const Color(0xFFE5E6EA),
          outline: outline,
          outlineVariant: outline,
          onSurfaceVariant: muted,
        );
    final base = ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
    );
    return base.copyWith(
      scaffoldBackgroundColor: scaffold,
      canvasColor: surface,
      dividerColor: outline,
      textTheme: base.textTheme
          .apply(bodyColor: text, displayColor: text)
          .copyWith(
            bodyMedium: TextStyle(fontSize: 14, color: text),
            bodySmall: TextStyle(fontSize: 12, color: muted),
            titleMedium: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: text,
            ),
          ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: dark ? const Color(0xFF35353A) : Colors.white,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 10,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: outline, width: borderWidth),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: outline, width: borderWidth),
        ),
      ),
      listTileTheme: ListTileThemeData(
        dense: true,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
        selectedTileColor: accent.withValues(alpha: dark ? 0.28 : 0.12),
        selectedColor: dark ? const Color(0xFFB8D7FF) : const Color(0xFF175CB1),
      ),
      dividerTheme: DividerThemeData(color: outline, thickness: 0.5, space: 1),
      appBarTheme: AppBarTheme(
        backgroundColor: scaffold,
        foregroundColor: text,
        elevation: 0,
      ),
    );
  }
}
