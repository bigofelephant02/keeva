import 'dart:async';
import 'dart:typed_data';

import 'package:keelune/platform/platform_channel.dart';
import 'package:keelune/src/rust/api/session_views.dart';
import 'package:keelune/src/rust/api/workspace_save.dart';
import 'package:keelune/src/rust/api/workspace_transfer.dart';

import 'structure_fixture.dart';

class TransferPlatformChannel extends PlatformChannel {
  Completer<PickedFile?>? nextOpenFile;
  Completer<SaveGrant?>? nextSaveFile;
  PlatformFileRead? nextFileRead;
  bool writeNewFileSucceeds = true;
  final List<String> releasedReferences = [];
  final List<String> discardedGrants = [];

  @override
  Future<PickedFile?> pickOpenFile(List<String> allowedExtensions) =>
      nextOpenFile?.future ?? Future.value(null);

  @override
  Future<PlatformFileRead> readFile(String reference, int maxBytes) async =>
      nextFileRead ??
      PlatformFileRead(Uint8List.fromList(const [1, 2, 3]), writable: true);

  @override
  Future<void> releaseReference(String reference) async {
    releasedReferences.add(reference);
  }

  @override
  Future<SaveGrant?> pickSaveFile(
    String suggestedName,
    List<String> allowedExtensions,
  ) => nextSaveFile?.future ?? Future.value(null);

  @override
  Future<PlatformCreatedFile> writeNewFile(
    String grant,
    Uint8List bytes,
  ) async {
    if (!writeNewFileSucceeds) {
      throw Exception('writeNewFile failed');
    }
    return const PlatformCreatedFile('created-export-ref', 'export.kdbx');
  }

  @override
  Future<void> discardSaveGrant(String grant) async {
    discardedGrants.add(grant);
  }
}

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

  ReplyView Function(String session)? onPickFile;
  ReplyView Function(String session)? onPickKeyFile;
  ReplyView Function(String session)? onClearKeyFile;
  FutureOr<ReplyView> Function(String session, String password)? onUnlockKdbx;
  ReplyView Function(String session)? onCancelImport;
  FutureOr<ReplyView> Function(String session)? onCommitImport;
  ReplyView Function(String session, ExportFormatView format, String? password)?
  onExportVault;
  FutureOr<ReplyView> Function(OutcomeInput outcome)? onReportEffect;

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
    onReportEffect = null;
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
  ReplyView crateApiWorkspaceTransferWorkspaceImportPickFile({
    required String session,
  }) {
    pickFileCalls.add(session);
    if (onPickFile case final handler?) return handler(session);
    return const ReplyView(
      changed: false,
      effects: [],
      events: [EventView.importChanged()],
    );
  }

  @override
  ReplyView crateApiWorkspaceTransferWorkspaceImportPickKeyFile({
    required String session,
  }) {
    pickKeyFileCalls.add(session);
    if (onPickKeyFile case final handler?) return handler(session);
    return const ReplyView(
      changed: false,
      effects: [],
      events: [EventView.importChanged()],
    );
  }

  @override
  ReplyView crateApiWorkspaceTransferWorkspaceImportClearKeyFile({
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
    return const ReplyView(
      changed: false,
      effects: [],
      events: [EventView.importChanged()],
    );
  }

  @override
  Future<ReplyView> crateApiWorkspaceTransferWorkspaceImportUnlockKdbx({
    required String session,
    required String password,
  }) async {
    unlockKdbxCalls.add((session: session, hasPassword: password.isNotEmpty));
    if (onUnlockKdbx case final handler?) {
      return await handler(session, password);
    }
    return const ReplyView(
      changed: false,
      effects: [],
      events: [EventView.importChanged()],
    );
  }

  @override
  ReplyView crateApiWorkspaceTransferWorkspaceImportCancel({
    required String session,
  }) {
    cancelCalls.add(session);
    if (onCancelImport case final handler?) return handler(session);
    importPhase = const ImportPhaseView.idle();
    return const ReplyView(
      changed: false,
      effects: [],
      events: [EventView.importChanged()],
    );
  }

  @override
  Future<ReplyView> crateApiWorkspaceTransferWorkspaceCommitImport({
    required String session,
  }) async {
    commitCalls.add(session);
    if (onCommitImport case final handler?) return await handler(session);
    importPhase = const ImportPhaseView.idle();
    return ReplyView(
      changed: true,
      effects: const [],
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
  ReplyView crateApiWorkspaceTransferWorkspaceExportVault({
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
    return ReplyView(
      changed: false,
      effects: const [],
      events: [EventView.vaultExported(format: format)],
    );
  }

  @override
  Future<ReplyView> crateApiSessionReportEffect({
    required OutcomeInput outcome,
    required BigInt nowMs,
  }) async {
    if (onReportEffect case final handler?) return await handler(outcome);
    return super.crateApiSessionReportEffect(outcome: outcome, nowMs: nowMs);
  }
}
