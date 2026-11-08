import 'package:flutter/material.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

class VaultSidebarItem extends StatelessWidget {
  const VaultSidebarItem({
    super.key,
    required this.title,
    required this.leading,
    required this.onTap,
    this.trailing,
    this.onLongPress,
    this.selected = false,
    this.groupIndent,
  });

  final Widget title, leading;
  final Widget? trailing;
  final VoidCallback? onTap, onLongPress;
  final bool selected;
  final double? groupIndent;

  @override
  Widget build(BuildContext context) {
    final design = KDesign.of(context);
    return KItem(
      minTileHeight: 38,
      minVerticalPadding: 0,
      visualDensity: VisualDensity.standard,
      selectedTileColor: design.navigationSelection,
      selectedColor: design.onNavigationSelection,
      contentPadding: EdgeInsets.only(left: 12 + (groupIndent ?? 0), right: 12),
      dense: groupIndent == null ? null : true,
      minLeadingWidth: groupIndent == null ? null : 36,
      horizontalTitleGap: groupIndent == null ? null : 8,
      selected: selected,
      title: title,
      leading: leading,
      trailing: trailing,
      onTap: onTap,
      onLongPress: onLongPress,
    );
  }
}

class VaultRecentEntriesItem extends StatelessWidget {
  const VaultRecentEntriesItem({
    super.key,
    required this.selected,
    required this.count,
    required this.onTap,
  });

  final bool selected;
  final int count;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => VaultSidebarItem(
    key: const Key('recent-filter'),
    selected: selected,
    leading: const Icon(Icons.history),
    title: const Text('最近使用'),
    trailing: count == 0 ? null : Text('$count'),
    onTap: onTap,
  );
}

double sidebarGroupIndent(int depth, double width) =>
    (depth * 14.0).clamp(0.0, width * .25).toDouble();

/// Group summaries arrive in tree order from Rust.
Iterable<T> visibleSidebarGroups<T>(
  Iterable<T> groups, {
  required int Function(T) depthOf,
  required bool Function(T) collapsed,
}) sync* {
  final hiddenAtDepth = <bool>[];
  for (final group in groups) {
    final depth = depthOf(group);
    while (hiddenAtDepth.length > depth) {
      hiddenAtDepth.removeLast();
    }
    final hidden = hiddenAtDepth.isNotEmpty && hiddenAtDepth.last;
    if (!hidden) yield group;
    hiddenAtDepth.add(hidden || collapsed(group));
  }
}
