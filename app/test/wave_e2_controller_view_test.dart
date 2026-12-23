import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/pages/workspace_controller_panes.dart';
import 'package:keeva/pages/workspace_save_resolution.dart';
import 'package:keeva/src/rust/api/session_views.dart';
import 'package:keeva/src/rust/api/vault.dart';
import 'package:keeva/src/rust/api/workspace.dart';
import 'package:keeva/src/rust/api/workspace_draft.dart';
import 'package:keeva/src/rust/api/workspace_save.dart';
import 'package:keeva/src/rust/api/workspace_structure.dart';
import 'package:keeva/theme/tokens.g.dart';

BrowseEntryView _entry({
  required String id,
  bool favorite = false,
  String groupId = 'root',
}) => BrowseEntryView(
  id: id,
  title: 'Title $id',
  username: 'user',
  groupId: groupId,
  groupName: 'Group',
  favorite: favorite,
  safeNote: false,
  recycled: false,
  titleSection: 'T',
  glyph: EntryGlyphKindView.key,
  toneSlot: 0,
  removeMenu: RemoveMenuKindView.moveToRecycle,
);

WorkspaceStartView _start({
  String session = 's1',
  WriteRestrictionView? writeRestriction,
}) => WorkspaceStartView(
  totpEntries: 0,
  session: session,
  groups: const GroupNodeView(
    id: 'root',
    name: 'Vault',
    children: [],
    entryCount: 1,
    removeMenu: RemoveMenuKindView.moveToRecycle,
  ),
  recycleGroups: const [],
  tags: const ['work'],
  scope: const BrowseScopeView(kind: ScopeKindView.all),
  writeRestriction: writeRestriction,
  totalEntries: 1,
  favoriteEntries: 0,
);

DraftView _draft({String id = 'd1', String? entryId}) => DraftView(
  draftId: id,
  revision: 'rev-1',
  entryId: entryId,
  groupId: 'root',
  glyph: EntryGlyphKindView.key,
  toneSlot: 0,
  fields: const [],
  orderedFields: const [],
  tags: const [],
  hasTotp: false,
  supportsTotp: true,
  attachments: const [],
  dirty: false,
  canUndo: false,
  canRedo: false,
  availableStandardFields: const [],
  removedFields: const [],
);

WorkspacePaneSnapshot _snapshot({
  WorkspaceStartView? start,
  BrowsePageView? results,
  BrowseEntryView? selected,
  OpenErrorView? error,
  BrowseScopeView scope = const BrowseScopeView(kind: ScopeKindView.all),
  BrowseOrderView order = BrowseOrderView.title,
  bool descending = false,
  bool showDetail = false,
  bool selectionFavorite = false,
  bool? railOverride,
  bool tagSheet = false,
  bool generatorOpen = false,
  Object? readerMedia,
  Object? structureRequest,
  SaveBlockKindView? saveBlock,
  bool undoBusy = false,
  StructureUndoDirectionView? undoDirection,
  required Object readerRefresh,
  String? savedEntryId,
  DraftView? draft,
  bool canAscend = false,
  bool inRecycle = false,
  bool reloading = false,
}) => WorkspacePaneSnapshot(
  totpSetupOpen: false,
  start: start,
  results: results,
  selected: selected,
  error: error,
  scope: scope,
  order: order,
  descending: descending,
  showDetail: showDetail,
  selectionFavorite: selectionFavorite,
  railOverride: railOverride,
  tagSheet: tagSheet,
  generatorOpen: generatorOpen,
  readerMedia: readerMedia,
  structureRequest: structureRequest,
  saveBlock: saveBlock,
  undoBusy: undoBusy,
  undoDirection: undoDirection,
  readerRefresh: readerRefresh,
  savedEntryId: savedEntryId,
  draft: draft,
  canAscend: canAscend,
  inRecycle: inRecycle,
  reloading: reloading,
);

