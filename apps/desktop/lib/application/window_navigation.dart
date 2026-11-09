import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'entry_order.dart';
import 'vault_navigation_location.dart';
import 'vault_workspace_access.dart';
import 'workspace_group_list.dart';

enum NavigationPane { groups, entries, detail }

enum WorkspacePaneMode { narrow, medium, wide }

/// Presentation state only. No vault data, credentials or Rust session tokens.
class WindowNavigation {
  const WindowNavigation({
    this.sidebarVisible = true,
    this.mediumSidebarRequested = false,
    this.pane = NavigationPane.entries,
    this.collapsedGroups = const {},
    this.entrySort = const EntryListSort(),
    this.tagFilter,
    this.location = const VaultNavigationLocation(VaultNavigationSection.all),
  });
  final bool sidebarVisible;
  final bool mediumSidebarRequested;
  final NavigationPane pane;
  final VaultNavigationLocation location;
  final Set<String> collapsedGroups;
  final EntryListSort entrySort;
  final String? tagFilter;

  WindowNavigation copyWith({
    bool? sidebarVisible,
    bool? mediumSidebarRequested,
    NavigationPane? pane,
    VaultNavigationLocation? location,
    Set<String>? collapsedGroups,
    EntryListSort? entrySort,
    String? tagFilter,
    bool clearTagFilter = false,
  }) => WindowNavigation(
    sidebarVisible: sidebarVisible ?? this.sidebarVisible,
    mediumSidebarRequested: mediumSidebarRequested ?? this.mediumSidebarRequested,
    pane: pane ?? this.pane,
    location: location ?? this.location,
    collapsedGroups: collapsedGroups ?? this.collapsedGroups,
    entrySort: entrySort ?? this.entrySort,
    tagFilter: clearTagFilter ? null : tagFilter ?? this.tagFilter,
  );
}

final windowNavigationProvider =
    NotifierProvider<WindowNavigationController, WindowNavigation>(
      WindowNavigationController.new,
    );

class WindowNavigationController extends Notifier<WindowNavigation> {
  bool _sidebarManuallyHidden = false;
  int _locationRevision = 0;
  int get locationRevision => _locationRevision;
  WindowNavigation get current => state;

  Future<void> _locationWrite = Future.value();

  Future<void> initializeWorkspace({
    required VaultWorkspaceAccess access,
    required WorkspaceGroupList groups,
    required bool Function() isCurrent,
    required Future<void> Function() prepare,
    required Future<void> Function({bool more}) loadGroups,
    required Future<void> Function() loadEntries,
    required bool Function() restoreEnabled,
    bool Function()? hasExplicitNavigation,
    void Function()? onReady,
  }) async {
    bool current() => access.active && isCurrent();
    bool automatic() => current() && !(hasExplicitNavigation?.call() ?? false);
    if (!current()) return;
    await prepare();
    if (!current()) return;
    await loadGroups();
    if (!current()) return;
    await restoreLocation(
      read: access.navigationLocation,
      isCurrent: automatic,
      enabled: restoreEnabled,
      hasGroup: (id) => groups.index.containsKey(id),
      loadMoreGroups: () => groups.loadMore(() => loadGroups(more: true)),
    );
    if (!current()) return;
    onReady?.call();
    if (automatic()) await loadEntries();
  }

  Future<void> restoreLocation({
    required Future<VaultNavigationLocation?> Function() read,
    required bool Function() isCurrent,
    required bool Function(String) hasGroup,
    Future<bool> Function()? loadMoreGroups,
    bool Function()? enabled,
  }) async {
    final revision = _locationRevision;
    bool current() => isCurrent() &&
        revision == _locationRevision && (enabled?.call() ?? true);
    if (!current()) return;
    try {
      final location = await restoreVaultNavigation(
        read: read,
        isCurrent: current,
        hasGroup: hasGroup,
        loadMoreGroups: loadMoreGroups,
      );
      if (current() && location != null) setLocation(location);
    } on UnimplementedError {
      if (current()) rethrow;
    } on Exception {
      if (current() && kDebugMode) debugPrint('[navigation] location read failed');
    }
  }

