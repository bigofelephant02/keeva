import 'package:flutter/foundation.dart'
    show ChangeNotifier, Listenable, listEquals;

import '../src/rust/api/session_views.dart';
import '../src/rust/api/workspace.dart';
import '../src/rust/api/workspace_draft.dart';
import '../src/rust/api/workspace_save.dart';
import '../src/rust/api/workspace_structure.dart';

class WorkspacePaneSnapshot {
  const WorkspacePaneSnapshot({
    this.start,
    this.results,
    this.selected,
    this.error,
    required this.scope,
    required this.order,
    required this.descending,
    required this.showDetail,
    required this.selectionFavorite,
    this.railOverride,
    required this.tagSheet,
    required this.generatorOpen,
    required this.totpSetupOpen,
    this.readerMedia,
    this.structureRequest,
    this.saveBlock,
    this.undoState,
    required this.undoBusy,
    this.undoDirection,
    required this.readerRefresh,
    this.savedEntryId,
    this.draft,
    required this.canAscend,
    required this.inRecycle,
    required this.reloading,
  });

  final WorkspaceStartView? start;
  final BrowsePageView? results;
  final BrowseEntryView? selected;
  final OpenErrorView? error;
  final BrowseScopeView scope;
  final BrowseOrderView order;
  final bool descending;
  final bool showDetail;
  final bool selectionFavorite;
  final bool? railOverride;
  final bool tagSheet;
  final bool generatorOpen;
  final bool totpSetupOpen;
  final Object? readerMedia;
  final Object? structureRequest;
  final SaveBlockKindView? saveBlock;
  final StructureUndoStateView? undoState;
  final bool undoBusy;
  final StructureUndoDirectionView? undoDirection;
  final Object readerRefresh;
  final String? savedEntryId;
  final DraftView? draft;
  final bool canAscend;
  final bool inRecycle;
  final bool reloading;

  bool get canWrite => start != null && start!.writeRestriction == null;
  bool get hasPanel =>
      tagSheet ||
      generatorOpen ||
      totpSetupOpen ||
      readerMedia != null ||
      structureRequest != null;
  bool get singleStageActive => draft != null || showDetail;
}

class _PaneSignal extends ChangeNotifier {
  void notify() => notifyListeners();
}

bool _same(Object? a, Object? b) => identical(a, b) || a == b;

bool _sameNav(WorkspacePaneSnapshot a, WorkspacePaneSnapshot b) =>
    _same(a.start, b.start) &&
    _same(a.scope, b.scope) &&
    _same(a.results?.totalEntries, b.results?.totalEntries) &&
    _same(a.results?.totpEntries, b.results?.totpEntries) &&
    _same(a.start?.totpEntries, b.start?.totpEntries) &&
    _same(a.railOverride, b.railOverride);

bool _sameList(WorkspacePaneSnapshot a, WorkspacePaneSnapshot b) =>
    _same(a.start?.session, b.start?.session) &&
    _same(a.scope, b.scope) &&
    _same(a.order, b.order) &&
    a.descending == b.descending &&
    a.canWrite == b.canWrite &&
    a.canAscend == b.canAscend &&
    a.inRecycle == b.inRecycle &&
    _same(a.results, b.results) &&
    _same(a.error, b.error) &&
    _same(a.selected?.id, b.selected?.id) &&
    _same(a.savedEntryId, b.savedEntryId) &&
    _same(a.railOverride, b.railOverride) &&
    a.showDetail == b.showDetail &&
    (a.draft != null) == (b.draft != null) &&
    _same(a.readerRefresh, b.readerRefresh) &&
    _same(a.saveBlock, b.saveBlock) &&
    _same(a.undoState, b.undoState) &&
    a.undoBusy == b.undoBusy;

