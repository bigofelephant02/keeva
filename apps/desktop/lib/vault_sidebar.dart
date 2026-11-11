import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import 'application/vault_navigation_location.dart';
import 'application/action_registry.dart';

import 'src/rust/api.dart' show BridgeGroupSummary;

class VaultSidebarPane extends StatelessWidget {
  const VaultSidebarPane({
    super.key,
    required this.sections,
    required this.groups,
    this.onEntries,
    this.footer = const [],
    this.heading,
    this.compact = false,
    this.groupCount,
  });

  factory VaultSidebarPane.workspace({
    required VaultNavigationLocation location,
    required Iterable<BridgeGroupSummary> groups,
    required double width,
    required Set<String> collapsed,
    required bool writable,
    required ActionRegistry commands,
    required ValueChanged<String?> onSelect,
    required ValueChanged<String> onToggle,
    required int? favoriteCount,
    bool compact = false,
    String? tag,
    VoidCallback? onFavorites,
    VoidCallback? onTags,
    VoidCallback? onEntries,
    VoidCallback? onLoadMore,
    Object? Function()? dragScope,
    List<Widget> footer = const [],
    Widget? heading,
  }) => VaultSidebarPane(
    key: const Key('sidebar-pane'),
    compact: compact,
    groupCount: groups.where((group) => group.parent != null).length,
    onEntries: onEntries,
    sections: VaultSidebarSections(
      section: location.section,
      tag: tag,
      favoriteCount: favoriteCount,
      onAll: () => onSelect(null),
      onFavorites: onFavorites,
      onTags: onTags,
      compact: compact,
    ),
    groups: [
      ...vaultSidebarGroupRows<BridgeGroupSummary>(
        groups: groups,
        describe: (group) => (
          id: group.id,
          name: group.name,
          path: group.path,
          depth: group.depth,
          root: group.parent == null,
          recycleBin: group.recycleBin,
          recycled: group.recycled,
          hasChildren: group.hasChildren,
        ),
        width: width,
        collapsed: collapsed,
        selected: location.group,
        writable: writable,
        commands: commands,
        onSelect: onSelect,
        onToggle: onToggle,
        onLoadMore: onLoadMore,
        compact: compact,
        hideRoot: true,
        decorate: dragScope == null
            ? null
            : (group, row) =>
                  _groupDragSurface(group, row, commands, dragScope),
      ),
    ],
    footer: footer,
    heading: heading,
  );

  final VaultSidebarSections sections;
  final Widget? heading;
  final List<Widget> groups, footer;
  final VoidCallback? onEntries;
  final bool compact;
  final int? groupCount;

  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.surfaceContainerLow,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      child: LayoutBuilder(
        builder: (context, bounds) {
          final header = [
            if (onEntries != null)
              Align(
                alignment: Alignment.centerLeft,
                child: compact
                    ? KIconButton(
                        key: const Key('groups-to-list'),
                        tooltip: '返回条目',
                        onPressed: onEntries,
                        icon: const Icon(Icons.arrow_back),
                      )
                    : KTextAction.icon(
                        key: const Key('groups-to-list'),
                        onPressed: onEntries,
                        icon: const Icon(Icons.arrow_back),
                        label: const Text('条目'),
                      ),
              ),
            if (heading case final heading?) heading,
            sections,
            SizedBox(
              height: 45,
              child: compact
                  ? Center(
                      child: SizedBox(
                        width: 24,
                        child: Divider(
                          color: KDesign.of(context).palette[KColorRole.border],
                        ),
                      ),
                    )
                  : Padding(
                      padding: const EdgeInsets.fromLTRB(6, 17, 6, 5),
                      child: Row(
                        children: [
                          Text(
                            '分组',
                            style: KDesign.of(context)
                                .typography
                                .workspaceListSection
                                .copyWith(color: KDesign.of(context).secondary),
                          ),
                          const Spacer(),
                          if (groupCount case final count?)
                            Text(
                              '$count',
                              style: KDesign.of(context)
                                  .typography
                                  .workspaceListSection
                                  .copyWith(
                                    color: KDesign.of(context).secondary,
                                  ),
                            ),
                        ],
                      ),
                    ),
            ),
          ];
          final minimumHeight = MediaQuery.textScalerOf(context).scale(400);
          if (bounds.maxHeight < minimumHeight) {
            return ListView(
              primary: false,
              children: [...header, ...groups, ...footer],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ...header,
              Expanded(child: ListView(primary: false, children: groups)),
              ...footer,
            ],
          );
        },
      ),
    ),
  );
}