({Map<String, int> counts, void Function() clear}) _attachCounters(
  WorkspaceControllerPanes panes,
) {
  final counts = <String, int>{
    'nav': 0,
    'list': 0,
    'stage': 0,
    'overlay': 0,
    'banner': 0,
    'singleStageActive': 0,
  };
  panes.navigationListenable.addListener(
    () => counts['nav'] = counts['nav']! + 1,
  );
  panes.listListenable.addListener(() => counts['list'] = counts['list']! + 1);
  panes.stageListenable.addListener(
    () => counts['stage'] = counts['stage']! + 1,
  );
  panes.overlayListenable.addListener(
    () => counts['overlay'] = counts['overlay']! + 1,
  );
  panes.bannerListenable.addListener(
    () => counts['banner'] = counts['banner']! + 1,
  );
  panes.singleStageActiveListenable.addListener(
    () => counts['singleStageActive'] = counts['singleStageActive']! + 1,
  );
  return (counts: counts, clear: () => counts.updateAll((_, _) => 0));
}

void _testNewlyCreatedSaveResolution() {
  const currentScope = BrowseScopeView(kind: ScopeKindView.all);
  const targetScope = BrowseScopeView(
    kind: ScopeKindView.group,
    value: 'group-work',
  );
  const saved = SaveEventView_Saved(
    entryId: 'entry-1',
    groupId: 'group-ignored-if-rust-picks-other',
    newlyCreated: true,
    groupChanged: false,
    targetScope: targetScope,
    clearSearch: true,
    rememberScope: true,
  );

  final resolution = resolvePostSave(saved: saved, currentScope: currentScope);
  expect(resolution.entryId, 'entry-1');
  expect(resolution.targetScope, targetScope);
  expect(resolution.clearSearch, isTrue);
  expect(resolution.clearHistory, isTrue);
  expect(resolution.rememberScope, isTrue);
  expect(resolution.newlyCreated, isTrue);
  expect(resolution.showDetail(hasSelectedEntry: true, single: true), isFalse);
  expect(resolution.showDetail(hasSelectedEntry: true, single: false), isTrue);
  expect(
    resolution.showDetail(hasSelectedEntry: false, single: false),
    isFalse,
  );
}

void _testKeptScopeSaveResolution() {
  const currentScope = BrowseScopeView(kind: ScopeKindView.tag, value: 'work');
  const saved = SaveEventView_Saved(
    entryId: 'entry-2',
    groupId: 'group-different',
    newlyCreated: false,
    groupChanged: true,
    targetScope: currentScope,
    clearSearch: false,
    rememberScope: false,
  );

  final resolution = resolvePostSave(saved: saved, currentScope: currentScope);
  expect(resolution.targetScope, currentScope);
  expect(resolution.clearSearch, isFalse);
  expect(resolution.clearHistory, isFalse);
  expect(resolution.rememberScope, isFalse);
  expect(resolution.showDetail(hasSelectedEntry: true, single: true), isTrue);
}

void _testNoRememberScopeRecompute() {
  const currentScope = BrowseScopeView(kind: ScopeKindView.all);
  const targetScope = BrowseScopeView(
    kind: ScopeKindView.group,
    value: 'group-2',
  );
  const saved = SaveEventView_Saved(
    entryId: 'entry-3',
    groupId: 'group-2',
    newlyCreated: false,
    groupChanged: false,
    targetScope: targetScope,
    clearSearch: false,
    rememberScope: false,
  );

  final resolution = resolvePostSave(saved: saved, currentScope: currentScope);
  expect(resolution.targetScope, targetScope);
  expect(resolution.clearHistory, isTrue);
  expect(resolution.clearSearch, isFalse);
  expect(resolution.rememberScope, isFalse);
}

