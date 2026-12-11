import 'package:flutter/foundation.dart'
    show LicenseEntryWithLineBreaks, LicenseRegistry, defaultTargetPlatform;
import 'package:flutter/services.dart' show rootBundle;
import 'package:material_ui/material_ui.dart';

import 'tokens.g.dart';

export 'tokens.g.dart';

/// Material 组件之外的 Keelune 角色：分类色、收藏、反色提示等。
@immutable
class KeeluneTokens extends ThemeExtension<KeeluneTokens> {
  const KeeluneTokens(
    this.colors, {
    this.surfaceMaterial = KSurfaceMaterial.liquid,
    this.iconPack = KIconPack.mingcute,
  });

  final KColors colors;
  final KSurfaceMaterial surfaceMaterial;
  final KIconPack iconPack;

  static KeeluneTokens of(BuildContext context) =>
      Theme.of(context).extension<KeeluneTokens>()!;

  @override
  KeeluneTokens copyWith({
    KColors? colors,
    KSurfaceMaterial? surfaceMaterial,
    KIconPack? iconPack,
  }) => KeeluneTokens(
    colors ?? this.colors,
    surfaceMaterial: surfaceMaterial ?? this.surfaceMaterial,
    iconPack: iconPack ?? this.iconPack,
  );

  /// 主题切换不插值：token 是离散的配对值。
  @override
  KeeluneTokens lerp(KeeluneTokens? other, double t) =>
      t < .5 ? this : (other ?? this);
}

/// 配色主题（design/tokens.json）。增强对比不随主题改变。
enum KColorStyle { ocean, violet, emerald, terracotta, amber, berry }

/// 表面材质与配色、身份图标分别选择。
enum KSurfaceMaterial { liquid, standard }

enum KIconPack { mingcute, solar, phosphor, hugeicons }

KColors keeluneColors({
  required Brightness brightness,
  required bool highContrast,
  KColorStyle style = KColorStyle.ocean,
}) => switch ((brightness, highContrast, style)) {
  (Brightness.light, true, _) => KColors.highContrastLight,
  (Brightness.dark, true, _) => KColors.highContrastDark,
  (Brightness.light, false, KColorStyle.ocean) => KColors.light,
  (Brightness.dark, false, KColorStyle.ocean) => KColors.dark,
  (Brightness.light, false, KColorStyle.violet) => KColors.violetLight,
  (Brightness.dark, false, KColorStyle.violet) => KColors.violetDark,
  (Brightness.light, false, KColorStyle.emerald) => KColors.emeraldLight,
  (Brightness.dark, false, KColorStyle.emerald) => KColors.emeraldDark,
  (Brightness.light, false, KColorStyle.terracotta) => KColors.terracottaLight,
  (Brightness.dark, false, KColorStyle.terracotta) => KColors.terracottaDark,
  (Brightness.light, false, KColorStyle.amber) => KColors.amberLight,
  (Brightness.dark, false, KColorStyle.amber) => KColors.amberDark,
  (Brightness.light, false, KColorStyle.berry) => KColors.berryLight,
  (Brightness.dark, false, KColorStyle.berry) => KColors.berryDark,
};

/// 非 Apple 平台随包的 MiSans Latin 西文字体（400/500/600）。
const kBundledLatinFontFamily = 'MiSansLatin';

/// 非 Apple 平台随包的 MiSans 10k 中文字体（400/500/600）。
const kBundledFontFamily = KTypeTokens.family;

/// Apple 平台用系统字体（返回 null），其他平台用随包 MiSans Latin 作为主字体。
String? platformFontFamily(TargetPlatform platform) => switch (platform) {
  TargetPlatform.macOS || TargetPlatform.iOS => null,
  _ => kBundledLatinFontFamily,
};

