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

class VaultFavoriteEntriesItem extends StatelessWidget {
  const VaultFavoriteEntriesItem({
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
    key: const Key('favorites-filter'),
    selected: selected,
    leading: const Icon(Icons.star_outline),
    title: const Text('收藏'),
    trailing: count == 0 ? null : Text('$count'),
    onTap: onTap,
  );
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

Future<String?> chooseVaultTag(BuildContext context, String? current) async {
  final controller = TextEditingController(text: current ?? '');
  final tag = await showDialog<String>(
    useRootNavigator: false,
    context: context,
    builder: (dialog) => KAlertDialog(
      key: const Key('tag-filter-dialog'),
      title: const Text('按标签筛选'),
      content: KTextInput(
        key: const Key('tag-filter-input'),
        controller: controller,
        autofocus: true,
        autofillHints: null,
        enableIMEPersonalizedLearning: false,
        decoration: const InputDecoration(
          labelText: '标签',
          border: OutlineInputBorder(),
        ),
        onSubmitted: (value) => Navigator.pop(dialog, value.trim()),
      ),
      actions: [
        KTextAction(
          onPressed: () => Navigator.pop(dialog),
          child: const Text('取消'),
        ),
        KPrimaryAction(
          key: const Key('tag-filter-apply'),
          onPressed: () => Navigator.pop(dialog, controller.text.trim()),
          child: const Text('筛选'),
        ),
      ],
    ),
  );
  Future<void>.delayed(const Duration(milliseconds: 400), controller.dispose);
  return tag;
}

class VaultTagFilterItem extends StatelessWidget {
  const VaultTagFilterItem({super.key, required this.tag, required this.onTap});

  final String? tag;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => VaultSidebarItem(
    key: const Key('tag-filter'),
    selected: tag != null,
    leading: const Icon(Icons.label_outline),
    title: Text(
      tag == null ? '标签' : '标签：$tag',
      overflow: TextOverflow.ellipsis,
    ),
    onTap: onTap,
  );
}
