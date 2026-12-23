import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../src/rust/api/session_views.dart';
import '../src/rust/api/totp.dart';
import '../src/rust/api/vault.dart';
import '../src/rust/api/workspace.dart';
import '../src/rust/api/workspace_draft.dart';
import '../src/rust/api/workspace_save.dart';
import '../src/rust/api/workspace_structure.dart';
import 'draft_save_feedback.dart';
import 'workspace_controller_browse.dart';
import 'workspace_controller_operations.dart';
import 'workspace_controller_panels.dart';
import 'workspace_controller_state.dart';
import 'workspace_reader_media.dart';
import 'workspace_structure.dart';

class WorkspaceMutationCoordinator {
  WorkspaceMutationCoordinator(this._store, this._browse);

  final WorkspaceControllerStore _store;
  final WorkspaceBrowseCoordinator _browse;
  final WorkspacePanelCoordinator panels = WorkspacePanelCoordinator();

  StreamSubscription<void>? _saveBlockUpdates;
  StreamSubscription<EventView>? _webTotpSavedUpdates;
  LibrarySettingsView? publishedSettings;
  bool _confirmingLeave = false;

  bool isMenuModal({required bool hasEditorModalPrompt}) =>
      panels.hasPanel ||
      _store.undoBusy ||
      _confirmingLeave ||
      panels.hasVaultInfo ||
      hasEditorModalPrompt;

  void attachHostListeners() {
    _store.searchFocus.addListener(_onSearchFocusChanged);
    _webTotpSavedUpdates = _store.host.events.listen(_onHostEvent);
    _saveBlockUpdates = _store.host.changes.listen(_onHostChanged);
  }

  void _onHostChanged(void _) {
    if (_store.disposed) return;
    final poll = pollWorkspaceHostChanges(
      start: _store.start,
      currentBlock: _store.saveBlock,
      publishedSettings: publishedSettings,
    );
    if (poll.saveBlockChanged) {
      _store.saveBlock = poll.saveBlock;
      _store.onNotify();
    }
    if (poll.settingsChanged) {
      publishedSettings = poll.settings;
      _browse.refreshSnapshot();
      _store.onHistorySettingsChanged?.call();
    } else if (poll.errorMessage case final message?) {
      _store.onToast?.call(message, isError: true);
    }
  }

  void _onHostEvent(EventView event) {
    if (_store.disposed || _store.start == null) return;
    if (event is EventView_Save &&
        (event.event is SaveEventView_WebTotpSaved ||
            event.event is SaveEventView_PasskeyCreated)) {
      _browse.refreshSnapshot();
    }
  }

  void _onSearchFocusChanged() {
    if (!_store.searchFocus.hasFocus ||
        _store.draft == null ||
        _confirmingLeave) {
      return;
    }
    if (_store.isDraftDirty?.call() == true) _store.searchFocus.unfocus();
    unawaited(() async {
      if (await leaveDraft() && !_store.disposed) {
        _store.searchFocus.requestFocus();
      }
    }());
  }

  Future<bool> leaveDraft() async {
    if (_store.draft == null) return true;
    if (_confirmingLeave) return false;
    _confirmingLeave = true;
    _store.onEditMenuChanged?.call();
    try {
      final left =
          await (_store.onConfirmLeaveDraft?.call() ?? Future.value(false));
      return left && !_store.disposed && _store.draft == null;
    } finally {
      _confirmingLeave = false;
      if (!_store.disposed) _store.onEditMenuChanged?.call();
    }
  }

  Future<void> openTagSheet() async {
    if (_store.draft != null && (!await leaveDraft() || _store.disposed)) {
      return;
    }
    _store.onCloseDrawer?.call();
    panels.openTagSheet();
    _store.onNotify();
  }

  void vaultInfoVisibilityChanged(VoidCallback dismiss, bool visible) {
    if (panels.updateVaultInfoVisibility(dismiss, visible)) {
      _store.onEditMenuChanged?.call();
    }
  }

  void closeTagSheet({required bool compact}) {
    panels.closeTagSheet();
    _store.onNotify();
    if (compact) _store.onOpenDrawer?.call();
  }

  void pickTag(BrowseScopeView scope) {
    panels.closeTagSheet();
    _store.onNotify();
    unawaited(_browse.navigate(scope));
  }

  Future<void> openGenerator() async {
    if (_store.draft != null && (!await leaveDraft() || _store.disposed)) {
      return;
    }
    _store.onCloseDrawer?.call();
    _store.searchFocus.unfocus();
    panels.openGenerator();
    _store.onNotify();
  }

