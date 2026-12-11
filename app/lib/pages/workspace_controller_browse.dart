import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../src/rust/api/session_views.dart';
import '../src/rust/api/workspace.dart';
import '../src/rust/api/workspace_save.dart';
import '../theme/theme.dart';
import 'workspace_controller_operations.dart';
import 'workspace_controller_panels.dart';
import 'workspace_controller_scroll.dart';
import 'workspace_controller_state.dart';
import 'workspace_models.dart';

/// Owns workspace navigation history, search debounce, selection, and scroll reveal.
class WorkspaceBrowseCoordinator {
  WorkspaceBrowseCoordinator(this._store, {required this.leaveDraft});

  final WorkspaceControllerStore _store;
  final Future<bool> Function() leaveDraft;

  final List<WorkspaceListLocation> _history = [];
  Timer? _debounce;
  Object? _rememberMarker;
  Object? _favoriteMarker;
  String? _favoriteInFlightEntry;
  double _offset = 0;

  bool get canAscend =>
      _history.isNotEmpty || _store.scope.kind == ScopeKindView.group;

  void cancelSearchDebounce() => _debounce?.cancel();

  void clearHistory() => _history.clear();

  void resetScrollOffset() => _offset = 0;

  /// Loads initial workspace state, browse projection, and optional draft.
  LibrarySettingsView? initialize() {
    _rememberMarker = null;
    _favoriteMarker = null;
    _favoriteInFlightEntry = null;
    _offset = 0;
    final previousSession = _store.start?.session;
    final outcome = loadWorkspaceStart();
    if (outcome.error case final error?) {
      _store.error = error;
      return null;
    }
    final start = outcome.start!;
    if (previousSession != null && previousSession != start.session) {
      _store.textLayoutCache.clear();
    }
    _store.start = start;
    _store.scope = start.scope;
    read();
    _store.draft = outcome.draft;
    final entryId = _store.draft?.entryId;
    if (entryId != null) {
      _store.selected = _store.results?.entries
          .where((row) => row.id == entryId)
          .firstOrNull;
      _store.selectionFavorite = _store.selected?.favorite ?? false;
      _store.showDetail = _store.selected != null;
    }
    if (outcome.draftResumeFailed) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_store.disposed) _store.onToast?.call('无法恢复草稿', isError: true);
      });
    }
    return outcome.publishedSettings;
  }

  void read({String? focusedEntry}) {
    final start = _store.start;
    if (start == null) return;
    final outcome = queryWorkspaceBrowse(
      session: start.session,
      scope: _store.scope,
      query: _store.searchController.text,
      order: _store.order,
      descending: _store.descending,
      selectedId: focusedEntry ?? _store.selected?.id,
    );
    if (outcome.error case final error?) {
      _store.error = error;
      _store.results = null;
      if (outcome.clearSelection) _store.selected = null;
      _store.showDetail = false;
      return;
    }
    _store.results = outcome.page;
    _store.error = null;
    if (outcome.clearSelection) {
      _store.selected = null;
      _store.showDetail = false;
    } else if (outcome.selectedEntry case final selected?) {
      _store.selected = selected;
      _store.selectionFavorite = selected.favorite;
    }
  }

  void retry({ValueChanged<LibrarySettingsView?>? onPublishedSettings}) {
    if (_store.start == null) {
      final settings = initialize();
      onPublishedSettings?.call(settings);
    } else {
      read();
    }
    _store.onNotify();
  }

  /// Refreshes workspace metadata (`tags`, `groups`, `totalEntries`) after save
  /// while preserving the caller's target scope.
  bool refreshStartAfterSave() {
    try {
      final previousSession = _store.start?.session;
      final start = workspaceStart(navigationDepth: kWorkspaceNavigationDepth);
      if (previousSession != null && previousSession != start.session) {
        _store.textLayoutCache.clear();
      }
      _store.start = start;
      return true;
    } on OpenErrorView catch (error) {
      _store.error = error;
      _store.results = null;
      if (error == OpenErrorView.staleSession) _store.selected = null;
      _store.showDetail = false;
      return false;
    }
  }

  void refreshSnapshot() {
    try {
      final previousSession = _store.start?.session;
      final start = workspaceStart(navigationDepth: kWorkspaceNavigationDepth);
      if (previousSession != null && previousSession != start.session) {
        _store.textLayoutCache.clear();
      }
      _store.start = start;
      _store.readerRefresh = Object();
      if (_store.scope != start.scope) {
        _store.scope = start.scope;
        _history.clear();
        _offset = 0;
      }
      read();
      _store.onNotify();
    } on OpenErrorView catch (error) {
      _store.error = error;
      _store.onNotify();
    }
  }

  void scrollTo(double offset) {
    _offset = offset;
    jumpWorkspaceListScroll(
      scrollController: _store.listScrollController,
      offset: offset,
      isDisposed: () => _store.disposed,
    );
  }

  void revealSavedEntry(String entry) {
    revealWorkspaceSavedEntry(
      entryId: entry,
      results: _store.results,
      currentSavedEntryId: () => _store.savedEntryId,
      currentSelectedId: () => _store.selected?.id,
      scrollController: _store.listScrollController,
      savedEntryKey: _store.savedEntryKey,
      onOffsetChanged: (offset) => _offset = offset,
      isDisposed: () => _store.disposed,
    );
  }

  Future<void> rememberScope(String session, BrowseScopeView scope) {
    final marker = _rememberMarker = Object();
    return rememberWorkspaceScope(
      session: session,
      scope: scope,
      isActive: () => !_store.disposed && identical(_rememberMarker, marker),
      onError: (msg) => _store.onToast?.call(msg, isError: true),
    );
  }

  Future<void> navigate(
    BrowseScopeView scope, {
    bool drill = false,
    WorkspaceListLocation? restoring,
  }) async {
    if (_store.draft != null && (!await leaveDraft() || _store.disposed)) {
      return;
    }
    _store.onCloseDrawer?.call();
    _store.searchFocus.unfocus();
    _debounce?.cancel();
    if (scope == _store.scope && restoring == null) {
      read();
      _store.onNotify();
      return;
    }
    if (scope.kind == ScopeKindView.recycle || _store.inRecycle) {
      _store.searchController.clear();
    }
    if (restoring == null) {
      if (drill) {
        final scroller = _store.listScrollController;
        _history.add((
          scope: _store.scope,
          offset: scroller.hasClients ? scroller.offset : _offset,
        ));
      } else {
        _history.clear();
      }
    }
    _store.scope = scope;
    _store.showDetail = false;
    read();
    _store.onNotify();
    if (_store.error == null && _store.start != null) {
      unawaited(rememberScope(_store.start!.session, scope));
    }
    scrollTo(restoring?.offset ?? 0);
  }

  void back({required bool isDrawerOpen}) {
    if (isDrawerOpen) {
      _store.onCloseDrawer?.call();
      return;
    }
    if (_store.showDetail) {
      _store.showDetail = false;
      _store.selected = null;
      _store.onNotify();
      scrollTo(_offset);
      return;
    }
    ascend();
  }

  void ascend() {
    if (_history.isNotEmpty) {
      final last = _history.removeLast();
      unawaited(navigate(last.scope, restoring: last));
      return;
    }
    final parent =
        _store.results?.parentScope ??
        const BrowseScopeView(kind: ScopeKindView.all);
    unawaited(navigate(parent));
  }

  void queryChanged(String query) {
    _debounce?.cancel();
    void update() {
      if (_store.disposed) return;
      read();
      _store.onNotify();
      scrollTo(0);
    }

    if (query.isEmpty) {
      update();
    } else {
      _debounce = Timer(KDurations.searchDebounce, update);
    }
  }

  Future<void> clearQuery() async {
    if (_store.draft != null && (!await leaveDraft() || _store.disposed)) {
      return;
    }
    _store.searchController.clear();
    queryChanged('');
    _store.searchFocus.requestFocus();
  }

  Future<void> select(BrowseEntryView entry) async {
    if (_store.draft case final draft?) {
      if (draft.entryId == entry.id) return;
      if (!await leaveDraft() || _store.disposed) return;
    }
    _store.searchFocus.unfocus();
    final scroller = _store.listScrollController;
    if (scroller.hasClients) _offset = scroller.offset;
    _store.selected = entry;
    _store.selectionFavorite = entry.favorite;
    _store.showDetail = true;
    _store.onNotify();
  }

  Future<void> favorite(BrowseEntryView entry) async {
    final start = _store.start;
    if (start == null || _favoriteInFlightEntry == entry.id) return;
    final session = start.session;
    final targetFavorite = !_store.selectionFavorite;
    final marker = _favoriteMarker = Object();
    _favoriteInFlightEntry = entry.id;
    try {
      final ok = await commitWorkspaceFavorite(
        session: session,
        entryId: entry.id,
        targetFavorite: targetFavorite,
        isActive: () =>
            !_store.disposed &&
            _store.start?.session == session &&
            identical(_favoriteMarker, marker),
        onError: (msg) => _store.onToast?.call(msg, isError: true),
      );
      if (!ok) return;
      if (_store.selected?.id == entry.id) {
        _store.selectionFavorite = targetFavorite;
      }
      read();
      _store.onNotify();
    } finally {
      if (identical(_favoriteMarker, marker)) _favoriteInFlightEntry = null;
    }
  }

  void toggleRail(bool rail) {
    _store.railOverride = !rail;
    _store.onNotify();
  }

  void toggleSidebar({required double width, required bool isDrawerOpen}) {
    if (width < KBreakpoint.medium) {
      isDrawerOpen ? _store.onCloseDrawer?.call() : _store.onOpenDrawer?.call();
    } else {
      toggleRail(_store.isRailForWidth(width));
    }
  }

  Future<void> sort(BrowseOrderView order) async {
    if (_store.draft != null && (!await leaveDraft() || _store.disposed)) {
      return;
    }
    _store.descending = _store.order == order && !_store.descending;
    _store.order = order;
    read();
    _store.onNotify();
    scrollTo(0);
  }

  Future<void> find({required bool hasPanel, required bool undoBusy}) async {
    if (_store.inRecycle || hasPanel || undoBusy) return;
    if (_store.draft != null && (!await leaveDraft() || _store.disposed)) {
      return;
    }
    _store.onCloseDrawer?.call();
    _store.showDetail = false;
    _store.onNotify();
    restoreWorkspaceFocus(
      _store.searchFocus,
      isDisposed: () => _store.disposed,
      requireContext: false,
    );
  }

  void dispose() {
    _rememberMarker = null;
    _favoriteMarker = null;
    _favoriteInFlightEntry = null;
    _debounce?.cancel();
  }
}
