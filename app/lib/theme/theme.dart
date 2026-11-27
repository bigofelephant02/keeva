import 'package:flutter/foundation.dart'
    show LicenseEntryWithLineBreaks, LicenseRegistry;
import 'package:flutter/services.dart' show rootBundle;
import 'package:material_ui/material_ui.dart';

import 'tokens.g.dart';

export 'tokens.g.dart' show KColors;

/// 尺寸刻度（docs/dev/ui.md「2026-11-26 设计 token 统一」）。
abstract final class KSpace {
  static const double xs = 4,
      sm = 8,
      md = 12,
      lg = 16,
      xl = 20,
      x2l = 24,
      x3l = 32,
      x4l = 48;
}

abstract final class KRadius {
  static const double small = 6, medium = 10, large = 14;
}

abstract final class KIcon {
  static const double small = 14, medium = 18, large = 28, stroke = 1.75;
  static const double entrySlot = 32, entrySlotDetail = 40;
}

abstract final class KControl {
  static const double desktop = 36, touch = 44;
}

abstract final class KBreakpoint {
  static const double compact = 620, medium = 930, expanded = 1100;
}

/// 字号 6 级、字重 3 种。
abstract final class KType {
  static const double caption = 11,
      secondary = 13,
      body = 15,
      subtitle = 17,
      title = 22,
      display = 28;
  static const regular = FontWeight.w400,
      medium = FontWeight.w500,
      semibold = FontWeight.w600;
}

/// Material 组件之外的 Keelune 角色：分类色、收藏、反色提示等。
@immutable
class KeeluneTokens extends ThemeExtension<KeeluneTokens> {
  const KeeluneTokens(this.colors);
  final KColors colors;

  static KeeluneTokens of(BuildContext context) =>
      Theme.of(context).extension<KeeluneTokens>()!;

  @override
  KeeluneTokens copyWith({KColors? colors}) =>
      KeeluneTokens(colors ?? this.colors);

  /// 主题切换不插值：token 是离散的配对值。
  @override
  KeeluneTokens lerp(KeeluneTokens? other, double t) =>
      t < .5 ? this : (other ?? this);
}

KColors keeluneColors({
  required Brightness brightness,
  required bool highContrast,
}) => switch ((brightness, highContrast)) {
  (Brightness.light, false) => KColors.light,
  (Brightness.dark, false) => KColors.dark,
  (Brightness.light, true) => KColors.highContrastLight,
  (Brightness.dark, true) => KColors.highContrastDark,
};

/// 非 Apple 平台随包的 HarmonyOS Sans SC 3500 字版（400/500/700）。
/// 600 由 Flutter 匹配到最近的真实字重 700。
const kHarmonyFontFamily = 'HarmonyOSSansSC3500';

/// Apple 平台用系统字体（返回 null），其他平台用鸿蒙字体。
String? platformFontFamily(TargetPlatform platform) => switch (platform) {
  TargetPlatform.macOS || TargetPlatform.iOS => null,
  _ => kHarmonyFontFamily,
};

/// 登记鸿蒙字体许可，供关于/许可页显示。启动时调用一次。
void registerFontLicenses() => LicenseRegistry.addLicense(() async* {
  final text = await rootBundle.loadString(
    'assets/fonts/harmonyos_sans_sc_3500/LICENSE.txt',
  );
  yield LicenseEntryWithLineBreaks(const [
    'HarmonyOS Sans Fonts',
  ], text.replaceAll(String.fromCharCode(0), ''));
});