/// Brand and vault identities remain visible at both sidebar widths.
class VaultSidebarIdentity extends StatelessWidget {
  const VaultSidebarIdentity({
    super.key,
    required this.title,
    required this.writable,
    this.compact = false,
  });

  final String title;
  final bool writable, compact;

  @override
  Widget build(BuildContext context) {
    final design = KDesign.of(context);
    final name = title.trim().isEmpty ? '密码库' : title.trim();
    final status = writable ? '可编辑' : '只读';
    final mark = Container(
      width: 36,
      height: 36,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: design.palette[KColorRole.workspaceVaultIdentity],
        borderRadius: BorderRadius.circular(11),
      ),
      child: Text(
        name.characters.first,
        style: design.typography
            .role(17, 22, FontWeight.w600)
            .copyWith(color: design.palette[KColorRole.onWorkspaceVaultIdentity]),
      ),
    );
    final statusDot = Container(
      width: 5,
      height: 5,
      decoration: BoxDecoration(
        color: design.palette[KColorRole.onWorkspaceSky],
        shape: BoxShape.circle,
      ),
    );
    return SizedBox(
      height: MediaQuery.textScalerOf(context).scale(132),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 40,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(
                children: [
                  KTooltip(
                    message: 'Keelune',
                    child: Image.asset(
                      'branding/keeplune-mark.png',
                      width: 36,
                      height: 36,
                      filterQuality: FilterQuality.high,
                      semanticLabel: 'Keelune',
                    ),
                  ),
                  if (!compact) ...[
                    const SizedBox(width: 11),
                    Expanded(
                      child: Text(
                        'Keelune',
                        maxLines: 1,
                        style: design.typography
                            .role(19, 26, FontWeight.w600)
                            .copyWith(color: design.text, letterSpacing: -.4),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          KMenu<void>(
            key: const Key('workspace-vault-identity'),
            tooltip: '$name · $status',
            position: PopupMenuPosition.under,
            constraints: const BoxConstraints(minWidth: 240, maxWidth: 280),
            style: ButtonStyle(
              minimumSize: const WidgetStatePropertyAll(Size(0, 60)),
              padding: WidgetStatePropertyAll(
                EdgeInsets.symmetric(horizontal: compact ? 0 : 4, vertical: 8),
              ),
              alignment: Alignment.centerLeft,
              foregroundColor: WidgetStatePropertyAll(design.text),
            ),
            itemBuilder: (_) => [
              KMenuItem<void>(
                enabled: false,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        name,
                        style: design.typography.workspaceVaultTitle.copyWith(
                          color: design.text,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        writable
                            ? '可以查看和编辑当前密码库。'
                            : '当前文件只读，可以查看和复制。收藏保存在本机，不受此权限影响。',
                        style: design.typography.caption.copyWith(
                          color: design.secondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            child: compact
                ? Center(
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        mark,
                        Positioned(right: -1, bottom: -1, child: statusDot),
                      ],
                    ),
                  )
                : Row(
                    children: [
                      mark,
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: design.typography.role(
                                14,
                                20,
                                FontWeight.w500,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Row(
                              children: [
                                statusDot,
                                const SizedBox(width: 5),
                                Text(
                                  status,
                                  style: design.typography.workspaceListSection
                                      .copyWith(color: design.secondary),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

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
    this.compact = false,
    this.tooltip,
  });

  final Widget title, leading;
  final Widget? trailing;
  final VoidCallback? onTap, onLongPress;
  final bool selected, compact;
  final double? groupIndent;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final design = KDesign.of(context);
    final label = tooltip;
    final Widget control;
    if (compact) {
      control = Semantics(
        label: label,
        selected: selected,
        child: KTextAction(
          onPressed: onTap,
          onLongPress: onLongPress,
          style: ButtonStyle(
            minimumSize: const WidgetStatePropertyAll(Size(44, 48)),
            padding: const WidgetStatePropertyAll(EdgeInsets.all(6)),
            shape: WidgetStatePropertyAll(
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
            ),
            backgroundColor: WidgetStatePropertyAll(
              selected ? design.navigationSelection : Colors.transparent,
            ),
            foregroundColor: WidgetStatePropertyAll(
              selected ? design.onNavigationSelection : design.text,
            ),
          ),
          child: ExcludeSemantics(child: leading),
        ),
      );
    } else {
      control = KItem(
        minTileHeight: 48,
        minVerticalPadding: 0,
        visualDensity: VisualDensity.standard,
        selectedTileColor: design.navigationSelection,
        selectedColor: design.onNavigationSelection,
        contentPadding: EdgeInsets.only(left: 6 + (groupIndent ?? 0), right: 6),
        minLeadingWidth: 32,
        horizontalTitleGap: 10,
        selected: selected,
        titleTextStyle: design.typography.workspaceNavigation.copyWith(
          color: selected ? design.onNavigationSelection : design.text,
        ),
        title: title,
        leading: leading,
        trailing: trailing,
        onTap: onTap,
        onLongPress: onLongPress,
      );
    }
    return label == null
        ? control
        : KTooltip(
            message: label,
            excludeFromSemantics: true,
            triggerMode: onLongPress == null ? null : TooltipTriggerMode.manual,
            child: control,
          );
  }
}

class VaultSidebarSections extends StatelessWidget {
  const VaultSidebarSections({
    super.key,
    required this.section,
    required this.tag,
    required this.favoriteCount,
    required this.onAll,
    required this.onFavorites,
    required this.onTags,
    this.compact = false,
  });

  final VaultNavigationSection section;
  final String? tag;
  final int? favoriteCount;
  final VoidCallback? onAll, onFavorites, onTags;
  final bool compact;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      VaultSidebarItem(
        selected: section == VaultNavigationSection.all && tag == null,
        compact: compact,
        tooltip: '全部条目',
        leading: _SidebarGlyph(
          Icons.key_outlined,
          KColorRole.workspaceSky,
          KColorRole.onWorkspaceSky,
          glyph: KEntryGlyph.login,
        ),
        title: const Text('全部条目'),
        onTap: onAll,
      ),
      const SizedBox(height: 6),
      if (favoriteCount case final count?)
        VaultFavoriteEntriesItem(
          selected: section == VaultNavigationSection.favorites,
          count: count,
          onTap: onFavorites,
          compact: compact,
        ),
      const SizedBox(height: 6),
      VaultTagFilterItem(tag: tag, onTap: onTags, compact: compact),
    ],
  );
}

class VaultFavoriteEntriesItem extends StatelessWidget {
  const VaultFavoriteEntriesItem({
    super.key,
    required this.selected,
    required this.count,
    required this.onTap,
    this.compact = false,
  });

  final bool selected, compact;
  final int count;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => VaultSidebarItem(
    key: const Key('favorites-filter'),
    selected: selected,
    compact: compact,
    tooltip: count == 0 ? '收藏' : '收藏 · $count 个条目',
    leading: _SidebarGlyph(
      Icons.star_rounded,
      KColorRole.workspaceRose,
      KColorRole.onWorkspaceRose,
    ),
    title: const Text('收藏'),
    trailing: count == 0 ? null : Text('$count'),
    onTap: onTap,
  );
}

Widget? vaultSidebarGroupActions({
  required ActionRegistry commands,
  required String id,
  required bool root,
  required bool recycleBin,
  required bool recycled,
  required bool writable,
  required int depth,
  required bool selected,
}) {
  if (!writable || (depth > 1 && !selected)) return null;
  final actions = <Object, String>{
    if (writable) ...{
      if (!recycleBin && !recycled) GroupEditorRequest(parent: id): '新建子分组…',
      GroupEditorRequest(id: id): '重命名',
      if (!root && !recycleBin) GroupOperation.move: '移动到…',
      if (recycleBin)
        GroupOperation.emptyRecycleBin: '清空回收站…'
      else if (!root && recycled) ...{
        GroupOperation.restore: '恢复分组',
        GroupOperation.delete: '永久删除…',
      } else if (!root)
        GroupOperation.trash: '移入回收站',
    },
  };

  bool enabled(Object action) => switch (action) {
    GroupEditorRequest() => commands.isArgumentEnabled(
      groupEditorCommand,
      action,
    ),
    GroupOperation() => commands.isArgumentEnabled(
      groupOperationCommand,
      GroupOperationRequest(id, action),
    ),
    _ => false,
  };

  const label = '分组操作';
  return KMenu<Object>(
    key: root ? const Key('workspace-root-group-actions') : null,
    tooltip: label,
    icon: Icon(Icons.more_vert, semanticLabel: label),
    iconSize: 16,
    enabled: actions.keys.any(enabled),
    itemBuilder: (_) => [
      for (final action in actions.entries)
        KMenuItem(
          value: action.key,
          enabled: enabled(action.key),
          child: Text(action.value),
        ),
    ],
    onSelected: (action) {
      if (action is GroupEditorRequest) {
        unawaited(commands.invokeArgument(groupEditorCommand, action));
      } else if (action is GroupOperation) {
        unawaited(
          commands.invokeArgument(
            groupOperationCommand,
            GroupOperationRequest(id, action),
          ),
        );
      }
    },
  );
}

typedef _GroupDrag = ({String id, Object scope});

// Touch can scroll the tree and use the row's move command.
class _PointerGroupDraggable extends Draggable<_GroupDrag> {
  const _PointerGroupDraggable({
    required super.data,
    required super.maxSimultaneousDrags,
    required super.feedback,
    required super.childWhenDragging,
    required super.child,
  });

  @override
  MultiDragGestureRecognizer createRecognizer(
    GestureMultiDragStartCallback onStart,
  ) => ImmediateMultiDragGestureRecognizer(
    supportedDevices: {PointerDeviceKind.mouse, PointerDeviceKind.trackpad},
  )..onStart = onStart;
}

Widget _groupDragSurface(
  BridgeGroupSummary group,
  Widget child,
  ActionRegistry commands,
  Object? Function() scope,
) {
  GroupOperationRequest move(String id, {String? destination}) =>
      GroupOperationRequest(id, GroupOperation.move, destination: destination);
  bool accepts(_GroupDrag drag) =>
      drag.scope == scope() &&
      commands.isArgumentEnabled(
        groupOperationCommand,
        move(drag.id, destination: group.id),
      );

  return DragTarget<_GroupDrag>(
    onWillAcceptWithDetails: (details) => accepts(details.data),
    onAcceptWithDetails: (details) {
      if (accepts(details.data)) {
        unawaited(
          commands.invokeArgument(
            groupOperationCommand,
            move(details.data.id, destination: group.id),
          ),
        );
      }
    },
    builder: (context, candidates, _) {
      final stamp = scope();
      return DecoratedBox(
        decoration: BoxDecoration(
          color: candidates.isEmpty
              ? null
              : Theme.of(context).colorScheme.secondaryContainer,
        ),
        child: _PointerGroupDraggable(
          data: stamp == null ? null : (id: group.id, scope: stamp),
          maxSimultaneousDrags:
              stamp != null &&
                  commands.isArgumentEnabled(
                    groupOperationCommand,
                    move(group.id),
                  )
              ? 1
              : 0,
          feedback: Material(
            elevation: 4,
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(group.name),
            ),
          ),
          childWhenDragging: Opacity(opacity: 0.45, child: child),
          child: child,
        ),
      );
    },
  );
}

typedef SidebarGroup = ({
  String id,
  String name,
  String path,
  int depth,
  bool root,
  bool recycleBin,
  bool recycled,
  bool hasChildren,
});

List<Widget> vaultSidebarGroupRows<T>({
  required Iterable<T> groups,
  required SidebarGroup Function(T) describe,
  required double width,
  required Set<String> collapsed,
  required String? selected,
  required bool writable,
  required ActionRegistry commands,
  required ValueChanged<String> onSelect,
  required ValueChanged<String> onToggle,
  VoidCallback? onLoadMore,
  bool compact = false,
  bool hideRoot = false,
  Widget Function(T, Widget)? decorate,
}) {
  final rows = groups.map((group) => (source: group, row: describe(group)));
  return [
    for (final item in visibleSidebarGroups(
      rows,
      depthOf: (item) => item.row.depth,
      collapsed: (item) =>
          !(hideRoot && item.row.root) && collapsed.contains(item.row.id),
    ).where((item) => !hideRoot || !item.row.root))
      _sidebarGroupRow(
        group: item.row,
        width: width,
        compact: compact,
        depthOffset: hideRoot ? 1 : 0,
        collapsed: collapsed.contains(item.row.id),
        selected: selected == item.row.id,
        writable: writable,
        commands: commands,
        onSelect: () => onSelect(item.row.id),
        onToggle: () => onToggle(item.row.id),
        decorate: decorate == null ? null : (row) => decorate(item.source, row),
      ),
    if (onLoadMore != null)
      compact
          ? KIconButton(
              tooltip: '更多分组',
              onPressed: onLoadMore,
              icon: const Icon(Icons.more_horiz),
            )
          : KTextAction(onPressed: onLoadMore, child: const Text('更多分组')),
  ];
}

Widget _sidebarGroupRow({
  required SidebarGroup group,
  required double width,
  required bool compact,
  required int depthOffset,
  required bool collapsed,
  required bool selected,
  required bool writable,
  required ActionRegistry commands,
  required VoidCallback onSelect,
  required VoidCallback onToggle,
  Widget Function(Widget)? decorate,
}) {
  final request = GroupEditorRequest(id: group.id);
  final row = VaultSidebarGroup(
    id: group.id,
    name: group.name,
    path: group.path,
    depth: (group.depth - depthOffset).clamp(0, group.depth).toInt(),
    sidebarWidth: width,
    compact: compact,
    root: group.root,
    recycleBin: group.recycleBin,
    collapsed: collapsed,
    selected: selected,
    onSelect: onSelect,
    onToggle: group.hasChildren ? onToggle : null,
    onLongPress: commands.isArgumentEnabled(groupEditorCommand, request)
        ? () => unawaited(commands.invokeArgument(groupEditorCommand, request))
        : null,
    trailing: vaultSidebarGroupActions(
      commands: commands,
      id: group.id,
      root: group.root,
      recycleBin: group.recycleBin,
      recycled: group.recycled,
      writable: writable,
      depth: group.depth,
      selected: selected,
    ),
  );
  return decorate?.call(row) ?? row;
}

class VaultSidebarGroup extends StatelessWidget {
  const VaultSidebarGroup({
    super.key,
    required this.id,
    required this.name,
    required this.path,
    required this.depth,
    required this.sidebarWidth,
    required this.root,
    required this.recycleBin,
    required this.collapsed,
    required this.selected,
    required this.onSelect,
    this.onToggle,
    this.onLongPress,
    this.trailing,
    this.compact = false,
  });

  final String id, name, path;
  final int depth;
  final double sidebarWidth;
  final bool root, recycleBin, collapsed, selected, compact;
  final VoidCallback onSelect;
  final VoidCallback? onToggle, onLongPress;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final design = KDesign.of(context);
    final label = name.trim().isEmpty ? '未命名分组' : name.trim();
    // Stable colors aid navigation; no classification or content is changed.
    final tone =
        id.runes.fold<int>(
          0,
          (value, rune) => (value * 31 + rune) & 0x7fffffff,
        ) %
        3;
    final (fill, ink) = switch (tone) {
      0 => (KColorRole.workspaceAmber, KColorRole.onWorkspaceAmber),
      1 => (KColorRole.workspaceMint, KColorRole.onWorkspaceMint),
      _ => (KColorRole.workspaceRose, KColorRole.onWorkspaceRose),
    };
    final trailingWidth = (onToggle == null ? 0.0 : 28.0) +
        (trailing == null ? 0.0 : design.metrics.target);
    // Keep room for a label when a nested row has both controls.
    final availableIndent = sidebarWidth - 32 - 12 - 42 -
        math.max(32.0, trailingWidth + 10) - 24;
    final indent = math.min(
      sidebarGroupIndent(depth, sidebarWidth),
      math.max(0.0, availableIndent),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: VaultSidebarItem(
        key: ValueKey('group-$id'),
        selected: selected,
        compact: compact,
        tooltip: path.isEmpty ? label : path,
        groupIndent: indent,
        leading: Container(
          width: 32,
          height: 32,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: design.palette[fill],
            borderRadius: BorderRadius.circular(10),
          ),
          child: recycleBin
              ? Icon(Icons.delete_outline, size: 20, color: design.palette[ink])
              : Text(
                  label.characters.first,
                  style: design.typography.workspaceNavigation.copyWith(
                    fontWeight: FontWeight.w600,
                    color: design.palette[ink],
                  ),
                ),
        ),
        title: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
        onTap: onSelect,
        onLongPress: onLongPress,
        trailing: compact || (onToggle == null && trailing == null)
            ? null
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (onToggle != null)
                    KIconButton(
                      key: Key('group-disclosure-$id'),
                      tooltip: collapsed ? '展开子分组' : '收起子分组',
                      onPressed: onToggle,
                      constraints: const BoxConstraints.tightFor(
                        width: 28,
                        height: 32,
                      ),
                      padding: EdgeInsets.zero,
                      icon: Icon(
                        collapsed ? Icons.chevron_right : Icons.expand_more,
                        size: 18,
                      ),
                    ),
                  if (trailing case final actions?) actions,
                ],
              ),
      ),
    );
  }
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
  const VaultTagFilterItem({
    super.key,
    required this.tag,
    required this.onTap,
    this.compact = false,
  });

  final String? tag;
  final VoidCallback? onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) => VaultSidebarItem(
    key: const Key('tag-filter'),
    selected: tag != null,
    compact: compact,
    tooltip: tag == null ? '标签' : '标签：$tag',
    leading: _SidebarGlyph(
      Icons.label_outline,
      KColorRole.workspaceMint,
      KColorRole.onWorkspaceMint,
    ),
    title: Text(
      tag == null ? '标签' : '标签：$tag',
      overflow: TextOverflow.ellipsis,
    ),
    onTap: onTap,
  );
}

class _SidebarGlyph extends StatelessWidget {
  const _SidebarGlyph(this.icon, this.fill, this.foreground, {this.glyph});

  final KEntryGlyph? glyph;

  final IconData icon;
  final KColorRole fill, foreground;

  @override
  Widget build(BuildContext context) {
    final palette = KDesign.of(context).palette;
    return Container(
      width: 32,
      height: 32,
      decoration: BoxDecoration(
        color: palette[fill],
        borderRadius: BorderRadius.circular(KRadius.control),
      ),
      child: Center(
        child: glyph == null
            ? Icon(icon, size: 21, color: palette[foreground])
            : KEntryGlyphIcon(
                glyph: glyph!,
                size: 21,
                color: palette[foreground],
              ),
      ),
    );
  }
}
