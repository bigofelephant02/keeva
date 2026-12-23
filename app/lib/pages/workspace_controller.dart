import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../host/effect_host.dart';
import '../src/rust/api/session_views.dart';
import '../src/rust/api/workspace.dart';
import '../src/rust/api/workspace_draft.dart';
import '../src/rust/api/workspace_save.dart';
import '../src/rust/api/workspace_structure.dart';
import 'workspace_controller_browse.dart';
import 'workspace_controller_mutations.dart';
import 'workspace_controller_panes.dart';
import 'workspace_controller_state.dart';
import 'workspace_models.dart';
import 'workspace_reader_media.dart';
import 'workspace_structure.dart';
import 'workspace_text_layout.dart';

class WorkspaceController extends ChangeNotifier {
  WorkspaceController({
    required this.host,
    this.onToast,
    this.onActionToast,
    this.onEditMenuChanged,
    this.onCloseDrawer,
    this.onOpenDrawer,
    this.onHistorySettingsChanged,
    this.onConfirmLeaveDraft,
    this.isDraftDirty,
  }) {
    _store = WorkspaceControllerStore(
      host: host,
      onNotify: notifyListeners,
      onToast: onToast,
      onActionToast: onActionToast,
      onEditMenuChanged: onEditMenuChanged,
      onCloseDrawer: onCloseDrawer,
      onOpenDrawer: onOpenDrawer,
      onHistorySettingsChanged: onHistorySettingsChanged,
      onConfirmLeaveDraft: onConfirmLeaveDraft,
      isDraftDirty: isDraftDirty,
    );
    _browse = WorkspaceBrowseCoordinator(
      _store,
      leaveDraft: () => _mutations.leaveDraft(),
    );
    _mutations = WorkspaceMutationCoordinator(_store, _browse);
    _panes = WorkspaceControllerPanes(_paneSnapshot());
  }

  final EffectHost host;
  final void Function(String message, {bool isError})? onToast;
  final void Function(
    String message, {
    bool isError,
    String? actionLabel,
    VoidCallback? onAction,
  })?
  onActionToast;
  final VoidCallback? onEditMenuChanged;
  final VoidCallback? onCloseDrawer;
  final VoidCallback? onOpenDrawer;
  final VoidCallback? onHistorySettingsChanged;
  final Future<bool> Function()? onConfirmLeaveDraft;
  final bool Function()? isDraftDirty;

  late final WorkspaceControllerStore _store;
  late final WorkspaceBrowseCoordinator _browse;
  late final WorkspaceMutationCoordinator _mutations;
  late final WorkspaceControllerPanes _panes;
  bool _initialized = false;

  TextEditingController get searchController => _store.searchController;
  FocusNode get searchFocus => _store.searchFocus;
  FocusNode get drawerFocus => _store.drawerFocus;
  FocusNode get generatorFocus => _store.generatorFocus;
  FocusNode get newEntryFocus => _store.newEntryFocus;
  FocusNode get editEntryFocus => _store.editEntryFocus;
  ScrollController get listScrollController => _store.listScrollController;
  GlobalKey get savedEntryKey => _store.savedEntryKey;
  WorkspaceTextLayoutCache get textLayoutCache => _store.textLayoutCache;

  WorkspaceStartView? get start => _store.start;
  BrowsePageView? get results => _store.results;
  BrowseEntryView? get selected => _store.selected;
  OpenErrorView? get error => _store.error;
  BrowseScopeView get scope => _store.scope;
  BrowseOrderView get order => _store.order;
  bool get descending => _store.descending;
  bool get showDetail => _store.showDetail;
  bool get selectionFavorite => _store.selectionFavorite;
  bool get tagSheet => _mutations.panels.tagSheet;
  bool get generatorOpen => _mutations.panels.generatorOpen;
  bool get totpSetupOpen => _mutations.panels.totpSetupOpen;
  ReaderMediaRequest? get readerMedia => _mutations.panels.readerMedia;
  StructureRequest? get structureRequest => _mutations.panels.structureRequest;
  SaveBlockKindView? get saveBlock => _store.saveBlock;
  bool get undoBusy => _store.undoBusy;
  bool get reloading => _store.reloading;
  StructureUndoDirectionView? get undoDirection => _store.undoDirection;
  Object get readerRefresh => _store.readerRefresh;
  String? get savedEntryId => _store.savedEntryId;
  DraftView? get draft => _store.draft;
  bool get autofocusDraftTitle => _store.autofocusDraftTitle;

  Listenable get navigationListenable => _panes.navigationListenable;
  Listenable get listListenable => _panes.listListenable;
  Listenable get stageListenable => _panes.stageListenable;
  Listenable get overlayListenable => _panes.overlayListenable;
  Listenable get bannerListenable => _panes.bannerListenable;
  Listenable get singleStageActiveListenable =>
      _panes.singleStageActiveListenable;

  String? get activeSession => _store.activeSession;
  String? get activeGroupId => _store.activeGroupId;
  List<String> get tags => _store.tags;
  bool get canWrite => _store.canWrite;
  bool get inRecycle => _store.inRecycle;
  bool get canAscend => _browse.canAscend;
  bool get hasPanel => _mutations.panels.hasPanel;
  bool isRailForWidth(double width) => _store.isRailForWidth(width);