/// Apple 平台由系统自动完成字体回退（返回 null），非 Apple 平台先回退随包 MiSans 10k，再回退系统字体。
List<String>? platformFontFallback(TargetPlatform platform) =>
    switch (platform) {
      TargetPlatform.macOS || TargetPlatform.iOS => null,
      TargetPlatform.windows => const [
        kBundledFontFamily,
        'Microsoft YaHei UI',
        'Segoe UI',
      ],
      TargetPlatform.linux => const [
        kBundledFontFamily,
        'Noto Sans CJK SC',
        'sans-serif',
      ],
      TargetPlatform.android || TargetPlatform.fuchsia => const [
        kBundledFontFamily,
        'Noto Sans CJK SC',
        'Roboto',
        'sans-serif',
      ],
    };

/// 登记随包字体许可，供关于/许可页显示。启动时调用一次。
void registerFontLicenses() => LicenseRegistry.addLicense(() async* {
  for (final path in const [
    'assets/fonts/misans_10k/LICENSE.txt',
    'assets/fonts/misans_latin/LICENSE.txt',
  ]) {
    final text = await rootBundle.loadString(path);
    yield LicenseEntryWithLineBreaks(const [
      'MiSans Fonts',
    ], text.replaceAll(String.fromCharCode(0), ''));
  }
});

const _themeCacheLimit = 32;

@immutable
final class _ThemeCacheKey {
  const _ThemeCacheKey({
    required this.brightness,
    required this.highContrast,
    required this.style,
    required this.surfaceMaterial,
    required this.iconPack,
    required this.fontFamily,
    required this.fontFamilyFallback,
    required this.platform,
  });

  final Brightness brightness;
  final bool highContrast;
  final KColorStyle style;
  final KSurfaceMaterial surfaceMaterial;
  final KIconPack iconPack;
  final String? fontFamily;
  final List<String>? fontFamilyFallback;
  final TargetPlatform platform;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! _ThemeCacheKey) return false;
    if (brightness != other.brightness ||
        highContrast != other.highContrast ||
        style != other.style ||
        surfaceMaterial != other.surfaceMaterial ||
        iconPack != other.iconPack ||
        fontFamily != other.fontFamily ||
        platform != other.platform) {
      return false;
    }
    final a = fontFamilyFallback;
    final b = other.fontFamilyFallback;
    if (identical(a, b)) return true;
    if (a == null || b == null || a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    brightness,
    highContrast,
    style,
    surfaceMaterial,
    iconPack,
    fontFamily,
    fontFamilyFallback == null ? null : Object.hashAll(fontFamilyFallback!),
    platform,
  );
}

final _themeCache = <_ThemeCacheKey, ({_ThemeCacheKey key, ThemeData theme})>{};

