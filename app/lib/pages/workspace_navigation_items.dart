import 'package:material_ui/material_ui.dart';

import '../src/rust/api/vault.dart';
import '../theme/theme.dart';

/// Indent steps beyond this depth are not drawn; deeper rows use a guide line.
const int kSidebarIndentCap = 5;

sealed class NavItem {
  const NavItem();
}

class NavAllItem extends NavItem {
  const NavAllItem(this.count);

  final int? count;
}

class NavFavoritesItem extends NavItem {
  const NavFavoritesItem();
}

class NavTagsItem extends NavItem {
  const NavTagsItem();
}

class NavGeneratorItem extends NavItem {
  const NavGeneratorItem({required this.railGap});

  final double railGap;
}

class NavSpacerItem extends NavItem {
  const NavSpacerItem(this.height);

  final double height;
}

class NavDividerItem extends NavItem {
  const NavDividerItem({
    this.dividerKey,
    required this.height,
    this.useBorderThickness = false,
  });

  final Key? dividerKey;
  final double height;
  final bool useBorderThickness;
}

class NavPointerRailAddGroupItem extends NavItem {
  const NavPointerRailAddGroupItem(this.rootGroupId);

  final String rootGroupId;
}

class NavRailAddGroupItem extends NavItem {
  const NavRailAddGroupItem(this.rootGroupId);

  final String rootGroupId;
}

class NavGroupsHeadingItem extends NavItem {
  const NavGroupsHeadingItem();
}

class NavGroupItem extends NavItem {
  const NavGroupItem({
    required this.group,
    required this.depth,
    required this.colorSlot,
    required this.hasChildren,
    required this.isExpanded,
    required this.fullPath,
    this.recycled = false,
  });

  final GroupNodeView group;
  final int depth;
  final int colorSlot;
  final bool hasChildren;
  final bool isExpanded;

  /// Names from the sidebar root to this group, joined with ` / `.
  final String fullPath;

  /// True for deleted groups listed under the recycle bin.
  final bool recycled;
}

class NavNewGroupRowItem extends NavItem {
  const NavNewGroupRowItem(this.rootGroupId);

  final String rootGroupId;
}

class NavPointerRailRecycleDividerItem extends NavItem {
  const NavPointerRailRecycleDividerItem();
}

class NavRecycleItem extends NavItem {
  const NavRecycleItem({this.hasChildren = false, this.isExpanded = false});

  final bool hasChildren;
  final bool isExpanded;
}

typedef GroupFlattener = List<NavGroupItem> Function(
  GroupNodeView rootGroup, {
  required bool expanded,
  Set<String> expandedGroupIds,
});

/// Flattens visible groups iteratively in pre-order DFS.
///
/// When [expanded] is true (full sidebar), the tree has no depth limit. A
/// group lists its children only when its id is in [expandedGroupIds].
/// Otherwise (rail or drawer), only depth `0` groups are returned.
List<NavGroupItem> flattenNavigationGroups(
  GroupNodeView rootGroup, {
  required bool expanded,
  Set<String> expandedGroupIds = const {},
}) => _flattenGroups(
  rootGroup.children,
  startDepth: 0,
  pathPrefix: '',
  descend: expanded,
  expandedGroupIds: expandedGroupIds,
  recycled: false,
);

/// Flattens deleted groups listed under the recycle bin row.
///
/// Returns nothing while the recycle bin row is collapsed. Rows start at
/// depth `1` so they indent under the recycle bin row.
List<NavGroupItem> flattenRecycleGroups(
  List<GroupNodeView> recycleGroups, {
  required bool recycleExpanded,
  Set<String> expandedGroupIds = const {},
}) {
  if (!recycleExpanded || recycleGroups.isEmpty) return const [];
  return _flattenGroups(
    recycleGroups,
    startDepth: 1,
    pathPrefix: '回收站',
    descend: true,
    expandedGroupIds: expandedGroupIds,
    recycled: true,
  );
}

