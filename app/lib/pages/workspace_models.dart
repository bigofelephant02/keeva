import 'package:material_ui/material_ui.dart';

import '../src/rust/api/access.dart';
import '../src/rust/api/session_views.dart';
import '../src/rust/api/vault.dart';
import '../src/rust/api/workspace.dart';
import '../src/rust/api/workspace_structure.dart';
import 'workspace_structure_menus.dart';

typedef WorkspaceListLocation = ({BrowseScopeView scope, double offset});

/// Immutable presentation snapshot for [WorkspaceEntryList].
@immutable
class WorkspaceListModel {
  const WorkspaceListModel({
    required this.session,
    required this.scope,
    required this.order,
    required this.descending,
    required this.canWrite,
    required this.canAscend,
    required this.inRecycle,
    required this.compact,
    required this.single,
    required this.rail,
    this.page,
    this.error,
    this.selectedEntryId,
    this.savedEntryId,
    this.query = '',
    this.undoState,
    this.refreshToken,
  });

  final String? session;
  final BrowseScopeView scope;
  final BrowseOrderView order;
  final bool descending;
  final bool canWrite;
  final bool canAscend;
  final bool inRecycle;
  final bool compact;
  final bool single;
  final bool rail;
  final BrowsePageView? page;
  final OpenErrorView? error;
  final String? selectedEntryId;
  final String? savedEntryId;
  final String query;
  final StructureUndoStateView? undoState;
  final Object? refreshToken;
}

/// UI controllers, focus nodes, and keys owned by the workspace list pane.
class WorkspaceListControls {
  const WorkspaceListControls({
    required this.searchController,
    required this.searchFocus,
    required this.drawerFocus,
    required this.newEntryFocus,
    required this.scrollController,
    required this.savedEntryKey,
  });

  final TextEditingController searchController;
  final FocusNode searchFocus;
  final FocusNode drawerFocus;
  final FocusNode newEntryFocus;
  final ScrollController scrollController;
  final GlobalKey savedEntryKey;
}

/// Semantic user actions emitted by [WorkspaceEntryList].
class WorkspaceListActions {
  const WorkspaceListActions({
    required this.onOpenDrawer,
    required this.onToggleRail,
    required this.onBack,
    required this.onQueryChanged,
    required this.onClearQuery,
    required this.onSortChanged,
    required this.onSelectEntry,
    required this.onNavigateScope,
    required this.onBeginNewEntry,
    required this.onOpenStructure,
    required this.onSubmitUndo,
    required this.onRetry,
  });

  final VoidCallback onOpenDrawer;
  final VoidCallback onToggleRail;
  final VoidCallback onBack;
  final ValueChanged<String> onQueryChanged;
  final VoidCallback onClearQuery;
  final ValueChanged<BrowseOrderView> onSortChanged;
  final ValueChanged<BrowseEntryView> onSelectEntry;
  final void Function(BrowseScopeView scope, {bool drill}) onNavigateScope;
  final VoidCallback onBeginNewEntry;
  final ValueChanged<StructureRequest> onOpenStructure;
  final void Function(BigInt reference, StructureUndoDirectionView direction)
  onSubmitUndo;
  final VoidCallback onRetry;
}

/// Immutable presentation snapshot for [WorkspaceNavigationPane].
@immutable
class WorkspaceNavigationModel {
  const WorkspaceNavigationModel({
    required this.scope,
    required this.rail,
    required this.drawer,
    required this.canWrite,
    required this.hasVault,
    this.target,
    this.rootGroup,
    this.recycleGroups = const [],
    this.tags = const [],
    this.writeRestriction,
    this.totalEntries,
  });

  final BrowseScopeView scope;
  final bool rail;
  final bool drawer;
  final bool canWrite;
  final bool hasVault;
  final VaultSummary? target;
  final GroupNodeView? rootGroup;
  final List<GroupNodeView> recycleGroups;
  final List<String> tags;
  final WriteRestrictionView? writeRestriction;
  final int? totalEntries;
}

/// UI focus controls owned by [WorkspaceNavigationPane].
class WorkspaceNavigationControls {
  const WorkspaceNavigationControls({required this.generatorFocus});

  final FocusNode generatorFocus;
}

/// Semantic user actions emitted by [WorkspaceNavigationPane].
class WorkspaceNavigationActions {
  const WorkspaceNavigationActions({
    required this.onNavigateScope,
    required this.onOpenTagSheet,
    required this.onOpenGenerator,
    required this.onOpenStructure,
    required this.onLock,
    required this.onVaultInfoVisibilityChanged,
    this.onOpenSettings,
  });

  final ValueChanged<BrowseScopeView> onNavigateScope;
  final VoidCallback onOpenTagSheet;
  final VoidCallback onOpenGenerator;
  final ValueChanged<StructureRequest> onOpenStructure;
  final VoidCallback onLock;
  final void Function(VoidCallback dismiss, bool visible)
  onVaultInfoVisibilityChanged;
  final VoidCallback? onOpenSettings;
}

/// Returns the list index of [entryId] inside [page] (`groups.length + entryIndex`).
int? savedEntryListIndex(BrowsePageView? page, String entryId) {
  if (page == null) return null;
  final index = page.entries.indexWhere((entry) => entry.id == entryId);
  if (index < 0) return null;
  return page.groups.length + index;
}

/// Computes a single-jump scroll offset that centers [itemIndex] in the viewport.
double savedEntryScrollOffset({
  required int itemIndex,
  required int itemCount,
  required double viewportDimension,
  required double maxScrollExtent,
}) {
  if (itemCount <= 0 || itemIndex < 0 || maxScrollExtent <= 0) return 0;
  final totalExtent = maxScrollExtent + viewportDimension;
  final itemCenter = ((itemIndex + 0.5) / itemCount) * totalExtent;
  return (itemCenter - viewportDimension / 2).clamp(0.0, maxScrollExtent);
}
