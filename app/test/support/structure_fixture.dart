import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/src/rust/api/session_views.dart';
import 'package:keeva/src/rust/api/ui.dart';
import 'package:keeva/src/rust/api/workspace_media.dart';
import 'package:keeva/src/rust/api/workspace_save.dart';
import 'package:keeva/src/rust/api/workspace_structure.dart';

import 'draft_fixture.dart';
import 'workspace_fixture.dart';

class WorkspaceStructureFixture extends WorkspaceDraftFixture {
  final previews = <StructureIntentView>[];
  final destinationRequests = <String?>[];
  final cancelled = <BigInt>[];
  final committed = <({BigInt reference, StructureDecisionView decision})>[];
  final deleted = <(String, String, bool)>[];
  final undoRequests = <(BigInt, StructureUndoDirectionView)>[];
  final settingsEdits = <LibrarySettingsEditView>[];
  final settingsCommits = <(BigInt, bool)>[];
  final settingsCancelled = <BigInt>[];
  DraftSaveIssueView? nextSettingsIssue;
  BigInt? pendingSettingsReadback;
  BigInt? pendingCredentialsReadback;
  StructureDestinationChoiceView? restoreDestination;
  bool undoAvailable = false;
  Completer<void>? commitGate;
  Completer<void>? undoGate;
  Completer<void>? librarySettingsSaveGate;

  void resetStructure() {
    commitGate = null;
    undoGate = null;
    librarySettingsSaveGate = null;
    resetDraft();
    previews.clear();
    destinationRequests.clear();
    cancelled.clear();
    committed.clear();
    deleted.clear();
    undoRequests.clear();
    undoAvailable = false;
    settingsEdits.clear();
    pendingSettingsReadback = null;
    pendingCredentialsReadback = null;
    settingsCommits.clear();
    settingsCancelled.clear();
    nextSettingsIssue = null;
    restoreDestination = null;
  }

  @override
  LibrarySettingsView crateApiWorkspaceSaveWorkspaceLibrarySettings({
    required String session,
  }) => LibrarySettingsView(
    name: '个人密码库',
    historyEnabled: true,
    historyMaxItems: 10,
    recycleEnabled: true,
    pendingSettingsReadback: pendingSettingsReadback,
    pendingCredentialsReadback: pendingCredentialsReadback,
  );

  @override
  LibrarySettingsPreviewView
  crateApiWorkspaceSaveWorkspacePreviewLibrarySettings({
    required String session,
    required LibrarySettingsEditView edit,
  }) {
    settingsEdits.add(edit);
    final pruning = edit.historyMaxItems == 1;
    return LibrarySettingsPreviewView(
      reference: BigInt.from(85),
      affectedEntries: BigInt.from(pruning ? 2 : 0),
      removedVersions: BigInt.from(pruning ? 3 : 0),
    );
  }

  @override
  void crateApiWorkspaceSaveWorkspaceCancelLibrarySettings({
    required String session,
    required BigInt reference,
  }) => settingsCancelled.add(reference);

  @override
  Future<CommandResultView> crateApiWorkspaceSaveWorkspaceSaveLibrarySettings({
    required String session,
    required BigInt reference,
    required bool confirmed,
  }) async {
    settingsCommits.add((reference, confirmed));
    await librarySettingsSaveGate?.future;
    final issue = nextSettingsIssue;
    pendingSettingsReadback = issue == DraftSaveIssueView.readbackUnavailable
        ? reference
        : null;
    nextSettingsIssue = null;
    return CommandResultView(
      stateSeq: BigInt.zero,
      changed: false,
      events: [
        EventView.save(
          event: issue == null
              ? SaveEventView.librarySettingsSaved(reference: reference)
              : SaveEventView.failed(issue: issue),
        ),
      ],
    );
  }

  @override
  StructurePreviewView crateApiWorkspaceStructureWorkspacePreviewStructure({
    required String session,
    required StructureIntentView intent,
  }) {
    previews.add(intent);
    final action = switch (intent.kind) {
      StructureIntentKindView.createGroup => StructureActionView.createGroup,
      StructureIntentKindView.remove => StructureActionView.trash,
      StructureIntentKindView.restore => StructureActionView.restore,
      _ => StructureActionView.move,
    };
    final fixed = action == StructureActionView.restore
        ? restoreDestination
        : null;
    return StructurePreviewView(
      reference: BigInt.from(27),
      action: action,
      needsConfirmation: false,
      destination: switch (action) {
        StructureActionView.createGroup ||
        StructureActionView.trash => StructureDestinationKindView.none,
        StructureActionView.restore when fixed != null =>
          StructureDestinationKindView.fixed,
        _ => StructureDestinationKindView.choose,
      },
      fixedDestination: fixed,
      name: 'Atlas 工作空间',
    );
  }