void _testUnchangedAndEqualSnapshots() {
  final refresh = Object();
  final start = _start();
  final pageA = BrowsePageView(
    totpEntries: 0,
    groups: const [],
    entries: const [],
    total: 0,
    selectedMatches: false,
    inRecycle: false,
    totalEntries: 0,
    favoriteEntries: 0,
    showSections: false,
    removeMenu: RemoveMenuKindView.moveToRecycle,
  );
  final pageB = BrowsePageView(
    totpEntries: 0,
    groups: pageA.groups,
    entries: pageA.entries,
    total: 0,
    selectedMatches: false,
    inRecycle: false,
    totalEntries: 0,
    favoriteEntries: 0,
    showSections: false,
    removeMenu: RemoveMenuKindView.moveToRecycle,
  );
  final initial = _snapshot(
    start: start,
    results: pageA,
    readerRefresh: refresh,
  );
  final panes = WorkspaceControllerPanes(initial);
  addTearDown(panes.dispose);
  final spy = _attachCounters(panes);

  panes.sync(initial);
  expect(spy.counts.values.every((count) => count == 0), isTrue);

  panes.sync(_snapshot(start: start, results: pageB, readerRefresh: refresh));
  expect(spy.counts.values.every((count) => count == 0), isTrue);
}

void _testSelectEntryIsolation() {
  final refresh = Object();
  final start = _start();
  final e1 = _entry(id: 'e1');
  final e2 = _entry(id: 'e2', favorite: true);
  final panes = WorkspaceControllerPanes(
    _snapshot(start: start, readerRefresh: refresh),
  );
  addTearDown(panes.dispose);
  final spy = _attachCounters(panes);

  panes.sync(
    _snapshot(
      start: start,
      readerRefresh: refresh,
      selected: e1,
      showDetail: true,
    ),
  );
  expect(spy.counts['nav'], 0);
  expect(spy.counts['banner'], 0);
  expect(spy.counts['list'], 1);
  expect(spy.counts['stage'], 1);
  expect(spy.counts['overlay'], 1);
  expect(spy.counts['singleStageActive'], 1);

  spy.clear();
  panes.sync(
    _snapshot(
      start: start,
      readerRefresh: refresh,
      selected: e2,
      selectionFavorite: true,
      showDetail: true,
    ),
  );
  expect(spy.counts['nav'], 0);
  expect(spy.counts['banner'], 0);
  expect(spy.counts['overlay'], 0);
  expect(spy.counts['singleStageActive'], 0);
  expect(spy.counts['list'], 1);
  expect(spy.counts['stage'], 1);
}

void _testToggleRailIsolation() {
  final refresh = Object();
  final start = _start();
  final panes = WorkspaceControllerPanes(
    _snapshot(start: start, readerRefresh: refresh),
  );
  addTearDown(panes.dispose);
  final spy = _attachCounters(panes);

  panes.sync(
    _snapshot(start: start, readerRefresh: refresh, railOverride: true),
  );
  expect(spy.counts['nav'], 1);
  expect(spy.counts['list'], 1);
  expect(spy.counts['stage'], 0);
  expect(spy.counts['overlay'], 0);
  expect(spy.counts['banner'], 0);
  expect(spy.counts['singleStageActive'], 0);
}

void _testOpenPanelIsolation() {
  final refresh = Object();
  final start = _start();
  final panes = WorkspaceControllerPanes(
    _snapshot(start: start, readerRefresh: refresh),
  );
  addTearDown(panes.dispose);
  final spy = _attachCounters(panes);

  panes.sync(_snapshot(start: start, readerRefresh: refresh, tagSheet: true));
  expect(spy.counts['nav'], 0);
  expect(spy.counts['list'], 0);
  expect(spy.counts['banner'], 0);
  expect(spy.counts['singleStageActive'], 0);
  expect(spy.counts['overlay'], 1);
  expect(spy.counts['stage'], 1);

  spy.clear();
  panes.sync(
    _snapshot(
      start: start,
      readerRefresh: refresh,
      tagSheet: false,
      generatorOpen: true,
    ),
  );
  expect(spy.counts['nav'], 0);
  expect(spy.counts['list'], 0);
  expect(spy.counts['banner'], 0);
  expect(spy.counts['singleStageActive'], 0);
  expect(spy.counts['stage'], 0);
  expect(spy.counts['overlay'], 1);
}

