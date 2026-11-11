import 'package:flutter/material.dart';

enum KProfile { desktop, ios, android, compact }

extension KProfileMetrics on KProfile {
  bool get touch => this != KProfile.desktop;
  double get target => switch (this) {
    KProfile.desktop => 36,
    KProfile.ios => 44,
    KProfile.android || KProfile.compact => 48,
  };
  double get fieldHeight => touch ? 48 : 40;
  double get bodySize => this == KProfile.ios
      ? 17
      : touch
      ? 16
      : 15;
  double get captionSize => touch ? 14 : 13;
  double get rowHeight => touch ? 64 : 60;
  double get iconSize => touch ? 22 : 18;
  String get label => switch (this) {
    KProfile.desktop => '桌面',
    KProfile.ios => 'iOS',
    KProfile.android => 'Android',
    KProfile.compact => '窄屏',
  };
}

abstract final class KSpace {
  static const xs = 4.0, sm = 8.0, md = 12.0, lg = 16.0, xl = 24.0, xxl = 32.0;
  static const scale = [xs, sm, md, lg, xl, xxl];
  static const iconLabel = 6.0, labelField = 6.0, related = 8.0;
  static const fieldGap = 16.0, sectionGap = 32.0;
}

abstract final class KRadius {
  static const control = 10.0,
      row = 12.0,
      notice = 12.0,
      popover = 12.0,
      dialog = 16.0;
  static double controlFor(KProfile profile) => control;
  static double rowFor(KProfile profile) => row;
}

abstract final class KLayout {
  static KProfile profileForWindow(BuildContext context) {
    final media = MediaQuery.maybeOf(context);
    if (media == null) return KProfile.desktop;
    final width = media.size.width - media.padding.horizontal;
    return width < medium ? KProfile.compact : KProfile.desktop;
  }

  static const medium = 820.0, expanded = 1120.0;
  static const sidebar = 236.0,
      entryList = 312.0,
      editorMax = 720.0,
      authMax = 360.0;
  static const dialogMax = 420.0;
  static const detailInlineLabels = 440.0, detailLabelWidth = 112.0;
}

abstract final class KMotion {
  static const feedback = Duration(milliseconds: 120);
  static const content = Duration(milliseconds: 180);
  static const copied = Duration(seconds: 2);
  static const tooltip = Duration(milliseconds: 500);
  static const curve = Curves.easeOutCubic;
  static Duration resolve(BuildContext context, Duration duration) =>
      MediaQuery.disableAnimationsOf(context) ? Duration.zero : duration;
}

/// Component geometry, separate from type and layout breakpoints.
class KMetrics {
  const KMetrics(this.profile);
  final KProfile profile;
  double get target => profile.target;
  double get buttonMinWidth => 64;
  double get buttonIcon => profile.touch ? 20 : 16;
  double get icon => profile.iconSize;
  double get categoryIconSize => profile.touch ? 48 : 40;
  double get categoryGlyphSize => profile.touch ? 24 : 20;
  double get workspaceRowIcon => profile.touch ? 40 : 36;
  double get workspaceRowHeight => profile.touch ? 64 : 52;
  double get workspaceCompactRowHeight => profile.touch ? 56 : 44;
  double get fieldHeight => profile.fieldHeight;
  double get rowHeight => profile.rowHeight;
  double get pageInset => profile.touch ? 20 : 24;
  EdgeInsets get buttonPadding => EdgeInsets.symmetric(
    horizontal: profile.touch ? KSpace.lg : KSpace.md,
    vertical: profile.touch ? 11 : KSpace.sm,
  );
  EdgeInsets get fieldPadding => EdgeInsets.symmetric(
    horizontal: KSpace.md,
    vertical: profile.touch ? 11 : 8,
  );
  EdgeInsets get rowPadding =>
      const EdgeInsets.symmetric(horizontal: KSpace.md, vertical: KSpace.sm);
}

abstract final class KStroke {
  static const border = 1.0, focus = 2.0, progress = 1.5;
}

abstract final class KStateOpacity {
  static const hover = .025, pressed = .12;
}

abstract final class KDepth {
  static const content = 0.0, popover = 8.0, dialog = 16.0;
}

/// Compact action menus; touch profiles preserve larger targets.
class KMenuMetrics {
  const KMenuMetrics(this.profile);
  final KProfile profile;
  static const inset = 6.0, horizontalPadding = 10.0, iconGap = 10.0;
  static const elevation = 4.0;
  double get width => profile.touch ? 240 : 208;
  double get rowHeight => profile.touch ? profile.target : 34;
  double get icon => profile.touch ? 20 : 16;
}
