import 'package:flutter/material.dart';

/// MD tonal palettes mapped to Keeplune roles, independent of component shapes.
enum KColorRole {
  background,
  surface,
  navigation,
  input,
  elevated,
  text,
  secondary,
  placeholder,
  disabled,
  border,
  separator,
  accent,
  actionFill,
  onAccent,
  focus,
  selection,
  onSelection,
  inactiveSelection,
  primaryContainer,
  onPrimaryContainer,
  secondaryContainer,
  onSecondaryContainer,
  danger,
  dangerContainer,
  onDangerContainer,
  warning,
  warningContainer,
  onWarningContainer,
  success,
  successContainer,
  onSuccessContainer,
  scrim,
  shadow,
}

enum KColorway {
  graphiteTeal('石墨青', Color(0xff426b69)),
  mistViolet('雾紫灰', Color(0xff746582)),
  warmSand('暖砂褐', Color(0xff80694e));

  const KColorway(this.label, this.seed);
  final String label;
  final Color seed;
}

class KPalette {
  const KPalette._(this.values);
  final Map<KColorRole, Color> values;
  Color operator [](KColorRole role) => values[role]!;
  static final _cache = <(Brightness, bool, KColorway), KPalette>{};

  static KPalette _create(
    Brightness brightness,
    bool contrast,
    KColorway colorway,
  ) {
    final seed = colorway.seed;
    final dark = brightness == Brightness.dark;
    final level = contrast ? .5 : 0.0;
    ColorScheme tones(Color seed, Brightness appearance) =>
        ColorScheme.fromSeed(
          seedColor: seed,
          brightness: appearance,
          dynamicSchemeVariant: DynamicSchemeVariant.tonalSpot,
          contrastLevel: level,
        );
    final c = tones(seed, brightness);
    // Use the appearance-specific MD foreground/background pair.
    final button = c;
    final warning = tones(const Color(0xff8a641f), brightness);
    final success = tones(const Color(0xff326b52), brightness);
    final content = dark ? c.surfaceContainerLow : c.surfaceContainerLowest;
    Color gentle(Color container) => Color.lerp(
      content,
      container,
      contrast
          ? 1
          : dark
          ? .70
          : .55,
    )!;
    return KPalette._(
      Map.unmodifiable({
        KColorRole.background: c.surface,
        KColorRole.surface: content,
        KColorRole.navigation: c.surfaceContainer,
        KColorRole.input: dark
            ? c.surfaceContainerHigh
            : c.surfaceContainerLowest,
        KColorRole.elevated: dark
            ? c.surfaceContainerHigh
            : c.surfaceContainerLowest,
        KColorRole.text: c.onSurface,
        KColorRole.secondary: c.onSurfaceVariant,
        KColorRole.placeholder: c.onSurfaceVariant,
        KColorRole.disabled: Color.lerp(content, c.onSurface, .38)!,
        KColorRole.border: c.outline,
        KColorRole.separator: c.outlineVariant,
        KColorRole.accent: c.primary,
        KColorRole.actionFill: button.primary,
        KColorRole.onAccent: button.onPrimary,
        KColorRole.focus: c.primary,
        KColorRole.selection: c.primaryContainer,
        KColorRole.onSelection: c.onPrimaryContainer,
        KColorRole.inactiveSelection: c.secondaryContainer,
        KColorRole.primaryContainer: gentle(c.primaryContainer),
        KColorRole.onPrimaryContainer: c.onPrimaryContainer,
        KColorRole.secondaryContainer: c.secondaryContainer,
        KColorRole.onSecondaryContainer: c.onSecondaryContainer,
        KColorRole.danger: c.error,
        KColorRole.dangerContainer: gentle(c.errorContainer),
        KColorRole.onDangerContainer: c.onErrorContainer,
        KColorRole.warning: warning.primary,
        KColorRole.warningContainer: gentle(warning.primaryContainer),
        KColorRole.onWarningContainer: warning.onPrimaryContainer,
        KColorRole.success: success.primary,
        KColorRole.successContainer: gentle(success.primaryContainer),
        KColorRole.onSuccessContainer: success.onPrimaryContainer,
        KColorRole.scrim: c.scrim.withValues(alpha: dark ? .60 : .40),
        KColorRole.shadow: c.shadow.withValues(alpha: dark ? .40 : .14),
      }),
    );
  }

  static KPalette resolve(
    Brightness brightness,
    bool contrast, [
    KColorway colorway = KColorway.graphiteTeal,
  ]) => _cache.putIfAbsent((
    brightness,
    contrast,
    colorway,
  ), () => _create(brightness, contrast, colorway));
  static KPalette lerp(KPalette a, KPalette b, double t) => KPalette._(
    Map.unmodifiable({
      for (final role in KColorRole.values)
        role: Color.lerp(a[role], b[role], t)!,
    }),
  );
}
