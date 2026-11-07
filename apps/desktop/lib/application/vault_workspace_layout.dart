import 'package:flutter/material.dart';

/// The desktop layout baseline, evaluated against the available content width.
class VaultWorkspaceLayout {
  const VaultWorkspaceLayout(this.width, {this.sidebarWidth = 236});

  static const dividerWidth = 6.0;
  static const defaultListWidth = 312.0;
  static const minimumListWidth = 260.0;
  static const minimumDetailWidth = 320.0;

  final double width, sidebarWidth;

  double get threeColumnMinimum =>
      sidebarWidth + minimumListWidth + minimumDetailWidth + 2 * dividerWidth;

  bool get wide => width >= threeColumnMinimum;
  bool get medium => !wide && width >= 820;
  bool get narrow => !wide && !medium;

  double maxListWidth({required bool sidebarVisible}) =>
      (width -
              (sidebarVisible ? sidebarWidth + dividerWidth : 0) -
              dividerWidth -
              minimumDetailWidth)
          .clamp(minimumListWidth, 480.0)
          .toDouble();

  double listPaneWidth(double preferred, {required bool sidebarVisible}) {
    if (narrow) return width;
    if (medium && sidebarVisible) return width - sidebarWidth - dividerWidth;
    return preferred
        .clamp(minimumListWidth, maxListWidth(sidebarVisible: sidebarVisible))
        .toDouble();
  }
}

/// Shared placement of content panes. Hosts supply commands and optional
/// interactive dividers without changing the visual order.
class VaultWorkspacePanes extends StatelessWidget {
  const VaultWorkspacePanes({
    super.key,
    this.sidebar,
    this.entries,
    this.detail,
    this.sidebarDivider = const VerticalDivider(
      width: VaultWorkspaceLayout.dividerWidth,
    ),
    this.detailDivider = const VerticalDivider(
      width: VaultWorkspaceLayout.dividerWidth,
    ),
  });

  final Widget? sidebar, entries, detail;
  final Widget sidebarDivider, detailDivider;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      if (sidebar case final pane?) pane,
      if (sidebar != null && entries != null) sidebarDivider,
      if (entries case final pane?) pane,
      if (entries != null && detail != null) detailDivider,
      if (detail case final pane?) Expanded(child: pane),
    ],
  );
}
