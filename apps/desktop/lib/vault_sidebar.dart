import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import 'vault_info_popup.dart';
import 'group_labels.dart' show groupDisplayName;
import 'platform/contracts.dart' show RecentVaultLocation;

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
    this.groupAction,
    this.onGenerate,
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
    ValueChanged<BuildContext>? onTags,
    VoidCallback? onEntries,
    VoidCallback? onLoadMore,
    Object? Function()? dragScope,
    int? groupRevision,
    List<Widget> footer = const [],
    Widget? heading,
    Widget? groupAction,
    VoidCallback? onGenerate,
  }) => VaultSidebarPane(
    key: const Key('sidebar-pane'),
    compact: compact,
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
        revision: groupRevision,
        decorate: dragScope == null
            ? null
            : (group, row) => _groupDragSurface(
                group,
                row,
                commands,
                dragScope,
                groupRevision,
              ),
      ),
    ],
    footer: footer,
    heading: heading,
    groupAction: groupAction,
    onGenerate: onGenerate,
  );

  final VaultSidebarSections sections;
  final Widget? heading, groupAction;
  final List<Widget> groups, footer;
  final VoidCallback? onEntries, onGenerate;
  final bool compact;

  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.surfaceContainerLow,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      child: LayoutBuilder(
        builder: (context, bounds) {
          final design = KDesign.of(context);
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
            if (onGenerate case final generate?) ...[
              const SizedBox(height: KSpace.iconLabel),
              VaultSidebarItem(
                key: const Key('workspace-password-generator'),
                title: Text(
                  '生成密码',
                  style: design.typography.control.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                leading: const _SidebarGlyph(
                  Icons.key_outlined,
                  KColorRole.workspaceMint,
                  KColorRole.onWorkspaceMint,
                  glyph: KEntryGlyph.login,
                  passwordGenerator: true,
                ),
                compact: compact,
                tooltip: '生成密码',
                onTap: generate,
              ),
            ],
            const SizedBox(height: KSpace.sm),
            Divider(height: 1, color: design.separator),
            if (compact)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: KSpace.xs),
                child: Center(child: groupAction ?? const SizedBox.shrink()),
              )
            else
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(
                  6,
                  KSpace.xs,
                  0,
                  KSpace.xs,
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 29),
                  child: Row(
                    children: [
                      Expanded(
                        child: Semantics(
                          header: true,
                          child: Text(
                            '分组',
                            style: design.typography.workspaceFieldLabel
                                .copyWith(
                                  color: design.text,
                                  fontWeight: FontWeight.w600,
                                ),
                          ),
                        ),
                      ),
                      if (groupAction case final action?) action,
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

/// A single vault identity control at both sidebar widths.
class VaultSidebarIdentity extends StatelessWidget {
  const VaultSidebarIdentity({
    super.key,
    required this.title,
    required this.writable,
    this.accessExplanation,
    this.location,
    this.filename,
    this.compact = false,
  });

  final String title;
  final String? accessExplanation, filename;
  final RecentVaultLocation? location;
  final bool writable, compact;

  @override
  Widget build(BuildContext context) {
    final design = KDesign.of(context);
    final name = title.trim().isEmpty ? '密码库' : title.trim();
    final logo = Image.asset(
      'branding/keeplune-mark.png',
      width: 36,
      height: 36,
      filterQuality: FilterQuality.high,
      excludeFromSemantics: true,
    );
    final identity = compact
        ? SizedBox(
            width: 44,
            height: 44,
            child: Stack(
              alignment: Alignment.center,
              children: [
                logo,
                if (!writable)
                  PositionedDirectional(
                    end: 1,
                    bottom: 1,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color:
                            design.palette[KColorRole.workspaceVaultIdentity],
                        border: Border.all(color: design.navigation),
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(2),
                        child: Icon(
                          Icons.lock_outline,
                          size: 12,
                          color: design
                              .palette[KColorRole.onWorkspaceVaultIdentity],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          )
        : Row(
            children: [
              logo,
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: design.typography.workspaceVaultTitle,
                    ),
                    if (!writable) ...[
                      const SizedBox(height: 2),
                      Text(
                        '只读',
                        style: design.typography.workspaceListSection.copyWith(
                          color: design.secondary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          );
    final info = VaultInfoButton(
      key: const Key('workspace-vault-info'),
      name: name,
      location: location,
      filename: filename,
      accessExplanation: accessExplanation,
      beside: compact,
    );
    final vault = compact
        ? Column(mainAxisSize: MainAxisSize.min, children: [identity, info])
        : Row(
            children: [
              Expanded(child: identity),
              info,
            ],
          );
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 68),
        child: Align(
          alignment: compact
              ? Alignment.center
              : AlignmentDirectional.centerStart,
          child: vault,
        ),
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
    this.compactLabel,
    this.tooltip,
  });

  final Widget title, leading;
  final Widget? trailing;
  final VoidCallback? onTap, onLongPress;
  final bool selected, compact;
  final double? groupIndent;
  final String? compactLabel, tooltip;

  @override
  Widget build(BuildContext context) {
    final design = KDesign.of(context);
    final label = tooltip;
    final Widget control;
    if (compact) {
      control = Semantics(
        label: compactLabel ?? label,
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
  final VoidCallback? onAll, onFavorites;
  final ValueChanged<BuildContext>? onTags;
  final bool compact;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      VaultSidebarItem(
        selected: section == VaultNavigationSection.all && tag == null,
        compact: compact,
        tooltip: '全部',
        leading: _SidebarGlyph(
          Icons.lock_outline,
          KColorRole.workspaceNavBlue,
          null,
        ),
        title: const Text('全部'),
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
      Icons.star_border_rounded,
      KColorRole.workspaceNavRose,
      null,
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
  int? revision,
}) {
  if (!writable || (depth > 1 && !selected)) return null;
  GroupOperationRequest request(GroupOperation action) =>
      GroupOperationRequest(id, action, revision: revision);
  final actions = <Object, String>{
    if (writable) ...{
      if (!recycleBin && !recycled)
        GroupEditorRequest(parent: id, revision: revision): '新建子分组…',
      GroupEditorRequest(id: id, revision: revision): '重命名',
      if (!root && !recycleBin) request(GroupOperation.move): '移动到…',
      if (recycleBin)
        request(GroupOperation.emptyRecycleBin): '清空回收站…'
      else if (!root && recycled) ...{
        request(GroupOperation.restore): '恢复分组',
        request(GroupOperation.delete): '永久删除…',
      } else if (!root)
        request(GroupOperation.trash): '移入回收站',
    },
  };

  bool enabled(Object action) => switch (action) {
    GroupEditorRequest() => commands.isArgumentEnabled(
      groupEditorCommand,
      action,
    ),
    GroupOperationRequest() => commands.isArgumentEnabled(
      groupOperationCommand,
      action,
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
      } else if (action is GroupOperationRequest) {
        unawaited(commands.invokeArgument(groupOperationCommand, action));
      }
    },
  );
}

typedef _GroupDrag = ({String id, Object scope, int revision});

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
  int? revision,
) {
  GroupOperationRequest move(String id, {String? destination}) =>
      GroupOperationRequest(
        id,
        GroupOperation.move,
        destination: destination,
        revision: revision,
      );
  bool accepts(_GroupDrag drag) =>
      drag.scope == scope() &&
      drag.revision == revision &&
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
          data: stamp == null || revision == null
              ? null
              : (id: group.id, scope: stamp, revision: revision),
          maxSimultaneousDrags:
              stamp != null &&
                  revision != null &&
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

const _sidebarGroupRowGap = KSpace.iconLabel;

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
  int? revision,
  Widget Function(T, Widget)? decorate,
}) {
  final rows = groups
      .map((group) => (source: group, row: describe(group)))
      .toList();
  final visible = visibleSidebarGroups(
    rows,
    depthOf: (item) => item.row.depth,
    collapsed: (item) =>
        !(hideRoot && item.row.root) && collapsed.contains(item.row.id),
  ).where((item) => !hideRoot || !item.row.root).toList();
  final regular = visible.where(
    (item) => !item.row.recycleBin && !item.row.recycled,
  );
  Widget buildRow(({T source, SidebarGroup row}) item) => _sidebarGroupRow(
    group: item.row,
    width: width,
    compact: compact,
    depthOffset: hideRoot ? 1 : 0,
    collapsed: collapsed.contains(item.row.id),
    selected: selected == item.row.id,
    writable: writable,
    commands: commands,
    revision: revision,
    onSelect: () => onSelect(item.row.id),
    onToggle: () => onToggle(item.row.id),
    decorate: decorate == null ? null : (row) => decorate(item.source, row),
  );
  return [
    for (final item in regular) buildRow(item),
    if (onLoadMore != null)
      compact
          ? KIconButton(
              tooltip: '更多分组',
              onPressed: onLoadMore,
              icon: const Icon(Icons.more_horiz),
            )
          : KTextAction(onPressed: onLoadMore, child: const Text('更多分组')),
    if (visible.any((item) => item.row.recycleBin)) ...[
      SizedBox(
        height: onLoadMore == null && regular.isNotEmpty
            ? KSpace.md - _sidebarGroupRowGap
            : KSpace.md,
      ),
      for (final item in visible)
        if (item.row.recycleBin || item.row.recycled) buildRow(item),
    ],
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
  required int? revision,
  required VoidCallback onSelect,
  required VoidCallback onToggle,
  Widget Function(Widget)? decorate,
}) {
  final request = GroupEditorRequest(id: group.id, revision: revision);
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
      revision: revision,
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

  static const _folderTones = [
    (KColorRole.workspaceSky, KColorRole.onWorkspaceSky),
    (KColorRole.workspaceAmber, KColorRole.onWorkspaceAmber),
    (KColorRole.workspaceMint, KColorRole.onWorkspaceMint),
    (KColorRole.workspaceRose, KColorRole.onWorkspaceRose),
  ];

  @override
  Widget build(BuildContext context) {
    final design = KDesign.of(context);
    final groupName = name.trim();
    final label = recycleBin ? '回收站' : groupDisplayName(groupName);
    final String tooltip;
    if (recycleBin) {
      tooltip = groupName.isEmpty || groupName == label
          ? label
          : '$label · $groupName';
    } else {
      tooltip = path.isEmpty ? label : path;
    }
    final tone = id.codeUnits.fold(
      0,
      (index, unit) => (index * 31 + unit) % _folderTones.length,
    );
    final (fill, ink) = recycleBin
        ? (KColorRole.workspaceRose, KColorRole.onWorkspaceRose)
        : _folderTones[tone];
    final trailingWidth =
        (onToggle == null ? 0.0 : 28.0) +
        (trailing == null ? 0.0 : design.metrics.target);
    // Keep room for a label when a nested row has both controls.
    final availableIndent =
        sidebarWidth - 32 - 12 - 42 - math.max(32.0, trailingWidth + 10) - 24;
    final indent = math.min(
      sidebarGroupIndent(depth, sidebarWidth),
      math.max(0.0, availableIndent),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: _sidebarGroupRowGap),
      child: VaultSidebarItem(
        key: ValueKey('group-$id'),
        selected: selected,
        compact: compact,
        compactLabel: recycleBin ? label : null,
        tooltip: tooltip,
        groupIndent: indent,
        leading: _SidebarGlyph(
          recycleBin ? Icons.delete_outline : Icons.folder_outlined,
          fill,
          ink,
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
    (depth * 14.0).clamp(0.0, math.min(42.0, width * .25)).toDouble();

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

class VaultTagPicker extends StatefulWidget {
  const VaultTagPicker({
    super.key,
    required this.current,
    required this.load,
    this.anchor,
  });

  final String? current;
  final Future<List<String>> Function() load;
  final Rect? anchor;

  @override
  State<VaultTagPicker> createState() => _VaultTagPickerState();
}

class _VaultTagPickerState extends State<VaultTagPicker> {
  late Future<List<String>> _tags = widget.load();
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final design = KDesign.of(context);
    final compact = MediaQuery.sizeOf(context).width <= 620;
    final anchor = widget.anchor;
    final panel = Material(
      key: const Key('tag-filter-dialog'),
      color: design.surface,
      elevation: 8,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: design.separator),
        borderRadius: BorderRadius.circular(14),
      ),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: 320,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 416),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Semantics(
                        header: true,
                        child: Text('按标签筛选', style: design.typography.section),
                      ),
                    ),
                    KIconButton(
                      tooltip: '关闭标签筛选',
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close, size: 16),
                    ),
                  ],
                ),
                Flexible(
                  child: FutureBuilder<List<String>>(
                    future: _tags,
                    builder: (context, snapshot) => _options(context, snapshot),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return Semantics(
      scopesRoute: true,
      namesRoute: true,
      label: '按标签筛选',
      explicitChildNodes: true,
      child: compact || anchor == null
          ? Center(
              child: Padding(padding: const EdgeInsets.all(14), child: panel),
            )
          : CustomSingleChildLayout(
              delegate: _TagPickerPosition(anchor),
              child: panel,
            ),
    );
  }

  Widget _options(BuildContext context, AsyncSnapshot<List<String>> snapshot) {
    if (snapshot.connectionState != ConnectionState.done) {
      return const Padding(
        padding: EdgeInsets.all(12),
        child: LinearProgressIndicator(),
      );
    }
    final tags = snapshot.data;
    if (tags == null) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('无法读取标签，请重试。'),
          KTextAction(
            onPressed: () => setState(() => _tags = widget.load()),
            child: const Text('重试'),
          ),
        ],
      );
    }
    final matches = tags
        .where((tag) => tag.toLowerCase().contains(_query))
        .toList();
    final canClear = widget.current != null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (tags.length > 8) ...[
          KTextInput(
            key: const Key('tag-filter-query'),
            autofocus: true,
            decoration: const InputDecoration(
              hintText: '搜索标签',
              prefixIcon: Icon(Icons.search, size: 18),
            ),
            onChanged: (query) =>
                setState(() => _query = query.trim().toLowerCase()),
          ),
          const SizedBox(height: KSpace.xs),
        ],
        Flexible(
          child: ListView(
            primary: false,
            padding: EdgeInsets.zero,
            shrinkWrap: true,
            children: [
              if (canClear) _row(context, ''),
              for (final tag in matches) _row(context, tag),
              if (matches.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(KSpace.sm),
                  child: Text(
                    tags.isEmpty ? '当前密码库没有标签' : '没有匹配的标签',
                    style: KDesign.of(context).typography.caption,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _row(BuildContext context, String tag) {
    final design = KDesign.of(context);
    final palette = design.palette;
    final clear = tag.isEmpty;
    final selected = tag == widget.current;
    return KItem(
      key: ValueKey(('tag-filter-option', tag)),
      selected: selected,
      minTileHeight: 44,
      contentPadding: const EdgeInsets.symmetric(horizontal: KSpace.sm),
      horizontalTitleGap: KSpace.iconLabel,
      minLeadingWidth: 28,
      leading: CircleAvatar(
        radius: 14,
        backgroundColor:
            palette[clear ? KColorRole.workspaceSky : KColorRole.workspaceMint],
        foregroundColor:
            palette[clear
                ? KColorRole.onWorkspaceSky
                : KColorRole.onWorkspaceMint],
        child: Icon(
          clear ? Icons.layers_outlined : Icons.label_outline,
          size: 16,
        ),
      ),
      title: Text(clear ? '取消筛选' : tag),
      trailing: selected ? const Icon(Icons.check, size: 18) : null,
      onTap: () => Navigator.pop(context, tag),
    );
  }
}

class _TagPickerPosition extends SingleChildLayoutDelegate {
  const _TagPickerPosition(this.anchor);

  final Rect anchor;
  static const margin = 14.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      constraints.deflate(const EdgeInsets.all(margin)).loosen();

  @override
  Offset getPositionForChild(Size size, Size childSize) => Offset(
    (anchor.right + 8).clamp(
      margin,
      math.max(margin, size.width - childSize.width - margin),
    ),
    anchor.top.clamp(
      margin,
      math.max(margin, size.height - childSize.height - margin),
    ),
  );

  @override
  bool shouldRelayout(_TagPickerPosition oldDelegate) =>
      anchor != oldDelegate.anchor;
}

class VaultTagFilterItem extends StatelessWidget {
  const VaultTagFilterItem({
    super.key,
    required this.tag,
    required this.onTap,
    this.compact = false,
  });

  final String? tag;
  final ValueChanged<BuildContext>? onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) => VaultSidebarItem(
    key: const Key('tag-filter'),
    selected: tag != null,
    compact: compact,
    tooltip: tag == null ? '标签' : '标签：$tag',
    leading: _SidebarGlyph(
      Icons.label_outline,
      KColorRole.workspaceNavTeal,
      null,
    ),
    title: Text(
      tag == null ? '标签' : '标签：$tag',
      overflow: TextOverflow.ellipsis,
    ),
    onTap: onTap == null ? null : () => onTap!(context),
  );
}

class _SidebarGlyph extends StatelessWidget {
  const _SidebarGlyph(
    this.icon,
    this.fill,
    this.foreground, {
    this.glyph,
    this.passwordGenerator = false,
  });

  final KEntryGlyph? glyph;
  final bool passwordGenerator;

  final IconData icon;
  final KColorRole fill;
  final KColorRole? foreground;

  @override
  Widget build(BuildContext context) {
    final palette = KDesign.of(context).palette;
    final ink = foreground == null ? Colors.white : palette[foreground!];
    return Container(
      width: 28,
      height: 28,
      decoration: BoxDecoration(color: palette[fill], shape: BoxShape.circle),
      child: Center(
        child: glyph == null
            ? Icon(icon, size: 18, color: ink)
            : KEntryGlyphIcon(
                glyph: glyph!,
                passwordGenerator: passwordGenerator,
                size: 18,
                color: ink,
              ),
      ),
    );
  }
}