ThemeData keeluneTheme({
  required Brightness brightness,
  bool highContrast = false,
  KColorStyle style = KColorStyle.ocean,
  KSurfaceMaterial surfaceMaterial = KSurfaceMaterial.liquid,
  KIconPack iconPack = KIconPack.mingcute,
  // 字体族：null 用平台默认（Apple 系统字体）。按平台选择由调用方决定。
  String? fontFamily,
  List<String>? fontFamilyFallback,
  TargetPlatform? platform,
}) {
  final effectivePlatform = platform ?? defaultTargetPlatform;
  final lookupKey = _ThemeCacheKey(
    brightness: brightness,
    highContrast: highContrast,
    style: style,
    surfaceMaterial: surfaceMaterial,
    iconPack: iconPack,
    fontFamily: fontFamily,
    fontFamilyFallback: fontFamilyFallback,
    platform: effectivePlatform,
  );
  final hit = _themeCache.remove(lookupKey);
  if (hit != null) {
    _themeCache[hit.key] = hit;
    return hit.theme;
  }
  final frozenFallback = fontFamilyFallback == null
      ? null
      : List<String>.unmodifiable(fontFamilyFallback);
  final storeKey = _ThemeCacheKey(
    brightness: brightness,
    highContrast: highContrast,
    style: style,
    surfaceMaterial: surfaceMaterial,
    iconPack: iconPack,
    fontFamily: fontFamily,
    fontFamilyFallback: frozenFallback,
    platform: effectivePlatform,
  );
  final c = keeluneColors(
    brightness: brightness,
    highContrast: highContrast,
    style: style,
  );
  final scheme = ColorScheme(
    brightness: brightness,
    primary: c.primary,
    onPrimary: c.onPrimary,
    primaryContainer: c.primaryContainer,
    onPrimaryContainer: c.onPrimaryContainer,
    secondary: c.primary,
    onSecondary: c.onPrimary,
    error: c.error,
    onError: c.onError,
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
    shadow: c.materialShadow,
    scrim: c.scrim,
  );

  final touch = switch (effectivePlatform) {
    TargetPlatform.iOS ||
    TargetPlatform.android ||
    TargetPlatform.fuchsia => true,
    _ => false,
  };
  final type = touch ? KTypeScale.touch : KTypeScale.pointer;
  final metrics = touch ? KControlMetrics.touch : KControlMetrics.pointer;
  TextStyle t(KTypeRole role, Color color) => TextStyle(
    fontFamily: fontFamily,
    fontFamilyFallback: frozenFallback,
    fontSize: role.size,
    fontWeight: role.weight,
    color: color,
    height: role.line / role.size,
  );

  final text = TextTheme(
    displaySmall: t(KTypeTokens.pageTitle, c.onSurface),
    headlineSmall: t(KTypeTokens.dialogTitle, c.onSurface),
    titleMedium: t(KTypeTokens.workspaceHeading, c.onSurface),
    titleSmall: t(KTypeTokens.workspaceVaultTitle, c.onSurface),
    bodyLarge: t(type.body, c.onSurface),
    bodyMedium: t(type.body, c.onSurface),
    bodySmall: t(type.caption, c.onSurfaceVariant),
    labelLarge: t(KTypeTokens.confirmSubject, c.onSurface),
    labelMedium: t(type.control, c.onSurfaceVariant),
    labelSmall: t(type.fieldLabel, c.onSurfaceVariant),
  );

  OutlineInputBorder border(Color color, [double width = KStroke.border]) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(KRadius.control),
        borderSide: BorderSide(color: color, width: width),
      );
  final controlShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(KRadius.control),
  );
  final controlSize = Size(0, metrics.target);

  final theme = ThemeData(
    useMaterial3: true,
    platform: effectivePlatform,
    brightness: brightness,
    colorScheme: scheme,
    textTheme: text,
    scaffoldBackgroundColor: c.container,
    canvasColor: c.surface,
    dividerTheme: DividerThemeData(
      color: c.outline,
      thickness: KStroke.border,
      space: KStroke.border,
    ),
    iconTheme: IconThemeData(size: KIconSize.md, color: c.onSurfaceVariant),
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
      focusedBorder: border(c.primary, KStroke.focus),
      // 禁用时保留 --line 描边，不显示焦点色。
      disabledBorder: border(c.outline),
      errorBorder: border(c.error),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: c.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(KRadius.dialog),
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
            borderRadius: BorderRadius.circular(KRadius.popover),
          ),
        ),
        padding: const WidgetStatePropertyAll(EdgeInsets.all(KSpace.sm)),
      ),
    ),
    // 对应 H5 .rail [data-tip]：--surface 底、1px --line、6 圆角、很浅的软阴影，不用 Material 深灰提示框。
    tooltipTheme: TooltipThemeData(
      waitDuration: KDurations.tooltip,
      padding: const EdgeInsets.symmetric(
        horizontal: KControlShared.tooltipPadH,
        vertical: KControlShared.tooltipPadV,
      ),
      textStyle: t(type.caption, c.onSurface),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(KRadius.tooltip),
        border: Border.all(color: c.outline),
        boxShadow: [KShadow.tooltip.resolve(c.tooltipShadow)],
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: c.inverse,
      contentTextStyle: t(type.caption, c.onInverse),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(KRadius.control),
      ),
    ),
    extensions: [
      KeeluneTokens(
        c,
        surfaceMaterial: highContrast
            ? KSurfaceMaterial.standard
            : surfaceMaterial,
        iconPack: iconPack,
      ),
    ],
  );
  if (_themeCache.length >= _themeCacheLimit) {
    _themeCache.remove(_themeCache.keys.first);
  }
  _themeCache[storeKey] = (key: storeKey, theme: theme);
  return theme;
}
