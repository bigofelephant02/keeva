import 'package:material_ui/material_ui.dart';
import 'package:material_color_utilities/material_color_utilities.dart';

/// MD tonal palettes mapped to Keelune roles, independent of component shapes.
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
  navigationSelection,
  onNavigationSelection,
  primaryContainer,
  onPrimaryContainer,
  secondaryAccent,
  onSecondaryAccent,
  tertiaryAccent,
  onTertiaryAccent,
  tertiaryContainer,
  onTertiaryContainer,
  secondaryContainer,
  onSecondaryContainer,
  danger,
  dangerContainer,
  onDangerContainer,
  favorite,
  favoriteContainer,
  warning,
  warningContainer,
  onWarningContainer,
  success,
  successContainer,
  onSuccessContainer,
  workspaceActionSurface,
  workspaceVaultIdentity,
  onWorkspaceVaultIdentity,
  workspaceLock,
  onWorkspaceLock,
  workspaceNavBlue,
  workspaceNavRose,
  workspaceNavTeal,
  workspaceSky,
  onWorkspaceSky,
  workspaceRose,
  onWorkspaceRose,
  workspaceAmber,
  onWorkspaceAmber,
  workspaceCancel,
  onWorkspaceCancel,
  workspaceCancelBorder,
  workspaceSaveDisabled,
  workspaceMint,
  onWorkspaceMint,
  scrim,
  shadow,
}

enum KColorway {
  keelune('Keelune', Color(0xff4d5ed2)),
  slateDraft('石板蓝候选', Color(0xff52677e)),
  indigo('靛蓝', Color(0xff4f5bd5)),
  graphiteTeal('石墨青', Color(0xff37665b)),
  mistViolet('雾紫灰', Color(0xff715c82)),
  warmSand('暖砂褐', Color(0xff806441));

  const KColorway(this.label, this.seed);
  final String label;
  final Color seed;
}

class KPalette {
  const KPalette._(this.values);
  final Map<KColorRole, Color> values;
  Color operator [](KColorRole role) => values[role]!;
  static final _tonalCache =
      <(Brightness, bool, Color, bool, bool), KPalette>{};

