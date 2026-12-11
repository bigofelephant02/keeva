import '../host/effect_host.dart';
import '../src/rust/api/session_views.dart';
import '../src/rust/api/workspace.dart';
import '../src/rust/api/workspace_draft.dart';
import '../src/rust/api/workspace_save.dart';
import '../src/rust/api/workspace_structure.dart';
import 'access_feedback.dart';
import 'draft_save_feedback.dart';
import 'workspace_save_resolution.dart';

/// KDBX limits group nesting to 256 levels. The sidebar lists them all.
const int kWorkspaceNavigationDepth = 255;

const _unexpectedOperationErrorText = '操作失败，请稍后重试。';

/// Maps operation errors to user-facing feedback, preserving silent save-block
/// suppression when [suppressBlockedSave] is true.
String? workspaceOperationErrorText(
  Object error, {
  bool suppressBlockedSave = false,
}) => switch (error) {
  DraftSaveIssueView issue =>
    suppressBlockedSave && draftSaveIssueBlocksSave(issue: issue)
        ? null
        : draftSaveIssueText(issue),
  OpenErrorView openError => errorText(openError),
  _ => _unexpectedOperationErrorText,
};

/// Result of initializing the workspace session and optional draft recovery.
class WorkspaceStartOutcome {
  const WorkspaceStartOutcome({
    this.start,
    this.publishedSettings,
    this.draft,
    this.draftResumeFailed = false,
    this.error,
  });

  final WorkspaceStartView? start;
  final LibrarySettingsView? publishedSettings;
  final DraftView? draft;
  final bool draftResumeFailed;
  final OpenErrorView? error;
}

/// Result of querying a workspace browse page.
class WorkspaceBrowseOutcome {
  const WorkspaceBrowseOutcome({
    this.page,
    this.selectedEntry,
    this.clearSelection = false,
    this.error,
  });

  final BrowsePageView? page;
  final BrowseEntryView? selectedEntry;
  final bool clearSelection;
  final OpenErrorView? error;
}

/// Result of polling host save-block and library-settings projections.
class WorkspaceHostPollResult {
  const WorkspaceHostPollResult({
    this.saveBlock,
    this.saveBlockChanged = false,
    this.settings,
    this.settingsChanged = false,
    this.errorMessage,
  });

  final SaveBlockKindView? saveBlock;
  final bool saveBlockChanged;
  final LibrarySettingsView? settings;
  final bool settingsChanged;
  final String? errorMessage;
}

/// Loads initial workspace metadata, library settings, and any resumable draft.
WorkspaceStartOutcome loadWorkspaceStart() {
  try {
    final start = workspaceStart(navigationDepth: kWorkspaceNavigationDepth);
    final settings = workspaceLibrarySettings(session: start.session);
    DraftView? draft;
    var draftResumeFailed = false;
    if (start.writeRestriction == null) {
      try {
        draft = workspaceResumeDraft(session: start.session);
      } on DraftIssueView {
        draftResumeFailed = true;
      }
    }
    return WorkspaceStartOutcome(
      start: start,
      publishedSettings: settings,
      draft: draft,
      draftResumeFailed: draftResumeFailed,
    );
  } on OpenErrorView catch (error) {
    return WorkspaceStartOutcome(error: error);
  } on DraftSaveIssueView {
    return const WorkspaceStartOutcome(error: OpenErrorView.staleSession);
  }
}

/// Queries Rust browse projection and extracts any matching selected entry.
WorkspaceBrowseOutcome queryWorkspaceBrowse({
  required String session,
  required BrowseScopeView scope,
  required String query,
  required BrowseOrderView order,
  required bool descending,
  required String? selectedId,
}) {
  try {
    final result = workspaceBrowse(
      session: session,
      scope: scope,
      query: query,
      order: order,
      descending: descending,
      selectedId: selectedId,
    );
    final selected = result.selectedMatches
        ? result.entries.where((e) => e.id == selectedId).firstOrNull
        : null;
    return WorkspaceBrowseOutcome(
      page: result,
      selectedEntry: selected,
      clearSelection: !result.selectedMatches,
    );
  } on OpenErrorView catch (error) {
    return WorkspaceBrowseOutcome(
      clearSelection: error == OpenErrorView.staleSession,
      error: error,
    );
  }
}