  void closeGenerator({required bool compact}) {
    final target = panels.closeGenerator(
      compact: compact,
      drawerFocus: _store.drawerFocus,
      generatorFocus: _store.generatorFocus,
    );
    _store.onNotify();
    restoreWorkspaceFocus(
      target,
      isDisposed: () => _store.disposed,
      requireContext: false,
    );
  }

  void openDraftGenerator(FocusNode origin) {
    panels.openDraftGenerator(origin);
    _store.onNotify();
  }

  void openReaderMedia(ReaderMediaRequest request) {
    _store.searchFocus.unfocus();
    panels.openReaderMedia(request);
    _store.onNotify();
  }

  void closeReaderMedia() {
    final origin = panels.closeReaderMedia();
    _store.onNotify();
    restoreWorkspaceFocus(origin, isDisposed: () => _store.disposed);
  }

  Future<void> beginDraft({String? entryId}) async {
    final start = _store.start;
    if (start == null || !_store.canWrite || _store.inRecycle) return;
    if (_store.draft case final existing?) {
      if (existing.entryId == entryId) return;
      if (!await leaveDraft() || _store.disposed) return;
    }
    _browse.cancelSearchDebounce();
    _store.searchFocus.unfocus();
    try {
      _store.autofocusDraftTitle = false;
      _store.draft = workspaceBeginDraft(
        session: start.session,
        entryId: entryId,
        groupId:
            entryId == null &&
                _store.scope.kind == ScopeKindView.group &&
                _store.searchController.text.trim().isEmpty
            ? _store.scope.value
            : null,
      );
      _store.onNotify();
    } on DraftIssueView catch (error) {
      _store.onToast?.call(draftIssueText(error.kind), isError: true);
    }
  }

  Future<void> beginTotpAdd() async {
    final start = _store.start;
    if (start == null ||
        !_store.canWrite ||
        _store.inRecycle ||
        panels.hasPanel) {
      return;
    }
    if (_store.draft != null && (!await leaveDraft() || _store.disposed)) {
      return;
    }
    _browse.cancelSearchDebounce();
    _store.searchFocus.unfocus();
    _store.onCloseDrawer?.call();
    panels.openTotpSetup();
    _store.onNotify();
  }

  void closeTotpSetup({bool restoreFocus = true}) {
    panels.closeTotpSetup();
    _store.onNotify();
    if (restoreFocus) {
      restoreWorkspaceFocus(
        _store.newEntryFocus,
        isDisposed: () => _store.disposed,
      );
    }
  }

  void openDraftFromTotp(DraftView draft) {
    panels.closeTotpSetup();
    final titleEmpty = draft.fields
        .where((field) => field.role == FieldRoleView.title)
        .every((field) => field.value.trim().isEmpty);
    _store.draft = draft;
    _store.autofocusDraftTitle = titleEmpty;
    _store.onNotify();
  }

  Future<List<EventView>> copyTotp(String entryId) async {
    final session = _store.activeSession;
    if (session == null) return const [];
    return _store.host.run(workspaceCopyTotp(session: session, id: entryId));
  }

  void closeDraft(DraftView draft, {bool restoreFocus = true}) {
    _store.draft = null;
    _store.autofocusDraftTitle = false;
    _store.onNotify();
    if (!restoreFocus) return;
    final origin = draft.entryId == null
        ? _store.newEntryFocus
        : _store.editEntryFocus;
    restoreWorkspaceFocus(origin, isDisposed: () => _store.disposed);
  }

  Future<void> openStructure(StructureRequest request) async {
    if (!_store.canWrite || panels.hasPanel) return;
    if (_store.draft != null && (!await leaveDraft() || _store.disposed)) {
      return;
    }
    _browse.cancelSearchDebounce();
    _store.searchFocus.unfocus();
    _store.onCloseDrawer?.call();
    panels.openStructure(request);
    _store.onNotify();
  }

  void closeStructure() {
    final origin = panels.closeStructure();
    _store.onNotify();
    restoreWorkspaceFocus(origin, isDisposed: () => _store.disposed);
  }

