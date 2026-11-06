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
      role(28, 34, headingWeight);
  TextStyle get title =>
      role(profile.touch ? 22 : 24, profile.touch ? 28 : 30, FontWeight.w500);
  TextStyle get section =>
      role(profile.touch ? 17 : 16, profile.touch ? 24 : 22, FontWeight.w500);
  TextStyle get dialogTitle => role(20, 26, headingWeight);
  TextStyle get entryTitle => role(17, 24, FontWeight.w500);
  TextStyle get entrySubtitle => role(14, 20);
  TextStyle get workspaceHeading => role(17, 24, headingWeight);
  TextStyle get workspaceEntryHeading => role(22, 28, headingWeight);
  TextStyle get workspaceNavigation =>
      profile.touch ? body : role(13, 18);
  TextStyle workspaceRowTitle({required bool selected}) => role(
    profile.touch ? 16 : 14,
    profile.touch ? 22 : 20,
    selected ? FontWeight.w500 : FontWeight.w400,
  );
  TextStyle get workspaceRowSubtitle => profile.touch ? entrySubtitle : role(12, 17);
  TextStyle get workspaceFieldLabel => profile.touch ? caption : role(12, 17);
  TextStyle get body => role(profile.bodySize, profile.touch ? 24 : 22);
  TextStyle get control =>
      role(profile.touch ? profile.bodySize : 14, profile.touch ? 22 : 20);
  TextStyle get caption => role(profile.captionSize, profile.touch ? 20 : 18);
  double get controlLine => profile.touch ? 22 : 20;
  // HarmonyOS Sans remains the text face on non-Apple hosts, including secrets.
  // It is proportional; do not claim fixed-width glyphs there.
  TextStyle get code => body.copyWith(fontFamily: apple ? 'Menlo' : family);
}