  Future<void> rememberLocation({
    required Future<void> Function(VaultNavigationLocation) write,
    required bool Function() isCurrent,
    bool Function()? enabled,
  }) {
    final location = state.location;
    final revision = _locationRevision;
    final pending = _locationWrite.then((_) async {
      if (isCurrent() && revision == _locationRevision && (enabled?.call() ?? true)) {
        await write(location);
      }
    });
    _locationWrite = pending.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return pending.catchError((Object error, StackTrace stack) {
      if (!isCurrent()) return;
      if (error is! Exception) Error.throwWithStackTrace(error, stack);
      if (kDebugMode) debugPrint('[navigation] location write failed');
    });
  }

  @override
  WindowNavigation build() => const WindowNavigation();

  void showPane(NavigationPane pane) {
    state = state.copyWith(pane: pane);
  }

  void showContent(NavigationPane pane) {
    state = state.copyWith(
      sidebarVisible: !_sidebarManuallyHidden,
      mediumSidebarRequested: false,
      pane: pane,
    );
  }

  void setLocation(VaultNavigationLocation location) {
    _locationRevision++;
    state = state.copyWith(location: location);
  }

  void chooseLocation(
    VaultNavigationLocation location, {
    required bool showContent,
    String? tagFilter,
  }) {
    _locationRevision++;
    state = state.copyWith(
      sidebarVisible: showContent ? !_sidebarManuallyHidden : null,
      mediumSidebarRequested: !showContent && state.mediumSidebarRequested,
      pane: NavigationPane.entries,
      location: location,
      tagFilter: tagFilter,
      clearTagFilter: tagFilter == null,
    );
  }

  void chooseTag(String tag) {
    chooseLocation(
      const VaultNavigationLocation(VaultNavigationSection.all),
      showContent: false,
      tagFilter: tag.isEmpty ? null : tag,
    );
  }

  void clearTag() {
    if (state.tagFilter != null) {
      state = state.copyWith(clearTagFilter: true);
    }
  }

  void toggleGroup(String id) {
    final collapsed = {...state.collapsedGroups};
    if (!collapsed.add(id)) collapsed.remove(id);
    state = state.copyWith(collapsedGroups: Set.unmodifiable(collapsed));
  }

  void expandGroups(Set<String> ids) {
    final current = state.collapsedGroups;
    final expanded = current.difference(ids);
    if (expanded.length != current.length) {
      state = state.copyWith(collapsedGroups: Set.unmodifiable(expanded));
    }
  }

  void clearGroup() {
    if (state.location.group != null) {
      setLocation(const VaultNavigationLocation(VaultNavigationSection.all));
    }
  }

  void toggleSidebar(WorkspacePaneMode mode, {required bool hasSelection}) {
    if (mode == WorkspacePaneMode.narrow) {
      showPane(
        state.pane == NavigationPane.groups
            ? NavigationPane.entries
            : NavigationPane.groups,
      );
    } else if (mode == WorkspacePaneMode.medium && hasSelection) {
      state = state.copyWith(mediumSidebarRequested: !state.mediumSidebarRequested);
    } else {
      _sidebarManuallyHidden = state.sidebarVisible;
      state = state.copyWith(sidebarVisible: !state.sidebarVisible);
    }
  }

  Future<void> navigateToLocation({
    required VaultNavigationLocation location,
    required void Function(void Function()) update,
    required void Function() clearSelection,
    required Future<void> Function(int offset) load,
    void Function()? clearSearch,
    bool showContent = false,
    String? tagFilter,
  }) => navigateEntries(
    clearSelection: () => update(() {
      clearSelection();
      clearSearch?.call();
      chooseLocation(location, showContent: showContent, tagFilter: tagFilter);
    }),
    load: load,
  );

  Future<void> navigateEntries({
    required void Function() clearSelection,
    required Future<void> Function(int offset) load,
    EntryOrder? order,
    int offset = 0,
  }) {
    clearSelection();
    if (order != null) sortEntries(order);
    return load(offset);
  }

  void sortEntries(EntryOrder order) {
    state = state.copyWith(entrySort: state.entrySort.select(order));
  }

  void resetSession() {
    _locationRevision++;
    // Preserve window preferences while clearing vault-specific routing.
    state = WindowNavigation(
      sidebarVisible: state.sidebarVisible,
      entrySort: state.entrySort,
    );
  }
}