  bool isMenuModal({required bool hasEditorModalPrompt}) =>
      _mutations.isMenuModal(hasEditorModalPrompt: hasEditorModalPrompt);

  WorkspacePaneSnapshot _paneSnapshot() => _store.toPaneSnapshot(
    tagSheet: tagSheet,
    generatorOpen: generatorOpen,
    totpSetupOpen: totpSetupOpen,
    readerMedia: readerMedia,
    structureRequest: structureRequest,
    undoState: currentUndoState(),
    canAscend: canAscend,
  );

  @override
  void notifyListeners() {
    if (_store.disposed) return;
    _panes.sync(_paneSnapshot());
    super.notifyListeners();
  }

  void initialize() {
    if (_initialized || _store.disposed) return;
    _initialized = true;
    _mutations.publishedSettings = _browse.initialize();
    _store.saveBlock = saveBlockKind();
    _panes.seed(_paneSnapshot());
    _mutations.attachHostListeners();
  }

  void read({String? focusedEntry}) => _browse.read(focusedEntry: focusedEntry);

  void retry() => _browse.retry(
    onPublishedSettings: (settings) => _mutations.publishedSettings = settings,
  );

  void scrollTo(double offset) => _browse.scrollTo(offset);

  Future<bool> leaveDraft() => _mutations.leaveDraft();

  Future<void> navigate(
    BrowseScopeView scope, {
    bool drill = false,
    WorkspaceListLocation? restoring,
  }) => _browse.navigate(scope, drill: drill, restoring: restoring);

  void back({required bool isDrawerOpen}) =>
      _browse.back(isDrawerOpen: isDrawerOpen);

  void ascend() => _browse.ascend();

  void queryChanged(String query) => _browse.queryChanged(query);

  Future<void> clearQuery() => _browse.clearQuery();

  Future<void> select(BrowseEntryView entry) => _browse.select(entry);

  Future<void> favorite(BrowseEntryView entry) => _browse.favorite(entry);

  Future<void> openTagSheet() => _mutations.openTagSheet();

  void vaultInfoVisibilityChanged(VoidCallback dismiss, bool visible) =>
      _mutations.vaultInfoVisibilityChanged(dismiss, visible);

  void dismissVaultInfo() => _mutations.panels.dismissVaultInfo();

  void closeTagSheet({required bool compact}) =>
      _mutations.closeTagSheet(compact: compact);

  void pickTag(BrowseScopeView scope) => _mutations.pickTag(scope);

  Future<void> openGenerator() => _mutations.openGenerator();

  void closeGenerator({required bool compact}) =>
      _mutations.closeGenerator(compact: compact);

  void openDraftGenerator(FocusNode origin) =>
      _mutations.openDraftGenerator(origin);

  void openReaderMedia(ReaderMediaRequest request) =>
      _mutations.openReaderMedia(request);

  void closeReaderMedia() => _mutations.closeReaderMedia();

  Future<void> beginDraft({String? entryId}) =>
      _mutations.beginDraft(entryId: entryId);

  Future<void> beginTotpAdd() => _mutations.beginTotpAdd();

  void closeTotpSetup({bool restoreFocus = true}) =>
      _mutations.closeTotpSetup(restoreFocus: restoreFocus);

  void openDraftFromTotp(DraftView draft) =>
      _mutations.openDraftFromTotp(draft);

  Future<List<EventView>> copyTotp(String entryId) =>
      _mutations.copyTotp(entryId);

  void closeDraft(DraftView draft, {bool restoreFocus = true}) =>
      _mutations.closeDraft(draft, restoreFocus: restoreFocus);

  void recycleSelectedEntry() {
    if (_store.selected?.id case final id?) {
      unawaited(
        openStructure(
          StructureRequest.entry(StructureIntentKindView.remove, id),
        ),
      );
    }
  }

  Future<void> openStructure(StructureRequest request) =>
      _mutations.openStructure(request);

  void closeStructure() => _mutations.closeStructure();

  void structureSaved(StructureActionView action, String? restoredTo) =>
      _mutations.structureSaved(action, restoredTo);

  StructureUndoStateView? currentUndoState() => _mutations.currentUndoState();

  StructureUndoStateView? activeStructureHistory() =>
      _mutations.activeStructureHistory();

  bool runStructureHistory({required bool redo}) =>
      _mutations.runStructureHistory(redo: redo);

  Future<void> submitUndo(
    BigInt reference,
    StructureUndoDirectionView direction,
  ) => _mutations.submitUndo(reference, direction);

  Future<void> reloadLatest() => _mutations.reloadLatest();

  void refreshSnapshot() => _browse.refreshSnapshot();

  Future<void> saveDraft(DraftView draft, {required bool single}) =>
      _mutations.saveDraft(draft, single: single);

  void toggleRail(bool rail) => _browse.toggleRail(rail);

  void toggleSidebar({required double width, required bool isDrawerOpen}) =>
      _browse.toggleSidebar(width: width, isDrawerOpen: isDrawerOpen);

  Future<void> sort(BrowseOrderView order) => _browse.sort(order);

  Future<void> find() =>
      _browse.find(hasPanel: hasPanel, undoBusy: _store.undoBusy);

  @override
  void dispose() {
    _store.disposed = true;
    _mutations.dispose();
    _browse.dispose();
    _panes.dispose();
    _store.dispose();
    super.dispose();
  }
}
