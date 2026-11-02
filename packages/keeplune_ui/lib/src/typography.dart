import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'metrics.dart';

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
      role(profile.touch ? 28 : 24, profile.touch ? 34 : 30, FontWeight.w600);
  TextStyle get title =>
      role(profile.touch ? 22 : 20, profile.touch ? 28 : 26, FontWeight.w500);
  TextStyle get section =>
      role(profile.touch ? 17 : 14, profile.touch ? 24 : 20, FontWeight.w500);
  TextStyle get body => role(profile.bodySize, profile.touch ? 24 : 20);
  TextStyle get control =>
      role(profile.touch ? profile.bodySize : 13, profile.touch ? 22 : 18);
  TextStyle get caption => role(profile.captionSize, profile.touch ? 20 : 16);
  double get controlLine => profile.touch ? 22 : 18;
  TextStyle get code => body.copyWith(
    fontFamily: switch (defaultTargetPlatform) {
      TargetPlatform.macOS || TargetPlatform.iOS => 'Menlo',
      TargetPlatform.windows => 'Consolas',
      _ => 'monospace',
    },
  );
}
