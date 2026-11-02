import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

enum KProfile { desktop, ios, android }

extension KProfileMetrics on KProfile {
  bool get touch => this != KProfile.desktop;
  double get target => switch (this) { KProfile.desktop => 34, KProfile.ios => 44, KProfile.android => 48 };
  double get fieldHeight => touch ? 48 : 38;
  double get bodySize => this == KProfile.ios ? 17 : touch ? 16 : 14;
  double get captionSize => touch ? 14 : 12;
  double get rowHeight => touch ? 64 : 52;
  double get iconSize => touch ? 22 : 18;
  String get label => switch (this) { KProfile.desktop => '桌面', KProfile.ios => 'iOS', KProfile.android => 'Android' };
}

/// Semantic type roles; sizes and line boxes are deliberately independent.
class KTypography {
  KTypography(this.profile);
  final KProfile profile;
  String get family => switch (defaultTargetPlatform) {
    TargetPlatform.macOS || TargetPlatform.iOS => '.AppleSystemUIFont',
    TargetPlatform.android => 'Roboto',
    TargetPlatform.windows => 'Segoe UI',
    _ => 'sans-serif',
  };
  TextStyle role(double size, double line, [FontWeight weight = FontWeight.w400]) => TextStyle(
    fontFamily: family, fontSize: size, height: line / size,
    fontWeight: weight, leadingDistribution: TextLeadingDistribution.even,
  );
  TextStyle get pageTitle => role(profile.touch ? 28 : 24, profile.touch ? 34 : 30, FontWeight.w600);
  TextStyle get title => role(profile.touch ? 22 : 20, profile.touch ? 28 : 26, FontWeight.w500);
  TextStyle get section => role(profile.touch ? 17 : 14, profile.touch ? 24 : 20, FontWeight.w500);
  TextStyle get body => role(profile.bodySize, profile.touch ? 24 : 20);
  TextStyle get control => role(profile.touch ? profile.bodySize : 13, profile.touch ? 22 : 18);
  TextStyle get caption => role(profile.captionSize, profile.touch ? 20 : 16);
  double get controlLine => profile.touch ? 22 : 18;
  double get buttonIcon => profile.touch ? 20 : 16;
}

abstract final class KSpace {
  static const xs = 4.0, sm = 8.0, md = 12.0, lg = 16.0, xl = 24.0, xxl = 32.0;
  static const scale = [xs, sm, md, lg, xl, xxl];
}

abstract final class KRadius {
  static const control = 6.0, popover = 12.0, dialog = 14.0;
}

abstract final class KLayout {
  static const medium = 820.0, expanded = 1120.0;
  static const sidebar = 236.0, entryList = 312.0, editorMax = 720.0, authMax = 360.0;
}

abstract final class KMotion {
  static const feedback = Duration(milliseconds: 120);
  static const content = Duration(milliseconds: 180);
  static const copied = Duration(seconds: 2);
}

/// Product semantics, independent of Material component defaults and vault data.
@immutable
class KDesign extends ThemeExtension<KDesign> {
  const KDesign({required this.profile, required this.brightness, this.highContrast = false});
  final KProfile profile;
  final Brightness brightness;
  final bool highContrast;
  bool get dark => brightness == Brightness.dark;
  Color get background => dark ? const Color(0xff202023) : const Color(0xfff5f5f7);
  Color get surface => dark ? const Color(0xff252528) : Colors.white;
  Color get navigation => dark ? const Color(0xff2c2c30) : const Color(0xffedeef1);
  Color get input => dark ? const Color(0xff303034) : Colors.white;
  Color get text => dark ? const Color(0xfff5f5f7) : const Color(0xff202127);
  Color get secondary => dark ? const Color(0xffb5b6bf) : const Color(0xff62646e);
  Color get border => highContrast ? secondary : dark ? const Color(0xff81838d) : const Color(0xff858892);
  Color get separator => highContrast ? secondary : dark ? const Color(0xff46464c) : const Color(0xffd6d7dd);
  Color get accent => dark ? const Color(0xff9bb4ce) : const Color(0xff466b91);
  Color get actionFill => dark ? const Color(0xff4d7094) : const Color(0xff466b91);
  Color get onAccent => Colors.white;
  Color get selection => accent.withValues(alpha: dark ? .19 : .10);
  Color get danger => dark ? const Color(0xffff989b) : const Color(0xffb52832);
  Color get warning => dark ? const Color(0xffecc275) : const Color(0xff805500);
  Color get success => dark ? const Color(0xff8ed5a8) : const Color(0xff286b40);

  static KDesign of(BuildContext context) => Theme.of(context).extension<KDesign>()!;
  @override
  KDesign copyWith({KProfile? profile, Brightness? brightness, bool? highContrast}) => KDesign(
    profile: profile ?? this.profile, brightness: brightness ?? this.brightness,
    highContrast: highContrast ?? this.highContrast,
  );
  @override
  KDesign lerp(covariant KDesign? other, double t) => other == null || t < .5 ? this : other;

  ThemeData theme() {
    final scheme = ColorScheme.fromSeed(seedColor: accent, brightness: brightness).copyWith(
      primary: actionFill, onPrimary: onAccent, surface: surface, onSurface: text,
      onSurfaceVariant: secondary, outline: border, outlineVariant: separator,
      error: danger, surfaceTint: Colors.transparent,
    );
    final typography = KTypography(profile);
    final family = typography.family;
    final type = TextTheme(
      displayLarge: typography.pageTitle, displayMedium: typography.pageTitle,
      displaySmall: typography.pageTitle, headlineLarge: typography.pageTitle,
      headlineMedium: typography.pageTitle, headlineSmall: typography.pageTitle,
      titleLarge: typography.title, titleMedium: typography.section,
      titleSmall: typography.section, bodyLarge: typography.body,
      bodyMedium: typography.body, bodySmall: typography.caption.copyWith(color: secondary),
      labelLarge: typography.control, labelMedium: typography.control,
      labelSmall: typography.caption.copyWith(color: secondary),
    ).apply(bodyColor: text, displayColor: text).copyWith(
      bodySmall: typography.caption.copyWith(color: secondary),
      labelSmall: typography.caption.copyWith(color: secondary),
    );
    return ThemeData(
      // Material provides Flutter primitives; all exposed components are styled
      // by Keeplune tokens. This flag is not the product design language.
      useMaterial3: false, brightness: brightness, colorScheme: scheme,
      platform: switch (profile) { KProfile.desktop => TargetPlatform.macOS, KProfile.ios => TargetPlatform.iOS, KProfile.android => TargetPlatform.android },
      fontFamily: family, scaffoldBackgroundColor: background, canvasColor: surface,
      textTheme: type, primaryTextTheme: type,
      extensions: [this], dividerColor: separator,
      dividerTheme: DividerThemeData(color: separator, thickness: 1, space: 1),
      splashFactory: NoSplash.splashFactory,
      focusColor: accent.withValues(alpha: .14), hoverColor: accent.withValues(alpha: .06),
      inputDecorationTheme: InputDecorationTheme(
        filled: true, fillColor: input, isDense: !profile.touch,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(KRadius.control), borderSide: BorderSide(color: border)),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(KRadius.control), borderSide: BorderSide(color: border)),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(KRadius.control), borderSide: BorderSide(color: accent, width: 2)),
        disabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(KRadius.control), borderSide: BorderSide(color: separator)),
      ),
      tooltipTheme: TooltipThemeData(waitDuration: const Duration(milliseconds: 500), textStyle: TextStyle(fontSize: 12, color: surface), decoration: BoxDecoration(color: text, borderRadius: BorderRadius.circular(6))),
    );
  }
}