List<NavGroupItem> _flattenGroups(
  List<GroupNodeView> top, {
  required int startDepth,
  required String pathPrefix,
  required bool descend,
  required Set<String> expandedGroupIds,
  required bool recycled,
}) {
  final result = <NavGroupItem>[];
  final stack =
      <(GroupNodeView group, int siblingIndex, int depth, String path)>[];
  String join(String parent, String name) =>
      parent.isEmpty ? name : '$parent / $name';
  for (var i = top.length - 1; i >= 0; i--) {
    stack.add((top[i], i, startDepth, pathPrefix));
  }
  while (stack.isNotEmpty) {
    final (group, siblingIndex, depth, parentPath) = stack.removeLast();
    final path = join(parentPath, group.name);
    final open = descend && expandedGroupIds.contains(group.id);
    result.add(
      NavGroupItem(
        group: group,
        depth: depth,
        colorSlot: (siblingIndex + depth) % 4,
        hasChildren: group.children.isNotEmpty,
        isExpanded: open && group.children.isNotEmpty,
        fullPath: path,
        recycled: recycled,
      ),
    );
    if (open) {
      final children = group.children;
      for (var i = children.length - 1; i >= 0; i--) {
        stack.add((children[i], i, depth + 1, path));
      }
    }
  }
  return List.unmodifiable(result);
}

/// Finds [targetGroupId] in the active tree or the recycle bin tree.
///
/// Returns the ids of its ancestors, so the sidebar can expand them.
/// Returns null when the group does not exist.
({bool inRecycle, List<String> ancestorIds})? findGroupAncestorIds(
  GroupNodeView? rootGroup,
  List<GroupNodeView> recycleGroups,
  String targetGroupId,
) {
  final active = _ancestorsOf(rootGroup?.children ?? const [], targetGroupId);
  if (active != null) return (inRecycle: false, ancestorIds: active);
  final recycled = _ancestorsOf(recycleGroups, targetGroupId);
  if (recycled != null) return (inRecycle: true, ancestorIds: recycled);
  return null;
}

List<String>? _ancestorsOf(List<GroupNodeView> top, String target) {
  final stack = <(GroupNodeView group, List<String> ancestors)>[];
  for (var i = top.length - 1; i >= 0; i--) {
    stack.add((top[i], const []));
  }
  while (stack.isNotEmpty) {
    final (group, ancestors) = stack.removeLast();
    if (group.id == target) return ancestors;
    final next = [...ancestors, group.id];
    for (final child in group.children) {
      stack.add((child, next));
    }
  }
  return null;
}

/// Caches flattened navigation groups keyed by
/// `(rootGroup, expanded, expandVersion)`.
class WorkspaceNavigationCache {
  WorkspaceNavigationCache({GroupFlattener? flatten})
    : _flatten = flatten ?? flattenNavigationGroups;

  final GroupFlattener _flatten;
  GroupNodeView? _cachedRoot;
  bool? _cachedExpanded;
  int? _cachedVersion;
  List<NavGroupItem> _cachedGroups = const [];

  /// Returns cached flattened groups when [rootGroup] is identical/equal and
  /// neither [expanded] nor [expandVersion] has changed; otherwise recomputes
  /// via DFS. Callers bump [expandVersion] whenever [expandedGroupIds] changes.
  List<NavGroupItem> groupsFor(
    GroupNodeView? rootGroup, {
    required bool expanded,
    Set<String> expandedGroupIds = const {},
    int expandVersion = 0,
  }) {
    if (rootGroup == null) {
      _cachedRoot = null;
      _cachedExpanded = expanded;
      _cachedVersion = expandVersion;
      _cachedGroups = const [];
      return _cachedGroups;
    }
    if (_cachedExpanded == expanded &&
        _cachedVersion == expandVersion &&
        (identical(_cachedRoot, rootGroup) || _cachedRoot == rootGroup)) {
      return _cachedGroups;
    }
    _cachedRoot = rootGroup;
    _cachedExpanded = expanded;
    _cachedVersion = expandVersion;
    return _cachedGroups = _flatten(
      rootGroup,
      expanded: expanded,
      expandedGroupIds: expandedGroupIds,
    );
  }
}

