import 'package:material_ui/material_ui.dart';

import 'metrics.dart';

/// Semantic type roles; sizes and line boxes are deliberately independent.
class KTypography {
  const KTypography(this.profile);

  final KProfile profile;
  String get family => 'packages/keeplune_ui/HarmonyOSSansSC3500';
  FontWeight get headingWeight => FontWeight.w600;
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
  TextStyle get pageTitle => role(28, 34, headingWeight);
  TextStyle get title =>
      role(profile.touch ? 22 : 24, profile.touch ? 28 : 30, FontWeight.w500);
  TextStyle get section =>
      role(profile.touch ? 17 : 16, profile.touch ? 24 : 22, FontWeight.w500);
  TextStyle get dialogTitle => role(20, 26, headingWeight);
  TextStyle get entryTitle => role(17, 24, FontWeight.w500);
  TextStyle get entrySubtitle => role(14, 20);
  TextStyle get workspaceVaultTitle => role(15, 20, FontWeight.w600);
  TextStyle get workspaceHeading => role(17, 24, headingWeight);
  TextStyle get workspaceListHeading => role(23, 32, headingWeight);
  TextStyle get workspaceEntryHeading => role(25, 32, headingWeight);
  TextStyle get workspaceNavigation => profile.touch ? body : role(15, 22);
  TextStyle workspaceRowTitle({required bool selected}) => role(
    profile.touch ? 16 : 15,
    22,
    selected && profile.touch ? FontWeight.w500 : FontWeight.w400,
  );
  TextStyle get workspaceRowSubtitle =>
      profile.touch ? entrySubtitle : role(13, 18);
  TextStyle get workspaceListSection => role(12, 17, FontWeight.w500);
  TextStyle get workspaceFieldLabel => profile.touch ? caption : role(13, 18);
  TextStyle get body => role(profile.bodySize, profile.touch ? 24 : 22);
  TextStyle get control =>
      role(profile.touch ? profile.bodySize : 14, profile.touch ? 22 : 20);
  TextStyle get caption => role(profile.captionSize, profile.touch ? 20 : 18);
  double get controlLine => profile.touch ? 22 : 20;
  TextStyle get code => body.copyWith(fontFamily: 'monospace');
}
