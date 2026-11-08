import 'package:flutter/material.dart';

import 'metrics.dart';
import 'typography.dart';
import 'palette.dart';
export 'metrics.dart';
export 'typography.dart';
export 'palette.dart';

/// Product semantics, independent of Material component defaults and vault data.
@immutable
class KDesign extends ThemeExtension<KDesign> {
  factory KDesign.forPlatform({required TargetPlatform platform, required Brightness brightness}) => KDesign(
    profile: switch (platform) {
      TargetPlatform.iOS => KProfile.ios,
      TargetPlatform.android => KProfile.android,
      _ => KProfile.desktop,
    }, typographyPlatform: platform, brightness: brightness);

  const KDesign({
    required this.profile,
    required this.brightness,
    this.highContrast = false,
    this.typographyPlatform,
    this.colorway = KColorway.indigo,
    this.sourceColor,
  }) : _palette = null;
  const KDesign._({
    required this.profile,
    required this.brightness,
    required this.highContrast,
    this.typographyPlatform,
    this.colorway = KColorway.indigo,
    this.sourceColor,
    required KPalette palette,
  }) : _palette = palette;
  final KPalette? _palette;
  KPalette get palette =>
      _palette ??
      KPalette.resolve(brightness, highContrast, colorway, sourceColor);
  KMetrics get metrics => KMetrics(profile);
  KTypography get typography =>
      KTypography(profile, platform: typographyPlatform);

  /// Optional host override for design previews; omitted by product themes.
  final TargetPlatform? typographyPlatform;
  final KColorway colorway;
  final Color? sourceColor;
  final KProfile profile;
  final Brightness brightness;
  final bool highContrast;
  bool get dark => brightness == Brightness.dark;
  Color get background => palette[KColorRole.background];
  Color get surface => palette[KColorRole.surface];
  Color get navigation => palette[KColorRole.navigation];
  Color get input => palette[KColorRole.input];
  Color get elevated => palette[KColorRole.elevated];
  Color get text => palette[KColorRole.text];
  Color get secondary => palette[KColorRole.secondary];
  Color get placeholder => palette[KColorRole.placeholder];
  Color get disabled => palette[KColorRole.disabled];
  Color get border => palette[KColorRole.border];
  Color get separator => palette[KColorRole.separator];
  Color get accent => palette[KColorRole.accent];
  Color get actionFill => palette[KColorRole.actionFill];
  Color get onAccent => palette[KColorRole.onAccent];
  Color get focus => palette[KColorRole.focus];
  Color get inactiveSelection => palette[KColorRole.inactiveSelection];
  Color get danger => palette[KColorRole.danger];
  Color get warning => palette[KColorRole.warning];
  Color get success => palette[KColorRole.success];
  Color get scrim => palette[KColorRole.scrim];
  Color get shadow => palette[KColorRole.shadow];
  Color get selection => palette[KColorRole.selection];
  Color get navigationSelection => palette[KColorRole.navigationSelection];
  Color get onNavigationSelection => palette[KColorRole.onNavigationSelection];
  Color get onSelection => palette[KColorRole.onSelection];
  Color get primaryContainer => palette[KColorRole.primaryContainer];
  Color get onPrimaryContainer => palette[KColorRole.onPrimaryContainer];
  Color get secondaryContainer => palette[KColorRole.secondaryContainer];
  Color get onSecondaryContainer => palette[KColorRole.onSecondaryContainer];
  Color get dangerContainer => palette[KColorRole.dangerContainer];
  Color get onDangerContainer => palette[KColorRole.onDangerContainer];
  Color get warningContainer => palette[KColorRole.warningContainer];
  Color get onWarningContainer => palette[KColorRole.onWarningContainer];
  Color get successContainer => palette[KColorRole.successContainer];
  Color get onSuccessContainer => palette[KColorRole.onSuccessContainer];
  Color hoverOverlay(Color foreground) =>
      foreground.withValues(alpha: KStateOpacity.hover);
  Color pressedOverlay(Color foreground) =>
      foreground.withValues(alpha: KStateOpacity.pressed);

  static KDesign of(BuildContext context) =>
      Theme.of(context).extension<KDesign>()!;
  @override
  KDesign copyWith({
    KProfile? profile,
    KColorway? colorway,
    Color? sourceColor,
    Brightness? brightness,
    bool? highContrast,
    TargetPlatform? typographyPlatform,
  }) => KDesign(
    profile: profile ?? this.profile,
    colorway: colorway ?? this.colorway,
    sourceColor: sourceColor ?? this.sourceColor,
    brightness: brightness ?? this.brightness,
    highContrast: highContrast ?? this.highContrast,
    typographyPlatform: typographyPlatform ?? this.typographyPlatform,
  );
  @override
  KDesign lerp(covariant KDesign? other, double t) {
    if (other == null) return this;
    final target = t < .5 ? this : other;
    return KDesign._(
      profile: target.profile,
      colorway: target.colorway,
      sourceColor: target.sourceColor,
      brightness: target.brightness,
      highContrast: target.highContrast,
      typographyPlatform: target.typographyPlatform,
      palette: KPalette.lerp(palette, other.palette, t),
    );
  }