/// Polls host-driven save-block status and library settings changes.
WorkspaceHostPollResult pollWorkspaceHostChanges({
  required WorkspaceStartView? start,
  required SaveBlockKindView? currentBlock,
  required LibrarySettingsView? publishedSettings,
}) {
  final block = saveBlockKind();
  final blockChanged = block != currentBlock;
  if (start == null) {
    return WorkspaceHostPollResult(
      saveBlock: block,
      saveBlockChanged: blockChanged,
    );
  }
  try {
    final settings = workspaceLibrarySettings(session: start.session);
    return WorkspaceHostPollResult(
      saveBlock: block,
      saveBlockChanged: blockChanged,
      settings: settings,
      settingsChanged: settings != publishedSettings,
    );
  } on DraftSaveIssueView catch (issue) {
    return WorkspaceHostPollResult(
      saveBlock: block,
      saveBlockChanged: blockChanged,
      errorMessage: issue == DraftSaveIssueView.expired
          ? null
          : draftSaveIssueText(issue),
    );
  }
}

/// Persists browse scope best-effort, suppressing stale/superseded errors.
Future<void> rememberWorkspaceScope({
  required String session,
  required BrowseScopeView scope,
  required bool Function() isActive,
  required void Function(String message) onError,
}) async {
  try {
    await workspaceRemember(session: session, scope: scope);
  } on OpenErrorView catch (error) {
    if (!isActive() || error == OpenErrorView.staleSession) return;
    onError('浏览位置未能保存');
  }
}

/// Toggles entry favorite state in Rust and validates the session on completion.
Future<bool> commitWorkspaceFavorite({
  required String session,
  required String entryId,
  required bool targetFavorite,
  required bool Function() isActive,
  required void Function(String message) onError,
}) async {
  try {
    await workspaceFavorite(
      session: session,
      id: entryId,
      favorite: targetFavorite,
    );
    return isActive();
  } on OpenErrorView catch (error) {
    if (isActive() && error != OpenErrorView.staleSession) {
      onError(errorText(error));
    }
    return false;
  }
}

/// Executes structure undo/redo through [EffectHost] and returns the saved action.
Future<StructureActionView?> commitWorkspaceStructureUndo({
  required EffectHost host,
  required String session,
  required BigInt reference,
  required StructureUndoDirectionView direction,
  required bool Function() isDisposed,
  required void Function(String message) onError,
}) async {
  try {
    final response = await host.runSave(
      workspaceUndoStructure(
        session: session,
        reference: reference,
        direction: direction,
      ),
    );
    if (isDisposed()) return null;
    final result = saveResult(response);
    if (result is! SaveEventView_StructureSaved) throw saveIssue(response);
    return result.action;
  } on Object catch (error) {
    if (!isDisposed()) {
      final message = workspaceOperationErrorText(
        error,
        suppressBlockedSave: true,
      );
      if (message != null) onError(message);
    }
    return null;
  }
}

/// Reloads the vault after an external-modification or uncertain save block.
Future<void> reloadWorkspaceAfterBlock({
  required EffectHost host,
  required String session,
  required bool Function() isDisposed,
  required void Function(String message) onError,
}) async {
  try {
    await host.run(workspaceReloadAfterSaveBlock(session: session));
  } on Object catch (error) {
    if (!isDisposed()) {
      onError(workspaceOperationErrorText(error)!);
    }
  }
}

/// Saves [draft] via [EffectHost] and returns Rust's post-save resolution.
Future<PostSaveResolution?> commitWorkspaceDraftSave({
  required EffectHost host,
  required String session,
  required DraftView draft,
  required BrowseScopeView currentScope,
  required bool Function() isSameSession,
}) async {
  final result = await host.runSave(
    workspaceSaveDraft(session: session, revision: draft.revision),
  );
  if (!isSameSession()) return null;
  final saved = saveResult(result);
  if (saved is! SaveEventView_Saved) throw saveIssue(result);
  return resolvePostSave(saved: saved, currentScope: currentScope);
}