  static KPalette _create(
    Brightness brightness,
    bool contrast,
    Color seed,
    bool curated,
    bool product,
  ) {
    final dark = brightness == Brightness.dark;
    final level = contrast ? .5 : 0.0;
    ColorScheme tones(Color seed, Brightness appearance) =>
        ColorScheme.fromSeed(
          seedColor: seed,
          brightness: appearance,
          dynamicSchemeVariant: DynamicSchemeVariant.fidelity,
          contrastLevel: level,
        );
    final c = tones(seed, brightness);
    // Product selection roles use the source's HCT tonal palette, not opacity.
    final primaryTones = TonalPalette.fromHct(Hct.fromInt(seed.toARGB32()));
    Color primaryTone(int tone) => Color(primaryTones.get(tone));

    // Use the appearance-specific MD foreground/background pair.
    final button = c;
    final warning = tones(const Color(0xff8a641f), brightness);
    final success = tones(const Color(0xff326b52), brightness);
    Color neutral(int light, int night) => Color(dark ? night : light);
    final content = neutral(0xffffffff, 0xff1e1e1e);
    final text = neutral(0xff242424, 0xffe7e7e7);
    final muted = contrast
        ? neutral(0xff4a4a4a, 0xffcccccc)
        : neutral(0xff666666, 0xffb0b0b0);
    return KPalette._(
      Map.unmodifiable({
        KColorRole.background: neutral(0xffeeeeee, 0xff181818),
        KColorRole.surface: content,
        KColorRole.navigation: neutral(0xfff3f3f3, 0xff222222),
        KColorRole.input: neutral(0xfffafafa, 0xff242424),
        KColorRole.elevated: content,
        KColorRole.text: text,
        KColorRole.secondary: muted,
        KColorRole.placeholder: muted,
        KColorRole.disabled: Color.lerp(content, text, .38)!,
        KColorRole.border: contrast
            ? neutral(0xff565656, 0xffb0b0b0)
            : const Color(0xff858585),
        KColorRole.separator: neutral(0xffe3e3e3, 0xff383838),
        KColorRole.accent: c.primary,
        KColorRole.actionFill: button.primary,
        KColorRole.onAccent: button.onPrimary,
        KColorRole.focus: c.primary,
        KColorRole.selection: primaryTone(
          dark ? (contrast ? 40 : 30) : (contrast ? 85 : 90),
        ),
        KColorRole.onSelection: primaryTone(dark ? 95 : 20),
        KColorRole.navigationSelection: primaryTone(
          dark ? (contrast ? 35 : 25) : (contrast ? 90 : 95),
        ),
        KColorRole.onNavigationSelection: primaryTone(dark ? 95 : 20),
        KColorRole.inactiveSelection: c.secondaryContainer,
        KColorRole.primaryContainer: c.primaryContainer,
        KColorRole.onPrimaryContainer: c.onPrimaryContainer,
        KColorRole.secondaryAccent: c.secondary,
        KColorRole.onSecondaryAccent: c.onSecondary,
        KColorRole.tertiaryAccent: c.tertiary,
        KColorRole.onTertiaryAccent: c.onTertiary,
        KColorRole.tertiaryContainer: c.tertiaryContainer,
        KColorRole.onTertiaryContainer: c.onTertiaryContainer,
        KColorRole.secondaryContainer: c.secondaryContainer,
        KColorRole.onSecondaryContainer: c.onSecondaryContainer,
        KColorRole.danger: c.error,
        KColorRole.dangerContainer: c.errorContainer,
        KColorRole.onDangerContainer: c.onErrorContainer,
        KColorRole.favorite: contrast
            ? neutral(0xff865500, 0xffffdd91)
            : neutral(0xffe8a500, 0xffffc45c),
        KColorRole.favoriteContainer: neutral(0xfffff4d6, 0xff453315),
        KColorRole.warning: warning.primary,
        KColorRole.warningContainer: warning.primaryContainer,
        KColorRole.onWarningContainer: warning.onPrimaryContainer,
        KColorRole.success: success.primary,
        KColorRole.successContainer: success.primaryContainer,
        KColorRole.onSuccessContainer: success.onPrimaryContainer,
        KColorRole.workspaceActionSurface: neutral(0xfff1f3f7, 0xff2b3445),
        KColorRole.workspaceVaultIdentity: neutral(0xffe7edf7, 0xff2b3b52),
        KColorRole.onWorkspaceVaultIdentity: neutral(0xff456285, 0xffd3def4),
        KColorRole.workspaceLock: neutral(0xff9bddff, 0xff316583),
        KColorRole.onWorkspaceLock: neutral(0xff164968, 0xffd2efff),
        KColorRole.workspaceNavBlue: const Color(0xff2864d5),
        KColorRole.workspaceNavRose: const Color(0xffbd3260),
        KColorRole.workspaceNavTeal: const Color(0xff097565),
        KColorRole.workspaceSky: neutral(0xffdcecff, 0xff294a72),
        KColorRole.onWorkspaceSky: neutral(0xff21518c, 0xffd3e7ff),
        KColorRole.workspaceRose: neutral(0xfff9e0e4, 0xff573446),
        KColorRole.onWorkspaceRose: neutral(0xff9b304b, 0xffffd3e2),
        KColorRole.workspaceAmber: neutral(0xfff9e5cf, 0xff5b4630),
        KColorRole.onWorkspaceAmber: neutral(0xff8e471b, 0xffffdfb1),
        KColorRole.workspaceCancel: neutral(0xffe8f1f9, 0xff24374a),
        KColorRole.onWorkspaceCancel: neutral(0xff2c4e6c, 0xffc8e1fa),
        KColorRole.workspaceCancelBorder: neutral(0xffccddec, 0xff415b73),
        KColorRole.workspaceSaveDisabled: neutral(0xffe9edf3, 0xff2a303d),
        KColorRole.workspaceMint: neutral(0xffd7eeec, 0xff224b49),
        KColorRole.onWorkspaceMint: neutral(0xff116864, 0xffb9f0e6),
        KColorRole.scrim: c.scrim.withValues(alpha: dark ? .60 : .40),
        KColorRole.shadow: c.shadow.withValues(alpha: dark ? .40 : .14),
        if (product) ...{
          KColorRole.background: neutral(0xfff6f7fb, 0xff141823),
          KColorRole.surface: neutral(0xffffffff, 0xff1c2130),
          KColorRole.elevated: neutral(0xffffffff, 0xff252c3d),
          KColorRole.navigation: neutral(0xfff0f2f6, 0xff202637),
          KColorRole.input: neutral(0xfff6f7fb, 0xff171c29),
          KColorRole.text: neutral(0xff20283d, 0xffedf0fa),
          KColorRole.secondary: contrast
              ? neutral(0xff414b63, 0xffd6ddef)
              : neutral(0xff626c80, 0xffb9c3d8),
          KColorRole.placeholder: neutral(0xff626c80, 0xffb9c3d8),
          KColorRole.disabled: neutral(0xff8a94a8, 0xff8792ac),
          KColorRole.border: contrast
              ? neutral(0xff4f5b75, 0xffaab6ce)
              : neutral(0xff78849d, 0xff74809d),
          KColorRole.separator: neutral(0xffdce2ee, 0xff343e53),
          KColorRole.selection: contrast
              ? neutral(0xffdbe3ff, 0xff405184)
              : neutral(0xffe2f3ff, 0xff303e67),
          KColorRole.navigationSelection: contrast
              ? neutral(0xffdbe3ff, 0xff405184)
              : neutral(0xffe2f3ff, 0xff303e67),
          KColorRole.onSelection: neutral(0xff20283d, 0xffedf0fa),
          KColorRole.onNavigationSelection: neutral(0xff19577f, 0xffedf0fa),
          KColorRole.accent: contrast
              ? neutral(0xff384da8, 0xffdbe2ff)
              : neutral(0xff4d5ed2, 0xffbcc8ff),
          KColorRole.actionFill: contrast
              ? neutral(0xff384da8, 0xffdbe2ff)
              : neutral(0xff4d5ed2, 0xffbcc8ff),
          KColorRole.onAccent: neutral(0xffffffff, 0xff17244e),
          KColorRole.primaryContainer: neutral(0xffe2f3ff, 0xff303e67),
          KColorRole.onPrimaryContainer: neutral(0xff19577f, 0xffedf0fa),
          KColorRole.focus: neutral(0xff4d5ed2, 0xffbcc8ff),
        },
        if (curated) ...{
          KColorRole.navigation: neutral(0xfff3f6fa, 0xff202832),
          KColorRole.text: neutral(0xff222d3a, 0xffe7edf5),
          KColorRole.secondary: contrast
              ? neutral(0xff3c4c60, 0xffc7d3e2)
              : neutral(0xff536274, 0xffadbacb),
          KColorRole.separator: neutral(0xffe1e7ee, 0xff364250),
          KColorRole.selection: primaryTone(
            dark ? (contrast ? 40 : 30) : (contrast ? 85 : 92),
          ),
          KColorRole.accent: neutral(0xff354c63, 0xffb8cde3),
          KColorRole.actionFill: neutral(0xff354c63, 0xffb8cde3),
          KColorRole.onAccent: neutral(0xffffffff, 0xff172b40),
          KColorRole.focus: neutral(0xff354c63, 0xffb8cde3),
          KColorRole.primaryContainer: neutral(0xffe0e9f2, 0xff30465c),
          KColorRole.onPrimaryContainer: neutral(0xff233c54, 0xffe0e9f2),
          KColorRole.secondaryAccent: neutral(0xff346157, 0xffa6cebf),
          KColorRole.onSecondaryAccent: neutral(0xffffffff, 0xff193a31),
          KColorRole.secondaryContainer: neutral(0xffdcece5, 0xff294b41),
          KColorRole.onSecondaryContainer: neutral(0xff244d42, 0xffdcece5),
          KColorRole.tertiaryAccent: neutral(0xff805437, 0xffedbc99),
          KColorRole.onTertiaryAccent: neutral(0xffffffff, 0xff482a17),
          KColorRole.tertiaryContainer: neutral(0xfff4e5d8, 0xff5d3c27),
          KColorRole.onTertiaryContainer: neutral(0xff643f28, 0xfff4e5d8),
        },
      }),
    );
  }

  static KPalette resolve(
    Brightness brightness,
    bool contrast, [
    KColorway colorway = KColorway.indigo,
    Color? sourceColor,
  ]) {
    final seed = sourceColor ?? colorway.seed;
    final curated = colorway == KColorway.slateDraft && sourceColor == null;
    final product = colorway == KColorway.keelune && sourceColor == null;
    final key = (brightness, contrast, seed, curated, product);
    // Hot reload can retain a palette created before a new role was added.
    if (_tonalCache[key]?.values.length != KColorRole.values.length)
      _tonalCache.remove(key);
    // Keep arbitrary preview colors from accumulating without bound.
    if (_tonalCache.length >= 32 && !_tonalCache.containsKey(key))
      _tonalCache.clear();
    return _tonalCache.putIfAbsent(
      key,
      () => _create(brightness, contrast, seed, curated, product),
    );
  }

  static KPalette lerp(KPalette a, KPalette b, double t) => KPalette._(
    Map.unmodifiable({
      for (final role in KColorRole.values)
        role: Color.lerp(a[role], b[role], t)!,
    }),
  );
}
