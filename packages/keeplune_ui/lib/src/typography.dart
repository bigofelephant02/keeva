import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'metrics.dart';

/// Semantic type roles; sizes and line boxes are deliberately independent.
class KTypography {
  KTypography(this.profile, {TargetPlatform? platform})
    : platform = platform ?? defaultTargetPlatform;
  final KProfile profile;
  final TargetPlatform platform;
  bool get apple =>
      platform == TargetPlatform.macOS || platform == TargetPlatform.iOS;
  String get family =>
      apple ? '.AppleSystemUIFont' : 'packages/keeplune_ui/HarmonyOSSansSC3500';
  FontWeight get headingWeight => apple ? FontWeight.w600 : FontWeight.w500;
  TextStyle role(
    double size,
    double line, [
    FontWeight weight = FontWeight.w400,
  ]) => TextStyle(
    fontFamily: family,
    fontSize: size,
    height: line / size,
    fontWeight: weight,
    leadingDistribution: TextLeadingDistribution.even,
  );
  TextStyle get pageTitle =>
      role(profile.touch ? 28 : 24, profile.touch ? 34 : 30, headingWeight);
  TextStyle get title =>
      role(profile.touch ? 22 : 20, profile.touch ? 28 : 26, FontWeight.w500);
  TextStyle get section =>
      role(profile.touch ? 17 : 14, profile.touch ? 24 : 20, FontWeight.w500);
  TextStyle get body => role(profile.bodySize, profile.touch ? 24 : 20);
  TextStyle get control =>
      role(profile.touch ? profile.bodySize : 13, profile.touch ? 22 : 18);
  TextStyle get caption => role(profile.captionSize, profile.touch ? 20 : 16);
  double get controlLine => profile.touch ? 22 : 18;
  // HarmonyOS Sans remains the text face on non-Apple hosts, including secrets.
  // It is proportional; do not claim fixed-width glyphs there.
  TextStyle get code => body.copyWith(fontFamily: apple ? 'Menlo' : family);
}
