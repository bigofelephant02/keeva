import 'package:flutter/material.dart';

/// Explicit semantic colors; no generated seed palette leaks into components.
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
  inactiveSelection,
  danger,
  warning,
  success,
  scrim,
  shadow,
}

class KPalette {
  const KPalette._(this.values);
  final Map<KColorRole, Color> values;
  Color operator [](KColorRole role) => values[role]!;
  static const light = KPalette._({
    KColorRole.background: Color(0xfff5f5f7),
    KColorRole.surface: Color(0xffffffff),
    KColorRole.navigation: Color(0xffedeef1),
    KColorRole.input: Color(0xffffffff),
    KColorRole.elevated: Color(0xffffffff),
    KColorRole.text: Color(0xff202127),
    KColorRole.secondary: Color(0xff62646e),
    KColorRole.placeholder: Color(0xff62646e),
    KColorRole.disabled: Color(0xff999ba4),
    KColorRole.border: Color(0xff858892),
    KColorRole.separator: Color(0xffd6d7dd),
    KColorRole.accent: Color(0xff466b91),
    KColorRole.actionFill: Color(0xff466b91),
    KColorRole.onAccent: Color(0xffffffff),
    KColorRole.focus: Color(0xff466b91),
    KColorRole.inactiveSelection: Color(0xffe3e4e9),
    KColorRole.danger: Color(0xffb52832),
    KColorRole.warning: Color(0xff805500),
    KColorRole.success: Color(0xff286b40),
    KColorRole.scrim: Color(0x66000000),
    KColorRole.shadow: Color(0x24000000),
  });
  static const dark = KPalette._({
    KColorRole.background: Color(0xff202023),
    KColorRole.surface: Color(0xff252528),
    KColorRole.navigation: Color(0xff2c2c30),
    KColorRole.input: Color(0xff303034),
    KColorRole.elevated: Color(0xff343438),
    KColorRole.text: Color(0xfff5f5f7),
    KColorRole.secondary: Color(0xffb5b6bf),
    KColorRole.placeholder: Color(0xffb5b6bf),
    KColorRole.disabled: Color(0xff777983),
    KColorRole.border: Color(0xff81838d),
    KColorRole.separator: Color(0xff46464c),
    KColorRole.accent: Color(0xff9bb4ce),
    KColorRole.actionFill: Color(0xff4d7094),
    KColorRole.onAccent: Color(0xffffffff),
    KColorRole.focus: Color(0xff9bb4ce),
    KColorRole.inactiveSelection: Color(0xff3b3c43),
    KColorRole.danger: Color(0xffff989b),
    KColorRole.warning: Color(0xffecc275),
    KColorRole.success: Color(0xff8ed5a8),
    KColorRole.scrim: Color(0x99000000),
    KColorRole.shadow: Color(0x66000000),
  });
  static final lightContrast = KPalette._({
    ...light.values,
    KColorRole.secondary: Color(0xff42444d),
    KColorRole.placeholder: Color(0xff42444d),
    KColorRole.border: Color(0xff565862),
    KColorRole.separator: Color(0xff858892),
    KColorRole.accent: Color(0xff304f71),
    KColorRole.actionFill: Color(0xff304f71),
    KColorRole.focus: Color(0xff304f71),
  });
  static final darkContrast = KPalette._({
    ...dark.values,
    KColorRole.secondary: Color(0xffdddde3),
    KColorRole.placeholder: Color(0xffdddde3),
    KColorRole.border: Color(0xffb4b6c0),
    KColorRole.separator: Color(0xff92949f),
    KColorRole.accent: Color(0xffc0d7ed),
    KColorRole.actionFill: Color(0xff3b5876),
    KColorRole.focus: Color(0xffc0d7ed),
  });
  static KPalette resolve(Brightness brightness, bool contrast) =>
      brightness == Brightness.dark
      ? (contrast ? darkContrast : dark)
      : (contrast ? lightContrast : light);
  static KPalette lerp(KPalette a, KPalette b, double t) => KPalette._(
    Map.unmodifiable({
      for (final role in KColorRole.values)
        role: Color.lerp(a[role], b[role], t)!,
    }),
  );
}