  void structureSaved(StructureActionView action, String? restoredTo) {
    closeStructure();
    _browse.refreshSnapshot();
    final undoable = switch (action) {
      StructureActionView.createGroup ||
      StructureActionView.renameGroup ||
      StructureActionView.move ||
      StructureActionView.trash ||
      StructureActionView.restore => true,
      StructureActionView.deletePermanently ||
      StructureActionView.emptyRecycle ||
      StructureActionView.undo ||
      StructureActionView.redo => false,
    };
    final undo = undoable ? currentUndoState() : null;
    final message = restoredTo == null
        ? structureSuccessText(action)
        : '已恢复到「$restoredTo」';
    _store.onActionToast?.call(
      message,
      isError: false,
      actionLabel: undo != null && undo.canUndo ? '撤销' : null,
      onAction: undo != null && undo.canUndo
          ? () => unawaited(
              submitUndo(undo.reference, StructureUndoDirectionView.undo),
            )
          : null,
    );
  }

  StructureUndoStateView? currentUndoState() {
    if (!_store.canWrite) return null;
    try {
      return workspaceStructureUndoState(session: _store.start!.session);
    } on DraftSaveIssueView {
      return null;
    }
  }

  StructureUndoStateView? activeStructureHistory() =>
      _store.draft == null && !panels.hasPanel && !_store.undoBusy
      ? currentUndoState()
      : null;

  bool runStructureHistory({required bool redo}) {
    final state = activeStructureHistory();
    if (state == null || !(redo ? state.canRedo : state.canUndo)) return false;
    unawaited(
      submitUndo(
        state.reference,
        redo
            ? StructureUndoDirectionView.redo
            : StructureUndoDirectionView.undo,
      ),
    );
    return true;
  }

  Future<void> submitUndo(
    BigInt reference,
    StructureUndoDirectionView direction,
  ) async {
    if (_store.disposed ||
        !_store.canWrite ||
        panels.hasPanel ||
        _store.undoBusy) {
      return;
    }
    if (_store.draft != null && (!await leaveDraft() || _store.disposed)) {
      return;
    }
    _store.undoBusy = true;
    _store.undoDirection = direction;
    _store.onNotify();
    _store.onEditMenuChanged?.call();
    try {
      final action = await commitWorkspaceStructureUndo(
        host: _store.host,
        session: _store.start!.session,
        reference: reference,
        direction: direction,
        isDisposed: () => _store.disposed,
        onError: (msg) => _store.onToast?.call(msg, isError: true),
      );
      if (action != null) {
        _browse.refreshSnapshot();
        _store.onToast?.call(structureSuccessText(action), isError: false);
      }
    } finally {
      _store.undoBusy = false;
      _store.undoDirection = null;
      if (!_store.disposed) {
        _store.onNotify();
        _store.onEditMenuChanged?.call();
      }
    }
  }

  Future<void> reloadLatest() async {
    final start = _store.start;
    if (start == null || _store.reloading) return;
    _store.reloading = true;
    _store.onNotify();
    try {
      await reloadWorkspaceAfterBlock(
        host: _store.host,
        session: start.session,
        isDisposed: () => _store.disposed,
        onError: (msg) => _store.onToast?.call(msg, isError: true),
      );
    } finally {
      _store.reloading = false;
      if (!_store.disposed) _store.onNotify();
    }
  }

  Future<void> saveDraft(DraftView draft, {required bool single}) async {
    final start = _store.start!;
    final resolution = await commitWorkspaceDraftSave(
      host: _store.host,
      session: start.session,
      draft: draft,
      currentScope: _store.scope,
      isSameSession: () =>
          !_store.disposed && _store.start?.session == start.session,
    );
    if (resolution == null) return;
    _store.draft = null;
    _store.readerRefresh = Object();
    _store.savedEntryId = resolution.entryId;
    if (resolution.clearSearch) _store.searchController.clear();
    if (resolution.clearHistory) {
      _browse.clearHistory();
      _browse.resetScrollOffset();
    }
    _store.scope = resolution.targetScope;
    if (_browse.refreshStartAfterSave()) {
      _browse.read(focusedEntry: resolution.entryId);
    }
    _store.showDetail = resolution.showDetail(
      hasSelectedEntry: _store.selected != null,
      single: single,
    );
    _store.onNotify();
    _browse.revealSavedEntry(resolution.entryId);
    if (resolution.rememberScope) {
      unawaited(_browse.rememberScope(start.session, resolution.targetScope));
    }
  }

  void dispose() {
    _store.searchFocus.removeListener(_onSearchFocusChanged);
    _saveBlockUpdates?.cancel();
    _webTotpSavedUpdates?.cancel();
  }
}
