import 'package:flutter/material.dart';

enum KProfile { desktop, ios, android }

extension KProfileMetrics on KProfile {
  bool get touch => this != KProfile.desktop;
  double get target => switch (this) { KProfile.desktop => 34, KProfile.ios => 44, KProfile.android => 48 };
  double get fieldHeight => touch ? 48 : 38;
  double get bodySize => touch ? 16 : 14;
  double get captionSize => touch ? 14 : 12;
  double get rowHeight => touch ? 64 : 52;
  double get iconSize => touch ? 22 : 18;
  String get label => switch (this) { KProfile.desktop => '桌面', KProfile.ios => 'iOS', KProfile.android => 'Android' };
}

abstract final class KSpace {
  static const xs = 4.0, sm = 8.0, md = 12.0, lg = 16.0, xl = 24.0, xxl = 32.0;
  static const scale = [xs, sm, md, lg, xl, xxl];
}

abstract final class KRadius {
  static const control = 8.0, popover = 12.0, dialog = 14.0;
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
  Color get accent => dark ? const Color(0xff69afff) : const Color(0xff2878d7);
  Color get onAccent {
    final l = accent.computeLuminance();
    return (l + .05) / .05 >= 1.05 / (l + .05) ? Colors.black : Colors.white;
  }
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
      primary: accent, onPrimary: onAccent, surface: surface, onSurface: text,
      onSurfaceVariant: secondary, outline: border, outlineVariant: separator,
      error: danger, surfaceTint: Colors.transparent,
    );
    final typography = Typography.material2021(platform: switch (profile) {
      KProfile.desktop => TargetPlatform.macOS, KProfile.ios => TargetPlatform.iOS,
      KProfile.android => TargetPlatform.android,
    });
    final type = (dark ? typography.white : typography.black).copyWith(
      bodyMedium: TextStyle(fontSize: profile.bodySize, height: 1.45, color: text),
      bodySmall: TextStyle(fontSize: profile.captionSize, height: 1.4, color: secondary),
      titleMedium: TextStyle(fontSize: profile.touch ? 17 : 16, fontWeight: FontWeight.w600, height: 1.3, color: text),
      titleLarge: TextStyle(fontSize: profile.touch ? 22 : 20, fontWeight: FontWeight.w600, height: 1.3, color: text),
      headlineSmall: TextStyle(fontSize: 26, fontWeight: FontWeight.w600, height: 1.25, color: text),
    );
    return ThemeData(
      // Material provides Flutter primitives; all exposed components are styled
      // by Keeplune tokens. This flag is not the product design language.
      useMaterial3: false, brightness: brightness, colorScheme: scheme,
      platform: switch (profile) { KProfile.desktop => TargetPlatform.macOS, KProfile.ios => TargetPlatform.iOS, KProfile.android => TargetPlatform.android },
      scaffoldBackgroundColor: background, canvasColor: surface, textTheme: type,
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