  @override
  StructureDestinationPageView
  crateApiWorkspaceStructureWorkspaceStructureDestinations({
    required String session,
    required BigInt reference,
    String? parent,
  }) {
    expect(reference, BigInt.from(27));
    destinationRequests.add(parent);
    final moving = previews.last.kind == StructureIntentKindView.move;
    if (parent == 'work' || (parent == null && moving)) {
      return StructureDestinationPageView(
        parent: 'root',
        current: StructureDestinationChoiceView(
          id: 'work',
          name: '工作',
          isRoot: false,
          canSelect: !moving,
          hasChildren: true,
        ),
        children: const [
          StructureDestinationChoiceView(
            id: 'ops',
            name: '运维',
            isRoot: false,
            canSelect: true,
            hasChildren: false,
          ),
        ],
      );
    }
    if (parent == 'ops') {
      return const StructureDestinationPageView(
        parent: 'work',
        current: StructureDestinationChoiceView(
          id: 'ops',
          name: '运维',
          isRoot: false,
          canSelect: true,
          hasChildren: false,
        ),
        children: [],
      );
    }
    return const StructureDestinationPageView(
      current: StructureDestinationChoiceView(
        id: 'root',
        name: '合成库',
        isRoot: true,
        canSelect: true,
        hasChildren: true,
      ),
      children: [
        StructureDestinationChoiceView(
          id: 'work',
          name: '工作',
          isRoot: false,
          canSelect: true,
          hasChildren: false,
        ),
      ],
    );
  }

  @override
  void crateApiWorkspaceStructureWorkspaceCancelStructurePreview({
    required String session,
    required BigInt reference,
  }) => cancelled.add(reference);

  @override
  Future<CommandResultView> crateApiWorkspaceSaveWorkspaceCommitStructure({
    required String session,
    required BigInt reference,
    required StructureDecisionView decision,
  }) async {
    committed.add((reference: reference, decision: decision));
    await commitGate?.future;
    undoAvailable = previews.last.kind == StructureIntentKindView.remove;
    if (undoAvailable) _simulateTrash();
    return CommandResultView(
      stateSeq: BigInt.zero,
      changed: false,
      events: [
        EventView.save(
          event: SaveEventView.structureSaved(
            reference: reference,
            action: switch (previews.last.kind) {
              StructureIntentKindView.createGroup =>
                StructureActionView.createGroup,
              StructureIntentKindView.remove => StructureActionView.trash,
              StructureIntentKindView.restore => StructureActionView.restore,
              _ => StructureActionView.move,
            },
            entryId: 'synthetic',
            groupId: decision.destination,
          ),
        ),
      ],
    );
  }

  @override
  StructureUndoStateView crateApiWorkspaceStructureWorkspaceStructureUndoState({
    required String session,
  }) => StructureUndoStateView(
    reference: BigInt.from(84),
    canUndo: undoAvailable,
    canRedo: undoRequests.isNotEmpty && !undoAvailable,
  );

  @override
  Future<CommandResultView> crateApiWorkspaceSaveWorkspaceUndoStructure({
    required String session,
    required BigInt reference,
    required StructureUndoDirectionView direction,
  }) async {
    undoRequests.add((reference, direction));
    await undoGate?.future;
    undoAvailable = direction == StructureUndoDirectionView.redo;
    if (undoAvailable) {
      _simulateTrash();
    } else {
      browseReply = null;
    }
    return CommandResultView(
      stateSeq: BigInt.zero,
      changed: false,
      events: [
        EventView.save(
          event: SaveEventView.structureSaved(
            reference: reference,
            action: undoAvailable
                ? StructureActionView.redo
                : StructureActionView.undo,
          ),
        ),
      ],
    );
  }

  void _simulateTrash() {
    final entries = workspaceRows
        .where((entry) => entry.id != 'synthetic')
        .toList();
    browseReply = (call) => workspacePage(
      entries: entries,
      selectedMatches: entries.any((entry) => entry.id == call.selectedId),
    );
  }

  @override
  List<WorkspaceHistoryVersionView> crateApiWorkspaceMediaWorkspaceHistory({
    required String session,
    required String entryId,
  }) => super
      .crateApiWorkspaceMediaWorkspaceHistory(
        session: session,
        entryId: entryId,
      )
      .where((version) => !deleted.any((item) => item.$2 == version.id))
      .toList();

  @override
  Future<CommandResultView> crateApiWorkspaceSaveWorkspaceDeleteHistory({
    required String session,
    required String entryId,
    required String versionId,
    required bool confirmed,
  }) async {
    deleted.add((entryId, versionId, confirmed));
    return CommandResultView(
      stateSeq: BigInt.zero,
      changed: false,
      events: [
        EventView.save(
          event: SaveEventView.historyDeleted(
            entryId: entryId,
            versionId: versionId,
          ),
        ),
      ],
    );
  }
}