/// Builds the flat navigation item list for [WorkspaceNavigationPane] while
/// reusing [groupCache] for group tree traversal.
List<NavItem> buildNavigationItems({
  required bool rail,
  required bool drawer,
  required bool pointerRail,
  required bool hasVault,
  required bool canWrite,
  required int? totalEntries,
  required GroupNodeView? rootGroup,
  required WorkspaceNavigationCache groupCache,
  List<GroupNodeView> recycleGroups = const [],
  Set<String> expandedGroupIds = const {},
  bool recycleExpanded = false,
  int expandVersion = 0,
}) {
  final items = <NavItem>[NavAllItem(totalEntries)];
  if (!drawer && !rail) items.add(const NavSpacerItem(KSpace.xs));
  items.add(const NavFavoritesItem());
  if (!drawer && !rail) items.add(const NavSpacerItem(KSpace.xs));
  items.add(const NavTagsItem());
  if (!drawer && hasVault) {
    if (!rail) {
      items.add(const NavSpacerItem(KSpace.sm));
    } else if (!pointerRail) {
      items.add(const NavDividerItem(height: KSpace.lg));
    }
    items.add(const NavGeneratorItem(railGap: KSpace.sm));
  }
  _appendGroupsSection(
    items,
    rail: rail,
    drawer: drawer,
    pointerRail: pointerRail,
    hasVault: hasVault,
    canWrite: canWrite,
    rootGroup: rootGroup,
    groupCache: groupCache,
    expandedGroupIds: expandedGroupIds,
    expandVersion: expandVersion,
  );
  if (drawer && hasVault) {
    items
      ..add(
        const NavDividerItem(
          dividerKey: Key('workspace-drawer-generator-rule'),
          height: KSpace.lg,
          useBorderThickness: true,
        ),
      )
      ..add(const NavGeneratorItem(railGap: 0));
  }
  final treeRecycle = !rail && !drawer && recycleGroups.isNotEmpty;
  items
    ..add(
      pointerRail
          ? const NavPointerRailRecycleDividerItem()
          : const NavDividerItem(height: KSpace.lg, useBorderThickness: true),
    )
    ..add(
      NavRecycleItem(
        hasChildren: treeRecycle,
        isExpanded: treeRecycle && recycleExpanded,
      ),
    );
  if (treeRecycle) {
    items.addAll(
      flattenRecycleGroups(
        recycleGroups,
        recycleExpanded: recycleExpanded,
        expandedGroupIds: expandedGroupIds,
      ),
    );
  }
  return items;
}

void _appendGroupsSection(
  List<NavItem> items, {
  required bool rail,
  required bool drawer,
  required bool pointerRail,
  required bool hasVault,
  required bool canWrite,
  required GroupNodeView? rootGroup,
  required WorkspaceNavigationCache groupCache,
  required Set<String> expandedGroupIds,
  required int expandVersion,
}) {
  final hasGroupsSection =
      hasVault &&
      rootGroup != null &&
      (rootGroup.children.isNotEmpty || canWrite);
  if (!hasGroupsSection) return;
  if (!rail) {
    items
      ..add(const NavSpacerItem(KSpace.sm))
      ..add(const NavDividerItem(height: KStroke.border));
  } else if (!pointerRail) {
    items.add(const NavDividerItem(height: KSpace.xl));
  }
  if (pointerRail) {
    items
      ..add(const NavSpacerItem(KSpace.sm))
      ..add(
        const NavDividerItem(height: KStroke.border, useBorderThickness: true),
      )
      ..add(NavPointerRailAddGroupItem(rootGroup.id));
  } else if (rail) {
    if (canWrite) items.add(NavRailAddGroupItem(rootGroup.id));
  } else {
    items.add(const NavGroupsHeadingItem());
  }
  items.addAll(
    groupCache.groupsFor(
      rootGroup,
      expanded: !rail && !drawer,
      expandedGroupIds: expandedGroupIds,
      expandVersion: expandVersion,
    ),
  );
  if (!rail && canWrite) {
    items.add(NavNewGroupRowItem(rootGroup.id));
  }
}

/// Schedules post-frame removal of [route] only if it remains active and its
/// hosting [Navigator] is still mounted.
void scheduleSafeModalRouteRemoval(Route<dynamic>? route) {
  if (route == null || !route.isActive) return;
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (route.isActive && (route.navigator?.mounted ?? false)) {
      route.navigator!.removeRoute(route);
    }
  });
}