bool _sameStage(WorkspacePaneSnapshot a, WorkspacePaneSnapshot b) =>
    _same(a.start?.session, b.start?.session) &&
    _same(a.start?.tags, b.start?.tags) &&
    a.canWrite == b.canWrite &&
    _same(a.selected, b.selected) &&
    a.selectionFavorite == b.selectionFavorite &&
    _same(a.error, b.error) &&
    _same(a.readerRefresh, b.readerRefresh) &&
    _same(a.draft, b.draft) &&
    a.hasPanel == b.hasPanel &&
    _same(a.saveBlock, b.saveBlock) &&
    a.showDetail == b.showDetail;

bool _sameOverlay(WorkspacePaneSnapshot a, WorkspacePaneSnapshot b) {
  final baseSame =
      a.tagSheet == b.tagSheet &&
      a.generatorOpen == b.generatorOpen &&
      a.totpSetupOpen == b.totpSetupOpen &&
      _same(a.readerMedia, b.readerMedia) &&
      _same(a.structureRequest, b.structureRequest) &&
      a.undoBusy == b.undoBusy &&
      _same(a.undoDirection, b.undoDirection) &&
      (a.draft != null) == (b.draft != null) &&
      a.showDetail == b.showDetail &&
      a.canAscend == b.canAscend;
  if (!baseSame) return false;
  if (a.tagSheet &&
      (!listEquals(a.start?.tags, b.start?.tags) || !_same(a.scope, b.scope))) {
    return false;
  }
  if (a.hasPanel && !_same(a.start?.session, b.start?.session)) {
    return false;
  }
  if (a.readerMedia != null &&
      (a.canWrite != b.canWrite ||
          a.selected?.recycled != b.selected?.recycled)) {
    return false;
  }
  return true;
}

bool _sameBanner(WorkspacePaneSnapshot a, WorkspacePaneSnapshot b) =>
    _same(a.start?.writeRestriction, b.start?.writeRestriction) &&
    _same(a.saveBlock, b.saveBlock) &&
    (a.draft == null) == (b.draft == null) &&
    a.reloading == b.reloading;

/// Fingerprint-guarded per-pane [Listenable]s isolating workspace rebuilds.
class WorkspaceControllerPanes {
  WorkspaceControllerPanes(WorkspacePaneSnapshot initial) : _snapshot = initial;

  final _PaneSignal _navigation = _PaneSignal();
  final _PaneSignal _list = _PaneSignal();
  final _PaneSignal _stage = _PaneSignal();
  final _PaneSignal _overlay = _PaneSignal();
  final _PaneSignal _banner = _PaneSignal();
  final _PaneSignal _singleStageActive = _PaneSignal();

  WorkspacePaneSnapshot _snapshot;
  bool _disposed = false;

  Listenable get navigationListenable => _navigation;
  Listenable get listListenable => _list;
  Listenable get stageListenable => _stage;
  Listenable get overlayListenable => _overlay;
  Listenable get bannerListenable => _banner;
  Listenable get singleStageActiveListenable => _singleStageActive;

  /// Updates the baseline snapshot without notifying pane listeners.
  void seed(WorkspacePaneSnapshot snapshot) {
    if (_disposed) return;
    _snapshot = snapshot;
  }

  void sync(WorkspacePaneSnapshot next) {
    if (_disposed || identical(_snapshot, next)) return;
    final prev = _snapshot;
    final navChanged = !_sameNav(prev, next);
    final listChanged = !_sameList(prev, next);
    final stageChanged = !_sameStage(prev, next);
    final overlayChanged = !_sameOverlay(prev, next);
    final bannerChanged = !_sameBanner(prev, next);
    final singleStageChanged = prev.singleStageActive != next.singleStageActive;
    _snapshot = next;
    if (navChanged) _navigation.notify();
    if (listChanged) _list.notify();
    if (stageChanged) _stage.notify();
    if (overlayChanged) _overlay.notify();
    if (bannerChanged) _banner.notify();
    if (singleStageChanged) _singleStageActive.notify();
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _navigation.dispose();
    _list.dispose();
    _stage.dispose();
    _overlay.dispose();
    _banner.dispose();
    _singleStageActive.dispose();
  }
}