void _testReloadAndDraftAndSaveBlock() {
  final refresh = Object();
  final start = _start();
  final panes = WorkspaceControllerPanes(
    _snapshot(start: start, readerRefresh: refresh),
  );
  addTearDown(panes.dispose);
  final spy = _attachCounters(panes);

  panes.sync(_snapshot(start: start, readerRefresh: refresh, reloading: true));
  expect(spy.counts['nav'], 0);
  expect(spy.counts['list'], 0);
  expect(spy.counts['stage'], 0);
  expect(spy.counts['overlay'], 0);
  expect(spy.counts['singleStageActive'], 0);
  expect(spy.counts['banner'], 1);

  spy.clear();
  panes.sync(_snapshot(start: start, readerRefresh: refresh, draft: _draft()));
  expect(spy.counts['nav'], 0);
  expect(spy.counts['list'], 1);
  expect(spy.counts['stage'], 1);
  expect(spy.counts['overlay'], 1);
  expect(spy.counts['banner'], 1);
  expect(spy.counts['singleStageActive'], 1);
}

void _testSaveBlockIsolation() {
  final refresh = Object();
  final start = _start();
  final panes = WorkspaceControllerPanes(
    _snapshot(start: start, readerRefresh: refresh),
  );
  addTearDown(panes.dispose);
  final spy = _attachCounters(panes);

  panes.sync(
    _snapshot(
      start: start,
      readerRefresh: refresh,
      saveBlock: SaveBlockKindView.externalModification,
    ),
  );
  expect(spy.counts['nav'], 0);
  expect(spy.counts['list'], 1);
  expect(spy.counts['overlay'], 0);
  expect(spy.counts['singleStageActive'], 0);
  expect(spy.counts['banner'], 1);
  expect(spy.counts['stage'], 1);
}

void _testSeedAndDispose() {
  final refresh = Object();
  final start = _start();
  final panes = WorkspaceControllerPanes(_snapshot(readerRefresh: refresh));
  final spy = _attachCounters(panes);

  final seeded = _snapshot(
    start: start,
    readerRefresh: refresh,
    railOverride: true,
  );
  panes.seed(seeded);
  expect(spy.counts.values.every((count) => count == 0), isTrue);

  panes.sync(seeded);
  expect(spy.counts.values.every((count) => count == 0), isTrue);

  panes.dispose();
  for (final listenable in [
    panes.navigationListenable,
    panes.listListenable,
    panes.stageListenable,
    panes.overlayListenable,
    panes.bannerListenable,
    panes.singleStageActiveListenable,
  ]) {
    expect(() => listenable.addListener(() {}), throwsStateError);
  }
  panes.sync(_snapshot(readerRefresh: refresh, reloading: true));
}

void main() {
  group('SaveEventView_Saved post-save resolution', () {
    test(
      'uses Rust targetScope, clearSearch, rememberScope, and newlyCreated directly',
      _testNewlyCreatedSaveResolution,
    );
    test(
      'preserves current scope and history when Rust keeps scope without recomputing',
      _testKeptScopeSaveResolution,
    );
    test(
      'does not recompute rememberScope from targetScope != currentScope',
      _testNoRememberScopeRecompute,
    );
  });

  test('search debounce duration token is 250ms', () {
    expect(KDurations.searchDebounce, const Duration(milliseconds: 250));
  });

  group('WorkspaceControllerPanes fingerprint isolation', () {
    test(
      'unchanged and value-equal snapshots emit zero notifications',
      _testUnchangedAndEqualSnapshots,
    );
    test(
      'selecting entry does not notify nav or banner; second selection keeps overlay/singleStage quiet',
      _testSelectEntryIsolation,
    );
    test('toggling rail notifies only nav and list', _testToggleRailIsolation);
    test(
      'opening panel notifies overlay and stage only',
      _testOpenPanelIsolation,
    );
    test(
      'reloading notifies only banner; draft opening excludes nav',
      _testReloadAndDraftAndSaveBlock,
    );
    test(
      'saveBlock changes notify list, banner, and stage only',
      _testSaveBlockIsolation,
    );
    test(
      'seed updates baseline quietly and dispose disposes all notifiers',
      _testSeedAndDispose,
    );
  });
}