  ThemeData theme() {
    final scheme = ColorScheme(
      brightness: brightness,
      secondary: accent,
      onSecondary: surface,
      primaryContainer: primaryContainer,
      onPrimaryContainer: onPrimaryContainer,
      secondaryContainer: secondaryContainer,
      onSecondaryContainer: onSecondaryContainer,
      errorContainer: dangerContainer,
      onErrorContainer: onDangerContainer,
      primary: actionFill,
      onPrimary: onAccent,
      surface: surface,
      onSurface: text,
      onSurfaceVariant: secondary,
      outline: border,
      outlineVariant: separator,
      error: danger,
      onError: surface,
      surfaceTint: Colors.transparent,
    );
    final typography = this.typography;
    final family = typography.family;
    final type =
        TextTheme(
              displayLarge: typography.pageTitle,
              displayMedium: typography.pageTitle,
              displaySmall: typography.pageTitle,
              headlineLarge: typography.pageTitle,
              headlineMedium: typography.pageTitle,
              headlineSmall: typography.pageTitle,
              titleLarge: typography.title,
              titleMedium: typography.section,
              titleSmall: typography.section,
              bodyLarge: typography.body,
              bodyMedium: typography.body,
              bodySmall: typography.caption.copyWith(color: secondary),
              labelLarge: typography.control,
              labelMedium: typography.control,
              labelSmall: typography.caption.copyWith(color: secondary),
            )
            .apply(bodyColor: text, displayColor: text)
            .copyWith(
              bodySmall: typography.caption.copyWith(color: secondary),
              labelSmall: typography.caption.copyWith(color: secondary),
            );
    return ThemeData(
      // Material provides Flutter primitives; all exposed components are styled
      // by Keelune tokens. This flag is not the product design language.
      useMaterial3: false,
      brightness: brightness,
      colorScheme: scheme,
      platform: switch (profile) {
        KProfile.desktop => TargetPlatform.macOS,
        KProfile.ios => TargetPlatform.iOS,
        KProfile.android || KProfile.compact => TargetPlatform.android,
      },
      fontFamily: family,
      scaffoldBackgroundColor: background,
      canvasColor: surface,
      textTheme: type,
      primaryTextTheme: type,
      extensions: [this],
      dividerColor: separator,
      dividerTheme: DividerThemeData(color: separator, thickness: 1, space: 1),
      disabledColor: disabled,
      iconTheme: IconThemeData(color: secondary, size: metrics.icon),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: accent,
        selectionColor: selection,
        selectionHandleColor: accent,
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: elevated,
        surfaceTintColor: Colors.transparent,
        elevation: 2,
        shadowColor: shadow.withValues(alpha: .12),
        textStyle: typography.control.copyWith(color: text),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(KRadius.popover),
          side: BorderSide(color: separator),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: elevated,
        surfaceTintColor: Colors.transparent,
        elevation: KDepth.dialog,
        shadowColor: shadow,
        barrierColor: scrim,
      ),
      splashFactory: NoSplash.splashFactory,
      splashColor: Colors.transparent,
      highlightColor: Colors.transparent,
      focusColor: Colors.transparent,
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: elevated,
        modalBackgroundColor: elevated,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
      ),
      hoverColor: hoverOverlay(text),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: input,
        isDense: true,
        visualDensity: VisualDensity.standard,
        constraints: BoxConstraints(minHeight: metrics.fieldHeight),
        contentPadding: metrics.fieldPadding,
        hintStyle: typography.body.copyWith(color: placeholder),
        suffixIconConstraints: BoxConstraints(
          minWidth: metrics.target,
          minHeight: metrics.target,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(KRadius.controlFor(profile)),
          borderSide: BorderSide(
            color: border,
            width: highContrast ? KStroke.focus : KStroke.border,
          ),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(KRadius.controlFor(profile)),
          borderSide: BorderSide(
            color: border,
            width: highContrast ? KStroke.focus : KStroke.border,
          ),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(KRadius.controlFor(profile)),
          borderSide: BorderSide(color: focus, width: KStroke.focus),
        ),
        disabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(KRadius.controlFor(profile)),
          borderSide: BorderSide(color: separator),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: text,
        contentTextStyle: typography.body.copyWith(color: surface),
        elevation: 0,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(KRadius.notice)),
      ),
      tooltipTheme: TooltipThemeData(
        waitDuration: KMotion.tooltip,
        textStyle: typography.caption.copyWith(color: surface),
        decoration: BoxDecoration(
          color: text,
          borderRadius: BorderRadius.circular(6),
        ),
      ),
    );
  }
}