ThemeData keeluneTheme({
  required Brightness brightness,
  bool highContrast = false,
  // 字体族：null 用平台默认（Apple 系统字体）。按平台选择由调用方决定。
  String? fontFamily,
  List<String>? fontFamilyFallback,
}) {
  final c = keeluneColors(brightness: brightness, highContrast: highContrast);
  final scheme = ColorScheme(
    brightness: brightness,
    primary: c.primary,
    onPrimary: c.onPrimary,
    primaryContainer: c.primaryContainer,
    onPrimaryContainer: c.onPrimaryContainer,
    secondary: c.primary,
    onSecondary: c.onPrimary,
    error: c.error,
    onError: c.onPrimary,
    errorContainer: c.errorContainer,
    onErrorContainer: c.onErrorContainer,
    surface: c.surface,
    onSurface: c.onSurface,
    onSurfaceVariant: c.onSurfaceVariant,
    surfaceContainerLowest: c.surface,
    surfaceContainerLow: c.container,
    surfaceContainer: c.container,
    surfaceContainerHigh: c.containerHigh,
    surfaceContainerHighest: c.containerHigh,
    outline: c.outlineStrong,
    outlineVariant: c.outline,
    inverseSurface: c.inverse,
    onInverseSurface: c.onInverse,
    inversePrimary: c.primaryContainer,
    shadow: const Color(0xFF000000),
    scrim: const Color(0xFF000000),
  );

  TextStyle t(double size, FontWeight weight, Color color) => TextStyle(
    fontFamily: fontFamily,
    fontFamilyFallback: fontFamilyFallback,
    fontSize: size,
    fontWeight: weight,
    color: color,
    height: 1.4,
  );

  final text = TextTheme(
    displaySmall: t(KType.display, KType.semibold, c.onSurface),
    headlineSmall: t(KType.title, KType.semibold, c.onSurface),
    titleMedium: t(KType.subtitle, KType.semibold, c.onSurface),
    titleSmall: t(KType.body, KType.semibold, c.onSurface),
    bodyLarge: t(KType.body, KType.regular, c.onSurface),
    bodyMedium: t(KType.body, KType.regular, c.onSurface),
    bodySmall: t(KType.secondary, KType.regular, c.onSurfaceVariant),
    labelLarge: t(KType.body, KType.semibold, c.onSurface),
    labelMedium: t(KType.secondary, KType.medium, c.onSurface),
    labelSmall: t(KType.caption, KType.medium, c.onSurfaceVariant),
  );

  OutlineInputBorder border(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(KRadius.medium),
        borderSide: BorderSide(color: color, width: width),
      );
  final controlShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(KRadius.medium),
  );
  const controlSize = Size(0, KControl.desktop);

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    textTheme: text,
    scaffoldBackgroundColor: c.container,
    canvasColor: c.surface,
    dividerTheme: DividerThemeData(color: c.outline, thickness: 1, space: 1),
    iconTheme: IconThemeData(size: KIcon.medium, color: c.onSurfaceVariant),
    focusColor: c.primary,
    hoverColor: c.hover,
    splashFactory: NoSplash.splashFactory,
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: controlSize,
        shape: controlShape,
        textStyle: text.labelLarge,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: controlSize,
        shape: controlShape,
        textStyle: text.labelLarge,
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      // H5 .field input:disabled{background:var(--navigation)}。
      fillColor: WidgetStateColor.resolveWith(
        (s) => s.contains(WidgetState.disabled) ? c.containerHigh : c.container,
      ),
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(
        horizontal: KSpace.md,
        vertical: KSpace.sm,
      ),
      border: border(c.outline),
      enabledBorder: border(c.outline),
      focusedBorder: border(c.primary, 2),
      // 禁用时保留 --line 描边，不显示焦点色。
      disabledBorder: border(c.outline),
      errorBorder: border(c.error),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: c.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(KRadius.large),
      ),
    ),
    // 对应 H5 .popover：1px 描边、大圆角、浅阴影，不用 Material 的深色投影。
    menuTheme: MenuThemeData(
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(c.surface),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        // Material elevation 的投影边缘紧、发硬，和 H5 的大模糊软阴影不像；菜单只保留 1px 描边。
        elevation: const WidgetStatePropertyAll(0),
        shadowColor: const WidgetStatePropertyAll(Colors.transparent),
        side: WidgetStatePropertyAll(BorderSide(color: c.outline)),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(KRadius.large),
          ),
        ),
        padding: const WidgetStatePropertyAll(EdgeInsets.all(KSpace.sm)),
      ),
    ),
    // 对应 H5 .rail [data-tip]：--surface 底、1px --line、6 圆角、很浅的软阴影，不用 Material 深灰提示框。
    tooltipTheme: TooltipThemeData(
      waitDuration: const Duration(milliseconds: 500),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      textStyle: t(KType.secondary, KType.regular, c.onSurface),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: c.outline),
        boxShadow: const [
          BoxShadow(
            offset: Offset(0, 4),
            blurRadius: 14,
            color: Color(0x1020283D),
          ),
        ],
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: c.inverse,
      contentTextStyle: t(KType.secondary, KType.regular, c.onInverse),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(KRadius.medium),
      ),
    ),
    extensions: [KeeluneTokens(c)],
  );
}
