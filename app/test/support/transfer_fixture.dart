import 'dart:async';

import 'package:keeva/src/rust/api/session_views.dart';
import 'package:keeva/src/rust/api/ui.dart';
import 'package:keeva/src/rust/api/workspace_save.dart';
import 'package:keeva/src/rust/api/workspace_transfer.dart';

import 'access_fixture.dart';
import 'structure_fixture.dart';

class TransferFixture extends WorkspaceStructureFixture {
  ImportPhaseView importPhase = const ImportPhaseView.idle();
  ExportPhaseView exportPhase = ExportPhaseView.idle;
  bool? canImportOverride;
  bool? canExportOverride;
  bool? exportBusyOverride;

  final statusCalls = <String>[];
  final pickFileCalls = <String>[];
  final pickKeyFileCalls = <String>[];
  final clearKeyFileCalls = <String>[];
  final unlockKdbxCalls = <({String session, bool hasPassword})>[];
  final cancelCalls = <String>[];
  final commitCalls = <String>[];
  final exportCalls =
      <
        ({
          String session,
          ExportFormatView format,
          bool hasPassword,
          bool? matchesExpected,
        })
      >[];
  String? expectedExportPassword;

  CommandResultView Function(String session)? onPickFile;
  CommandResultView Function(String session)? onPickKeyFile;
  CommandResultView Function(String session)? onClearKeyFile;
  FutureOr<CommandResultView> Function(String session, String password)?
  onUnlockKdbx;
  CommandResultView Function(String session)? onCancelImport;
  FutureOr<CommandResultView> Function(String session)? onCommitImport;
  CommandResultView Function(
    String session,
    ExportFormatView format,
    String? password,
  )?
  onExportVault;

  void resetTransfer() {
    resetStructure();
    importPhase = const ImportPhaseView.idle();
    exportPhase = ExportPhaseView.idle;
    canImportOverride = null;
    canExportOverride = null;
    exportBusyOverride = null;
    statusCalls.clear();
    pickFileCalls.clear();
    pickKeyFileCalls.clear();
    clearKeyFileCalls.clear();
    unlockKdbxCalls.clear();
    cancelCalls.clear();
    commitCalls.clear();
    exportCalls.clear();
    expectedExportPassword = null;
    onPickFile = null;
    onPickKeyFile = null;
    onClearKeyFile = null;
    onUnlockKdbx = null;
    onCancelImport = null;
    onCommitImport = null;
    onExportVault = null;
  }

  bool get _importBusy => switch (importPhase) {
    ImportPhaseView_Choosing() ||
    ImportPhaseView_Reading() ||
    ImportPhaseView_Saving() => true,
    _ => false,
  };

  @override
  TransferStatusView crateApiWorkspaceTransferWorkspaceTransferStatus({
    required String session,
  }) {
    statusCalls.add(session);
    final exportBusy =
        exportBusyOverride ?? (exportPhase != ExportPhaseView.idle);
    return TransferStatusView(
      importPhase: importPhase,
      exportPhase: exportPhase,
      canImport:
          canImportOverride ??
          (workspaceWriteRestriction == null &&
              saveBlock == null &&
              !_importBusy),
      canExport: canExportOverride ?? !exportBusy,
      exportBusy: exportBusy,
    );
  }

  @override
  CommandResultView crateApiWorkspaceTransferWorkspaceImportPickFile({
    required String session,
  }) {
    pickFileCalls.add(session);
    if (onPickFile case final handler?) return handler(session);
    return commandResult(events: const [EventView.importChanged()]);
  }

  @override
  CommandResultView crateApiWorkspaceTransferWorkspaceImportPickKeyFile({
    required String session,
  }) {
    pickKeyFileCalls.add(session);
    if (onPickKeyFile case final handler?) return handler(session);
    return commandResult(events: const [EventView.importChanged()]);
  }

  @override
  CommandResultView crateApiWorkspaceTransferWorkspaceImportClearKeyFile({
    required String session,
  }) {
    clearKeyFileCalls.add(session);
    if (onClearKeyFile case final handler?) return handler(session);
    if (importPhase case ImportPhaseView_NeedsCredentials(
      :final fileName,
      :final error,
    )) {
      importPhase = ImportPhaseView.needsCredentials(
        fileName: fileName,
        hasKeyFile: false,
        keyFileName: null,
        error: error,
      );
    }
    return commandResult(events: const [EventView.importChanged()]);
  }

  @override
  Future<CommandResultView> crateApiWorkspaceTransferWorkspaceImportUnlockKdbx({
    required String session,
    required String password,
  }) async {
    unlockKdbxCalls.add((session: session, hasPassword: password.isNotEmpty));
    if (onUnlockKdbx case final handler?) {
      return await handler(session, password);
    }
    return commandResult(events: const [EventView.importChanged()]);
  }

  @override
  CommandResultView crateApiWorkspaceTransferWorkspaceImportCancel({
    required String session,
  }) {
    cancelCalls.add(session);
    if (onCancelImport case final handler?) return handler(session);
    importPhase = const ImportPhaseView.idle();
    return commandResult(events: const [EventView.importChanged()]);
  }

  @override
  Future<CommandResultView> crateApiWorkspaceTransferWorkspaceCommitImport({
    required String session,
  }) async {
    commitCalls.add(session);
    if (onCommitImport case final handler?) return await handler(session);
    importPhase = const ImportPhaseView.idle();
    return commandResult(
      changed: true,
      events: [
        EventView.save(
          event: SaveEventView.importSaved(
            reference: BigInt.from(101),
            importedEntries: BigInt.from(3),
            importedGroups: BigInt.from(1),
            targetGroupId: 'imported-1',
            targetGroupName: '导入 · 2026-12-10',
          ),
        ),
        const EventView.importChanged(),
      ],
    );
  }

  @override
  CommandResultView crateApiWorkspaceTransferWorkspaceExportVault({
    required String session,
    required ExportFormatView format,
    String? currentPassword,
  }) {
    exportCalls.add((
      session: session,
      format: format,
      hasPassword: currentPassword != null,
      matchesExpected: expectedExportPassword == null
          ? null
          : currentPassword == expectedExportPassword,
    ));
    if (onExportVault case final handler?) {
      return handler(session, format, currentPassword);
    }
    return commandResult(events: [EventView.vaultExported(format: format)]);
  }
}
