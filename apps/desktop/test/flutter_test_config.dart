import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:keeplune/bridge/safe_save.dart' show saveError;
import 'package:keeplune/src/rust/api.dart' as frb;
import 'package:keeplune/src/rust/frb_generated.dart';

import 'synthetic_macos_host.dart';
import 'synthetic_creation_flow.dart';

/// Synthetic typed transport for Widget tests only; never bundled with the app.
frb.BridgeRecycleOrigin? _recycleOrigin(Object? value) => value is Map
    ? frb.BridgeRecycleOrigin(
        path: value['path'] as String?,
        available: value['available'] == true,
      )
    : null;

class SyntheticGroupPage {
  const SyntheticGroupPage({
    required this.epoch,
    required this.revision,
    required this.offset,
    required this.total,
    required this.groups,
  });

  final BigInt epoch, revision, offset, total;
  final List<frb.BridgeGroupSummary> groups;
}

class SyntheticRustApi implements RustLibApi {
  @override
  Future<List<frb.BridgeRecentVault>> crateApiImportLegacyFileReferences({
    required frb.BridgeLegacyReferenceFormat format,
    String? payload,
    required FutureOr<frb.BridgeRecentVault?> Function(String) describe,
  }) async {
    if (payload == null) return [];
    final raw = jsonDecode(payload);
    final values = raw is List ? raw : [raw];
    final records = <frb.BridgeRecentVault>[];
    for (final value in values) {
      final id = format == frb.BridgeLegacyReferenceFormat.localPaths ? value : value['uri'];
      if (id is String && id.isNotEmpty) {
        final record = await describe(id);
        if (record == null) throw frb.BridgeReadError.storageUnavailable;
        records.add(record);
      }
    }
    return records;
  }

  @override
  Future<frb.BridgeStructuralHistory> crateApiReadStructuralHistoryScoped({
    required frb.BridgeAttachmentRetirementScope scope,
    required FutureOr<frb.BridgeSaveScopeReply> Function() open,
    required FutureOr<bool> Function() close,
    required FutureOr<bool> Function() current,
  }) async {
    var attempted = false, completed = false;
    try {
      final reply = await _prepareSessionWriteScope(
        scope: scope,
        current: current,
        open: () {
          attempted = true;
          return open();
        },
      );
      if (reply.failure case final code?) {
        throw switch (code) {
          'stale' || 'closed' || 'core_2' || 'core_3' || 'core_4' =>
            frb.BridgeSaveError.staleEpoch,
          'core_10' => frb.BridgeSaveError.conflict,
          'core_14' => frb.BridgeSaveError.recoveryRequired,
          'core_15' => frb.BridgeSaveError.commitUncertain,
          'save_scope_invalid' => frb.BridgeSaveError.invalidArgument,
          _ => frb.BridgeSaveError.storageUnavailable,
        };
      }
      final history = await crateApiQueryStructuralHistory(request: reply.request!);
      completed = true;
      return history;
    } finally {
      final released = !attempted || await close();
      if (!released) {
        (_pendingAttachmentCleanup[scope] ??= []).add(() async => await close());
      }
      if (!await current()) throw frb.BridgeSaveError.staleEpoch;
      if (completed && !released) throw frb.BridgeSaveError.storageUnavailable;
    }
  }

  final _mutationReports = <(BigInt, BigInt, BigInt), BigInt>{};
  final _blockedMutations = <(BigInt, BigInt, BigInt)>{};

  @override
  frb.BridgeMutationObservation crateApiObserveSessionMutation({
    required BigInt host, required BigInt session, required BigInt epoch,
    BigInt? acceptedRevision, required bool markUnconfirmed,
  }) {
    final key = (host, session, epoch);
    if (markUnconfirmed) _blockedMutations.add(key);
    final previous = _mutationReports[key];
    final fresh = acceptedRevision != null && (previous == null || acceptedRevision > previous);
    if (fresh) _mutationReports[key] = acceptedRevision;
    return frb.BridgeMutationObservation(blocked: _blockedMutations.contains(key), pending: acceptedRevision != null, newlyAccepted: fresh);
  }

  @override
  Future<frb.BridgeDraftCommitResult> crateApiRunDraftWorkspaceCommit({
    required frb.BridgeEditingSessionIdentity session,
    required BigInt revision,
    required frb.BridgeDraftWorkspaceSubmission draft,
    frb.BridgeSafeSaveRequest? retained,
    String? selection,
    required FutureOr<frb.BridgeSaveGrantReply> Function(String) selectGrant,
    required FutureOr<String?> Function(String, frb.BridgeEditingAuthorization) adoptGrant,
    required FutureOr<String?> Function(BigInt, bool) closeGrant,
    required FutureOr<frb.BridgeSaveScopeReply> Function() open,
    required FutureOr<bool> Function() close,
    required FutureOr<bool> Function() current,
  }) async {
    if (!await current()) return const frb.BridgeDraftCommitResult(unchanged: false, grantError: frb.BridgeWorkspaceGrantError.revoked);
    final plan = await planSyntheticDraft(session, revision, draft);
    if (!await current()) {
      return const frb.BridgeDraftCommitResult(unchanged: false, grantError: frb.BridgeWorkspaceGrantError.revoked);
    }
    if (plan.failure != null) {
      return frb.BridgeDraftCommitResult(unchanged: false, failure: plan.failure);
    }
    final workspace = plan.workspace;
    if (workspace == null) {
      try {
        await crateApiQueryCleanSessionWriteState(
          hostHandle: session.host, sessionHandle: session.session, epoch: session.epoch,
          expectedRevision: revision, requireWriter: false,
        );
      } on frb.BridgeReadError {
        return const frb.BridgeDraftCommitResult(unchanged: false, grantError: frb.BridgeWorkspaceGrantError.conflict);
      }
      return const frb.BridgeDraftCommitResult(unchanged: true);
    }
    if (draft.attachmentTokens.isNotEmpty && retained == null) {
      return const frb.BridgeDraftCommitResult(unchanged: false, failure: 'attachment_unavailable');
    }
    if (crateApiSessionSaveConflicted(host: session.host, session: session.session, epoch: session.epoch)) {
      return const frb.BridgeDraftCommitResult(unchanged: false, grantError: frb.BridgeWorkspaceGrantError.externalModification);
    }
    try {
      await _prepareWorkspaceMutation(
        hostHandle: session.host, sessionHandle: session.session, epoch: session.epoch,
        expectedRevision: revision, requireClean: true, selection: selection,
        selectGrant: selectGrant, adoptGrant: adoptGrant, closeGrant: closeGrant, isCurrent: current,
      );
    } on frb.BridgeWorkspaceGrantError catch (error) {
      return frb.BridgeDraftCommitResult(unchanged: false, grantError: error);
    }
    try {
      await _retryAttachmentRetirements(frb.BridgeAttachmentRetirementScope(
        host: session.host, session: session.session, epoch: session.epoch,
      ));
    } on frb.BridgeReadError {
      return const frb.BridgeDraftCommitResult(unchanged: false, failure: 'attachment_unavailable');
    }
    try {
      final scope = retained != null ? frb.BridgeSaveScopeReply(request: retained) : await open();
      if (!await current()) return const frb.BridgeDraftCommitResult(unchanged: false, grantError: frb.BridgeWorkspaceGrantError.revoked);
      if (scope.request == null) return frb.BridgeDraftCommitResult(unchanged: false, failure: scope.failure ?? 'save_scope_invalid');
      final receipt = await crateApiCommitEntryWorkspace(request: scope.request!, expectedRevision: revision, workspace: workspace);
      return frb.BridgeDraftCommitResult(unchanged: false, receipt: receipt);
    } on frb.BridgeSaveError catch (error) {
      return frb.BridgeDraftCommitResult(unchanged: false, saveError: error);
    } finally {
      if (retained == null) await close();
    }
  }

  Future<({frb.BridgeEntryWorkspace? workspace, String? failure})> planSyntheticDraft(
    frb.BridgeEditingSessionIdentity session,
    BigInt revision,
    frb.BridgeDraftWorkspaceSubmission draft,
  ) async {
    if (draft.attachmentTokens.length > 8) return (workspace: null, failure: 'draft_attachment_limit');
    final id = draft.id;
    final creating = id == null;
    final base = id == null ? null : await crateApiQueryEntryDetail(
      hostHandle: session.host, sessionHandle: session.session, epoch: session.epoch, entryId: id,
    );
    if (base != null && base.revision != revision) return (workspace: null, failure: 'core_10');
    final baseFields = {for (final field in base?.fields ?? <frb.BridgeEntryField>[]) field.name: field};
    final fields = <frb.BridgeEntryFieldInput>[];
    var tooLong = false, titleRequired = false;
    for (final field in draft.fields) {
      final old = field.originalName;
      final stored = creating ? null : baseFields[old];
      if (stored == null && field.remove) continue;
      if (!field.remove) {
        final check = crateApiCheckDraftField(
          name: field.name, bytes: utf8.encode(field.value).length,
          blank: field.value.trim().isEmpty, isNew: stored == null,
        );
        tooLong |= check == frb.BridgeDraftFieldCheck.tooLong;
        titleRequired |= check == frb.BridgeDraftFieldCheck.titleRequired;
        if (!creating && check == frb.BridgeDraftFieldCheck.omit) continue;
        if (old != field.name && baseFields.containsKey(field.name)) {
          return (workspace: null, failure: 'draft_field_exists');
        }
      }
      final renamed = !creating && old != null && old != field.name;
      final protectionChanged = stored != null && field.protected != stored.protected;
      if (id != null && stored != null && !renamed && !field.remove && !protectionChanged) {
        final value = await crateApiQueryEntryField(
          hostHandle: session.host, sessionHandle: session.session, epoch: session.epoch,
          entryId: id, fieldName: field.name, expectedRevision: revision,
        );
        if (value.value == field.value) continue;
      }
      if (renamed) {
        fields.add(frb.BridgeEntryFieldInput(name: old, value: '', remove: true));
        if (field.remove) continue;
      }
      fields.add(frb.BridgeEntryFieldInput(
        name: field.name,
        value: field.remove ? '' : field.value,
        protected: field.remove || (creating && !field.protected)
            ? null
            : creating || stored == null || renamed || protectionChanged
            ? field.protected
            : null,
        remove: field.remove,
      ));
    }
    var group = draft.group;
    List<String>? tags = draft.tags;
    if (base != null) {
      if (group == null && base.location != null) {
        final page = await crateApiQueryGroupPage(
          hostHandle: session.host, sessionHandle: session.session, epoch: session.epoch, offset: BigInt.zero,
        );
        group = page.groups.where((group) => group.parent == null).firstOrNull?.id;
      }
      if (group == base.location?.group) group = null;
      final originalTags = base.tags.toSet().toList();
      if (draft.tags.length == originalTags.length &&
          Iterable<int>.generate(draft.tags.length).every((index) => draft.tags[index] == originalTags[index])) {
        tags = null;
      }
      if (fields.isEmpty && group == null && tags == null &&
          draft.attachmentTokens.isEmpty && draft.removedAttachments.isEmpty) {
        return (workspace: null, failure: null);
      }
    }
    if (tooLong) return (workspace: null, failure: 'draft_field_too_long');
    if (titleRequired || creating && !fields.any((field) => field.name == 'Title')) {
      return (workspace: null, failure: 'draft_title_required');
    }
    return (
      workspace: frb.BridgeEntryWorkspace(
        id: id, group: group, tags: tags, fields: fields,
        attachmentTokens: draft.attachmentTokens, removeAttachments: draft.removedAttachments,
      ),
      failure: null,
    );
  }

  @override
  frb.BridgeUnlockStepResult crateApiClassifyUnlockStepFailure({
    required frb.BridgeUnlockStep step,
    String? code,
  }) => switch ((step, code)) {
    (_, 'vault_revocation_unconfirmed' || 'unlock_retirement_unconfirmed') =>
      frb.BridgeUnlockStepResult.interrupted,
    (frb.BridgeUnlockStep.retireSavedRecovery, 'core_15') => frb.BridgeUnlockStepResult.interrupted,
    (frb.BridgeUnlockStep.authenticateRecovery, 'external_modification' || 'core_10') =>
      frb.BridgeUnlockStepResult.conflict,
    (frb.BridgeUnlockStep.prepareQuickMetadata, 'quick_unlock' || 'file_access') =>
      frb.BridgeUnlockStepResult.metadataUnavailable,
    _ => frb.BridgeUnlockStepResult.failed,
  };

  (BigInt, BigInt, BigInt)? _approvedConflictExit;

  bool crateApiConsumeSaveConflictExit({
    required BigInt host,
    required BigInt session,
    required BigInt epoch,
  }) {
    if (_approvedConflictExit != (host, session, epoch)) return false;
    _approvedConflictExit = null;
    return true;
  }

  @override
  Future<bool> crateApiPrepareWindowClose({
    required frb.BridgeWindowSelection window,
    frb.BridgeEditingSessionIdentity? session,
    required bool conflictExit,
    required FutureOr<bool> Function() settleInteractions,
    required FutureOr<bool> Function() saveSubmitted,
    required FutureOr<bool> Function() retireDocument,
    required FutureOr<bool> Function() isCurrent,
  }) async {
    final owner = window as _SyntheticWindowSelection;
    if (owner._pending) return false;
    final epoch = owner._authenticationEpoch;
    Future<bool> current() async =>
        await isCurrent() && !owner._pending && epoch == owner._authenticationEpoch;
    if (!await current()) return false;
    if (conflictExit) {
      if (session == null || !crateApiConsumeSaveConflictExit(
        host: session.host, session: session.session, epoch: session.epoch,
      )) return false;
    } else if (!await settleInteractions() || !await current() ||
        !await saveSubmitted()) {
      return false;
    }
    if (!await current()) return false;
    final retired = await retireDocument();
    if (!await current()) return false;
    if (!retired) {
      window.cancelAuthentication();
      window.observe();
      throw frb.BridgeReadError.retirementUnconfirmed;
    }
    return true;
  }

  @override
  Future<bool> crateApiRunSaveConflictExit({
    required frb.BridgeWindowSelection window,
    required BigInt host,
    required BigInt session,
    required BigInt epoch,
    required bool hostConfirmsExit,
    required bool supportsExit,
    required FutureOr<bool> Function() confirm,
    required FutureOr<bool> Function() retire,
    required FutureOr<bool> Function() exit,
    required FutureOr<bool> Function() isCurrent,
  }) async {
    if (!await isCurrent() || !await confirm() || !await isCurrent()) return false;
    if (!supportsExit) throw frb.BridgeReadError.storageUnavailable;
    if (!hostConfirmsExit && !await retire()) {
      throw frb.BridgeReadError.retirementUnconfirmed;
    }
    if (hostConfirmsExit) _approvedConflictExit = (host, session, epoch);
    try {
      return await exit();
    } finally {
      _approvedConflictExit = null;
    }
  }

  @override
  frb.BridgeAttachmentHandoff crateApiBridgeAttachmentHandoffNew() =>
      _SyntheticAttachmentHandoff(this);

  final _pendingAttachmentCleanup = <frb.BridgeAttachmentRetirementScope, List<Future<bool> Function()>>{};

  Future<frb.BridgeSaveScopeReply> _prepareSessionWriteScope({
    required frb.BridgeAttachmentRetirementScope scope,
    required FutureOr<frb.BridgeSaveScopeReply> Function() open,
    required FutureOr<bool> Function() current,
  }) async {
    const stale = frb.BridgeSaveScopeReply(failure: 'core_4');
    if (!await current()) return stale;
    try {
      await _retryAttachmentRetirements(scope);
    } on frb.BridgeReadError {
      return const frb.BridgeSaveScopeReply(failure: 'attachment_unavailable');
    }
    if (!await current()) return stale;
    final reply = await open();
    if (!await current()) return stale;
    final request = reply.request;
    if (reply.failure != null || (request != null &&
        request.hostHandle == scope.host && request.sessionHandle == scope.session &&
        request.epoch == scope.epoch && request.writer != BigInt.zero &&
        request.registration != BigInt.zero)) return reply;
    return const frb.BridgeSaveScopeReply(failure: 'save_scope_invalid');
  }

  Future<void> _retryAttachmentRetirements(frb.BridgeAttachmentRetirementScope scope) async {
    final pending = _pendingAttachmentCleanup[scope];
    if (pending == null) return;
    for (final cleanup in pending.toList()) {
      if (!await cleanup()) throw frb.BridgeReadError.storageUnavailable;
      pending.remove(cleanup);
    }
    if (pending.isEmpty) _pendingAttachmentCleanup.remove(scope);
  }

  Future<void> _enqueueAttachmentCleanup(
    frb.BridgeAttachmentRetirementScope scope,
    Future<bool> Function() cleanup,
  ) async {
    if (!await cleanup()) {
      (_pendingAttachmentCleanup[scope] ??= []).add(cleanup);
    }
  }

  @override
  frb.BridgeWindowSelection crateApiBridgeWindowSelectionNew() => _SyntheticWindowSelection();

  @override
  frb.BridgeDocumentSourceOwner crateApiBridgeDocumentSourceOwnerNew() =>
      _SyntheticDocumentSourceOwner(this);

  @override
  frb.BridgeRecentOpenState crateApiBridgeRecentOpenStateNew() =>
      _SyntheticRecentOpenState();

  @override
  frb.BridgeSelectionRetirements crateApiBridgeSelectionRetirementsNew() =>
      _SyntheticSelectionRetirements(_SyntheticDocumentSourceOwner(this));

  @override
  List<String> crateApiEntryMoveTargets({
    String? currentGroup,
    required List<frb.BridgeMoveGroup> groups,
  }) => [
    for (final group in groups)
      if (group.id != currentGroup && !group.recycled && !group.recycleBin)
        group.id,
  ];

  @override
  List<String> crateApiGroupMoveTargets({
    required String id,
    required List<frb.BridgeMoveGroup> groups,
  }) {
    final byId = {for (final group in groups) group.id: group};
    final source = byId[id];
    if (source == null) return [];
    bool allowed(frb.BridgeMoveGroup target) {
      if (target.recycled || target.recycleBin || target.id == source.parent) return false;
      final visited = <String>{};
      String? next = target.id;
      while (next != null) {
        final node = byId[next];
        if (next == id || !visited.add(next) || node == null) return false;
        next = node.parent;
      }
      return true;
    }
    return groups.where(allowed).map((group) => group.id).toList();
  }

  @override
  Future<frb.BridgeQuickUnlockConfirmation> crateApiConfirmQuickUnlockChange({
    required bool enabled,
    required FutureOr<bool> Function() change,
    required FutureOr<frb.BridgeQuickUnlockObservation?> Function() readBack,
    required FutureOr<bool> Function() isCurrent,
  }) async {
    if (!await isCurrent()) return frb.BridgeQuickUnlockConfirmation.revoked;
    final accepted = await change();
    if (!await isCurrent()) return frb.BridgeQuickUnlockConfirmation.revoked;
    if (accepted) return frb.BridgeQuickUnlockConfirmation.pending;
    final state = await readBack();
    if (!await isCurrent()) return frb.BridgeQuickUnlockConfirmation.revoked;
    if (state == null) return frb.BridgeQuickUnlockConfirmation.unconfirmed;
    if (state.working) return frb.BridgeQuickUnlockConfirmation.pending;
    return state.configured == enabled
        ? frb.BridgeQuickUnlockConfirmation.confirmed
        : frb.BridgeQuickUnlockConfirmation.failed;
  }

  @override
  frb.BridgeBackupLocationReply crateApiReconcileBackupLocationObservation({
    required String presentation,
    required String operation,
    frb.BridgeBackupLocationObservation? direct,
    frb.BridgeBackupLocationObservation? pushed,
    required int eventsAtRequest,
    required int eventsAtReply,
    required bool readback,
  }) {
    bool confirms(frb.BridgeBackupLocationObservation snapshot) {
      final write = snapshot.write;
      return snapshot.presentation == presentation &&
          write != null &&
          write.presentation == presentation &&
          write.operation == operation &&
          write.path == snapshot.value.path &&
          write.isDefault == snapshot.value.isDefault;
    }
    final selected = eventsAtRequest != eventsAtReply &&
            pushed != null &&
            pushed.presentation == presentation &&
            (readback || confirms(pushed))
        ? pushed
        : direct?.presentation == presentation ? direct : null;
    return frb.BridgeBackupLocationReply(
      confirmed: selected != null && confirms(selected),
      value: selected?.value,
      cancelled: false,
    );
  }

  @override
  Future<frb.BridgeBackupLocationResult?> crateApiChangeBackupLocation({
    frb.BridgeBackupLocation? original,
    required FutureOr<frb.BridgeBackupLocationReply> Function() action,
    required FutureOr<frb.BridgeBackupLocationReply> Function() readBack,
    required FutureOr<bool> Function() isCurrent,
  }) async {
    if (!await isCurrent()) return null;
    final reply = await action();
    if (!await isCurrent()) return null;
    if (reply.confirmed && reply.value != null)
      return frb.BridgeBackupLocationResult(
        value: reply.value,
        warning: frb.BridgeBackupLocationWarning.none,
      );
    if (reply.cancelled && original == null)
      return const frb.BridgeBackupLocationResult(
        warning: frb.BridgeBackupLocationWarning.none,
      );
    final read = await readBack();
    if (!await isCurrent()) return null;
    if (reply.cancelled &&
        original != null &&
        read.value?.path == original.path &&
        read.value?.isDefault == original.isDefault) {
      return frb.BridgeBackupLocationResult(
        value: read.value,
        warning: frb.BridgeBackupLocationWarning.none,
      );
    }
    if (!reply.cancelled && read.value != null)
      return frb.BridgeBackupLocationResult(
        value: read.value,
        warning: read.confirmed
            ? frb.BridgeBackupLocationWarning.none
            : frb.BridgeBackupLocationWarning.changeUnconfirmed,
      );
    return frb.BridgeBackupLocationResult(
      value: original == null
          ? null
          : frb.BridgeBackupLocation(
              isDefault: original.isDefault,
              path: original.path,
              available: original.available,
              canChange: false,
            ),
      warning: reply.cancelled
          ? frb.BridgeBackupLocationWarning.cancellationUnconfirmed
          : frb.BridgeBackupLocationWarning.unavailable,
    );
  }

  @override
  frb.BridgeSaveFailureAction crateApiSaveFailureAction({
    required bool accepted,
    required String code,
    required frb.BridgeSaveFailureContext context,
  }) {
    if (code == 'external_modification') return frb.BridgeSaveFailureAction.conflict;
    if (['core_2', 'core_3', 'core_4', 'core_14', 'save_grant_unconfirmed', 'move_reselect'].contains(code))
      return frb.BridgeSaveFailureAction.stop;
    if (accepted && ['core_15', 'save_unconfirmed'].contains(code))
      return context == frb.BridgeSaveFailureContext.attachment
          ? frb.BridgeSaveFailureAction.retryUnconfirmed
          : frb.BridgeSaveFailureAction.stop;
    return crateApiClassifyMutationFailure(accepted: accepted, code: code) ==
            frb.BridgeMutationFailureKind.submissionUnconfirmed
        ? frb.BridgeSaveFailureAction.stop
        : frb.BridgeSaveFailureAction.retry;
  }

  @override
  bool crateApiIsBackupFailure({required String code}) =>
      ['backup', 'core_16'].contains(code);

  @override
  frb.BridgePreferenceOptions crateApiPreferenceOptions() =>
      frb.BridgePreferenceOptions(
        idle: Uint32List.fromList([1, 2, 5, 10, 15, 30]),
        clipboard: Uint32List.fromList([15, 30, 60]),
        backups: Uint32List.fromList([1, 3, 6, 12]),
      );
  @override
  frb.BridgeAppPreferences crateApiDecodePreferences({required String raw}) {
    try {
      final map = jsonDecode(raw) as Map;
      final value = frb.BridgeAppPreferences(
        appearance: map['appearance'] as String? ?? 'system',
        listDensity: map['listDensity'] as String? ?? 'standard',
        idleMinutes: map['idleMinutes'] as int? ?? 5,
        clipboardSeconds: map['clipboardSeconds'] as int? ?? 30,
        restoreRecentVault: map['restoreRecentVault'] as bool? ?? true,
        restoreNavigation: map['restoreNavigation'] as bool? ?? false,
        backupEnabled: map['backupEnabled'] as bool? ?? true,
        backupLimit: map['backupLimit'] as int? ?? 12,
      );
      if (!const ['system', 'light', 'dark'].contains(value.appearance) ||
          !const ['standard', 'compact'].contains(value.listDensity) ||
          !crateApiPreferenceOptions().idle.contains(value.idleMinutes) ||
          !crateApiPreferenceOptions().clipboard.contains(
            value.clipboardSeconds,
          ) ||
          !crateApiPreferenceOptions().backups.contains(value.backupLimit))
        throw frb.BridgeReadError.invalidArgument;
      return value;
    } catch (_) {
      throw frb.BridgeReadError.invalidArgument;
    }
  }

  @override
  frb.BridgeAppPreferences crateApiDecodePreferenceSnapshot({required String raw}) {
    final value = crateApiDecodePreferences(raw: raw);
    final map = jsonDecode(raw) as Map;
    const keys = {
      'appearance', 'listDensity', 'idleMinutes', 'clipboardSeconds',
      'restoreRecentVault', 'restoreNavigation', 'backupEnabled', 'backupLimit',
    };
    if (map.length != keys.length || keys.any((key) => map[key] == null)) {
      throw frb.BridgeReadError.invalidArgument;
    }
    return value;
  }

  @override
  Future<frb.BridgeAppPreferences> crateApiConfirmPreferencesSave({
    required String expected,
    required String presentation,
    required String operation,
    required FutureOr<frb.BridgePreferenceSaveReply?> Function() write,
    required FutureOr<frb.BridgePreferenceSaveReply?> Function() readBack,
    required FutureOr<bool> Function() isCurrent,
  }) async {
    final wanted = crateApiDecodePreferenceSnapshot(raw: expected);
    bool confirms(frb.BridgePreferenceSaveObservation snapshot) =>
        snapshot.presentation == presentation &&
        snapshot.receiptPresentation == presentation &&
        snapshot.receiptOperation == operation;
    for (final reconciling in [false, true]) {
      if (!await isCurrent()) throw frb.BridgeReadError.staleEpoch;
      final reply = await (reconciling ? readBack() : write());
      if (!await isCurrent()) throw frb.BridgeReadError.staleEpoch;
      if (reply == null) continue;
      final pushed = reply.pushed;
      final selected = pushed != null &&
              pushed.presentation == presentation &&
              reply.eventsAtRequest != reply.eventsAtReply &&
              (reconciling || confirms(pushed))
          ? pushed
          : reply.direct;
      if (selected != null && confirms(selected)) {
        try {
          final value = crateApiDecodePreferenceSnapshot(raw: selected.preferences);
          if (value == wanted) return value;
        } on frb.BridgeReadError {}
      }
    }
    throw frb.BridgeReadError.internal;
  }

  @override
  Future<bool> crateApiRunAttachmentExport({
    required BigInt host,
    required BigInt session,
    required BigInt epoch,
    required String entryId,
    required String attachmentName,
    required BigInt revision,
    required FutureOr<frb.BridgeAttachmentExportOpenReply> Function() open,
    required FutureOr<bool> Function() close,
    required FutureOr<bool> Function() isCurrent,
  }) async {
    var success = false;
    try {
      if (!await isCurrent()) throw frb.BridgeAttachmentExportError.staleEpoch;
      final reply = await open();
      if (!await isCurrent()) throw frb.BridgeAttachmentExportError.staleEpoch;
      if (reply.failed) throw frb.BridgeAttachmentExportError.storageUnavailable;
      final scope = reply.scope;
      if (scope == null) return false;
      if (scope.host != host ||
          scope.session != session ||
          scope.epoch != epoch)
        throw frb.BridgeAttachmentExportError.staleEpoch;
      if (!await isCurrent()) throw frb.BridgeAttachmentExportError.staleEpoch;
      final result = await crateApiExportEntryAttachment(
        hostHandle: host,
        sessionHandle: session,
        epoch: epoch,
        registration: scope.registration,
        entryId: entryId,
        attachmentName: attachmentName,
        expectedRevision: revision,
      );
      if (result.host != host ||
          result.sessionHandle != session ||
          result.epoch != epoch ||
          result.registration != scope.registration ||
          result.revision != revision ||
          !await isCurrent())
        throw frb.BridgeAttachmentExportError.commitUncertain;
      success = true;
      return true;
    } finally {
      if (!await close() && success)
        throw frb.BridgeAttachmentExportError.commitUncertain;
    }
  }

  @override
  frb.BridgeMutationCoordinator crateApiBridgeMutationCoordinatorNew() =>
      _SyntheticMutationReceipt();
  late final _creationFlows = SyntheticCreationFlows(this);

  @override
  frb.BridgeCreationForm crateApiBridgeCreationFormNew() =>
      SyntheticCreationForm(this, _creationFlows);

  @override
  frb.BridgeCreationOutcome crateApiCreationFlowOutcome({BigInt? flow, String? failure}) => _creationFlows.outcome(flow, failure);
  @override
  Future<frb.BridgeCreationSubmission> crateApiSubmitCreationFlow({
    required BigInt flow, required String title, required String password,
    required FutureOr<frb.BridgeCreationScopeReply> Function(String, String) open,
    required FutureOr<frb.BridgeCreationScopeReply> Function(BigInt, BigInt, String, frb.BridgeCreationGrantSource) renew,
    required FutureOr<frb.BridgeCreatedLocationReply> Function(frb.BridgeVaultCreationReceipt, String) activate,
    required FutureOr<bool> Function(String) close,
    required FutureOr<bool> Function() isCurrent,
  }) => _creationFlows.submit(flow: flow, title: title, password: password, open: open, renew: renew, activate: activate, close: close, isCurrent: isCurrent);
  @override
  bool crateApiCredentialRetryBlocked({required String code}) =>
      const ['credential_unconfirmed', 'mutation_unconfirmed', 'save_grant_unconfirmed', 'core_14', 'core_15'].contains(code);
  @override
  frb.BridgeMutationFailureKind crateApiClassifyMutationFailure({
    required bool accepted,
    required String code,
  }) => switch ((accepted, code)) {
    (
      false,
      'workspace_unconfirmed' ||
          'mutation_unconfirmed' ||
          'credential_unconfirmed' ||
          'save_grant_unconfirmed' ||
          'core_14' ||
          'core_15' ||
          'core_255' ||
          'bridge_unavailable',
    ) =>
      frb.BridgeMutationFailureKind.submissionUnconfirmed,
    (_, 'external_modification') => frb.BridgeMutationFailureKind.sourceConflict,
    (true, 'core_14' || 'save_grant_unconfirmed') =>
      frb.BridgeMutationFailureKind.recoveryRequired,
    (true, 'core_15' || 'save_unconfirmed') =>
      frb.BridgeMutationFailureKind.acceptedSaveUnconfirmed,
    (true, _) => frb.BridgeMutationFailureKind.acceptedSaveFailed,
    _ => frb.BridgeMutationFailureKind.submissionFailed,
  };
  @override
  Future<frb.BridgeSaveHandoffResult> crateApiRunSaveHandoff({
    required BigInt host,
    required BigInt session,
    required BigInt epoch,
    required BigInt revision,
    required FutureOr<frb.BridgeSaveScopeReply> Function() scope,
    required FutureOr<frb.BridgeSafeSavePolicy?> Function() policy,
    String? selection,
    required FutureOr<frb.BridgeSaveGrantReply> Function(String) selectGrant,
    required FutureOr<String?> Function(String, frb.BridgeEditingAuthorization) adoptGrant,
    required FutureOr<String?> Function(BigInt, bool) closeGrant,
    required FutureOr<bool> Function(BigInt, BigInt) refresh,
    required FutureOr<bool> Function() close,
    required FutureOr<bool> Function() isCurrent,
  }) async {
    frb.BridgeSaveState? saved;
    frb.BridgeSaveError? error;
    String? failure;
    if (!await isCurrent()) {
      return const frb.BridgeSaveHandoffResult(failure: 'core_4');
    }
    try {
      await _retryAttachmentRetirements(frb.BridgeAttachmentRetirementScope(
        host: host, session: session, epoch: epoch,
      ));
    } on frb.BridgeReadError {
      return const frb.BridgeSaveHandoffResult(failure: 'save_scope_unavailable');
    }
    try {
      Future<frb.BridgeSessionWriteState> verifyRevision() async {
        final state = await crateApiQuerySessionWriteState(hostHandle: host, sessionHandle: session, epoch: epoch);
        if (state.needsRecovery) throw const PlatformExceptionFixture('core_14');
        if (state.revision != revision) throw const PlatformExceptionFixture('core_10');
        if (crateApiSessionSaveConflicted(host: host, session: session, epoch: epoch)) {
          throw frb.BridgeSaveError.externalModification;
        }
        return state;
      }
      final state = await verifyRevision();
      final needsGrant = state.dirty && !state.canSave &&
          state.readOnlyReasons.contains(frb.BridgeReadOnlyReason.writePermissionRequired);
      Future<void> renewOnce() async {
        if (!await isCurrent()) throw const PlatformExceptionFixture('core_4');
        await verifyRevision();
        String? issue;
        Future<bool> effect(FutureOr<String?> reply) async {
          final error = await reply;
          issue ??= error;
          return error == null;
        }
        if (selection == null) {
          issue = 'unavailable';
        } else {
          try {
            final granted = await crateApiRunSelectedEditingAuthorization(
              selection: selection, expectedRevision: revision,
              session: frb.BridgeEditingSessionIdentity(host: host, session: session, epoch: epoch),
              select: (id) async {
                final reply = await selectGrant(id);
                issue ??= reply.failure;
                return reply.scope;
              },
              adopt: (ticket, receipt) => effect(adoptGrant(ticket, receipt)),
              close: (reg, complete) => effect(closeGrant(reg, complete)),
              isCurrent: isCurrent,
            );
            if (!granted) issue ??= 'denied';
          } on frb.BridgeEditingAuthorizationError catch (error) {
            if (error == frb.BridgeEditingAuthorizationError.commitUncertain) {
              issue = 'core_15';
            } else {
              issue ??= switch (error) {
                frb.BridgeEditingAuthorizationError.conflict => 'core_10',
                frb.BridgeEditingAuthorizationError.externalModification => 'external_modification',
                _ => 'core_4',
              };
            }
          }
        }
        if (issue == 'core_15' || issue == 'unknown' || issue == 'unconfirmed') throw const PlatformExceptionFixture('save_grant_unconfirmed');
        if (!await isCurrent()) throw const PlatformExceptionFixture('core_4');
        final after = await verifyRevision();
        if (issue == 'external_modification') throw frb.BridgeSaveError.externalModification;
        if (issue == null && after.canSave) return;
        throw PlatformExceptionFixture(switch (issue) {
          null || 'denied' || 'cancelled' => 'save_authorization',
          'core_2' || 'core_3' || 'core_4' || 'stale' || 'closed' => 'core_4',
          'core_10' => 'core_10',
          'external_modification' => 'external_modification',
          'core_14' => 'core_14',
          'busy' || 'file_access' || 'core_13' || 'unavailable' => 'save_scope_unavailable',
          _ => 'save_grant_unconfirmed',
        });
      }
      if (needsGrant) await renewOnce();
      var reply = await scope();
      if (!await isCurrent()) throw const PlatformExceptionFixture('core_4');
      if (!needsGrant &&
          const {'grant_missing', 'file_access'}.contains(reply.failure) &&
          await isCurrent()) {
        await renewOnce();
        reply = await scope();
      }
      if (!await isCurrent()) throw const PlatformExceptionFixture('core_4');
      if (reply.failure case final issue?) {
        if (issue == 'external_modification') throw frb.BridgeSaveError.externalModification;
        throw PlatformExceptionFixture(switch (issue) {
          'stale' || 'closed' || 'core_2' || 'core_3' || 'core_4' => 'core_4',
          'core_10' || 'core_14' || 'save_scope_invalid' => issue,
          'core_15' || 'save_unconfirmed' => 'save_unconfirmed',
          _ => 'save_scope_unavailable',
        });
      }
      final request = reply.request!;
      if (request.hostHandle != host ||
          request.sessionHandle != session ||
          request.epoch != epoch || request.writer == BigInt.zero || request.registration == BigInt.zero)
        throw const PlatformExceptionFixture('save_scope_invalid');
      if (!await isCurrent()) throw const PlatformExceptionFixture('core_4');
      final settings = await policy();
      if (settings == null) throw const PlatformExceptionFixture('preferences');
      if (!await isCurrent()) throw const PlatformExceptionFixture('core_4');
      await verifyRevision();
      saved = await crateApiSafeSave(
        request: request,
        policy: settings,
        expectedRevision: revision,
      );
      if (saved.epoch != epoch ||
          saved.revision != revision ||
          saved.savedRevision != revision ||
          saved.phase != frb.BridgeSavePhase.clean)
        throw const PlatformExceptionFixture('save_unconfirmed');
      if (!await isCurrent()) throw const PlatformExceptionFixture('core_4');
      await refresh(request.writer, revision);
      if (!await isCurrent()) throw const PlatformExceptionFixture('core_4');
    } on frb.BridgeSaveError catch (value) {
      error = value;
      saved = null;
    } on PlatformExceptionFixture catch (value) {
      failure = value.code;
      saved = null;
    } catch (_) {
      failure = 'save_unconfirmed';
      saved = null;
    }
    if (!await close() && saved != null) {
      saved = null;
      failure = 'save_unconfirmed';
    }
    if (saved != null && !await isCurrent()) { saved = null; failure = 'core_4'; }
    return frb.BridgeSaveHandoffResult(
      saved: saved,
      error: error,
      failure: failure,
    );
  }

  // Capability callback fixtures for the Rust-owned workflow. Production
  // acceptance/rollback rules are exercised in Rust's handoff tests.
  @override
  Future<frb.BridgeUnlockHandoff> crateApiRunUnlockHandoff({
    required String selection,
    required FutureOr<frb.BridgeUnlockPreparation?> Function(String) prepare,
    required FutureOr<bool> Function(String) cancelPreparation,
    required FutureOr<frb.BridgeUnlockAuthentication> Function(
      frb.BridgeUnlockPreparation,
    )
    authenticate,
    required FutureOr<frb.BridgeEditingAuthorization?> Function(
      frb.BridgeVaultUnlock,
    )
    authorize,
    required FutureOr<bool> Function(
      frb.BridgeUnlockHandoff,
      frb.BridgeRecoveryUnlock?,
    )
    handoff,
    required FutureOr<bool> Function(frb.BridgeVaultUnlock) withdrawHandoff,
    required FutureOr<bool> Function() close,
    required FutureOr<bool> Function() isCurrent,
  }) async {
    final ticket = 'synthetic-unlock-${++_unlockTicket}';
    if (!await isCurrent()) throw frb.BridgeReadError.staleEpoch;
    final suppliedScope = await prepare(ticket);
    if (suppliedScope == null ||
        suppliedScope.ticket != ticket ||
        suppliedScope.selection != selection) {
      if (!await cancelPreparation(ticket)) throw frb.BridgeReadError.retirementUnconfirmed;
      throw frb.BridgeReadError.staleEpoch;
    }
    final scope = suppliedScope.unlockAttempt != null || suppliedScope.recoveryRegistration != null
        ? suppliedScope
        : frb.BridgeUnlockPreparation(
            host: suppliedScope.host,
            source: suppliedScope.source,
            selection: suppliedScope.selection,
            ticket: suppliedScope.ticket,
            requestEditable: suppliedScope.requestEditable,
            canAuthorize: suppliedScope.canAuthorize,
            unlockAttempt: BigInt.from(73),
          );
    frb.BridgeUnlockHandoff? result;
    var published = false, closed = false, handoffAttempted = false;
    try {
      if (!await isCurrent()) throw frb.BridgeReadError.staleEpoch;
      final auth = await authenticate(scope);
      final value = auth.unlock;
      if (value == null) throw frb.BridgeReadError.internal;
      if (value.host != scope.host || value.source != scope.source) throw frb.BridgeReadError.invalidArgument;
      result = frb.BridgeUnlockHandoff(unlock: value);
      if (value.editable && !scope.requestEditable) throw frb.BridgeReadError.invalidArgument;
      if (auth.recovery != null) {
        final recovery = auth.recovery!;
        if (recovery.registration != scope.recoveryRegistration || recovery.host != scope.host || recovery.source != scope.source || recovery.sessionHandle != value.sessionHandle || recovery.epoch != value.epoch || recovery.writer == BigInt.zero || recovery.authority == BigInt.zero) throw frb.BridgeReadError.invalidArgument;
        result = frb.BridgeUnlockHandoff(unlock: value, writer: recovery.writer);
      }
      if (!await isCurrent()) throw frb.BridgeReadError.staleEpoch;
      if (value.editable && scope.canAuthorize) {
        final grant = await authorize(value);
        if (grant == null) throw frb.BridgeReadError.internal;
        result = frb.BridgeUnlockHandoff(
          unlock: value,
          writer: grant.writer,
          authority: grant.authority,
        );
      }
      handoffAttempted = true;
      if (!await handoff(result, auth.recovery) || !await isCurrent()) {
        throw frb.BridgeReadError.staleEpoch;
      }
      if (auth.recovery != null) await claimSyntheticRecovery(auth.recovery!);
      if (scope.unlockAttempt != null) {
        crateApiClaimUnlockAttempt(
          hostHandle: scope.host,
          sourceHandle: scope.source,
          attempt: scope.unlockAttempt!,
          sessionHandle: value.sessionHandle,
          epoch: value.epoch,
        );
      }
      closed = true;
      if (!await close()) throw frb.BridgeReadError.retirementUnconfirmed;
      if (!await isCurrent()) throw frb.BridgeReadError.staleEpoch;
      published = true;
      return result;
    } finally {
      final closeConfirmed = closed || await close();
      if (!published && result != null) {
        var retired = true;
        try {
          await crateApiRetireUnlockResult(
            hostHandle: result.unlock.host,
            sessionHandle: result.unlock.sessionHandle,
            epoch: result.unlock.epoch,
            writer: result.writer,
            authority: result.authority,
            withdrawPresentation: () => true,
          );
        } catch (_) {
          retired = false;
        }
        final withdrawn = !handoffAttempted || await withdrawHandoff(result.unlock);
        if (!retired || !withdrawn) throw frb.BridgeReadError.retirementUnconfirmed;
      }
      if (!closeConfirmed) throw frb.BridgeReadError.retirementUnconfirmed;
    }
  }

  Future<void> claimSyntheticRecovery(frb.BridgeRecoveryUnlock receipt) async {}

  int _unlockTicket = 0;

  @override
  Future<bool> crateApiRunSelectedEditingAuthorization({
    String? selection,
    BigInt? expectedRevision,
    frb.BridgeEditingSessionIdentity? session,
    required FutureOr<frb.BridgeSelectedEditingScope?> Function(String) select,
    required FutureOr<bool> Function(String, frb.BridgeEditingAuthorization) adopt,
    required FutureOr<bool> Function(BigInt, bool) close,
    required FutureOr<bool> Function() isCurrent,
  }) async {
    if (selection == null || selection.isEmpty || !await isCurrent()) {
      throw frb.BridgeEditingAuthorizationError.staleEpoch;
    }
    if (session != null) {
      try {
        await _retryAttachmentRetirements(frb.BridgeAttachmentRetirementScope(
          host: session.host,
          session: session.session,
          epoch: session.epoch,
        ));
      } on frb.BridgeReadError {
        if (!await isCurrent()) throw frb.BridgeEditingAuthorizationError.staleEpoch;
        throw frb.BridgeEditingAuthorizationError.storageUnavailable;
      }
      if (!await isCurrent()) throw frb.BridgeEditingAuthorizationError.staleEpoch;
    }
    if (session != null && crateApiSessionSaveConflicted(
        host: session.host, session: session.session, epoch: session.epoch)) {
      throw frb.BridgeEditingAuthorizationError.externalModification;
    }
    final revision = session == null ? null : (await crateApiQuerySessionWriteState(
      hostHandle: session.host,
      sessionHandle: session.session,
      epoch: session.epoch,
    )).revision;
    if (expectedRevision != null && expectedRevision != revision) throw frb.BridgeEditingAuthorizationError.conflict;
    if (!await isCurrent()) throw frb.BridgeEditingAuthorizationError.staleEpoch;
    final selected = await select(selection);
    if (selected == null) {
      if (!await isCurrent()) throw frb.BridgeEditingAuthorizationError.staleEpoch;
      return false;
    }
    final scope = selected.session;
    if (scope == null) {
      if (session != null || !await isCurrent()) {
        throw frb.BridgeEditingAuthorizationError.staleEpoch;
      }
      return true;
    }
    var completed = false;
    try {
      if (session == null ||
          scope.source == BigInt.zero ||
          scope.ticket.isEmpty ||
          (scope.previousWriter == null) != (scope.previousAuthority == null) ||
          scope.previousWriter == BigInt.zero ||
          scope.previousAuthority == BigInt.zero) {
        throw frb.BridgeEditingAuthorizationError.staleEpoch;
      }
      await crateApiRunEditingHandoff(
        host: session.host,
        source: scope.source,
        registration: scope.registration,
        session: session.session,
        epoch: session.epoch,
        expectedRevision: revision,
        previousWriter: scope.previousWriter,
        previousAuthority: scope.previousAuthority,
        adopt: (value) => adopt(scope.ticket, value),
        claim: (_) => close(scope.registration, true),
        isCurrent: isCurrent,
      );
      completed = true;
      return true;
    } finally {
      if (!completed && !await close(scope.registration, false)) {
        throw frb.BridgeEditingAuthorizationError.commitUncertain;
      }
    }
  }

  @override
  Future<frb.BridgeEditingAuthorization> crateApiRunDocumentEditingAuthorization({
    required frb.BridgeEditingSessionIdentity session,
    required BigInt source,
    required bool editable,
    required FutureOr<BigInt?> Function() open,
    required FutureOr<bool> Function(BigInt) close,
    required FutureOr<bool> Function() isCurrent,
  }) async {
    if (!editable || source == BigInt.zero || !await isCurrent()) {
      throw frb.BridgeEditingAuthorizationError.staleEpoch;
    }
    if (crateApiSessionSaveConflicted(host: session.host, session: session.session, epoch: session.epoch)) {
      throw frb.BridgeEditingAuthorizationError.externalModification;
    }
    final state = await crateApiQuerySessionWriteState(
      hostHandle: session.host, sessionHandle: session.session, epoch: session.epoch,
    );
    final registration = await open();
    if (registration == null || registration == BigInt.zero) {
      throw frb.BridgeEditingAuthorizationError.storageUnavailable;
    }
    var closing = false;
    try {
      return await crateApiRunEditingHandoff(
        host: session.host,
        source: source,
        registration: registration,
        session: session.session,
        epoch: session.epoch,
        expectedRevision: state.revision,
        adopt: (_) => true,
        claim: (_) {
          closing = true;
          return close(registration);
        },
        isCurrent: isCurrent,
      );
    } finally {
      if (!closing && !await close(registration)) {
        throw frb.BridgeEditingAuthorizationError.commitUncertain;
      }
    }
  }

  @override
  Future<frb.BridgeSaveState?> crateApiPrepareCredentialChange({
    required frb.BridgeAttachmentRetirementScope scope,
    String? selection,
    required FutureOr<frb.BridgeSaveGrantReply> Function(String) selectGrant,
    required FutureOr<String?> Function(String, frb.BridgeEditingAuthorization) adoptGrant,
    required FutureOr<String?> Function(BigInt, bool) closeGrant,
    required FutureOr<frb.BridgeSaveScopeReply> Function(int) open,
    required FutureOr<bool> Function(int) close,
    required FutureOr<bool> Function(BigInt) save,
    required FutureOr<bool> Function() isCurrent,
  }) async {
    if (!await isCurrent()) return null;
    Future<frb.BridgeSessionWriteState> inspect() => crateApiQuerySessionWriteState(
      hostHandle: scope.host, sessionHandle: scope.session, epoch: scope.epoch,
    );
    final before = await inspect();
    if (before.needsRecovery) throw frb.BridgeCredentialPreparationError.uncertain;
    if (!before.canSave) {
      if (!before.readOnlyReasons.contains(frb.BridgeReadOnlyReason.writePermissionRequired)) {
        throw frb.BridgeCredentialPreparationError.stateUnavailable;
      }
      if (selection == null) return null;
      String? grantFailure;
      try {
        final granted = await crateApiRunSelectedEditingAuthorization(
          selection: selection,
          expectedRevision: before.revision,
          session: frb.BridgeEditingSessionIdentity(host: scope.host, session: scope.session, epoch: scope.epoch),
          select: (id) async {
            final selected = await selectGrant(id);
            grantFailure = selected.failure;
            return selected.scope;
          },
          adopt: (ticket, receipt) async => await adoptGrant(ticket, receipt) == null,
          close: (registration, complete) async => await closeGrant(registration, complete) == null,
          isCurrent: isCurrent,
        );
        if (grantFailure == 'external_modification') {
          throw frb.BridgeCredentialPreparationError.externalModification;
        }
        if (grantFailure != null) throw frb.BridgeCredentialPreparationError.scopeUnavailable;
        if (!granted || !await isCurrent()) return null;
      } on frb.BridgeEditingAuthorizationError catch (error) {
        if (error == frb.BridgeEditingAuthorizationError.staleEpoch) return null;
        if (error == frb.BridgeEditingAuthorizationError.conflict) {
          throw frb.BridgeCredentialPreparationError.stateUnavailable;
        }
        throw frb.BridgeCredentialPreparationError.authorizationUnconfirmed;
      }
      final after = await inspect();
      if (after.needsRecovery) throw frb.BridgeCredentialPreparationError.uncertain;
      if (!after.canSave || after.revision != before.revision) {
        throw frb.BridgeCredentialPreparationError.stateUnavailable;
      }
    }
    Future<frb.BridgeSaveState> read(int ticket) async {
      try {
        final opened = await _prepareSessionWriteScope(
          scope: scope, open: () => open(ticket), current: isCurrent,
        );
        if (opened.failure != null) {
          throw frb.BridgeCredentialPreparationError.scopeUnavailable;
        }
        return await crateApiQuerySaveState(request: opened.request!);
      } on frb.BridgeSaveError {
        throw frb.BridgeCredentialPreparationError.stateUnavailable;
      } finally {
        if (!await close(ticket)) {
          (_pendingAttachmentCleanup[scope] ??= []).add(() async => await close(ticket));
          throw frb.BridgeCredentialPreparationError.scopeUnavailable;
        }
      }
    }
    var state = await read(0);
    if (!await isCurrent()) return null;
    if (state.epoch != scope.epoch || state.revision != before.revision) {
      throw frb.BridgeCredentialPreparationError.stateUnavailable;
    }
    if (state.phase == frb.BridgeSavePhase.uncertain) {
      throw frb.BridgeCredentialPreparationError.uncertain;
    }
    bool clean(frb.BridgeSaveState state) =>
        state.phase == frb.BridgeSavePhase.clean && state.revision == state.savedRevision;
    if (state.phase == frb.BridgeSavePhase.dirty && state.revision > state.savedRevision) {
      final revision = state.revision;
      final saved = await save(revision);
      if (!await isCurrent()) return null;
      if (!saved) throw frb.BridgeCredentialPreparationError.stateUnavailable;
      state = await read(1);
      if (!await isCurrent()) return null;
      if (state.revision != revision || state.epoch != scope.epoch || !clean(state)) {
        throw frb.BridgeCredentialPreparationError.stateUnavailable;
      }
    }
    if (!clean(state)) throw frb.BridgeCredentialPreparationError.dirty;
    final confirmed = await inspect();
    if (confirmed.needsRecovery) throw frb.BridgeCredentialPreparationError.uncertain;
    if (!confirmed.canSave || confirmed.dirty || confirmed.revision != before.revision) {
      throw frb.BridgeCredentialPreparationError.stateUnavailable;
    }
    return state;
  }

  @override
  Future<frb.BridgeEditingAuthorization> crateApiRunEditingHandoff({
    required BigInt host,
    required BigInt source,
    required BigInt registration,
    required BigInt session,
    required BigInt epoch,
    BigInt? expectedRevision,
    BigInt? previousWriter,
    BigInt? previousAuthority,
    required FutureOr<bool> Function(frb.BridgeEditingAuthorization) adopt,
    required FutureOr<bool> Function(frb.BridgeEditingAuthorization) claim,
    required FutureOr<bool> Function() isCurrent,
  }) async {
    if (!await isCurrent())
      throw frb.BridgeEditingAuthorizationError.staleEpoch;
    void checkConflict() {
      if (crateApiSessionSaveConflicted(host: host, session: session, epoch: epoch)) {
        throw frb.BridgeEditingAuthorizationError.externalModification;
      }
    }
    checkConflict();
    final BigInt revision;
    try {
      revision = (await crateApiQuerySessionWriteState(hostHandle: host, sessionHandle: session, epoch: epoch)).revision;
    } catch (_) { throw frb.BridgeEditingAuthorizationError.commitUncertain; }
    if (expectedRevision != null && expectedRevision != revision) throw frb.BridgeEditingAuthorizationError.conflict;
    final frb.BridgeEditingAuthorization value;
    try {
      value = await crateApiAuthorizeVaultEditing(hostHandle: host, sourceHandle: source, registration: registration, sessionHandle: session, epoch: epoch, expectedRevision: revision, previousWriter: previousWriter, previousAuthority: previousAuthority);
    } on frb.BridgeEditingAuthorizationError { rethrow; }
    catch (_) { throw frb.BridgeEditingAuthorizationError.commitUncertain; }
    // This fixture stands in for Core's scoped writer registry. Impossible or
    // foreign registry replies must never reach the UI capability callbacks.
    if (value.host != host || value.source != source || value.registration != registration || value.sessionHandle != session || value.epoch != epoch || value.revision != revision || value.savedRevision > revision || value.sourceEpoch == BigInt.zero || value.writer == BigInt.zero || value.authority == BigInt.zero || value.reusedWriter != (previousWriter != null)) {
      throw frb.BridgeEditingAuthorizationError.commitUncertain;
    }
    var published = false;
    try {
      if (!await isCurrent() || !await adopt(value))
        throw frb.BridgeEditingAuthorizationError.staleEpoch;
      checkConflict();
      await crateApiConfirmEditingAuthorization(
        hostHandle: host,
        sourceHandle: source,
        registration: registration,
        sessionHandle: session,
        epoch: epoch,
        writer: value.writer,
        authority: value.authority,
      );
      if (!await isCurrent()) throw frb.BridgeEditingAuthorizationError.staleEpoch;
      if (!await claim(value)) throw frb.BridgeEditingAuthorizationError.commitUncertain;
      if (!await isCurrent()) throw frb.BridgeEditingAuthorizationError.staleEpoch;
      checkConflict();
      published = true;
      return value;
    } on frb.BridgeEditingAuthorizationError { rethrow; }
    catch (_) { throw frb.BridgeEditingAuthorizationError.commitUncertain; }
    finally {
      if (!published)
        await crateApiAbandonEditingAuthorization(
          hostHandle: host,
          sessionHandle: session,
          epoch: epoch,
          writer: value.writer,
          authority: value.authority,
          reusedWriter: value.reusedWriter,
        );
    }
  }

  @override
  Future<void> crateApiRetireUnlockResult({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    BigInt? writer,
    BigInt? authority,
    required FutureOr<bool> Function() withdrawPresentation,
  }) async {
    try {
      if (writer != null && authority != null) {
        await crateApiAbandonEditingAuthorization(
          hostHandle: hostHandle,
          sessionHandle: sessionHandle,
          epoch: epoch,
          writer: writer,
          authority: authority,
          reusedWriter: false,
        );
      } else if (writer != null) {
        await crateApiAbandonRecoveryUnlock(
          hostHandle: hostHandle,
          sessionHandle: sessionHandle,
          epoch: epoch,
          writer: writer,
        );
      }
    } on frb.BridgeRecoveryUnlockError catch (error) {
      if (![frb.BridgeRecoveryUnlockError.invalidHandle, frb.BridgeRecoveryUnlockError.locked, frb.BridgeRecoveryUnlockError.staleEpoch].contains(error)) rethrow;
    } finally {
      try {
        await crateApiAbandonVaultUnlock(
          hostHandle: hostHandle,
          sessionHandle: sessionHandle,
          epoch: epoch,
        );
      } finally {
        if (!await withdrawPresentation()) throw frb.BridgeReadError.retirementUnconfirmed;
      }
    }
  }

  @override
  frb.BridgeGroupNameCheck crateApiCheckGroupName({required String name}) =>
      name.trim().isEmpty
      ? frb.BridgeGroupNameCheck.missing
      : utf8.encode(name).length > 4096
      ? frb.BridgeGroupNameCheck.tooLong
      : name.contains('\u0000')
      ? frb.BridgeGroupNameCheck.invalid
      : frb.BridgeGroupNameCheck.valid;
  @override
  frb.BridgeInputCheck crateApiCheckMasterPasswordInput({
    required int bytes,
    required bool confirmationMatches,
  }) => bytes == 0
      ? frb.BridgeInputCheck.missing
      : bytes > 4096
      ? frb.BridgeInputCheck.tooLong
      : !confirmationMatches
      ? frb.BridgeInputCheck.mismatch
      : frb.BridgeInputCheck.valid;
  @override
  frb.BridgeInputCheck crateApiCheckVaultNameInput({required String name}) =>
      name.trim().isEmpty
      ? frb.BridgeInputCheck.missing
      : utf8.encode(name).length > 4096
      ? frb.BridgeInputCheck.tooLong
      : frb.BridgeInputCheck.valid;
  @override
  frb.BridgeInputCheck crateApiCheckCustomFieldName({
    required String name,
    required List<String> existing,
  }) {
    if (name.isEmpty) return frb.BridgeInputCheck.missing;
    if (utf8.encode(name).length > 4096) return frb.BridgeInputCheck.tooLong;
    if (RegExp(r'[\x00-\x1f\x7f]').hasMatch(name))
      return frb.BridgeInputCheck.invalid;
    if (existing.contains(name)) return frb.BridgeInputCheck.duplicate;
    if (const [
      'Title',
      'UserName',
      'Password',
      'URL',
      'Notes',
      'otp',
      'Keeplune.Icon',
      'Keeplune.Type',
    ].contains(name)) {
      return frb.BridgeInputCheck.reserved;
    }
    return frb.BridgeInputCheck.valid;
  }

  @override
  frb.BridgeTagSelection crateApiSelectDraftTag({
    required List<String> selected,
    required String name,
    required bool choose,
  }) {
    final tags = selected.toSet();
    var check = frb.BridgeInputCheck.valid;
    if (!choose) {
      tags.remove(name);
    } else if (name.isEmpty) {
      check = frb.BridgeInputCheck.missing;
    } else if (utf8.encode(name).length > 128) {
      check = frb.BridgeInputCheck.tooLong;
    } else if (name.contains(';') || name.runes.any((c) => c < 32 || c == 127)) {
      check = frb.BridgeInputCheck.invalid;
    } else if (!tags.contains(name) && tags.length >= 64) {
      check = frb.BridgeInputCheck.limit;
    } else {
      tags.add(name);
    }
    return frb.BridgeTagSelection(tags: tags.toList(), check: check);
  }

  @override
  void crateApiAdoptVaultSource({
    required BigInt candidateHost,
    required BigInt candidateSource,
    BigInt? previousHost,
  }) {}

  @override
  bool crateApiClipboardAcceptsTextBytes({required int bytes}) => bytes <= 8192;

  @override
  int crateApiSensitiveFieldRevealSeconds() => 30;

  @override
  bool crateApiHistoryFieldRequiresReveal({required String name, required bool protected}) {
    final normalized = name.toLowerCase();
    return protected || normalized == 'password' || normalized == 'totp' ||
        normalized.startsWith('otp') || normalized.startsWith('timeotp');
  }

  @override
  BigInt? crateApiAcceptedMutationRevision({
    required frb.BridgeSaveState result,
  }) =>
      result.phase == frb.BridgeSavePhase.dirty && result.revision > BigInt.zero
      ? result.revision
      : null;

  frb.BridgeDraftFieldCheck crateApiCheckDraftField({
    required String name,
    required int bytes,
    required bool blank,
    required bool isNew,
  }) {
    if (bytes > 8192) return frb.BridgeDraftFieldCheck.tooLong;
    if (name == 'Title' && blank)
      return frb.BridgeDraftFieldCheck.titleRequired;
    if (name == 'otp' && isNew && blank) return frb.BridgeDraftFieldCheck.omit;
    return frb.BridgeDraftFieldCheck.keep;
  }

  @override
  List<frb.BridgeTemplateField> crateApiEntryTemplateFields({
    required frb.BridgeEntryTemplate template,
  }) {
    final fields = switch (template) {
      frb.BridgeEntryTemplate.login => [
        'Title',
        'UserName',
        'Password',
        'URL',
        'Notes',
      ],
      frb.BridgeEntryTemplate.secureNote => ['Title', 'Notes'],
      frb.BridgeEntryTemplate.bankCard => [
        'Title',
        '持卡人',
        '卡号',
        '有效期',
        '安全码',
        'Notes',
      ],
      frb.BridgeEntryTemplate.identity => [
        'Title',
        '姓名',
        '证件号码',
        '出生日期',
        'Notes',
      ],
      frb.BridgeEntryTemplate.server => [
        'Title',
        'UserName',
        'Password',
        '主机',
        '端口',
        '私钥',
        'Notes',
      ],
    };
    return [
      for (final name in fields)
        frb.BridgeTemplateField(
          name: name,
          protected: ['Password', '卡号', '安全码', '证件号码', '私钥'].contains(name),
        ),
    ];
  }

  @override
  BigInt crateApiCreateDocumentHost() => BigInt.two;

  @override
  void crateApiCloseDocumentHost({required BigInt hostHandle}) {}

  @override
  BigInt crateApiPrepareUnlockAttempt({
    required BigInt hostHandle,
    required BigInt sourceHandle,
  }) => BigInt.one;

  @override
  void crateApiClaimUnlockAttempt({
    required BigInt hostHandle,
    required BigInt sourceHandle,
    required BigInt attempt,
    required BigInt sessionHandle,
    required BigInt epoch,
  }) {}

  @override
  void crateApiCloseUnlockAttempt({
    required BigInt hostHandle,
    required BigInt sourceHandle,
    required BigInt attempt,
  }) {}

  void crateApiLockVaultSessions({required BigInt hostHandle}) {}

  @override
  Future<frb.BridgeUnlockWorkflowResult> crateApiRunUnlockWorkflow({
    required frb.BridgeWindowSelection window,
    required bool usingPassword,
    required FutureOr<frb.BridgeUnlockPreflight> Function() refreshSource,
    required FutureOr<frb.BridgeUnlockPreflight> Function() prepareSource,
    required FutureOr<frb.BridgeRecoveryDisposition?> Function() readRecovery,
    required FutureOr<frb.BridgeUnlockStepResult> Function(frb.BridgeUnlockStep) perform,
    required FutureOr<bool> Function() isCurrent,
  }) => _runTrackedUnlockWorkflow(
    window: window, usingPassword: usingPassword, refreshSource: refreshSource,
    prepareSource: prepareSource, readRecovery: readRecovery, perform: perform,
    isCurrent: isCurrent,
  );

  Future<frb.BridgeUnlockWorkflowResult> _runTrackedUnlockWorkflow({
    required frb.BridgeWindowSelection window,
    _SyntheticDocumentSourceOwner? document,
    required bool usingPassword,
    required FutureOr<frb.BridgeUnlockPreflight> Function() refreshSource,
    required FutureOr<frb.BridgeUnlockPreflight> Function() prepareSource,
    required FutureOr<frb.BridgeRecoveryDisposition?> Function() readRecovery,
    required FutureOr<frb.BridgeUnlockStepResult> Function(frb.BridgeUnlockStep) perform,
    required FutureOr<bool> Function() isCurrent,
  }) async {
    final owner = window as _SyntheticWindowSelection;
    if (!await isCurrent() || !owner.permitsAuthentication()) {
      return frb.BridgeUnlockWorkflowResult.cancelled;
    }
    final generation = owner._authenticationEpoch += BigInt.one;
    owner._authentication = null;
    final selection = owner._selected;
    frb.BridgeDocumentSource? expected;
    bool documentIsCurrent() => expected == null || identical(document?.current(), expected);
    bool currentAuthorization() => owner._authenticationEpoch == generation &&
        owner._selected == selection && !owner._pending && !owner._interrupted;
    Future<bool> current() async => await isCurrent() && currentAuthorization() && documentIsCurrent();
    void finishAuthentication() {
      if (owner._authentication == generation) {
        owner._authentication = null;
      }
    }

    Future<frb.BridgeUnlockStepResult> trackedStep(frb.BridgeUnlockStep step) async {
      if (step == frb.BridgeUnlockStep.closeFailedSource) {
        final source = expected;
        if (source != null && currentAuthorization() && documentIsCurrent()) {
          try {
            document!._closeActive(source.host);
          } catch (_) {
            owner.recordLockReceipt(confirmed: false);
            return frb.BridgeUnlockStepResult.interrupted;
          }
        }
        return frb.BridgeUnlockStepResult.done;
      }
      final authenticating = switch (step) {
        frb.BridgeUnlockStep.authenticateReadOnly ||
        frb.BridgeUnlockStep.authenticateWithWriter ||
        frb.BridgeUnlockStep.authenticateRecovery => true,
        _ => false,
      };
      if (authenticating) {
        if (!currentAuthorization() || !documentIsCurrent()) {
          return frb.BridgeUnlockStepResult.cancelled;
        }
        owner._authentication = generation;
      }
      final publishing = step == frb.BridgeUnlockStep.publishOrdinary ||
          step == frb.BridgeUnlockStep.publishRecovery;
      if (publishing && (!currentAuthorization() || !documentIsCurrent())) {
        return frb.BridgeUnlockStepResult.cancelled;
      }
      final reply = await perform(step);
      if (reply == frb.BridgeUnlockStepResult.interrupted && currentAuthorization() && documentIsCurrent()) {
        owner.recordLockReceipt(confirmed: false);
      }
      if (publishing || (authenticating && reply != frb.BridgeUnlockStepResult.done)) {
        finishAuthentication();
      }
      return reply;
    }

    try {
      final result = await _runSyntheticUnlockWorkflow(
        usingPassword: usingPassword,
        refreshSource: refreshSource,
        prepareSource: () async {
          if (document != null) {
            expected = document.current();
            if (expected?.selection != selection) return frb.BridgeUnlockPreflight.cancelled;
          }
          return prepareSource();
        },
        readRecovery: readRecovery,
        perform: trackedStep,
        isCurrent: current,
      );
      return owner._authenticationEpoch == generation && owner._interrupted
          ? frb.BridgeUnlockWorkflowResult.retirementUnconfirmed : result;
    } finally {
      finishAuthentication();
    }
  }

  Future<frb.BridgeUnlockWorkflowResult> _runSyntheticUnlockWorkflow({
    required bool usingPassword,
    required FutureOr<frb.BridgeUnlockPreflight> Function() refreshSource,
    required FutureOr<frb.BridgeUnlockPreflight> Function() prepareSource,
    required FutureOr<frb.BridgeRecoveryDisposition?> Function() readRecovery,
    required FutureOr<frb.BridgeUnlockStepResult> Function(frb.BridgeUnlockStep) perform,
    required FutureOr<bool> Function() isCurrent,
  }) async {
    const done = frb.BridgeUnlockStepResult.done;
    const cancelled = frb.BridgeUnlockWorkflowResult.cancelled;
    const failed = frb.BridgeUnlockWorkflowResult.failed;
    const conflict = frb.BridgeUnlockStepResult.conflict;
    const interrupted = frb.BridgeUnlockStepResult.interrupted;
    const cancelledReply = frb.BridgeUnlockStepResult.cancelled;
    Future<frb.BridgeUnlockWorkflowResult> reject(frb.BridgeUnlockWorkflowResult outcome) async =>
        await perform(frb.BridgeUnlockStep.rejectReceipt) == done ? outcome : failed;
    Future<frb.BridgeUnlockWorkflowResult> fail(frb.BridgeUnlockStepResult reply) async {
      if (usingPassword && reply != frb.BridgeUnlockStepResult.interrupted) {
        await perform(frb.BridgeUnlockStep.closeFailedSource);
      }
      return failed;
    }
    if (!await isCurrent()) return cancelled;
    final refreshed = await refreshSource();
    if (!await isCurrent() || refreshed == frb.BridgeUnlockPreflight.cancelled) return cancelled;
    if (refreshed == frb.BridgeUnlockPreflight.failed) return failed;
    final prepared = await prepareSource();
    if (!await isCurrent() || prepared == frb.BridgeUnlockPreflight.cancelled) return cancelled;
    if (prepared == frb.BridgeUnlockPreflight.failed) return failed;
    final hasRecoveryAuthentication = prepared == frb.BridgeUnlockPreflight.recoveryReady;
    if (!usingPassword) {
      final metadata = await perform(frb.BridgeUnlockStep.prepareQuickMetadata);
      if (!await isCurrent()) return cancelled;
      if (metadata != done) return fail(metadata);
    }
    var rechecking = false;
    var restoring = false;
    while (true) {
      final state = await readRecovery();
      if (!await isCurrent()) return cancelled;
      if (state == null) return fail(frb.BridgeUnlockStepResult.failed);
      final action = crateApiPlanUnlockRecovery(
        disposition: state,
        canAuthenticateRecovery: usingPassword && hasRecoveryAuthentication,
        recheckingAuthenticationConflict: rechecking,
      );
      restoring = action == frb.BridgeUnlockRecoveryAction.resumeSubmittedSave;
      switch (action) {
        case frb.BridgeUnlockRecoveryAction.authenticate:
          break;
        case frb.BridgeUnlockRecoveryAction.retireSavedRecord:
          final reply = await perform(frb.BridgeUnlockStep.retireSavedRecovery);
          if (reply == interrupted) return frb.BridgeUnlockWorkflowResult.failed;
          if (!await isCurrent()) return cancelled;
          if (reply != done) return fail(reply);
        case frb.BridgeUnlockRecoveryAction.reportExternalConflict:
          return frb.BridgeUnlockWorkflowResult.externalModification;
        case frb.BridgeUnlockRecoveryAction.reportAuthenticationConflict:
          return fail(conflict);
        case frb.BridgeUnlockRecoveryAction.requirePassword:
          if (!usingPassword) return frb.BridgeUnlockWorkflowResult.requirePassword;
          await perform(frb.BridgeUnlockStep.closeFailedSource);
          return frb.BridgeUnlockWorkflowResult.recoveryUnavailable;
        case frb.BridgeUnlockRecoveryAction.resumeSubmittedSave:
          final reply = await perform(frb.BridgeUnlockStep.authorizeRecovery);
          if (!await isCurrent() || reply == frb.BridgeUnlockStepResult.cancelled) return cancelled;
          if (reply != done) return fail(reply);
      }
      final reply = await perform(restoring
          ? frb.BridgeUnlockStep.authenticateRecovery
          : frb.BridgeUnlockStep.authenticateWithWriter);
      if (!await isCurrent()) {
        if (reply == done && await perform(frb.BridgeUnlockStep.rejectReceipt) != done) return failed;
        if (reply == frb.BridgeUnlockStepResult.interrupted) return failed;
        if (reply != done && await perform(frb.BridgeUnlockStep.closeFailedSource) != done) return failed;
        return cancelled;
      }
      if (reply == done) break;
      if (reply != conflict || !restoring) return fail(reply);
      rechecking = true;
    }
    final publication = await perform(restoring
        ? frb.BridgeUnlockStep.publishRecovery : frb.BridgeUnlockStep.publishOrdinary);
    final stillCurrent = await isCurrent();
    if (publication != done || !stillCurrent) {
      if (await perform(frb.BridgeUnlockStep.rejectReceipt) != done) return failed;
      if (!stillCurrent && publication != frb.BridgeUnlockStepResult.interrupted) return cancelled;
      return publication == done || publication == frb.BridgeUnlockStepResult.cancelled
          ? cancelled : fail(publication);
    }
    if (restoring) {
      final save = await perform(frb.BridgeUnlockStep.resumeSave);
      if (save == cancelledReply || !await isCurrent()) {
        return reject(save == interrupted ? failed : cancelled);
      }
      if (save == conflict) {
        final decision = await perform(frb.BridgeUnlockStep.reportSaveConflict);
        if (decision != done || !await isCurrent()) {
          return reject(decision == cancelledReply || decision == done ? cancelled : failed);
        }
      } else if (save != done && save != frb.BridgeUnlockStepResult.failed) {
        return reject(failed);
      }
    }
    final result = await perform(frb.BridgeUnlockStep.finishPresentation);
    if (result == cancelledReply || !await isCurrent()) {
      return reject(result == interrupted ? failed : cancelled);
    }
    if (result != done &&
        (result != frb.BridgeUnlockStepResult.recoveredPresentationFailed || !restoring)) {
      return reject(failed);
    }
    return result == done ? frb.BridgeUnlockWorkflowResult.published : failed;
  }

  frb.BridgeUnlockRecoveryAction crateApiPlanUnlockRecovery({
    required frb.BridgeRecoveryDisposition disposition,
    required bool canAuthenticateRecovery,
    required bool recheckingAuthenticationConflict,
  }) {
    return switch (disposition) {
      frb.BridgeRecoveryDisposition.alreadySaved =>
        frb.BridgeUnlockRecoveryAction.retireSavedRecord,
      frb.BridgeRecoveryDisposition.conflict =>
        frb.BridgeUnlockRecoveryAction.reportExternalConflict,
      _ when recheckingAuthenticationConflict =>
        frb.BridgeUnlockRecoveryAction.reportAuthenticationConflict,
      frb.BridgeRecoveryDisposition.none =>
        frb.BridgeUnlockRecoveryAction.authenticate,
      frb.BridgeRecoveryDisposition.unsaved when canAuthenticateRecovery =>
        frb.BridgeUnlockRecoveryAction.resumeSubmittedSave,
      frb.BridgeRecoveryDisposition.unsaved =>
        frb.BridgeUnlockRecoveryAction.requirePassword,
    };
  }

  @override
  int crateApiIdleLockRemainingMs({
    required int elapsedMs,
    required int timeoutMs,
  }) => (timeoutMs - elapsedMs).clamp(0, timeoutMs);

  @override
  frb.BridgeClipboardWindow crateApiPrepareClipboardWindow({
    required BigInt now,
    int? lifetime,
    BigInt? notBefore,
    BigInt? notAfter,
  }) {
    final seconds = lifetime ?? 30;
    if (![15, 30, 60].contains(seconds) ||
        (notBefore == null) != (notAfter == null) ||
        (notBefore != null && (notBefore > now || notAfter! <= now))) {
      throw frb.BridgeReadError.invalidArgument;
    }
    final deadline = now + BigInt.from(seconds);
    return frb.BridgeClipboardWindow(
      notBefore: notBefore ?? now,
      notAfter: notAfter != null && notAfter < deadline ? notAfter : deadline,
    );
  }

  frb.BridgeQuickUnlockState quickState(
    Map<String, dynamic> raw,
    BigInt host,
    BigInt source,
  ) => frb.BridgeQuickUnlockState(
    host: BigInt.from(raw['host'] as int? ?? host.toInt()),
    source: BigInt.from(raw['source'] as int? ?? source.toInt()),
    enabled: raw['enabled'] == true,
    canEnable: raw['canEnable'] == true,
    canDisable: raw['canDisable'] == true,
    canAuthenticate: raw['canAuthenticate'] == true,
  );
  Future<Map<String, dynamic>> quickCall(
    String method,
    Map<String, dynamic> args,
  ) async {
    try {
      return (await coreChannel.invokeMapMethod<String, dynamic>(
        method,
        args,
      ))!;
    } on PlatformException catch (error) {
      throw frb.BridgeQuickUnlockError.values.firstWhere(
        (value) => value.name == error.code,
        orElse: () => frb.BridgeQuickUnlockError.internal,
      );
    }
  }

  @override
  Future<frb.BridgeQuickUnlockState> crateApiQueryVaultQuickUnlock({
    required BigInt hostHandle,
    required BigInt sourceHandle,
    BigInt? sessionHandle,
    BigInt? epoch,
  }) async {
    final raw = await quickCall('syntheticQueryQuickUnlock', {
      'host': hostHandle.toInt(),
      'source': sourceHandle.toInt(),
      'handle': sessionHandle?.toInt(),
      'epoch': epoch?.toInt(),
    });
    return quickState(raw, hostHandle, sourceHandle);
  }

  @override
  Future<frb.BridgeQuickUnlockState> crateApiConfigureVaultQuickUnlock({
    required BigInt hostHandle,
    required BigInt sourceHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required BigInt operation,
    required bool enabled,
    required bool authenticatorAvailable,
    String? presentation,
  }) async {
    Future<frb.BridgeQuickUnlockState> read() => crateApiQueryVaultQuickUnlock(
      hostHandle: hostHandle, sourceHandle: sourceHandle,
      sessionHandle: sessionHandle, epoch: epoch,
    );
    final before = await read();
    if (enabled ? !before.canEnable || !authenticatorAvailable : !before.canDisable) {
      throw frb.BridgeQuickUnlockError.conflict;
    }
    late frb.BridgeQuickUnlockError failure;
    try {
      final raw = await quickCall(
        enabled ? 'syntheticEnableQuickUnlock' : 'syntheticDisableQuickUnlock',
        {
          'host': hostHandle.toInt(), 'source': sourceHandle.toInt(),
          'handle': sessionHandle.toInt(), 'epoch': epoch.toInt(),
          'operation': operation.toInt(),
          if (presentation != null) 'presentation': presentation,
        },
      );
      final state = quickState(raw, hostHandle, sourceHandle);
      if (state.enabled == enabled) return state;
      failure = frb.BridgeQuickUnlockError.uncertain;
    } on frb.BridgeQuickUnlockError catch (e) {
      if ({
        frb.BridgeQuickUnlockError.cancelled, frb.BridgeQuickUnlockError.invalidHandle,
        frb.BridgeQuickUnlockError.locked, frb.BridgeQuickUnlockError.staleEpoch,
      }.contains(e)) rethrow;
      failure = e;
    }
    final state = await read();
    if (state.enabled == enabled) return state;
    throw failure;
  }

  @override
  Future<void> crateApiCancelVaultQuickUnlock({
    required BigInt hostHandle,
    required BigInt sourceHandle,
    required BigInt operation,
  }) async {
    await quickCall('syntheticCancelQuickUnlock', {
      'host': hostHandle.toInt(),
      'source': sourceHandle.toInt(),
      'operation': operation.toInt(),
    });
  }

  @override
  Future<frb.BridgeVaultUnlock> crateApiQuickUnlockVault({
    required BigInt hostHandle,
    required BigInt sourceHandle,
    required bool requestEditable,
    required BigInt unlockAttempt,
  }) async {
    final raw = await quickCall('syntheticQuickUnlock', {
      'host': hostHandle.toInt(),
      'source': sourceHandle.toInt(),
      'requestEditable': requestEditable,
      'unlockAttempt': unlockAttempt.toInt(),
    });
    return frb.BridgeVaultUnlock(
      host: BigInt.from(raw['host'] as int),
      source: sourceHandle,
      sessionHandle: BigInt.from(raw['handle'] as int),
      epoch: BigInt.from(raw['epoch'] as int),
      editable: raw['editable'] as bool,
      vaultName: raw['vaultName'] as String?,
    );
  }

  @override
  Future<frb.BridgeVaultCreationReceipt> crateApiPrepareVaultCreation({
    required BigInt hostHandle,
    required BigInt registration,
    required String title,
    required String password,
  }) async {
    await coreChannel.invokeMethod<void>('syntheticPrepareVaultCreation', {
      'host': hostHandle.toInt(),
      'registration': registration.toInt(),
      'title': title,
      'password': password,
    });
    return frb.BridgeVaultCreationReceipt(
      host: hostHandle,
      request: BigInt.from(101),
      registration: registration,
      phase: frb.BridgeVaultCreationPhase.readyToCreate,
    );
  }

  @override
  Future<frb.BridgeVaultCreationReceipt> crateApiRunVaultCreation({
    required BigInt hostHandle,
    required BigInt request,
    required BigInt registration,
    required bool reconcile,
  }) async {
    Map<String, dynamic>? raw;
    try {
      raw = await coreChannel.invokeMapMethod<String, dynamic>(
        'syntheticRunVaultCreation',
        {
          'host': hostHandle.toInt(),
          'request': request.toInt(),
          'registration': registration.toInt(),
          'reconcile': reconcile,
        },
      );
    } on PlatformException catch (error) {
      throw switch (error.code) {
        'core_4' => frb.BridgeVaultCreationError.staleEpoch,
        'core_10' => frb.BridgeVaultCreationError.conflict,
        'core_13' => frb.BridgeVaultCreationError.storageUnavailable,
        _ => frb.BridgeVaultCreationError.commitUncertain,
      };
    }
    return frb.BridgeVaultCreationReceipt(
      host: hostHandle,
      request: request,
      registration: registration,
      phase: raw?['readyToCreate'] == true
          ? frb.BridgeVaultCreationPhase.readyToCreate
          : frb.BridgeVaultCreationPhase.created,
    );
  }

  Future<void> crateApiCancelVaultCreation({
    required BigInt hostHandle,
    required BigInt request,
  }) async {
    await coreChannel.invokeMethod<void>('syntheticCancelVaultCreation', {
      'host': hostHandle.toInt(),
      'request': request.toInt(),
    });
  }

  @override
  Future<frb.BridgeRecoveryDisposition?> crateApiRunScopedRecovery({
    required frb.BridgeRecoveryDirectoryTask task, String? selection,
    required bool needsRefresh, required FutureOr<frb.BridgeRecoveryDirectoryBorrow> Function(String) refresh,
    required FutureOr<frb.BridgeRecoveryDirectoryBorrow> Function(String) borrow,
    required FutureOr<bool> Function() release, required FutureOr<bool> Function() current,
  }) async {
    const stale = frb.BridgeRecoveryDirectoryError.stale;
    const unavailable = frb.BridgeRecoveryDirectoryError.unavailable;
    const uncertain = frb.BridgeRecoveryDirectoryError.uncertain;
    final inspect = task == frb.BridgeRecoveryDirectoryTask.inspect;
    try {
      if (selection == null || !await current()) throw stale;
      if (inspect && needsRefresh) {
        final snapshot = await refresh(selection);
        if (!await current() || snapshot.error == 'core_4') throw stale;
        if (snapshot.error != null) throw snapshot.canReselect ? frb.BridgeRecoveryDirectoryError.borrowFailed : unavailable;
      }
      final reply = await borrow(selection);
      final grant = reply.grant;
      if (grant == null) {
        if (!await current() || reply.error == 'core_4') throw stale;
        if (inspect && !reply.canReselect) throw unavailable;
        throw frb.BridgeRecoveryDirectoryError.borrowFailed;
      }
      var dispatched = false;
      try {
        if (!await current()) throw stale;
        if ([grant.host, grant.source, grant.registration].any((id) => id <= BigInt.zero)) {
          throw inspect ? unavailable : frb.BridgeRecoveryDirectoryError.invalidScope;
        }
        if (grant.selection != selection) throw stale;
        dispatched = true;
        if (inspect) {
          final read = await crateApiQueryRecoveryState(
            hostHandle: grant.host, sourceHandle: grant.source, registration: grant.registration);
          if (read.host != grant.host || read.source != grant.source ||
              read.registration != grant.registration || read.sourceEpoch <= BigInt.zero) throw unavailable;
          return read.disposition;
        }
        final removed = await crateApiCleanupSavedRecovery(
          hostHandle: grant.host, sourceHandle: grant.source, registration: grant.registration);
        if (removed.host != grant.host || removed.source != grant.source ||
            removed.registration != grant.registration || removed.sourceEpoch <= BigInt.zero) throw uncertain;
        return null;
      } on frb.BridgeRecoveryDirectoryError {
        rethrow;
      } on frb.BridgeRecoveryStateError catch (issue) {
        if (const {frb.BridgeRecoveryStateError.invalidHandle, frb.BridgeRecoveryStateError.locked,
          frb.BridgeRecoveryStateError.staleEpoch}.contains(issue)) throw stale;
        throw unavailable;
      } on frb.BridgeRecoveryCleanupError catch (issue) {
        throw switch (issue) {
          frb.BridgeRecoveryCleanupError.conflict => frb.BridgeRecoveryDirectoryError.conflict,
          frb.BridgeRecoveryCleanupError.storageUnavailable => frb.BridgeRecoveryDirectoryError.storageUnavailable,
          frb.BridgeRecoveryCleanupError.notFound => frb.BridgeRecoveryDirectoryError.notFound,
          frb.BridgeRecoveryCleanupError.resourceLimit => frb.BridgeRecoveryDirectoryError.resourceLimit,
          frb.BridgeRecoveryCleanupError.recoveryRequired => frb.BridgeRecoveryDirectoryError.recoveryRequired,
          frb.BridgeRecoveryCleanupError.invalidArgument => frb.BridgeRecoveryDirectoryError.invalidScope,
          frb.BridgeRecoveryCleanupError.locked || frb.BridgeRecoveryCleanupError.invalidHandle ||
            frb.BridgeRecoveryCleanupError.staleEpoch => stale,
          _ => uncertain,
        };
      } catch (_) {
        throw inspect ? unavailable : uncertain;
      } finally {
        final withdrawn = await release();
        if (!withdrawn && !inspect) throw uncertain;
        if (!await current()) throw dispatched && !inspect ? uncertain : stale;
        if (!withdrawn) throw unavailable;
      }
    } on frb.BridgeRecoveryDirectoryError catch (issue) {
      if (task == frb.BridgeRecoveryDirectoryTask.retireForUnlock && issue != uncertain) {
        if (!await current() || issue == stale) throw stale;
        throw frb.BridgeRecoveryDirectoryError.unlockUnavailable;
      }
      rethrow;
    }
  }

  Future<frb.BridgeRecoveryState> crateApiQueryRecoveryState({
    required BigInt hostHandle,
    required BigInt sourceHandle,
    required BigInt registration,
  }) async {
    final disposition = await coreChannel.invokeMethod<int>(
      'syntheticRecoveryState',
      {
        'host': hostHandle.toInt(),
        'source': sourceHandle.toInt(),
        'registration': registration.toInt(),
      },
    );
    return frb.BridgeRecoveryState(
      host: hostHandle,
      source: sourceHandle,
      registration: registration,
      sourceEpoch: BigInt.one,
      disposition: switch (disposition) {
        1 => frb.BridgeRecoveryDisposition.unsaved,
        2 => frb.BridgeRecoveryDisposition.alreadySaved,
        3 => frb.BridgeRecoveryDisposition.conflict,
        _ => frb.BridgeRecoveryDisposition.none,
      },
    );
  }

  @override
  Future<frb.BridgeVaultUnlock> crateApiUnlockVault({
    required BigInt hostHandle,
    required BigInt sourceHandle,
    required BigInt unlockAttempt,
    required String password,
    required bool requestEditable,
  }) async {
    final scope = await coreChannel.invokeMapMethod<String, dynamic>(
      'testUnlockSelection',
    );
    Map<String, dynamic>? raw;
    try {
      raw = await coreChannel.invokeMapMethod<String, dynamic>('unlock', {
        'selection': scope?['selection'] ?? 'synthetic',
        'password': password,
        'restore': false,
        'unlockAttempt': unlockAttempt.toInt(),
      });
    } on PlatformException catch (e) {
      if (e.code == 'core_5') throw frb.BridgeUnlockError.authenticationFailed;
      rethrow;
    }
    if (raw == null) throw frb.BridgeUnlockError.invalidDatabase;
    return frb.BridgeVaultUnlock(
      host: BigInt.from(raw['host'] as int),
      source: sourceHandle,
      sessionHandle: BigInt.from(raw['handle'] as int),
      epoch: BigInt.from(raw['epoch'] as int),
      editable: raw['editable'] as bool,
      vaultName: raw['vaultName'] as String?,
    );
  }

  Future<void> crateApiAbandonVaultUnlock({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
  }) async {
    await coreChannel.invokeMethod<void>('abandonUnlock', {
      'host': hostHandle.toInt(),
      'handle': sessionHandle.toInt(),
      'epoch': epoch.toInt(),
    });
  }

  @override
  Future<frb.BridgeRecoveryUnlock> crateApiRestoreVault({
    required BigInt hostHandle,
    required BigInt sourceHandle,
    required BigInt registration,
    required String password,
  }) async {
    final scope = await coreChannel.invokeMapMethod<String, dynamic>(
      'testUnlockSelection',
    );
    Map<String, dynamic>? raw;
    try {
      raw = await coreChannel.invokeMapMethod<String, dynamic>('unlock', {
        'selection': scope?['selection'] ?? 'synthetic',
        'password': password,
        'restore': true,
      });
    } on PlatformException catch (e) {
      if (e.code == 'core_5')
        throw frb.BridgeRecoveryUnlockError.authenticationFailed;
      if (e.code == 'core_10') throw frb.BridgeRecoveryUnlockError.conflict;
      if (e.code == 'core_13')
        throw frb.BridgeRecoveryUnlockError.storageUnavailable;
      if (e.code == 'core_15')
        throw frb.BridgeRecoveryUnlockError.commitUncertain;
      rethrow;
    }
    if (raw == null) throw frb.BridgeRecoveryUnlockError.invalidDatabase;
    return frb.BridgeRecoveryUnlock(
      host: BigInt.from(raw['host'] as int),
      source: sourceHandle,
      sessionHandle: BigInt.from(raw['handle'] as int),
      epoch: BigInt.from(raw['epoch'] as int),
      vaultName: raw['vaultName'] as String?,
      writer: BigInt.from(raw['writer'] as int? ?? 19),
      authority: BigInt.from(raw['authority'] as int? ?? 23),
      registration: BigInt.from(
        raw['registration'] as int? ?? registration.toInt(),
      ),
    );
  }

  Future<frb.BridgeEditingAuthorization> crateApiAuthorizeVaultEditing({
    required BigInt hostHandle,
    required BigInt sourceHandle,
    required BigInt registration,
    required BigInt sessionHandle,
    required BigInt epoch,
    required BigInt expectedRevision,
    BigInt? previousWriter,
    BigInt? previousAuthority,
  }) async {
    try {
      await coreChannel.invokeMethod<void>(
        'syntheticTypedEditingAuthorization',
        {
          'host': hostHandle.toInt(),
          'source': sourceHandle.toInt(),
          'registration': registration.toInt(),
          'handle': sessionHandle.toInt(),
          'epoch': epoch.toInt(),
          'revision': expectedRevision.toInt(),
        },
      );
    } on PlatformException catch (e) {
      if (e.code == 'core_10')
        throw frb.BridgeEditingAuthorizationError.conflict;
      rethrow;
    }
    return frb.BridgeEditingAuthorization(
      host: hostHandle,
      source: sourceHandle,
      registration: registration,
      sessionHandle: sessionHandle,
      epoch: epoch,
      writer: previousWriter ?? BigInt.from(17),
      authority: BigInt.from(23),
      revision: expectedRevision,
      savedRevision: expectedRevision,
      sourceEpoch: BigInt.one,
      reusedWriter: previousWriter != null,
    );
  }

  Future<void> crateApiConfirmEditingAuthorization({
    required BigInt hostHandle,
    required BigInt sourceHandle,
    required BigInt registration,
    required BigInt sessionHandle,
    required BigInt epoch,
    required BigInt writer,
    required BigInt authority,
  }) async {}
  Future<void> crateApiAbandonEditingAuthorization({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required BigInt writer,
    required BigInt authority,
    required bool reusedWriter,
  }) async {}

  Future<frb.BridgeAttachmentExportResult> crateApiExportEntryAttachment({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required BigInt registration,
    required String entryId,
    required String attachmentName,
    required BigInt expectedRevision,
  }) async {
    try {
      await coreChannel.invokeMethod<void>('syntheticTypedAttachmentExport', {
        'host': hostHandle.toInt(),
        'handle': sessionHandle.toInt(),
        'epoch': epoch.toInt(),
        'registration': registration.toInt(),
        'id': entryId,
        'name': attachmentName,
        'revision': expectedRevision.toInt(),
      });
    } on PlatformException catch (e) {
      if (e.code == 'core_10') throw frb.BridgeAttachmentExportError.conflict;
      rethrow;
    }
    return frb.BridgeAttachmentExportResult(
      host: hostHandle,
      sessionHandle: sessionHandle,
      epoch: epoch,
      registration: registration,
      revision: expectedRevision,
    );
  }

  Future<frb.BridgeRecoveryCleanupResult> crateApiCleanupSavedRecovery({
    required BigInt hostHandle,
    required BigInt sourceHandle,
    required BigInt registration,
  }) async {
    try {
      await coreChannel.invokeMethod<void>('syntheticTypedRecoveryCleanup', {
        'host': hostHandle.toInt(),
        'source': sourceHandle.toInt(),
        'registration': registration.toInt(),
      });
    } on PlatformException catch (e) {
      if (e.code == 'core_10') throw frb.BridgeRecoveryCleanupError.conflict;
      rethrow;
    }
    return frb.BridgeRecoveryCleanupResult(
      host: hostHandle,
      source: sourceHandle,
      registration: registration,
      sourceEpoch: BigInt.from(2),
    );
  }

  Future<void> crateApiAbandonRecoveryUnlock({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required BigInt writer,
  }) async {
    try {
      await coreChannel.invokeMethod<void>('abandonRecoveryUnlock', {
        'host': hostHandle.toInt(),
        'handle': sessionHandle.toInt(),
        'epoch': epoch.toInt(),
        'writer': writer.toInt(),
      });
    } on PlatformException catch (error) {
      if (error.code == 'core_2') {
        throw frb.BridgeRecoveryUnlockError.invalidHandle;
      }
      rethrow;
    }
  }

  final safeSaveExpectedRevisions = <BigInt>[];
  @override
  Future<frb.BridgeSessionConnection> crateApiProbeVaultSessionConnection({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
  }) async {
    try {
      final state = await crateApiHostStateTyped(hostHandle: hostHandle);
      final active = state.sessions.any((session) =>
          session.handle == sessionHandle && session.epoch == epoch && session.unlocked);
      return active ? frb.BridgeSessionConnection.active : frb.BridgeSessionConnection.retired;
    } on frb.BridgeReadError catch (error) {
      return switch (error) {
        frb.BridgeReadError.invalidHandle || frb.BridgeReadError.locked || frb.BridgeReadError.staleEpoch =>
          frb.BridgeSessionConnection.retired,
        _ => frb.BridgeSessionConnection.interrupted,
      };
    }
  }

  @override
  Future<frb.BridgeHostState> crateApiHostStateTyped({
    required BigInt hostHandle,
  }) async {
    String? raw;
    try {
      raw = await coreChannel.invokeMethod<String>('snapshot');
    } on PlatformException catch (error) {
      if (error.code == 'synthetic_host_locked')
        throw frb.BridgeReadError.locked;
      throw frb.BridgeReadError.internal;
    }
    final state = raw == null ? null : jsonDecode(raw) as Map;
    return frb.BridgeHostState(
      generation: BigInt.from((state?['generation'] as int?) ?? 0),
      sessions: [
        for (final session
            in (state?['sessions'] as List? ??
                [
                  {'handle': 1, 'epoch': 1, 'unlocked': true},
                ]))
          frb.BridgeHostSession(
            handle: BigInt.from(session['handle'] as int),
            epoch: BigInt.from(session['epoch'] as int),
            unlocked: session['unlocked'] as bool,
          ),
      ],
    );
  }

  @override
  Future<List<String>> crateApiQueryTagCatalog({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
  }) async =>
      await coreChannel.invokeListMethod<String>('tagCatalog', {
        'host': hostHandle.toInt(),
        'handle': sessionHandle.toInt(),
        'epoch': epoch.toInt(),
      }) ??
      const [];

  @override
  Future<frb.BridgeEntryPage> crateApiQueryEntryPage({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required BigInt offset,
    required frb.BridgeEntryQuery query,
  }) => _queryFixtureEntryPage(
    hostHandle: hostHandle, sessionHandle: sessionHandle, epoch: epoch,
    offset: offset, query: query,
  );

  @override
  Future<frb.BridgeEntryPage> crateApiQueryFavoriteEntryPage({
    required String directory,
    required frb.BridgeMetadataScope scope,
    required FutureOr<String?> Function() legacy,
    required BigInt offset,
    required String search,
    required frb.BridgeEntryOrder order,
    required bool descending,
  }) async {
    final raw = await legacy();
    final state = raw == null ? null : jsonDecode(raw) as Map?;
    return _queryFixtureEntryPage(
      hostHandle: scope.host, sessionHandle: scope.session, epoch: scope.epoch,
      offset: offset,
      query: frb.BridgeEntryQuery(
        kind: frb.BridgeEntryQueryKind.all,
        value: '',
        workspace: frb.BridgeWorkspaceEntryOptions(
          search: search, order: order, descending: descending,
        ),
      ),
      favorites: (state?['favorites'] as List?)?.cast<String>().toSet() ?? {},
    );
  }

  Future<frb.BridgeEntryPage> _queryFixtureEntryPage({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required BigInt offset,
    required frb.BridgeEntryQuery query,
    Set<String>? favorites,
  }) async {
    final options = query.workspace;
    // Route the combined request through the synthetic fixture's page methods.
    final (kind, value) = switch (options) {
      frb.BridgeWorkspaceEntryOptions(:final search) when search.isNotEmpty =>
        (frb.BridgeEntryQueryKind.search, search),
      frb.BridgeWorkspaceEntryOptions(tag: final String tag) =>
        (frb.BridgeEntryQueryKind.tag, tag),
      frb.BridgeWorkspaceEntryOptions(group: final String group) =>
        (frb.BridgeEntryQueryKind.group, group),
      null => (query.kind, query.value),
      _ => (frb.BridgeEntryQueryKind.all, ''),
    };
    Future<Map?> readFixturePage(int offset) async {
      try {
        final raw = await coreChannel.invokeMethod<String>(
          switch (kind) {
            frb.BridgeEntryQueryKind.all => 'page',
            frb.BridgeEntryQueryKind.search => 'search',
            frb.BridgeEntryQueryKind.group => 'groupPage',
            frb.BridgeEntryQueryKind.tag => 'tagPage',
          },
          {
            'host': hostHandle.toInt(),
            'handle': sessionHandle.toInt(),
            'epoch': epoch.toInt(),
            'offset': offset,
            'query': kind == frb.BridgeEntryQueryKind.search
                ? value
                : '',
            if (kind == frb.BridgeEntryQueryKind.group)
              'group': value,
            if (kind == frb.BridgeEntryQueryKind.tag) 'tag': value,
          },
        );
        return raw == null ? null : jsonDecode(raw) as Map;
      } on PlatformException catch (error) {
        if (error.code == 'synthetic_page_transport')
          throw StateError('synthetic transport failure');
        if (error.code == 'synthetic_page_locked')
          throw frb.BridgeReadError.locked;
        throw frb.BridgeReadError.internal;
      }
    }

    final state = await readFixturePage(favorites == null ? offset.toInt() : 0);
    final entries = List<Map>.from(state?['entries'] as List? ?? []);
    if (favorites != null) {
      final total = state?['total'] as int? ?? 0;
      var next = entries.length;
      entries.removeWhere((entry) => !favorites.contains(entry['id']));
      while (next < total && entries.length < favorites.length) {
        final page = await readFixturePage(next);
        final items = List<Map>.from(page?['entries'] as List? ?? []);
        if (items.isEmpty) break;
        next += items.length;
        entries.addAll(items.where((entry) => favorites.contains(entry['id'])));
      }
    }
    if (options != null) {
      entries.sort((a, b) {
        final key = switch (options.order) {
          frb.BridgeEntryOrder.title => null,
          frb.BridgeEntryOrder.created => 'createdAt',
          frb.BridgeEntryOrder.modified => 'modifiedAt',
        };
        final aDate = key == null ? null : a[key] as int?;
        final bDate = key == null ? null : b[key] as int?;
        if ((aDate == null) != (bDate == null)) return aDate == null ? 1 : -1;
        final dates = (aDate ?? 0).compareTo(bDate ?? 0);
        final titles = (a['title'] as String? ?? '').toUpperCase().compareTo(
          (b['title'] as String? ?? '').toUpperCase(),
        );
        final order = dates != 0
            ? dates
            : titles != 0
            ? titles
            : (a['id'] as String).compareTo(b['id'] as String);
        return options.descending ? -order : order;
      });
    }
    const pageSize = 100;
    final total = favorites == null ? (state?['total'] as int? ?? 0) : entries.length;
    final pageOffset = favorites == null || offset < BigInt.from(total)
        ? offset.toInt()
        : total == 0 ? 0 : ((total - 1) ~/ pageSize) * pageSize;
    return frb.BridgeEntryPage(
      epoch: BigInt.from((state?['epoch'] as int?) ?? epoch.toInt()),
      revision: BigInt.from((state?['revision'] as int?) ?? 0),
      offset: BigInt.from(pageOffset),
      total: BigInt.from(total),
      previousOffset: pageOffset > 0 ? BigInt.from((pageOffset - pageSize).clamp(0, pageOffset)) : null,
      nextOffset: pageOffset + pageSize < total ? BigInt.from(pageOffset + pageSize) : null,
      entries: [
        for (final entry in favorites == null ? entries : entries.skip(pageOffset).take(pageSize))
          frb.BridgeEntrySummary(
            id: entry['id'] as String,
            title: entry['title'] as String?,
            titleGroup:
                RegExp(r'^[A-Z]').stringMatch(
                  (entry['title'] as String? ?? '').trim().toUpperCase(),
                ) ??
                '#',
            username: entry['username'] as String?,
            iconIndex: entry['iconIndex'] as int?,
            entryType: entry['entryType'] as String?,
            createdAt: null,
            modifiedAt: null,
            recycleOrigin: _recycleOrigin(entry['recycle_origin']),
          ),
      ],
    );
  }

  Future<frb.BridgeRecycleRestorePlan> crateApiPlanRecycleRestore({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required BigInt expectedRevision,
    required String id,
    required bool group,
    frb.BridgeRecycleRestoreChoice? choice,
  }) async {
    Future<SyntheticGroupPage> readGroups(BigInt offset) => crateApiQueryGroupPage(
      hostHandle: hostHandle, sessionHandle: sessionHandle, epoch: epoch, offset: offset,
    );
    Future<frb.BridgeGroupSummary?> findGroup(String? id) async {
      var offset = BigInt.zero;
      while (true) {
        final page = await readGroups(offset);
        if (page.revision != expectedRevision) throw frb.BridgeReadError.conflict;
        final found = page.groups.where((item) => id == null ? item.parent == null : item.id == id).firstOrNull;
        if (found != null) return found;
        if (page.groups.isEmpty) return null;
        offset += BigInt.from(page.groups.length);
        if (offset >= page.total) return null;
      }
    }

    final frb.BridgeRecycleOrigin? origin;
    if (group) {
      origin = (await findGroup(id))?.recycleOrigin;
    } else {
      final detail = await crateApiQueryEntryDetail(
        hostHandle: hostHandle, sessionHandle: sessionHandle, epoch: epoch, entryId: id,
      );
      if (detail.revision != expectedRevision) throw frb.BridgeReadError.conflict;
      origin = detail.location?.recycleOrigin;
    }
    if (origin == null) throw frb.BridgeReadError.notFound;
    if (choice == null) {
      return frb.BridgeRecycleRestorePlan(
        chooseDestination: !origin.available, path: origin.available ? origin.path : null, root: false,
      );
    }
    if (origin.available) throw frb.BridgeReadError.conflict;
    final target = await findGroup(choice.group);
    if (target == null || target.recycled || target.recycleBin) throw frb.BridgeReadError.notFound;
    return frb.BridgeRecycleRestorePlan(
      chooseDestination: false, targetGroup: target.id, path: choice.group == null ? null : target.path,
      root: choice.group == null,
    );
  }

  @override
  Future<frb.BridgeGroupSlice> crateApiQueryWorkspaceGroups({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required frb.BridgeGroupSliceRequest request,
  }) async {
    final target = request.count.toInt() + request.previousIds.length;
    for (final retry in [false, true]) {
      final ids = retry ? <String>{} : request.previousIds.toSet();
      BigInt? revision = retry ? null : request.previousRevision;
      BigInt? total = retry ? null : request.previousTotal;
      final groups = <frb.BridgeGroupSummary>[];
      try {
        while (true) {
          final page = await crateApiQueryGroupPage(
            hostHandle: hostHandle,
            sessionHandle: sessionHandle,
            epoch: request.epoch,
            offset: BigInt.from(ids.length),
          );
          if (page.epoch != request.epoch) throw frb.BridgeReadError.staleEpoch;
          revision ??= page.revision;
          total ??= page.total;
          if (page.revision != revision || page.total != total ||
              (page.groups.isEmpty && ids.length < total.toInt()) ||
              page.groups.any((group) => !ids.add(group.id))) {
            throw frb.BridgeReadError.conflict;
          }
          groups.addAll(page.groups);
          if (ids.length >= target || ids.length >= total.toInt()) {
            return frb.BridgeGroupSlice(
              groups: groups, revision: revision, total: total,
              append: !retry && request.previousIds.isNotEmpty,
            );
          }
        }
      } on frb.BridgeReadError catch (error) {
        if (retry || error != frb.BridgeReadError.conflict) rethrow;
      }
    }
    throw StateError('Unreachable synthetic group retry');
  }

  Future<SyntheticGroupPage> crateApiQueryGroupPage({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required BigInt offset,
  }) async {
    String? raw;
    try {
      raw = await coreChannel.invokeMethod<String>('groups', {
        'host': hostHandle.toInt(),
        'handle': sessionHandle.toInt(),
        'epoch': epoch.toInt(),
        'offset': offset.toInt(),
      });
    } on PlatformException catch (error) {
      if (error.code == 'synthetic_group_transport')
        throw StateError('synthetic transport');
      if (error.code == 'synthetic_group_locked')
        throw frb.BridgeReadError.locked;
      throw frb.BridgeReadError.internal;
    }
    final state = raw == null ? null : jsonDecode(raw) as Map;
    return SyntheticGroupPage(
      epoch: BigInt.from((state?['epoch'] as int?) ?? epoch.toInt()),
      revision: BigInt.from((state?['revision'] as int?) ?? 0),
      offset: offset,
      total: BigInt.from((state?['total'] as int?) ?? 0),
      groups: [
        for (final group in state?['groups'] as List? ?? [])
          frb.BridgeGroupSummary(
            id: group['id'] as String,
            canReceiveEntries:
                group['parent'] != null &&
                group['recycled'] != true &&
                group['recycle_bin'] != true,
            parent: group['parent'] as String?,
            name: (group['name'] as String?) ?? '',
            path: (group['path'] as String?) ?? '',
            depth: (group['depth'] as int?) ?? 0,
            hasChildren:
                (group['has_children'] as bool?) ??
                (state!['groups'] as List).any(
                  (candidate) => candidate['parent'] == group['id'],
                ),
            entries: BigInt.from((group['entries'] as int?) ?? 0),
            recycleBin: (group['recycle_bin'] as bool?) ?? false,
            recycled: (group['recycled'] as bool?) ?? false,
            recycleOrigin: _recycleOrigin(group['recycle_origin']),
          ),
      ],
    );
  }

  @override
  Future<frb.BridgeEntryDetail> crateApiQueryEntryDetail({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required String entryId,
  }) async {
    String? encoded;
    try {
      encoded = await coreChannel.invokeMethod<String>('detail', {
        'host': hostHandle.toInt(),
        'handle': sessionHandle.toInt(),
        'epoch': epoch.toInt(),
        'id': entryId,
      });
    } on PlatformException catch (error) {
      final matches = frb.BridgeReadError.values.where(
        (value) => value.name == error.code,
      );
      throw matches.isEmpty ? frb.BridgeReadError.internal : matches.first;
    }
    if (encoded == null) throw frb.BridgeReadError.internal;
    final raw = jsonDecode(encoded) as Map;
    if (raw['synthetic_transport_failure'] == true) {
      throw StateError('synthetic private diagnostic');
    }
    final location = raw['location'] as Map?, icon = raw['icon'] as Map?;
    return frb.BridgeEntryDetail(
      contentMutationAllowed: location?['recycled'] != true,
      epoch: BigInt.from(raw['epoch'] as int),
      revision: BigInt.from((raw['revision'] as int?) ?? 0),
      id: (raw['id'] as String?) ?? entryId,
      fields: [
        for (final field in raw['fields'] as List)
          frb.BridgeEntryField(
            name: field['name'] as String,
            protected: field['protected'] as bool,
            empty: (field['empty'] as bool?) ?? false,
          ),
      ],
      tags: (raw['tags'] as List? ?? []).cast<String>(),
      location: location == null || location['group'] == null
          ? null
          : frb.BridgeEntryLocation(
              group: location['group'] as String,
              name: (location['name'] as String?) ?? '',
              recycled: location['recycled'] == true,
              recycleOrigin: _recycleOrigin(location['recycle_origin']),
            ),
      icon: icon == null
          ? null
          : frb.BridgeEntryIcon(
              kind: icon['kind'] == 'custom_png'
                  ? frb.BridgeEntryIconKind.customPng
                  : frb.BridgeEntryIconKind.builtIn,
              index: icon['index'] as int?,
              base64: icon['base64'] as String?,
            ),
    );
  }

  @override
  frb.BridgeRecycleFailureAction crateApiRecycleFailureAction({
    required bool accepted, required bool blocked, required String code,
  }) {
    final action = crateApiSaveFailureAction(accepted: accepted, code: code, context: frb.BridgeSaveFailureContext.mutation);
    if (action == frb.BridgeSaveFailureAction.conflict) return frb.BridgeRecycleFailureAction.resolveConflict;
    if (blocked || action == frb.BridgeSaveFailureAction.stop || const {'core_1', 'core_10', 'core_11'}.contains(code)) {
      return frb.BridgeRecycleFailureAction.stop;
    }
    return accepted ? frb.BridgeRecycleFailureAction.retrySave : frb.BridgeRecycleFailureAction.retryOperation;
  }

  @override
  Future<frb.BridgeRecycleActionPlan?> crateApiPrepareRecycleAction({
    required BigInt hostHandle, required BigInt sessionHandle, required BigInt epoch,
    required BigInt expectedRevision,
    required frb.BridgeRecycleAction action, String? id, required bool group,
    required bool trashOnly,
    required FutureOr<frb.BridgeRecycleRestoreChoice?> Function(BigInt) choose,
    required FutureOr<bool> Function() isCurrent,
  }) async {
    if (!await isCurrent()) return null;
    Future<BigInt> cleanRevision() async {
      final state = await crateApiQuerySessionWriteState(
          hostHandle: hostHandle, sessionHandle: sessionHandle, epoch: epoch);
      if (state.needsRecovery) throw frb.BridgeRecyclePlanError.recoveryRequired;
      if (crateApiSessionSaveConflicted(host: hostHandle, session: sessionHandle, epoch: epoch)) {
        throw frb.BridgeRecyclePlanError.externalModification;
      }
      if (state.dirty) throw frb.BridgeRecyclePlanError.conflict;
      return state.revision;
    }

    final revision = await cleanRevision();
    if (revision != expectedRevision) throw frb.BridgeRecyclePlanError.conflict;
    final trash = action == frb.BridgeRecycleAction.trash
        ? await crateApiPlanRecycleTrash(hostHandle: hostHandle, sessionHandle: sessionHandle,
            epoch: epoch, trashOnly: trashOnly) : null;
    if (trash?.disposition == frb.BridgeTrashDisposition.recycleDisabled) {
      throw frb.BridgeRecyclePlanError.disabled;
    }
    final disabled = trash?.disposition == frb.BridgeTrashDisposition.confirmPermanentDeletion;
    final effective = disabled ? frb.BridgeRecycleAction.delete : action;
    if (trash != null && trash.revision != revision) throw frb.BridgeRecyclePlanError.conflict;
    Future<frb.BridgeRecycleRestorePlan> restore(frb.BridgeRecycleRestoreChoice? choice) =>
        crateApiPlanRecycleRestore(hostHandle: hostHandle, sessionHandle: sessionHandle, epoch: epoch,
            expectedRevision: revision, id: id!, group: group, choice: choice);
    frb.BridgeRecycleRestorePlan? location;
    if (effective == frb.BridgeRecycleAction.restore) {
      location = await restore(null);
      if (location.chooseDestination) {
        final choice = await choose(revision);
        if (!await isCurrent()) return null;
        if (await cleanRevision() != revision) throw frb.BridgeRecyclePlanError.conflict;
        if (choice == null) return null;
        location = await restore(choice);
      }
    }
    if (!await isCurrent()) return null;
    if (await cleanRevision() != revision) throw frb.BridgeRecyclePlanError.conflict;
    final empty = effective == frb.BridgeRecycleAction.empty;
    return frb.BridgeRecycleActionPlan(
      host: hostHandle, session: sessionHandle, epoch: epoch,
      revision: revision, action: effective, group: group, id: id,
      destination: location?.targetGroup, binDisabled: disabled, restoreRoot: location?.root ?? false,
      restorePath: location?.path, confirm: empty || effective == frb.BridgeRecycleAction.delete ||
        group && effective == frb.BridgeRecycleAction.trash,
    );
  }

  Future<frb.BridgeSaveState> crateApiApplyRecycleAction({
    required frb.BridgeSafeSaveRequest request,
    required frb.BridgeRecycleActionPlan plan,
    required frb.BridgeSafeSavePolicy policy,
  }) {
    if (request.hostHandle != plan.host || request.sessionHandle != plan.session || request.epoch != plan.epoch) {
      throw frb.BridgeSaveError.staleEpoch;
    }
    if (plan.action == frb.BridgeRecycleAction.empty) {
      return crateApiEmptyRecycleBin(request: request, expectedRevision: plan.revision, policy: policy);
    }
    if (plan.group) {
      return crateApiMutateGroup(request: request, expectedRevision: plan.revision, policy: policy,
        mutation: frb.BridgeGroupMutation(kind: frb.BridgeGroupMutationKind.values.byName(plan.action.name),
          id: plan.id, parent: plan.destination));
    }
    return crateApiMutateEntries(request: request, expectedRevision: plan.revision, policy: policy,
      operations: [frb.BridgeEntryMutation(kind: frb.BridgeEntryMutationKind.values.byName(plan.action.name),
        id: plan.id!, targetGroup: plan.destination, tags: const [])]);
  }

  Future<frb.BridgeTrashPlan> crateApiPlanRecycleTrash({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required bool trashOnly,
  }) async {
    final value = await crateApiQueryVaultSettings(
      hostHandle: hostHandle, sessionHandle: sessionHandle, epoch: epoch,
    );
    return frb.BridgeTrashPlan(
      revision: value.revision,
      disposition: value.recycleBinEnabled != false
          ? frb.BridgeTrashDisposition.recycle
          : trashOnly
          ? frb.BridgeTrashDisposition.recycleDisabled
          : frb.BridgeTrashDisposition.confirmPermanentDeletion,
    );
  }

  @override
  Future<frb.BridgeVaultSettings> crateApiQueryVaultSettings({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
  }) async {
    Map<String, dynamic>? raw;
    try {
      raw = await coreChannel.invokeMapMethod<String, dynamic>(
        'syntheticVaultSettings',
        {
          'host': hostHandle.toInt(),
          'handle': sessionHandle.toInt(),
          'epoch': epoch.toInt(),
        },
      );
    } on PlatformException catch (error) {
      final matches = frb.BridgeReadError.values.where(
        (value) => value.name == error.code,
      );
      throw matches.isEmpty ? frb.BridgeReadError.internal : matches.first;
    }
    if (raw == null) throw frb.BridgeReadError.internal;
    if (raw['synthetic_transport_failure'] == 'platform') {
      throw PlatformException(
        code: 'transport',
        message: 'synthetic private diagnostic',
      );
    }
    if (raw['synthetic_transport_failure'] == 'state') {
      throw StateError('synthetic private diagnostic');
    }
    return frb.BridgeVaultSettings(
      epoch: BigInt.from(raw['epoch'] as int),
      revision: BigInt.from(raw['revision'] as int),
      name: raw['name'] as String?,
      historyMaxItems: raw['history_max_items'] as int?,
      historyMaxSize: raw['history_max_size'] as int?,
      recycleBinEnabled: raw['recycle_bin_enabled'] as bool?,
      recycleBinGroup: raw['recycle_bin_group'] as String?,
    );
  }

  // Test-only compatibility with synthetic model counters; product never sends
  // generic mutation JSON across MethodChannel.
  Future<frb.BridgeSaveState> _mutate(
    frb.BridgeSafeSaveRequest request,
    BigInt revision,
    Map<String, dynamic> mutation,
  ) async {
    if (request.hostHandle != BigInt.from(2) ||
        request.writer != BigInt.from(17) ||
        request.sessionHandle != BigInt.one ||
        request.epoch != BigInt.one ||
        request.registration != BigInt.from(23))
      throw frb.BridgeSaveError.invalidArgument;
    Map<String, dynamic>? raw;
    try {
      raw = await coreChannel.invokeMapMethod<String, dynamic>('mutate', {
        'host': request.hostHandle.toInt(),
        'handle': request.sessionHandle.toInt(),
        'epoch': request.epoch.toInt(),
        'mutation': jsonEncode(
          mutation['kind'] == 'batch' &&
                  (mutation['operations'] as List).length == 1
              ? (mutation['operations'] as List).single
              : mutation,
        ),
      });
    } on PlatformException catch (error) {
      throw switch (error.code) {
        'core_1' => frb.BridgeSaveError.invalidArgument,
        'core_2' => frb.BridgeSaveError.invalidHandle,
        'core_3' => frb.BridgeSaveError.locked,
        'core_4' => frb.BridgeSaveError.staleEpoch,
        'core_10' => frb.BridgeSaveError.conflict,
        'external_modification' => frb.BridgeSaveError.externalModification,
        'core_11' => frb.BridgeSaveError.notFound,
        'backup' || 'core_16' => frb.BridgeSaveError.backupFailed,
        'storage' || 'core_13' => frb.BridgeSaveError.storageUnavailable,
        _ => frb.BridgeSaveError.internal,
      };
    }
    return frb.BridgeSaveState(
      epoch: request.epoch,
      revision: revision + BigInt.one,
      savedRevision: BigInt.zero,
      phase: raw?['dirty'] == true
          ? frb.BridgeSavePhase.dirty
          : frb.BridgeSavePhase.uncertain,
    );
  }

  @override
  Future<frb.BridgeSaveState> crateApiMutateEntries({
    required frb.BridgeSafeSaveRequest request,
    required BigInt expectedRevision,
    required List<frb.BridgeEntryMutation> operations,
    required frb.BridgeSafeSavePolicy policy,
  }) => _mutate(request, expectedRevision, {
    'kind': 'batch',
    'operations': [
      for (final entry in operations)
        {
          'kind': switch (entry.kind) {
            frb.BridgeEntryMutationKind.copy => 'copy_entry',
            frb.BridgeEntryMutationKind.move => 'move_entry',
            frb.BridgeEntryMutationKind.addTags => 'add_tags',
            frb.BridgeEntryMutationKind.removeTags => 'remove_tags',
            frb.BridgeEntryMutationKind.trash => 'trash_entry',
            frb.BridgeEntryMutationKind.restore => 'restore_entry',
            frb.BridgeEntryMutationKind.delete => 'delete_entry',
          },
          'id': entry.id,
          if (entry.targetGroup != null)
            (entry.kind == frb.BridgeEntryMutationKind.restore
                    ? 'destination'
                    : 'group'):
                entry.targetGroup,
          if ([
            frb.BridgeEntryMutationKind.addTags,
            frb.BridgeEntryMutationKind.removeTags,
          ].contains(entry.kind))
            'tags': entry.tags,
        },
    ],
  });

  @override
  Future<frb.BridgeSaveState> crateApiMutateGroup({
    required frb.BridgeSafeSaveRequest request,
    required BigInt expectedRevision,
    required frb.BridgeGroupMutation mutation,
    required frb.BridgeSafeSavePolicy policy,
  }) => _mutate(request, expectedRevision, {
    'kind': switch (mutation.kind) {
      frb.BridgeGroupMutationKind.create => 'create_group',
      frb.BridgeGroupMutationKind.rename => 'rename_group',
      frb.BridgeGroupMutationKind.move => 'move_group',
      frb.BridgeGroupMutationKind.trash => 'trash_group',
      frb.BridgeGroupMutationKind.restore => 'restore_group',
      frb.BridgeGroupMutationKind.delete => 'delete_group',
    },
    if (mutation.id != null) 'id': mutation.id,
    if (mutation.kind == frb.BridgeGroupMutationKind.restore &&
        mutation.parent != null)
      'destination': mutation.parent,
    if ((mutation.parent != null &&
            mutation.kind != frb.BridgeGroupMutationKind.restore) ||
        mutation.kind == frb.BridgeGroupMutationKind.create)
      'parent': mutation.parent,
    if (mutation.name != null) 'name': mutation.name,
  });

  Future<frb.BridgeSaveState> crateApiMutateMetadata({
    required frb.BridgeSafeSaveRequest request,
    required BigInt expectedRevision,
    required frb.BridgeVaultMetadataMutation mutation,
    required frb.BridgeSafeSavePolicy policy,
  }) => _mutate(request, expectedRevision, {
    'kind': 'edit_metadata',
    'revision': expectedRevision.toInt(),
    if (mutation.name != null) 'name': mutation.name,
    if (mutation.historyMaxItems != null)
      'history_max_items': mutation.historyMaxItems,
    if (mutation.historyMaxSize != null)
      'history_max_size': mutation.historyMaxSize,
    if (mutation.recycleBinEnabled != null)
      'recycle_bin_enabled': mutation.recycleBinEnabled,
    if (mutation.confirmHistoryPruning) 'confirm_history_pruning': true,
  });

  @override
  Future<frb.BridgeSaveState> crateApiMutateEntryContent({
    required frb.BridgeSafeSaveRequest request,
    required BigInt expectedRevision,
    required frb.BridgeEntryContentMutation mutation,
    required frb.BridgeSafeSavePolicy policy,
  }) => _mutate(request, expectedRevision, {
    'kind': switch (mutation.kind) {
      frb.BridgeEntryContentMutationKind.restoreHistory => 'restore_history',
      frb.BridgeEntryContentMutationKind.deleteHistory => 'delete_history',
      frb.BridgeEntryContentMutationKind.removeAttachment =>
        'remove_attachment',
    },
    'id': mutation.id,
    'revision': expectedRevision.toInt(),
    if (mutation.index != null) 'index': mutation.index!.toInt(),
    if (mutation.name != null) 'name': mutation.name,
  });

  Future<frb.BridgeSaveState> crateApiEmptyRecycleBin({
    required frb.BridgeSafeSaveRequest request,
    required BigInt expectedRevision,
    required frb.BridgeSafeSavePolicy policy,
  }) => _mutate(request, expectedRevision, {'kind': 'empty_recycle_bin'});

  @override
  Future<frb.BridgeSaveState> crateApiSafeSave({
    required frb.BridgeSafeSaveRequest request,
    required frb.BridgeSafeSavePolicy policy,
    required BigInt expectedRevision,
  }) async {
    safeSaveExpectedRevisions.add(expectedRevision);
    if (request.hostHandle != BigInt.from(2) ||
        request.writer != BigInt.from(17) ||
        request.sessionHandle != BigInt.one ||
        request.epoch != BigInt.one ||
        request.registration != BigInt.from(23))
      throw frb.BridgeSaveError.invalidArgument;
    Map<String, dynamic>? raw;
    try {
      // Test-only transport to existing synthetic save counters/fault injection.
      raw = await coreChannel.invokeMapMethod<String, dynamic>('save', {
        'handle': request.sessionHandle.toInt(),
        'epoch': request.epoch.toInt(),
      });
    } on PlatformException catch (error) {
      throw switch (error.code) {
        'core_1' => frb.BridgeSaveError.invalidArgument,
        'core_2' => frb.BridgeSaveError.invalidHandle,
        'core_3' => frb.BridgeSaveError.locked,
        'core_4' => frb.BridgeSaveError.staleEpoch,
        'core_7' => frb.BridgeSaveError.unsupportedFormat,
        'core_9' => frb.BridgeSaveError.resourceLimit,
        'core_10' => frb.BridgeSaveError.conflict,
        'external_modification' => frb.BridgeSaveError.externalModification,
        'core_11' => frb.BridgeSaveError.notFound,
        'storage' || 'core_13' => frb.BridgeSaveError.storageUnavailable,
        'core_14' => frb.BridgeSaveError.recoveryRequired,
        'core_15' => frb.BridgeSaveError.commitUncertain,
        'backup' || 'core_16' => frb.BridgeSaveError.backupFailed,
        _ => frb.BridgeSaveError.internal,
      };
    }
    final revision = expectedRevision;
    return frb.BridgeSaveState(
      epoch: request.epoch,
      revision: revision,
      savedRevision: revision,
      phase: raw?['dirty'] == false
          ? frb.BridgeSavePhase.clean
          : frb.BridgeSavePhase.dirty,
    );
  }

  @override
  bool crateApiRecycleNoticeCanUndo({
    required frb.BridgeStructuralHistory history,
    required frb.BridgeEditingSessionIdentity session,
    required BigInt savedRevision,
  }) => history.scope.hostHandle == session.host &&
      history.scope.sessionHandle == session.session &&
      history.scope.epoch == session.epoch &&
      history.revision == savedRevision && history.savedRevision == savedRevision &&
      !history.pending && history.canUndo &&
      history.undoKind == frb.BridgeStructuralActionKind.entryTrash;

  Future<frb.BridgeStructuralHistory> crateApiQueryStructuralHistory({
    required frb.BridgeSafeSaveRequest request,
  }) async {
    final raw = await coreChannel.invokeMapMethod<String, dynamic>(
      'syntheticStructuralHistory',
      {'handle': request.sessionHandle.toInt(), 'epoch': request.epoch.toInt()},
    );
    if (raw == null) throw frb.BridgeSaveError.internal;
    return frb.BridgeStructuralHistory(
      binding: request.writer,
      scope: request,
      revision: BigInt.from(raw['revision'] as int),
      savedRevision: BigInt.from(raw['savedRevision'] as int),
      cursor: BigInt.from(raw['cursor'] as int),
      canUndo: raw['canUndo'] == true,
      canRedo: raw['canRedo'] == true,
      pending: raw['pending'] == true,
      undoKind: raw['canUndo'] == true
          ? (raw['undoKind'] == 'entryTrash'
              ? frb.BridgeStructuralActionKind.entryTrash
              : frb.BridgeStructuralActionKind.entryMove)
          : null,
      redoKind: raw['canRedo'] == true
          ? frb.BridgeStructuralActionKind.entryMove
          : null,
      undoCount: raw['canUndo'] == true ? 1 : 0,
      redoCount: raw['canRedo'] == true ? 1 : 0,
      blocked: raw['uncertain'] == true
          ? frb.BridgeStructuralHistoryBlocked.commitUncertain
          : raw['pending'] == true
          ? frb.BridgeStructuralHistoryBlocked.unsavedChanges
          : frb.BridgeStructuralHistoryBlocked.none,
    );
  }

  Future<frb.BridgeSaveState> crateApiExecuteStructuralHistory({
    required frb.BridgeSafeSaveRequest request,
    required frb.BridgeStructuralHistory expected,
    required frb.BridgeStructuralHistoryDirection direction,
    required frb.BridgeSafeSavePolicy policy,
  }) async {
    try {
      final raw = await coreChannel.invokeMapMethod<String, dynamic>(
        'syntheticExecuteStructuralHistory',
        {
          'handle': request.sessionHandle.toInt(),
          'epoch': request.epoch.toInt(),
          'revision': expected.revision.toInt(),
          'cursor': expected.cursor.toInt(),
          'direction': direction.name,
        },
      );
      if (raw == null) throw frb.BridgeSaveError.internal;
      return frb.BridgeSaveState(
        epoch: request.epoch,
        revision: BigInt.from(raw['revision'] as int),
        savedRevision: BigInt.from(raw['savedRevision'] as int),
        phase: frb.BridgeSavePhase.dirty,
      );
    } on PlatformException catch (error) {
      throw error.code == 'core_10'
          ? frb.BridgeSaveError.conflict
          : frb.BridgeSaveError.internal;
    }
  }

  Future<frb.BridgeSaveState> crateApiQuerySaveState({
    required frb.BridgeSafeSaveRequest request,
  }) async {
    final raw = await coreChannel.invokeMapMethod<String, dynamic>(
      'syntheticSaveState',
      {'handle': request.sessionHandle.toInt(), 'epoch': request.epoch.toInt()},
    );
    if (raw == null) throw frb.BridgeSaveError.internal;
    return frb.BridgeSaveState(
      epoch: BigInt.from(raw['epoch'] as int),
      revision: BigInt.from(raw['revision'] as int),
      savedRevision: BigInt.from(raw['savedRevision'] as int),
      phase: raw['dirty'] == true
          ? frb.BridgeSavePhase.dirty
          : frb.BridgeSavePhase.clean,
    );
  }

  @override
  Future<frb.BridgeSaveState> crateApiChangeMasterPassword({
    required frb.BridgeSafeSaveRequest request,
    required BigInt expectedRevision,
    required String newPassword,
    required frb.BridgeSafeSavePolicy policy,
  }) async {
    Map<String, dynamic>? raw;
    try {
      // Test-only typed transport to synthetic counters/fault injection.
      raw = await coreChannel.invokeMapMethod<String, dynamic>(
        'syntheticChangeMasterPassword',
        {
          'handle': request.sessionHandle.toInt(),
          'epoch': request.epoch.toInt(),
          'revision': expectedRevision.toInt(),
          'password': newPassword,
        },
      );
    } on PlatformException catch (error) {
      throw switch (error.code) {
        'core_1' ||
        'master_password_required' => frb.BridgeSaveError.invalidArgument,
        'core_2' => frb.BridgeSaveError.invalidHandle,
        'core_3' => frb.BridgeSaveError.locked,
        'core_4' || 'stale' || 'closed' => frb.BridgeSaveError.staleEpoch,
        'core_7' ||
        'unsupported_credentials' => frb.BridgeSaveError.unsupportedFormat,
        'core_10' => frb.BridgeSaveError.conflict,
        'external_modification' => frb.BridgeSaveError.externalModification,
        'core_13' || 'storage' => frb.BridgeSaveError.storageUnavailable,
        'backup' || 'core_16' => frb.BridgeSaveError.backupFailed,
        'core_14' => frb.BridgeSaveError.recoveryRequired,
        'core_15' => frb.BridgeSaveError.commitUncertain,
        _ => frb.BridgeSaveError.internal,
      };
    }
    return frb.BridgeSaveState(
      epoch: request.epoch,
      revision: expectedRevision + BigInt.one,
      savedRevision: expectedRevision,
      phase: raw?['dirty'] == true
          ? frb.BridgeSavePhase.dirty
          : frb.BridgeSavePhase.uncertain,
    );
  }

  Future<frb.BridgeSaveState> _workspaceCall(
    String method,
    frb.BridgeSafeSaveRequest request,
    BigInt revision,
    Map<String, dynamic> args,
  ) async {
    Map<String, dynamic>? raw;
    try {
      raw = await coreChannel.invokeMapMethod<String, dynamic>(method, {
        'handle': request.sessionHandle.toInt(),
        'epoch': request.epoch.toInt(),
        'revision': revision.toInt(),
        ...args,
      });
    } on PlatformException catch (e) {
      throw switch (e.code) {
        'core_4' => frb.BridgeSaveError.staleEpoch,
        'core_10' => frb.BridgeSaveError.conflict,
        'external_modification' => frb.BridgeSaveError.externalModification,
        'storage' || 'core_13' => frb.BridgeSaveError.storageUnavailable,
        'core_15' => frb.BridgeSaveError.commitUncertain,
        _ => frb.BridgeSaveError.internal,
      };
    }
    return frb.BridgeSaveState(
      epoch: request.epoch,
      revision: revision + BigInt.one,
      savedRevision: revision,
      phase: raw?['dirty'] == true
          ? frb.BridgeSavePhase.dirty
          : frb.BridgeSavePhase.uncertain,
    );
  }

  @override
  Future<frb.BridgeEntryWorkspaceResult> crateApiCommitEntryWorkspace({
    required frb.BridgeSafeSaveRequest request,
    required BigInt expectedRevision,
    required frb.BridgeEntryWorkspace workspace,
  }) async {
    // Keep fixture events for the attachment dialog while exercising the shared FRB method.
    if (workspace.id != null &&
        workspace.group == null &&
        workspace.tags == null &&
        workspace.fields.isEmpty &&
        workspace.removeAttachments.isEmpty &&
        workspace.attachmentTokens.length == 1) {
      final state = await _workspaceCall(
        'syntheticAddEntryAttachment',
        request,
        expectedRevision,
        {'id': workspace.id, 'token': workspace.attachmentTokens.single},
      );
      return frb.BridgeEntryWorkspaceResult(
        state: state,
        entryId: workspace.id!,
      );
    }
    final state = await _workspaceCall(
      'syntheticCommitEntryWorkspace',
      request,
      expectedRevision,
      {
        'id': workspace.id,
        'group': workspace.group,
        'tags': workspace.tags == null ? null : jsonEncode(workspace.tags),
        'fields': jsonEncode([
          for (final f in workspace.fields)
            {
              'name': f.name,
              'value': f.value,
              'protected': f.protected,
              if (f.remove) 'remove': true,
            },
        ]),
        'removeAttachments': workspace.removeAttachments,
        'attachmentTokens': workspace.attachmentTokens,
      },
    );
    return frb.BridgeEntryWorkspaceResult(
      state: state,
      entryId: workspace.id ?? 'created-entry',
    );
  }

  @override
  Future<void> crateApiDiscardStagedAttachments({
    required frb.BridgeSafeSaveRequest request,
    required List<String> tokens,
  }) async {
    await coreChannel.invokeMethod<void>('syntheticDiscardStagedAttachments', {
      'handle': request.sessionHandle.toInt(),
      'epoch': request.epoch.toInt(),
      'tokens': tokens,
    });
  }

  @override
  Future<String?> crateApiPrepareTotpSetup({required String input}) async {
    final value = input.trim();
    final uri = value.startsWith('otpauth://')
        ? value
        : 'otpauth://totp/Keelune?secret=${value.replaceAll(RegExp(r"\s+"), "").toUpperCase()}';
    return await crateApiValidateTotpUri(uri: uri) != null ? uri : null;
  }

  @override
  Future<frb.BridgeTotpMetadata?> crateApiValidateTotpUri({
    required String uri,
  }) async {
    final raw = await coreChannel.invokeMethod<String>(
      'syntheticValidateTotpUri',
      {'uri': uri},
    );
    if (raw == null || (jsonDecode(raw) as Map)['valid'] != true) return null;
    return const frb.BridgeTotpMetadata(
      algorithm: frb.BridgeTotpAlgorithm.sha1,
      digits: 6,
      period: 30,
    );
  }

  @override
  Future<frb.BridgeTotpCopyResult> crateApiCopyEntryTotp({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required String entryId,
    required BigInt expectedRevision,
    required FutureOr<BigInt> Function() now,
    required FutureOr<bool> Function(frb.BridgeEntryTotp) copy,
    required FutureOr<bool> Function() isCurrent,
  }) async {
    if (!await isCurrent()) return frb.BridgeTotpCopyResult.revoked;
    final value = await crateApiQueryEntryTotp(
      hostHandle: hostHandle, sessionHandle: sessionHandle, epoch: epoch,
      entryId: entryId, expectedRevision: expectedRevision,
    );
    if (!await isCurrent()) return frb.BridgeTotpCopyResult.revoked;
    if (value == null) return frb.BridgeTotpCopyResult.expired;
    bool valid(BigInt now) =>
        now >= value.validUntil - BigInt.from(value.period) && now < value.validUntil;
    if (!valid(await now())) return frb.BridgeTotpCopyResult.expired;
    final copied = await copy(value);
    if (!await isCurrent()) return frb.BridgeTotpCopyResult.revoked;
    if (!valid(await now())) return frb.BridgeTotpCopyResult.expired;
    return copied ? frb.BridgeTotpCopyResult.copied : frb.BridgeTotpCopyResult.unavailable;
  }

  @override
  Future<frb.BridgeEntryTotp?> crateApiQueryEntryTotp({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required String entryId,
    required BigInt expectedRevision,
    BigInt? unixSeconds,
  }) async {
    if (hostHandle != BigInt.two ||
        sessionHandle != BigInt.one ||
        epoch != BigInt.one ||
        unixSeconds != null)
      throw frb.BridgeReadError.invalidArgument;
    final raw = await coreChannel.invokeMethod<String>(
      'syntheticQueryEntryTotp',
      {
        'handle': sessionHandle.toInt(),
        'epoch': epoch.toInt(),
        'id': entryId,
        'revision': expectedRevision.toInt(),
      },
    );
    if (raw == null) return null;
    final value = jsonDecode(raw) as Map;
    final sampled =
        value['sampled_at'] as int? ??
        DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final expires = value['expires_in'] as int;
    return frb.BridgeEntryTotp(
      epoch: BigInt.from(value['epoch'] as int),
      revision: BigInt.from(value['revision'] as int),
      code: value['code'] as String,
      digits: value['digits'] as int,
      period: value['period'] as int,
      expiresIn: expires,
      sampledAt: BigInt.from(sampled),
      validUntil: BigInt.from(
        value['valid_until'] as int? ?? sampled + expires,
      ),
    );
  }

  Future<Map> _historyRead(
    String method,
    Map<String, dynamic> arguments,
  ) async {
    try {
      final raw = await coreChannel.invokeMethod<String>(method, arguments);
      if (raw == null) throw frb.BridgeReadError.internal;
      return jsonDecode(raw) as Map;
    } on PlatformException catch (e) {
      throw switch (e.code) {
        'core_1' => frb.BridgeReadError.invalidArgument,
        'core_2' => frb.BridgeReadError.invalidHandle,
        'core_3' => frb.BridgeReadError.locked,
        'core_4' => frb.BridgeReadError.staleEpoch,
        'core_10' => frb.BridgeReadError.conflict,
        'core_11' => frb.BridgeReadError.notFound,
        'core_9' => frb.BridgeReadError.resourceLimit,
        _ => frb.BridgeReadError.internal,
      };
    }
  }

  Map<String, dynamic> _historyIdentity(
    BigInt host,
    BigInt handle,
    BigInt epoch,
    String id,
    BigInt revision,
  ) {
    if (host != BigInt.two || handle != BigInt.one || epoch != BigInt.one)
      throw frb.BridgeReadError.invalidArgument;
    return {
      'host': host.toInt(),
      'handle': handle.toInt(),
      'epoch': epoch.toInt(),
      'id': id,
      'revision': revision.toInt(),
    };
  }

  @override
  Future<frb.BridgeHistoryPage> crateApiQueryEntryHistoryPage({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required String entryId,
    required BigInt expectedRevision,
    required BigInt offset,
    required int limit,
  }) async {
    final raw = await _historyRead('syntheticHistoryPage', {
      ..._historyIdentity(
        hostHandle,
        sessionHandle,
        epoch,
        entryId,
        expectedRevision,
      ),
      'offset': offset.toInt(),
      'limit': limit,
    });
    final start = (raw['offset'] as int?) ?? offset.toInt();
    final total = raw['total'] as int;
    return frb.BridgeHistoryPage(
      epoch: BigInt.from(raw['epoch'] as int),
      revision: BigInt.from(raw['revision'] as int),
      total: BigInt.from(total),
      offset: BigInt.from(start),
      previousOffset: start > 0 ? BigInt.from(start < limit ? 0 : start - limit) : null,
      nextOffset: start + limit < total ? BigInt.from(start + limit) : null,
      history: [
        for (final item in raw['history'] as List)
          frb.BridgeHistorySummary(
            index: BigInt.from(item['index'] as int),
            modified: item['modified'] as String?,
            fields: BigInt.from(item['fields'] as int),
            attachments: BigInt.from(item['attachments'] as int),
          ),
      ],
    );
  }

  @override
  Future<frb.BridgeHistoryDetail> crateApiQueryHistoryDetail({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required String entryId,
    required BigInt expectedRevision,
    required BigInt index,
  }) async {
    final raw = await _historyRead('syntheticHistoryDetail', {
      ..._historyIdentity(
        hostHandle,
        sessionHandle,
        epoch,
        entryId,
        expectedRevision,
      ),
      'index': index.toInt(),
    });
    return frb.BridgeHistoryDetail(
      epoch: BigInt.from(raw['epoch'] as int),
      revision: BigInt.from(raw['revision'] as int),
      index: BigInt.from(raw['index'] as int),
      fields: [
        for (final item in raw['fields'] as List)
          frb.BridgeEntryField(
            name: item['name'] as String,
            protected: item['protected'] as bool,
            empty: item['empty'] == true,
          ),
      ],
    );
  }

  @override
  Future<frb.BridgeHistoryField> crateApiQueryHistoryField({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required String entryId,
    required BigInt expectedRevision,
    required BigInt index,
    required String fieldName,
  }) async {
    final raw = await _historyRead('syntheticHistoryField', {
      ..._historyIdentity(
        hostHandle,
        sessionHandle,
        epoch,
        entryId,
        expectedRevision,
      ),
      'index': index.toInt(),
      'field': fieldName,
    });
    return frb.BridgeHistoryField(
      epoch: BigInt.from(raw['epoch'] as int),
      revision: BigInt.from(raw['revision'] as int),
      value: raw['value'] as String,
    );
  }

  @override
  Future<frb.BridgeEntryDraft> crateApiQueryEntryDraft({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required String entryId,
    required BigInt expectedRevision,
  }) async {
    final detail = await crateApiQueryEntryDetail(
      hostHandle: hostHandle, sessionHandle: sessionHandle, epoch: epoch, entryId: entryId,
    );
    if (detail.revision != expectedRevision) throw frb.BridgeReadError.conflict;
    if (!detail.contentMutationAllowed) throw frb.BridgeReadError.invalidArgument;
    final fields = <frb.BridgeEntryDraftField>[];
    for (final field in detail.fields) {
      final read = await crateApiQueryEntryField(
        hostHandle: hostHandle, sessionHandle: sessionHandle, epoch: epoch,
        entryId: entryId, fieldName: field.name, expectedRevision: expectedRevision,
      );
      if (read.epoch != epoch) throw frb.BridgeReadError.staleEpoch;
      if (read.revision != expectedRevision) throw frb.BridgeReadError.conflict;
      fields.add(frb.BridgeEntryDraftField(
        name: field.name, protected: field.protected, value: read.value,
      ));
    }
    final page = await crateApiQueryEntryAttachments(
      hostHandle: hostHandle, sessionHandle: sessionHandle, epoch: epoch, entryId: entryId,
      expectedRevision: expectedRevision, offset: BigInt.zero, limit: 100,
    );
    return frb.BridgeEntryDraft(fields: fields, attachments: page);
  }

  @override
  Future<frb.BridgeAttachmentPage> crateApiQueryEntryAttachments({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required String entryId,
    required BigInt expectedRevision,
    required BigInt offset,
    required int limit,
  }) async {
    final raw = await _historyRead('syntheticEntryAttachments', {
      ..._historyIdentity(
        hostHandle,
        sessionHandle,
        epoch,
        entryId,
        expectedRevision,
      ),
      'offset': offset.toInt(),
      'limit': limit,
    });
    final start = (raw['offset'] as int?) ?? offset.toInt();
    final total = raw['total'] as int;
    return frb.BridgeAttachmentPage(
      epoch: BigInt.from(raw['epoch'] as int),
      revision: BigInt.from(raw['revision'] as int),
      total: BigInt.from(total),
      offset: BigInt.from(start),
      previousOffset: start > 0 ? BigInt.from(start < limit ? 0 : start - limit) : null,
      nextOffset: start + limit < total ? BigInt.from(start + limit) : null,
      attachments: [
        for (final item in raw['attachments'] as List)
          frb.BridgeAttachmentSummary(
            name: item['name'] as String,
            bytes: BigInt.from(item['bytes'] as int),
          ),
      ],
    );
  }

  @override
  Future<frb.BridgeSessionWriteState> crateApiQuerySessionWriteState({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
  }) async {
    final raw = await coreChannel.invokeMethod<String>('writeStatus', {
      'handle': sessionHandle.toInt(),
      'epoch': epoch.toInt(),
    });
    final status = raw == null ? null : jsonDecode(raw) as Map;
    final state = await coreChannel.invokeMapMethod<String, dynamic>(
      'editingState',
    );
    return frb.BridgeSessionWriteState(
      epoch: BigInt.from(status?['epoch'] as int? ?? epoch.toInt()),
      revision: BigInt.from(state?['revision'] as int? ?? 0),
      dirty: state?['dirty'] == true,
      canSave: state?['authorized'] == true,
      needsRecovery: state?['needsRecovery'] == true,
      readOnlyReasons: state?['authorized'] == false
          ? const [frb.BridgeReadOnlyReason.writePermissionRequired]
          : const [],
    );
  }

  @override
  int crateApiDocumentSnapshotLimit() => 32 * 1024 * 1024;

  @override
  Future<frb.BridgeSubmittedSaveResult> crateApiFinishSubmittedSave({
    frb.BridgeEditingSessionIdentity? scope,
    required bool workspaceAvailable,
    required FutureOr<bool> Function() conflict,
    BigInt? expectedRevision,
    bool? recoveryCanRenew,
    required FutureOr<bool> Function(frb.BridgeSessionWriteState) observe,
    required FutureOr<frb.BridgeSubmittedSaveResult> Function(BigInt) save,
    required FutureOr<bool> Function() isCurrent,
  }) async {
    if (!await isCurrent()) return frb.BridgeSubmittedSaveResult.cancelled;
    if (scope == null) return frb.BridgeSubmittedSaveResult.complete;
    if (!workspaceAvailable) return frb.BridgeSubmittedSaveResult.cancelled;
    final host = scope.host, session = scope.session, epoch = scope.epoch;
    final state = await crateApiQuerySessionWriteState(
      hostHandle: host, sessionHandle: session, epoch: epoch,
    );
    if (!await observe(state) || !await isCurrent()) {
      return frb.BridgeSubmittedSaveResult.cancelled;
    }
    if (expectedRevision != null && state.revision != expectedRevision) {
      throw frb.BridgeReadError.conflict;
    }
    if (state.needsRecovery || recoveryCanRenew != null &&
        (!state.dirty || !(state.canSave || recoveryCanRenew))) throw frb.BridgeReadError.recoveryRequired;
    if (!state.dirty) return frb.BridgeSubmittedSaveResult.complete;
    final result = crateApiSessionSaveConflicted(host: host, session: session, epoch: epoch)
        ? frb.BridgeSubmittedSaveResult.conflict
        : await save(state.revision);
    if (!await isCurrent()) return frb.BridgeSubmittedSaveResult.cancelled;
    if (result == frb.BridgeSubmittedSaveResult.failed &&
        crateApiSessionSaveConflicted(host: host, session: session, epoch: epoch)) {
      return await conflict() || !await isCurrent()
          ? frb.BridgeSubmittedSaveResult.cancelled
          : frb.BridgeSubmittedSaveResult.conflict;
    }
    if (result == frb.BridgeSubmittedSaveResult.complete) {
      final persisted = await crateApiQuerySessionWriteState(
        hostHandle: host, sessionHandle: session, epoch: epoch,
      );
      if (persisted.dirty || persisted.needsRecovery ||
          persisted.revision != state.revision) {
        throw frb.BridgeReadError.commitUncertain;
      }
    }
    if (result == frb.BridgeSubmittedSaveResult.conflict &&
        (!await isCurrent() || await conflict() || !await isCurrent())) {
      return frb.BridgeSubmittedSaveResult.cancelled;
    }
    return result;
  }

  @override
  Future<frb.BridgeSourceReloadOutcome> crateApiReloadSelectedSource({
    required frb.BridgeSelectionRetirements retirements,
    String? selection,
    required bool ownsSelection,
    required FutureOr<String?> Function(String) read,
    required FutureOr<bool> Function() adopt,
    required FutureOr<bool> Function(String) release,
    required FutureOr<bool> Function() isCurrent,
  }) async {
    final current = await isCurrent();
    if (selection == null || selection.isEmpty) {
      return current
          ? frb.BridgeSourceReloadOutcome.missingSelection
          : frb.BridgeSourceReloadOutcome.notAdopted;
    }
    final actual = current ? await read(selection) : null;
    if (actual == selection) {
      if (!await isCurrent()) {
        if (!await release(selection)) throw frb.BridgeReadError.retirementUnconfirmed;
        return frb.BridgeSourceReloadOutcome.notAdopted;
      }
      return await adopt() && await isCurrent()
          ? frb.BridgeSourceReloadOutcome.adopted
          : frb.BridgeSourceReloadOutcome.notAdopted;
    }
    var retired = actual == null || await release(actual);
    final different = actual != null && await isCurrent();
    if (ownsSelection) retired = await release(selection) && retired;
    if (!retired) {
      window.cancelAuthentication();
      window.observe();
      throw frb.BridgeReadError.retirementUnconfirmed;
    }
    return different && await isCurrent()
        ? frb.BridgeSourceReloadOutcome.differentSelection
        : frb.BridgeSourceReloadOutcome.notAdopted;
  }

  @override
  Future<bool> crateApiRunSelectedSourceHandoff({
    required frb.BridgeSelectionRetirements retirements,
    required String selection,
    required FutureOr<bool> Function() prepare,
    required FutureOr<frb.BridgeSourceAdoption> Function() adopt,
    required FutureOr<bool> Function(String) release,
    required FutureOr<bool> Function() remember,
    required bool shouldRemember,
    required bool refresh,
    required FutureOr<String?> Function() retained,
    required FutureOr<bool> Function() isCurrent,
  }) async {
    Future<bool> retire(String reference) async =>
        await retirements.release(
          selection: reference,
          retained: (candidate) async => await retained() == candidate,
          release: release,
        ) != false;

    if (refresh && await isCurrent() && await retained() != selection) {
      if (!await retire(selection)) throw frb.BridgeReadError.retirementUnconfirmed;
      throw frb.BridgeReadError.staleEpoch;
    }
    var committed = false;
    var retired = true;
    if (await isCurrent() && await prepare() && await isCurrent()) {
      await retained();
      if (await isCurrent()) {
        final result = await adopt();
        final previous = result.previous;
        if (previous != null && previous != selection) retired = await retire(previous);
        committed = result.committed;
        if (committed && retired && shouldRemember && await isCurrent()) await remember();
      }
    }
    if (!await retire(selection) || !retired) throw frb.BridgeReadError.retirementUnconfirmed;
    return committed && await isCurrent();
  }

  @override
  bool crateApiCreatedSelectionCurrent({String? original, String? observed, required String created}) =>
      observed == null || observed == original || observed == created;

  @override
  Future<bool> crateApiCompleteCreatedSourceHandoff({
    required FutureOr<bool> Function() adopt,
    required FutureOr<bool> Function() close,
    required String selection,
    required FutureOr<frb.BridgeCreatedAuthentication?> Function() unlock,
    required FutureOr<bool> Function() retained,
    required FutureOr<bool> Function() selected,
  }) async {
    final adopted = await adopt() && await retained();
    if (!await close()) throw frb.BridgeReadError.retirementUnconfirmed;
    if (!adopted || !await retained()) return false;
    final receipt = await unlock();
    return receipt != null && receipt.selection == selection && await selected();
  }

  @override
  bool crateApiGroupOperationAllowed({
    required frb.BridgeGroupOperation operation,
    required bool root,
    required bool recycleBin,
    required bool recycled,
  }) {
    if (operation == frb.BridgeGroupOperation.emptyRecycleBin) return recycleBin;
    if (root || recycleBin) return false;
    return switch (operation) {
      frb.BridgeGroupOperation.move || frb.BridgeGroupOperation.trash => !recycled,
      frb.BridgeGroupOperation.restore || frb.BridgeGroupOperation.delete => recycled,
      frb.BridgeGroupOperation.emptyRecycleBin => false,
    };
  }

  @override
  bool crateApiCanPreviewAttachmentText({required String name, required BigInt size}) =>
      size <= BigInt.from(256 * 1024) && name.endsWith('.txt');

  @override
  bool crateApiSessionSaveConflicted({
    required BigInt host,
    required BigInt session,
    required BigInt epoch,
  }) => false;

  @override
  Future<frb.BridgeSessionWriteState> crateApiQueryCleanSessionWriteState({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    BigInt? expectedRevision,
    required bool requireWriter,
  }) async {
    final state = await crateApiQuerySessionWriteState(
      hostHandle: hostHandle, sessionHandle: sessionHandle, epoch: epoch,
    );
    if (state.dirty || state.needsRecovery ||
        (requireWriter && !state.canSave) ||
        (expectedRevision != null && expectedRevision != state.revision)) {
      throw frb.BridgeReadError.conflict;
    }
    return state;
  }

  BigInt crateApiEditorBaseRevision({
    required frb.BridgeSaveState state,
    required BigInt epoch,
    BigInt? observed,
  }) {
    if (state.epoch != epoch) throw frb.BridgeEditorBaseError.stale;
    if (state.phase != frb.BridgeSavePhase.clean || state.savedRevision != state.revision) {
      throw frb.BridgeEditorBaseError.dirty;
    }
    if (observed != null && observed != state.revision) {
      throw frb.BridgeEditorBaseError.revisionChanged;
    }
    return state.revision;
  }

  @override
  Future<frb.BridgeAttachmentChangeReply> crateApiAddStagedEntryAttachment({
    required frb.BridgeAttachmentRetirementScope scope,
    required String entry,
    required BigInt revision,
    required FutureOr<frb.BridgeSaveScopeReply> Function() open,
    required FutureOr<frb.BridgeAttachmentPickReply> Function() select,
    required FutureOr<bool> Function() close,
    required FutureOr<void> Function(BigInt) accepted,
    required FutureOr<String?> Function(BigInt) save,
    required FutureOr<bool> Function(frb.BridgeMutationRetryNotice) confirmRetry,
    required FutureOr<bool> Function() current,
  }) async {
    if (!await current()) return const frb.BridgeAttachmentChangeReply(changed: false);
    try {
      await _retryAttachmentRetirements(scope);
    } on frb.BridgeReadError {
      return const frb.BridgeAttachmentChangeReply(changed: false, failure: 'attachment_unavailable');
    }
    final writer = await open();
    String? issue = writer.failure;
    BigInt? version;
    try {
      if (issue == null && await current()) {
        final pick = await select();
        issue = pick.failure;
        if (pick.item?.token case final token? when await current()) {
          final commit = await crateApiCommitEntryWorkspace(
            request: writer.request!, expectedRevision: revision,
            workspace: frb.BridgeEntryWorkspace(id: entry, fields: const [], removeAttachments: const [], attachmentTokens: [token]),
          );
          version = commit.state.revision;
          await accepted(version);
        }
      }
    } finally {
      if (!await close()) issue = 'attachment_unavailable';
    }
    if (issue == null && version != null && await current()) issue = await save(version);
    return frb.BridgeAttachmentChangeReply(changed: version != null && issue == null, failure: issue);
  }

  @override
  Future<frb.BridgeAttachmentChangeOutcome> crateApiRunAttachmentChange({
    required frb.BridgeEditingSessionIdentity scope,
    required String entryId,
    required BigInt revision,
    String? selection,
    required FutureOr<bool> Function(frb.BridgeSessionWriteState) observe,
    required FutureOr<frb.BridgeSubmittedSaveResult> Function(BigInt) save,
    required FutureOr<frb.BridgeSaveGrantReply> Function(String) selectGrant,
    required FutureOr<String?> Function(String, frb.BridgeEditingAuthorization) adoptGrant,
    required FutureOr<String?> Function(BigInt, bool) closeGrant,
    required FutureOr<frb.BridgeAttachmentChangeOutcome> Function() submit,
    required FutureOr<bool> Function() isCurrent,
  }) async {
    Future<void> checkTarget() async {
      if (crateApiSessionSaveConflicted(host: scope.host, session: scope.session, epoch: scope.epoch)) {
        throw frb.BridgeWorkspaceGrantError.externalModification;
      }
      final detail = await crateApiQueryEntryDetail(
        hostHandle: scope.host, sessionHandle: scope.session, epoch: scope.epoch, entryId: entryId,
      );
      if (detail.revision != revision || !detail.contentMutationAllowed) {
        throw frb.BridgeWorkspaceGrantError.conflict;
      }
    }
    if (!await isCurrent()) return frb.BridgeAttachmentChangeOutcome.cancelled;
    await checkTarget();
    final outcome = await crateApiFinishSubmittedSave(scope: scope, workspaceAvailable: true,
        expectedRevision: revision, observe: observe, save: save, conflict: () => false, isCurrent: isCurrent);
    if (outcome == frb.BridgeSubmittedSaveResult.cancelled) return frb.BridgeAttachmentChangeOutcome.cancelled;
    if (outcome == frb.BridgeSubmittedSaveResult.conflict) {
      throw frb.BridgeWorkspaceGrantError.externalModification;
    }
    if (outcome != frb.BridgeSubmittedSaveResult.complete) return frb.BridgeAttachmentChangeOutcome.saveFailed;
    try {
      await _prepareWorkspaceMutation(hostHandle: scope.host, sessionHandle: scope.session, epoch: scope.epoch,
          expectedRevision: revision, requireClean: true, selection: selection, selectGrant: selectGrant,
          adoptGrant: adoptGrant, closeGrant: closeGrant, isCurrent: isCurrent);
    } on frb.BridgeWorkspaceGrantError catch (error) {
      if (error == frb.BridgeWorkspaceGrantError.revoked || error == frb.BridgeWorkspaceGrantError.denied) {
        return frb.BridgeAttachmentChangeOutcome.cancelled;
      }
      rethrow;
    }
    if (!await isCurrent()) return frb.BridgeAttachmentChangeOutcome.cancelled;
    final state = await crateApiQueryCleanSessionWriteState(
      hostHandle: scope.host, sessionHandle: scope.session, epoch: scope.epoch,
      expectedRevision: revision, requireWriter: true,
    );
    if (!await observe(state) || !await isCurrent()) return frb.BridgeAttachmentChangeOutcome.cancelled;
    await checkTarget();
    final result = await submit();
    return await isCurrent() ? result : frb.BridgeAttachmentChangeOutcome.cancelled;
  }

  @override
  Future<frb.BridgeVaultSettingsDecision> crateApiPlanVaultSettingsChange({
    required frb.BridgeAttachmentRetirementScope scope,
    required BigInt revision,
    required frb.BridgeVaultSettingsInput input,
  }) async => (await _planVaultSettings(scope, revision, input)).decision;

  Future<({
    frb.BridgeVaultSettingsDecision decision,
    frb.BridgeVaultMetadataMutation? mutation,
  })> _planVaultSettings(
    frb.BridgeAttachmentRetirementScope scope,
    BigInt revision,
    frb.BridgeVaultSettingsInput input,
  ) async {
    final current = await crateApiQueryVaultSettings(
      hostHandle: scope.host, sessionHandle: scope.session, epoch: scope.epoch,
    );
    if (current.revision != revision) throw frb.BridgeReadError.conflict;
    const invalid = frb.BridgeVaultSettingsDecision.invalid;
    int? read(frb.BridgeVaultSettingsLimit limit, int? original, int unit) {
      switch (limit.mode) {
        case frb.BridgeVaultSettingsLimitMode.keep: return original;
        case frb.BridgeVaultSettingsLimitMode.unlimited: return -1;
        case frb.BridgeVaultSettingsLimitMode.limited:
          final value = BigInt.tryParse(limit.text.trim());
          if (value == null || value < BigInt.zero) throw const FormatException();
          final scaled = value * BigInt.from(unit);
          if (scaled > BigInt.from(0x7fffffffffffffff)) throw const FormatException();
          return scaled.toInt();
      }
    }
    final unit = switch (input.sizeUnit) {
      frb.BridgeVaultSettingsSizeUnit.bytes => 1,
      frb.BridgeVaultSettingsSizeUnit.kibibytes => 1024,
      frb.BridgeVaultSettingsSizeUnit.mebibytes => 1048576,
    };
    final int? items, size;
    try {
      items = read(input.historyItems, current.historyMaxItems, 1);
      size = read(input.historySize, current.historyMaxSize, unit);
    } on FormatException {
      return (decision: invalid, mutation: null);
    }
    final name = input.name == (current.name ?? '') ? null : input.name;
    if (name != null &&
        crateApiCheckVaultNameInput(name: name) != frb.BridgeInputCheck.valid) {
      return (decision: invalid, mutation: null);
    }
    final itemsChanged = items != current.historyMaxItems;
    final sizeChanged = size != current.historyMaxSize;
    final recycle = input.recycleBinEnabled == current.recycleBinEnabled
        ? null : input.recycleBinEnabled;
    if (name == null && !itemsChanged && !sizeChanged && recycle == null) {
      return (decision: frb.BridgeVaultSettingsDecision.unchanged, mutation: null);
    }
    final confirmation = itemsChanged || sizeChanged;
    return (
      decision: confirmation
          ? frb.BridgeVaultSettingsDecision.confirmHistory
          : frb.BridgeVaultSettingsDecision.ready,
      mutation: frb.BridgeVaultMetadataMutation(
        name: name, historyMaxItems: itemsChanged ? items : null,
        historyMaxSize: sizeChanged ? size : null,
        recycleBinEnabled: recycle, confirmHistoryPruning: confirmation,
      ),
    );
  }

  @override
  Future<frb.BridgeWorkspaceMutationResult> crateApiRunWorkspaceMutation({
    required frb.BridgeAttachmentRetirementScope scope,
    BigInt? expectedRevision,
    required frb.BridgeWorkspaceMutation mutation,
    String? selection,
    required FutureOr<frb.BridgeSaveGrantReply> Function(String) selectGrant,
    required FutureOr<String?> Function(String, frb.BridgeEditingAuthorization) adoptGrant,
    required FutureOr<String?> Function(BigInt, bool) closeGrant,
    required FutureOr<frb.BridgeSaveScopeReply> Function() open,
    required FutureOr<frb.BridgeSafeSavePolicy?> Function() policy,
    required FutureOr<bool> Function() close,
    required FutureOr<bool> Function() current,
    required FutureOr<bool> Function() canDispatch,
  }) async {
    const revoked = frb.BridgeWorkspaceMutationResult(grantError: frb.BridgeWorkspaceGrantError.revoked);
    Future<bool> dispatch() async => await current() && await canDispatch();
    if (!await dispatch()) return revoked;
    if (crateApiSessionSaveConflicted(host: scope.host, session: scope.session, epoch: scope.epoch)) {
      return const frb.BridgeWorkspaceMutationResult(grantError: frb.BridgeWorkspaceGrantError.externalModification);
    }
    final recycle = mutation.recycle;
    final structural = mutation.structural;
    final expected = structural?.expected;
    final original = expected?.scope;
    if (recycle != null &&
        (recycle.host != scope.host || recycle.session != scope.session || recycle.epoch != scope.epoch) ||
        original != null &&
        (original.hostHandle != scope.host || original.sessionHandle != scope.session || original.epoch != scope.epoch)) {
      return const frb.BridgeWorkspaceMutationResult(saveError: frb.BridgeSaveError.staleEpoch);
    }
    final credential = mutation.credential;
    final groupNameEdit = mutation.group?.kind == frb.BridgeGroupMutationKind.create ||
        mutation.group?.kind == frb.BridgeGroupMutationKind.rename;
    final moving = mutation.group?.kind == frb.BridgeGroupMutationKind.move ||
        mutation.entries?.any((entry) => entry.kind == frb.BridgeEntryMutationKind.move) == true;
    if (expectedRevision != null && (groupNameEdit || moving)) {
      final state = await crateApiQuerySessionWriteState(
        hostHandle: scope.host, sessionHandle: scope.session, epoch: scope.epoch,
      );
      if (state.revision != expectedRevision) {
        return frb.BridgeWorkspaceMutationResult(
          failure: groupNameEdit ? 'group_edit_reopen' : 'move_reselect',
        );
      }
    }
    if (credential != null) {
      final check = crateApiCheckMasterPasswordInput(
        bytes: utf8.encode(credential.password).length, confirmationMatches: true,
      );
      if (check != frb.BridgeInputCheck.valid) {
        return const frb.BridgeWorkspaceMutationResult(failure: 'master_password_required');
      }
      try {
        crateApiEditorBaseRevision(state: credential.expected, epoch: scope.epoch, observed: expectedRevision);
      } on frb.BridgeEditorBaseError catch (error) {
        return switch (error) {
          frb.BridgeEditorBaseError.stale =>
            const frb.BridgeWorkspaceMutationResult(saveError: frb.BridgeSaveError.staleEpoch),
          frb.BridgeEditorBaseError.dirty =>
            const frb.BridgeWorkspaceMutationResult(failure: 'dirty'),
          frb.BridgeEditorBaseError.revisionChanged =>
            const frb.BridgeWorkspaceMutationResult(saveError: frb.BridgeSaveError.conflict),
        };
      }
    }
    final revision = recycle?.revision ?? expected?.revision ?? credential?.expected.revision;
    if (revision != null && expectedRevision != null && revision != expectedRevision) {
      return const frb.BridgeWorkspaceMutationResult(saveError: frb.BridgeSaveError.conflict);
    }
    frb.BridgeVaultMetadataMutation? metadata;
    if (mutation.vaultSettings case final update?) {
      if (expectedRevision == null) {
        return const frb.BridgeWorkspaceMutationResult(saveError: frb.BridgeSaveError.invalidArgument);
      }
      try {
        final plan = await _planVaultSettings(scope, expectedRevision, update.input);
        switch (plan.decision) {
          case frb.BridgeVaultSettingsDecision.invalid:
            return const frb.BridgeWorkspaceMutationResult(failure: 'vault_settings_invalid');
          case frb.BridgeVaultSettingsDecision.unchanged:
            return const frb.BridgeWorkspaceMutationResult(failure: 'vault_settings_unchanged');
          case frb.BridgeVaultSettingsDecision.confirmHistory:
            if (!update.confirmHistoryPruning) {
              return const frb.BridgeWorkspaceMutationResult(failure: 'vault_settings_confirmation_required');
            }
          case frb.BridgeVaultSettingsDecision.ready:
            break;
        }
        metadata = plan.mutation;
      } on frb.BridgeReadError catch (error) {
        if (error == frb.BridgeReadError.conflict) {
          return const frb.BridgeWorkspaceMutationResult(saveError: frb.BridgeSaveError.conflict);
        }
        return const frb.BridgeWorkspaceMutationResult(failure: 'vault_settings_unavailable');
      }
    }
    final ({BigInt revision, bool? newlyObservedWritable}) grant;
    try {
      grant = await _prepareWorkspaceMutation(
        hostHandle: scope.host, sessionHandle: scope.session, epoch: scope.epoch,
        expectedRevision: revision ?? expectedRevision,
        requireClean: recycle != null || metadata != null || structural != null || credential != null,
        selection: selection, selectGrant: selectGrant, adoptGrant: adoptGrant, closeGrant: closeGrant,
        isCurrent: dispatch,
      );
    } on frb.BridgeWorkspaceGrantError catch (error) {
      return frb.BridgeWorkspaceMutationResult(grantError: error);
    }
    frb.BridgeSaveState? accepted;
    frb.BridgeSaveError? error;
    String? failure;
    try {
      final opened = await _prepareSessionWriteScope(scope: scope, open: open, current: dispatch);
      failure = opened.failure;
      if (const {'stale', 'closed', 'core_2', 'core_3', 'core_4'}.contains(failure)) failure = 'core_4';
      if (failure == null) {
        final request = opened.request!;
        final settings = await policy();
        if (!await dispatch()) {
          failure = 'core_4';
        } else if (settings == null) {
          failure = 'preferences';
        } else {
          final revision = grant.revision;
          accepted = await switch (mutation) {
            frb.BridgeWorkspaceMutation(entries: final operations?) =>
              crateApiMutateEntries(request: request, expectedRevision: revision, operations: operations, policy: settings),
            frb.BridgeWorkspaceMutation(group: final group?) =>
              crateApiMutateGroup(request: request, expectedRevision: revision, mutation: group, policy: settings),
            frb.BridgeWorkspaceMutation(content: final content?) =>
              crateApiMutateEntryContent(request: request, expectedRevision: revision, mutation: content, policy: settings),
            _ when metadata != null =>
              crateApiMutateMetadata(request: request, expectedRevision: revision, mutation: metadata, policy: settings),
            frb.BridgeWorkspaceMutation(recycle: final recycle?) =>
              crateApiApplyRecycleAction(request: request, plan: recycle, policy: settings),
            frb.BridgeWorkspaceMutation(structural: final history?) =>
              crateApiExecuteStructuralHistory(request: request, expected: history.expected, direction: history.direction, policy: settings),
            frb.BridgeWorkspaceMutation(credential: final credential?) =>
              crateApiChangeMasterPassword(request: request, expectedRevision: revision, newPassword: credential.password, policy: settings),
            _ => throw frb.BridgeSaveError.invalidArgument,
          };
        }
      }
    } on frb.BridgeSaveError catch (issue) {
      error = issue;
    } finally {
      if (!await close()) {
        (_pendingAttachmentCleanup[scope] ??= []).add(() async => await close());
        if (error == null) failure ??= 'save_scope_unavailable';
      }
    }
    if (!await current()) return revoked;
    return frb.BridgeWorkspaceMutationResult(
      accepted: accepted, authorization: grant.newlyObservedWritable, saveError: error, failure: failure,
    );
  }

  Future<({BigInt revision, bool? newlyObservedWritable})> _prepareWorkspaceMutation({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    BigInt? expectedRevision,
    required bool requireClean,
    String? selection,
    required FutureOr<frb.BridgeSaveGrantReply> Function(String) selectGrant,
    required FutureOr<String?> Function(String, frb.BridgeEditingAuthorization) adoptGrant,
    required FutureOr<String?> Function(BigInt, bool) closeGrant,
    required FutureOr<bool> Function() isCurrent,
  }) async {
    void checkConflict() {
      if (crateApiSessionSaveConflicted(host: hostHandle, session: sessionHandle, epoch: epoch)) {
        throw frb.BridgeWorkspaceGrantError.externalModification;
      }
    }
    if (!await isCurrent()) throw frb.BridgeWorkspaceGrantError.revoked;
    checkConflict();
    final state = await crateApiQuerySessionWriteState(
      hostHandle: hostHandle, sessionHandle: sessionHandle, epoch: epoch,
    );
    if (state.needsRecovery) throw frb.BridgeWorkspaceGrantError.recovery;
    if (expectedRevision != null && expectedRevision != state.revision ||
        (requireClean || selection != null) && state.dirty) throw frb.BridgeWorkspaceGrantError.conflict;
    if (!state.canSave && (selection != null || requireClean)) {
      if (selection == null) throw frb.BridgeWorkspaceGrantError.conflict;
      final granted = await crateApiRunSelectedEditingAuthorization(
        selection: selection, expectedRevision: state.revision,
        session: frb.BridgeEditingSessionIdentity(host: hostHandle, session: sessionHandle, epoch: epoch),
        select: (id) async => (await selectGrant(id)).scope,
        adopt: (ticket, receipt) async => await adoptGrant(ticket, receipt) == null,
        close: (reg, complete) async => await closeGrant(reg, complete) == null,
        isCurrent: isCurrent,
      );
      if (!granted) throw frb.BridgeWorkspaceGrantError.denied;
    }
    if (!await isCurrent()) throw frb.BridgeWorkspaceGrantError.revoked;
    checkConflict();
    return (revision: state.revision, newlyObservedWritable: selection == null ? null : true);
  }

  @override
  Future<frb.BridgeWebsiteLaunch> crateApiPrepareEntryWebsite({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required String entryId,
    required BigInt expectedRevision,
  }) async {
    final raw = await _historyRead(
      'syntheticPrepareWebsite',
      _historyIdentity(
        hostHandle,
        sessionHandle,
        epoch,
        entryId,
        expectedRevision,
      ),
    );
    return frb.BridgeWebsiteLaunch(
      epoch: BigInt.from(raw['epoch'] as int),
      revision: BigInt.from(raw['revision'] as int),
      launchToken: BigInt.from(raw['launchToken'] as int),
    );
  }

  @override
  Future<frb.BridgeClipboardCopyOutcome> crateApiCopyWorkspaceField({
    required frb.BridgeEditingSessionIdentity session,
    required String entryId,
    required String fieldName,
    BigInt? historyIndex,
    required BigInt expectedRevision,
    required FutureOr<bool> Function() isCurrent,
    required FutureOr<bool> Function(String) copy,
  }) async {
    if (!await isCurrent()) return frb.BridgeClipboardCopyOutcome.revoked;
    final resolved = historyIndex == null
        ? await crateApiQueryEntryField(
            hostHandle: session.host, sessionHandle: session.session, epoch: session.epoch,
            entryId: entryId, fieldName: fieldName, expectedRevision: expectedRevision,
          )
        : await crateApiQueryHistoryField(
            hostHandle: session.host, sessionHandle: session.session, epoch: session.epoch,
            entryId: entryId, index: historyIndex, fieldName: fieldName,
            expectedRevision: expectedRevision,
          );
    final (epoch, revision, value) = switch (resolved) {
      frb.BridgeEntryFieldValue f => (f.epoch, f.revision, f.value),
      frb.BridgeHistoryField f => (f.epoch, f.revision, f.value),
      _ => throw StateError('Unexpected synthetic field reply'),
    };
    if (epoch != session.epoch) throw frb.BridgeReadError.staleEpoch;
    if (revision != expectedRevision) throw frb.BridgeReadError.conflict;
    if (utf8.encode(value).length > 8192) throw frb.BridgeReadError.resourceLimit;
    return _syntheticClipboardCopy(value, isCurrent, copy);
  }

  @override
  Future<frb.BridgeClipboardCopyOutcome> crateApiCopyGeneratedPassword({
    required frb.BridgeEditingSessionIdentity session,
    required String value,
    required FutureOr<bool> Function() isCurrent,
    required FutureOr<bool> Function(String) copy,
  }) => _syntheticClipboardCopy(value, isCurrent, copy);

  Future<frb.BridgeClipboardCopyOutcome> _syntheticClipboardCopy(
    String value,
    FutureOr<bool> Function() isCurrent,
    FutureOr<bool> Function(String) copy,
  ) async {
    if (utf8.encode(value).length > 8192) throw frb.BridgeReadError.resourceLimit;
    if (!await isCurrent()) return frb.BridgeClipboardCopyOutcome.revoked;
    final copied = await copy(value);
    if (!await isCurrent()) return frb.BridgeClipboardCopyOutcome.revoked;
    return copied
        ? frb.BridgeClipboardCopyOutcome.copied
        : frb.BridgeClipboardCopyOutcome.unavailable;
  }

  @override
  Future<frb.BridgeEntryFieldValue> crateApiQueryEntryField({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required String entryId,
    required String fieldName,
    required BigInt expectedRevision,
  }) async {
    final raw = await _historyRead('syntheticEntryField', {
      ..._historyIdentity(
        hostHandle,
        sessionHandle,
        epoch,
        entryId,
        expectedRevision,
      ),
      'field': fieldName,
    });
    final value = raw['value'] as String;
    if (utf8.encode(value).length > 8192) throw frb.BridgeReadError.resourceLimit;
    return frb.BridgeEntryFieldValue(
      epoch: BigInt.from(raw['epoch'] as int),
      revision: BigInt.from(
        (raw['revision'] as int?) ?? expectedRevision.toInt(),
      ),
      value: value,
    );
  }

  Future<frb.BridgeGeneratedPassword> _generateDraft(
    String method,
    BigInt host,
    BigInt handle,
    BigInt epoch,
    Map<String, dynamic> options,
  ) async {
    if (host != BigInt.two || handle != BigInt.one || epoch != BigInt.one)
      throw frb.BridgeReadError.invalidArgument;
    final raw = await _historyRead(method, {
      'host': host.toInt(),
      'handle': handle.toInt(),
      'epoch': epoch.toInt(),
      ...options,
    });
    return frb.BridgeGeneratedPassword(
      epoch: BigInt.from(raw['epoch'] as int),
      revision: BigInt.from((raw['revision'] as int?) ?? 0),
      value: raw['value'] as String,
      entropyBits: raw['entropyBits'] as int,
    );
  }

  @override
  Future<String> crateApiVaultSourceFormat({
    required BigInt hostHandle,
    required BigInt sourceHandle,
  }) async => '4.1';

  @override
  frb.BridgePasswordGeneratorLimits crateApiPasswordGeneratorLimits() =>
      const frb.BridgePasswordGeneratorLimits(
        minLength: 8, maxLength: 128, minWords: 6, maxWords: 12, maxExclusions: 96,
      );

  @override
  bool crateApiValidPasswordExclusions({required String excluded}) =>
      excluded.length <= 96 &&
      excluded.codeUnits.every((unit) => unit >= 0x20 && unit <= 0x7e);

  @override
  Future<frb.BridgeStandalonePassword> crateApiGenerateStandalonePassword({
    required frb.BridgePasswordOptions options,
  }) async => const frb.BridgeStandalonePassword(
    value: 'synthetic-only-candidate',
    entropyBits: 100,
  );

  @override
  Future<frb.BridgeStandalonePassword> crateApiGenerateStandalonePassphrase({
    required int words,
    required String separator,
  }) async => frb.BridgeStandalonePassword(
    value: List.filled(words, 'synthetic').join(separator),
    entropyBits: 77,
  );

  @override
  Future<frb.BridgeGeneratedPassword> crateApiGenerateDraftPassword({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required BigInt expectedRevision,
    frb.BridgePasswordOptions? options,
    int? words,
  }) async {
    if ((options == null) == (words == null)) throw frb.BridgeReadError.invalidArgument;
    final value = options != null
        ? await crateApiGeneratePassword(hostHandle: hostHandle, sessionHandle: sessionHandle, epoch: epoch, options: options)
        : await crateApiGeneratePassphrase(hostHandle: hostHandle, sessionHandle: sessionHandle, epoch: epoch, words: words!);
    if (value.epoch != epoch || value.revision != expectedRevision) throw frb.BridgeReadError.conflict;
    return value;
  }

  Future<frb.BridgeGeneratedPassword> crateApiGeneratePassword({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required frb.BridgePasswordOptions options,
  }) => _generateDraft(
    'syntheticGeneratePassword',
    hostHandle,
    sessionHandle,
    epoch,
    {
      'mode': 'random',
      'length': options.length,
      'classes': options.classes,
      'excludeSimilar': options.excludeSimilar,
      'excluded': options.excluded,
    },
  );
  Future<frb.BridgeGeneratedPassword> crateApiGeneratePassphrase({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required int words,
  }) => _generateDraft(
    'syntheticGeneratePassphrase',
    hostHandle,
    sessionHandle,
    epoch,
    {'mode': 'phrase', 'words': words},
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError(
    'No synthetic FRB implementation for this query',
  );
}

final syntheticRustApi = SyntheticRustApi();

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  RustLib.initMock(api: syntheticRustApi);
  await testMain();
}

class PlatformExceptionFixture implements Exception {
  const PlatformExceptionFixture(this.code);
  final String code;
}

class _SyntheticAttachmentHandoff implements frb.BridgeAttachmentHandoff {
  _SyntheticAttachmentHandoff(this.api);

  final SyntheticRustApi api;
  final _tokens = <String, String>{};
  bool _retired = false;

  FutureOr<bool> Function()? _closeScope;

  @override
  Future<frb.BridgeSaveScopeReply> prepareScope({
    required frb.BridgeAttachmentRetirementScope scope,
    required BigInt revision,
    String? selection,
    required FutureOr<frb.BridgeSaveGrantReply> Function(String) selectGrant,
    required FutureOr<String?> Function(String, frb.BridgeEditingAuthorization) adoptGrant,
    required FutureOr<String?> Function(BigInt, bool) closeGrant,
    required FutureOr<frb.BridgeSaveScopeReply> Function() open,
    required FutureOr<bool> Function() close,
    required FutureOr<bool> Function() current,
  }) async {
    Future<bool> live() async => !_retired && await current();
    if (_closeScope != null || !await live()) throw frb.BridgeWorkspaceGrantError.revoked;
    if (api.crateApiSessionSaveConflicted(host: scope.host, session: scope.session, epoch: scope.epoch)) {
      throw frb.BridgeWorkspaceGrantError.externalModification;
    }
    await api._prepareWorkspaceMutation(
      hostHandle: scope.host, sessionHandle: scope.session, epoch: scope.epoch,
      expectedRevision: revision, requireClean: true, selection: selection,
      selectGrant: selectGrant, adoptGrant: adoptGrant, closeGrant: closeGrant, isCurrent: live,
    );
    final reply = await api._prepareSessionWriteScope(scope: scope, open: open, current: live);
    if (reply.request != null && reply.failure == null) {
      try {
        await api.crateApiQueryCleanSessionWriteState(
          hostHandle: scope.host, sessionHandle: scope.session, epoch: scope.epoch,
          expectedRevision: revision, requireWriter: true,
        );
        if (await live()) {
          _closeScope = close;
          return reply;
        }
      } on frb.BridgeReadError {
        await api._enqueueAttachmentCleanup(scope, () async => await close());
        throw frb.BridgeWorkspaceGrantError.conflict;
      }
    }
    await api._enqueueAttachmentCleanup(scope, () async => await close());
    return reply;
  }

  @override
  Future<frb.BridgeStagedAttachment?> pick({
    required frb.BridgeAttachmentRetirementScope scope,
    required FutureOr<frb.BridgeStagedAttachment?> Function() select,
    required FutureOr<bool> Function(List<String>) discard,
    required FutureOr<bool> Function() current,
  }) async {
    const maximum = 8;
    if (_retired || !await current()) return null;
    if (_tokens.length >= maximum) throw frb.BridgeReadError.resourceLimit;
    final item = await select();
    if (item == null) {
      if (!await current()) throw frb.BridgeReadError.staleEpoch;
      return null;
    }
    final live = await current(), token = item.token;
    if (_tokens.containsKey(token)) return null;
    final name = item.name;
    final atCapacity = _tokens.length >= maximum;
    final duplicateName = _tokens.containsValue(name);
    if (live && !_retired && token != null && token.isNotEmpty &&
        name != null && item.bytes != null && !atCapacity && !duplicateName) {
      _tokens[token] = name;
      return item;
    }
    if (token != null && token.isNotEmpty) {
      await api._enqueueAttachmentCleanup(scope, () async => await discard([token]));
    }
    if (live && !_retired) {
      if (name == null || item.bytes == null || token == null || token.isEmpty) {
        throw frb.BridgeReadError.invalidArgument;
      }
      if (duplicateName) throw frb.BridgeReadError.conflict;
      throw frb.BridgeReadError.resourceLimit;
    }
    return null;
  }

  @override
  Future<bool> remove({
    required String token,
    required FutureOr<bool> Function(List<String>) discard,
  }) async {
    if (!_tokens.containsKey(token)) return false;
    if (!await discard([token])) throw frb.BridgeReadError.storageUnavailable;
    return _tokens.remove(token) != null;
  }

  @override
  Future<void> close({
    required frb.BridgeAttachmentRetirementScope scope,
    required bool consumed,
    required FutureOr<bool> Function(List<String>) discard,
    required FutureOr<bool> Function() close,
  }) async {
    if (_retired) return;
    _retired = true;
    final tokens = consumed ? <String>[] : _tokens.keys.toList();
    _tokens.clear();
    final release = _closeScope ?? close;
    _closeScope = null;
    await api._enqueueAttachmentCleanup(scope, () async {
      if (tokens.isNotEmpty) {
        if (!await discard(tokens)) return false;
        tokens.clear();
      }
      return await release();
    });
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SyntheticMutationReceipt implements frb.BridgeMutationCoordinator {
  frb.BridgeHistoryMutationTarget? target;
  BigInt? revision;
  bool blocked = false;
  @override
  BigInt? pendingRevision() => revision;
  @override
  bool retryBlocked() => blocked;
  @override
  bool recordAccepted({required BigInt revision}) {
    if (this.revision != null || blocked) return false;
    if (revision <= BigInt.zero) {
      blocked = true;
      return false;
    }
    this.revision = revision;
    return true;
  }

  @override
  frb.BridgeMutationRetryAction nextAction({required bool staged}) {
    if (blocked || (staged && revision == null)) {
      blocked = true;
      return frb.BridgeMutationRetryAction.requireConfirmation;
    }
    return revision == null
        ? frb.BridgeMutationRetryAction.submit
        : frb.BridgeMutationRetryAction.persistAccepted;
  }

  void _recordFailure({required String code}) {
    if (code == 'save_grant_unconfirmed') blocked = true;
    if (revision == null &&
        const [
          'core_14',
          'core_15',
          'core_255',
          'workspace_unconfirmed',
          'credential_unconfirmed',
          'mutation_unconfirmed',
          'bridge_unavailable',
          'unknown',
        ].contains(code))
      blocked = true;
  }

  @override
  Future<frb.BridgeConfirmedMutationOutcome> retryConfirmed({
    required frb.BridgeSaveFailureContext context,
    required FutureOr<frb.BridgeConfirmedMutationAttempt> Function() attempt,
    required FutureOr<bool> Function(frb.BridgeMutationRetryNotice) confirmRetry,
    required FutureOr<bool> Function() isCurrent,
  }) async {
    while (await isCurrent()) {
      if (blocked) return frb.BridgeConfirmedMutationOutcome.failed;
      final reply = await attempt();
      if (reply.revoked || !await isCurrent()) break;
      if (reply.saved) return frb.BridgeConfirmedMutationOutcome.saved;
      if (context == frb.BridgeSaveFailureContext.structuralUndo && revision == null) {
        return frb.BridgeConfirmedMutationOutcome.failed;
      }
      final code = reply.failure ?? 'save_unconfirmed';
      _recordFailure(code: code);
      final action = frb.saveFailureAction(
        accepted: revision != null, code: code, context: context,
      );
      if (action == frb.BridgeSaveFailureAction.conflict) {
        return frb.BridgeConfirmedMutationOutcome.conflict;
      }
      if ((action != frb.BridgeSaveFailureAction.retry &&
              action != frb.BridgeSaveFailureAction.retryUnconfirmed) ||
          (context != frb.BridgeSaveFailureContext.attachment && revision == null) ||
          blocked) return frb.BridgeConfirmedMutationOutcome.failed;
      if (!await confirmRetry(frb.BridgeMutationRetryNotice(
        accepted: revision != null,
        unconfirmed: action == frb.BridgeSaveFailureAction.retryUnconfirmed,
        backupFailed: frb.isBackupFailure(code: code),
      ))) break;
    }
    return frb.BridgeConfirmedMutationOutcome.revoked;
  }

  @override
  Future<frb.BridgeHistoryRunOutcome> runHistory({
    required frb.BridgeHistoryMutationTarget target,
    String? selection,
    required FutureOr<frb.BridgeSaveGrantReply> Function(String) selectGrant,
    required FutureOr<String?> Function(String, frb.BridgeEditingAuthorization) adoptGrant,
    required FutureOr<String?> Function(BigInt, bool) closeGrant,
    required FutureOr<frb.BridgeSaveScopeReply> Function() open,
    required FutureOr<frb.BridgeSafeSavePolicy?> Function() policy,
    required FutureOr<bool> Function() close,
    required FutureOr<String?> Function(BigInt) save,
    required FutureOr<void> Function(BigInt) accepted,
    required FutureOr<bool> Function(frb.BridgeSessionWriteState) observe,
    required FutureOr<bool> Function() isCurrent,
  }) async {
    const incomplete = frb.BridgeHistoryRunOutcome(result: frb.BridgeHistoryRunResult.incomplete);
    if (!await isCurrent() || blocked) return incomplete;
    if (revision != null && this.target != target) throw frb.BridgeReadError.conflict;
    final scope = frb.BridgeAttachmentRetirementScope(
      host: target.host, session: target.session, epoch: target.epoch,
    );
    final api = RustLib.instance.api;
    if (api is SyntheticRustApi) {
      try {
        await api._retryAttachmentRetirements(scope);
      } on frb.BridgeReadError {
        return await isCurrent()
            ? const frb.BridgeHistoryRunOutcome(
                result: frb.BridgeHistoryRunResult.incomplete,
                failure: 'save_scope_unavailable',
              )
            : incomplete;
      }
    }
    if (!await isCurrent()) return incomplete;
    bool conflicted() => frb.sessionSaveConflicted(
      host: target.host, session: target.session, epoch: target.epoch,
    );
    const externalChange = frb.BridgeHistoryRunOutcome(
      result: frb.BridgeHistoryRunResult.incomplete,
      failure: 'external_modification',
    );
    if (conflicted()) return externalChange;
    if (revision == null) {
      final detail = await frb.queryEntryDetail(
        hostHandle: target.host, sessionHandle: target.session, epoch: target.epoch,
        entryId: target.entryId,
      );
      if (detail.revision != target.revision) throw frb.BridgeReadError.conflict;
      if (!detail.contentMutationAllowed) throw frb.BridgeReadError.invalidArgument;
      final page = await frb.queryEntryHistoryPage(
        hostHandle: target.host, sessionHandle: target.session, epoch: target.epoch,
        entryId: target.entryId, expectedRevision: target.revision,
        offset: BigInt.from(0x7fffffffffffffff), limit: 1,
      );
      if (target.index >= page.total) throw frb.BridgeReadError.notFound;
    }
    this.target = target;
    final expected = revision ?? target.revision;
    Future<frb.BridgeSessionWriteState> state() async {
      final result = await frb.querySessionWriteState(
        hostHandle: target.host, sessionHandle: target.session, epoch: target.epoch,
      );
      if (result.revision != expected) throw frb.BridgeReadError.conflict;
      if (result.needsRecovery) throw frb.BridgeReadError.recoveryRequired;
      return result;
    }
    var current = await state();
    if (revision == null && current.dirty) {
      final saveFailure = await save(current.revision);
      if (saveFailure != null) {
        _recordFailure(code: saveFailure);
        return incomplete;
      }
      current = await state();
      if (current.dirty) throw frb.BridgeReadError.commitUncertain;
    }
    if (conflicted()) return externalChange;
    if (!current.canSave) {
      final denied = frb.BridgeHistoryRunOutcome(
        result: revision == null
            ? frb.BridgeHistoryRunResult.needsAuthorization
            : frb.BridgeHistoryRunResult.acceptedNeedsAuthorization,
      );
      if (selection == null ||
          !current.readOnlyReasons.contains(frb.BridgeReadOnlyReason.writePermissionRequired)) {
        return denied;
      }
      String? issue;
      Future<bool> effect(FutureOr<String?> reply) async {
        final error = await reply;
        issue ??= error;
        return error == null;
      }
      try {
        final granted = await RustLib.instance.api.crateApiRunSelectedEditingAuthorization(
          selection: selection,
          expectedRevision: expected,
          session: frb.BridgeEditingSessionIdentity(
            host: target.host, session: target.session, epoch: target.epoch,
          ),
          select: (id) async {
            final reply = await selectGrant(id);
            issue ??= reply.failure;
            return reply.scope;
          },
          adopt: (ticket, receipt) => effect(adoptGrant(ticket, receipt)),
          close: (registration, complete) => effect(closeGrant(registration, complete)),
          isCurrent: isCurrent,
        );
        if (issue == null && !granted) return denied;
      } on frb.BridgeEditingAuthorizationError catch (error) {
        if (error == frb.BridgeEditingAuthorizationError.conflict) throw frb.BridgeReadError.conflict;
        if (error == frb.BridgeEditingAuthorizationError.commitUncertain) issue = 'core_15';
        if (error == frb.BridgeEditingAuthorizationError.staleEpoch && issue == null) return incomplete;
        issue ??= 'core_15';
      }
      if (issue != null) {
        switch (issue) {
          case 'denied':
          case 'cancelled': return denied;
          case 'core_4': return incomplete;
          case 'core_10': throw frb.BridgeReadError.conflict;
          case 'core_14': throw frb.BridgeReadError.recoveryRequired;
          case 'file_access':
          case 'unavailable':
          case 'busy': throw frb.BridgeReadError.storageUnavailable;
          case 'external_modification':
            return const frb.BridgeHistoryRunOutcome(
              result: frb.BridgeHistoryRunResult.incomplete, failure: 'external_modification',
            );
          default:
            blocked = true;
            return const frb.BridgeHistoryRunOutcome(
              result: frb.BridgeHistoryRunResult.incomplete, failure: 'save_grant_unconfirmed',
            );
        }
      }
      if (!await isCurrent()) return incomplete;
      current = await state();
    }
    if (!await observe(current) || !await isCurrent()) return incomplete;
    if (conflicted()) return externalChange;
    if (!current.canSave) return incomplete;
    String? failure;
    final saved = await run(
      staged: false,
      execute: () async {
        Future<String?> apply() async {
          final opened = await api._prepareSessionWriteScope(
            scope: scope, open: open, current: isCurrent,
          );
          if (opened.failure != null) return opened.failure;
          final backup = await policy();
          if (!await isCurrent()) return 'core_4';
          if (backup == null) return 'preferences';
          try {
            final result = await frb.mutateEntryContent(
              request: opened.request!,
              expectedRevision: expected,
              mutation: frb.BridgeEntryContentMutation(
                kind: target.deleting
                    ? frb.BridgeEntryContentMutationKind.deleteHistory
                    : frb.BridgeEntryContentMutationKind.restoreHistory,
                id: target.entryId,
                index: target.index,
              ),
              policy: backup,
            );
            if (recordAccepted(revision: result.revision) && await isCurrent()) {
              await accepted(result.revision);
            }
            return null;
          } on frb.BridgeSaveError catch (error) {
            return saveError(error).code;
          }
        }
        failure = await apply();
        if (!await close()) {
          if (api is SyntheticRustApi) {
            (api._pendingAttachmentCleanup[scope] ??= []).add(() async => await close());
          }
          failure ??= 'save_scope_unavailable';
        }
        return frb.BridgeMutationExecution(unchanged: false, revision: revision, failure: failure);
      },
      save: (revision) async {
        failure = await save(revision);
        return failure;
      },
      accepted: accepted,
      isCurrent: isCurrent,
    );
    return frb.BridgeHistoryRunOutcome(
      result: saved ? frb.BridgeHistoryRunResult.saved : frb.BridgeHistoryRunResult.incomplete,
      failure: failure,
    );
  }

  @override
  Future<bool> run({
    required bool staged,
    required FutureOr<frb.BridgeMutationExecution> Function() execute,
    required FutureOr<String?> Function(BigInt) save,
    required FutureOr<void> Function(BigInt) accepted,
    required FutureOr<bool> Function() isCurrent,
  }) async {
    if (!await isCurrent() ||
        nextAction(staged: staged) ==
            frb.BridgeMutationRetryAction.requireConfirmation)
      return false;
    if (revision == null) {
      final result = await execute();
      if (result.failure != null) {
        _recordFailure(code: result.failure!);
        return false;
      }
      if (result.unchanged && result.revision == null) return await isCurrent();
      if (result.revision == null) {
        _recordFailure(code: 'mutation_unconfirmed');
        return false;
      }
      if (recordAccepted(revision: result.revision!) && await isCurrent())
        await accepted(result.revision!);
    }
    if (!await isCurrent() || blocked || revision == null) return false;
    final failure = await save(revision!);
    if (failure != null) {
      _recordFailure(code: failure);
      return false;
    }
    return await isCurrent();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SyntheticRecentOpenState implements frb.BridgeRecentOpenState {
  final _unavailable = <String>{};
  Map<String, String> _references = const {};

  @override
  frb.BridgeVaultOpenFeedback failed({
    String? id,
    required bool selectionStarted,
    required bool startup,
    String? code,
    String? reason,
    required bool accessExpired,
  }) {
    if (!selectionStarted) return frb.BridgeVaultOpenFeedback.operationFailure;
    if (id != null && _references.containsKey(id) &&
        (accessExpired || code == 'core_6' || code == 'core_7')) {
      _unavailable.add(id);
    }
    if (startup) return frb.BridgeVaultOpenFeedback.operationFailure;
    return switch (code) {
      'core_6' => frb.BridgeVaultOpenFeedback.invalidFormat,
      'core_7' => frb.BridgeVaultOpenFeedback.unsupportedFormat,
      'core_9' => frb.BridgeVaultOpenFeedback.tooLarge,
      'file_access' => switch (reason) {
        'permissionDenied' => frb.BridgeVaultOpenFeedback.permissionDenied,
        'notFound' => frb.BridgeVaultOpenFeedback.missing,
        'resourceLimit' => frb.BridgeVaultOpenFeedback.tooLarge,
        'conflict' => frb.BridgeVaultOpenFeedback.changed,
        _ => frb.BridgeVaultOpenFeedback.unreadable,
      },
      _ => frb.BridgeVaultOpenFeedback.operationFailure,
    };
  }

  @override
  void opened({required String id}) {
    _unavailable.remove(id);
  }

  List<String> replaceReferences({required List<String> references}) {
    final ids = references.map((reference) => sha256.convert(utf8.encode(reference)).toString()).toList();
    _references = Map.fromIterables(ids, references);
    _unavailable.retainAll(ids);
    return ids;
  }

  @override
  String? reference({required String id}) => _references[id];

  @override
  List<String> unavailable() => _unavailable.toList();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SyntheticWindowSelection implements frb.BridgeWindowSelection {
  BigInt _ticket = BigInt.zero;
  BigInt _authenticationEpoch = BigInt.zero;
  BigInt _nextPasswordSubmission = BigInt.zero;
  BigInt? _passwordSubmission;
  BigInt? _authentication;
  bool _pending = false;
  @override
  bool permitsAuthentication() => !_pending && !_interrupted && _selected != null;
  BigInt _beginLock({bool? hostReceipt}) {
    cancelAuthentication();
    _pending = true;
    _interrupted |= hostReceipt == false;
    return _ticket += BigInt.one;
  }

  BigInt? _beginBackgroundLock() =>
      _passwordSubmission != null || _authentication != null ? _beginLock() : null;

  @override
  BigInt? beginPasswordSubmission() {
    if (_pending || _passwordSubmission != null) return null;
    final ticket = _nextPasswordSubmission += BigInt.one;
    _passwordSubmission = ticket;
    return ticket;
  }

  @override
  void finishPasswordSubmission({required BigInt ticket}) {
    if (_passwordSubmission == ticket) _passwordSubmission = null;
  }

  @override
  void cancelAuthentication() {
    _authenticationEpoch += BigInt.one;
    _passwordSubmission = null;
    _authentication = null;
  }

  frb.BridgeWindowLockEvent? _lockEvent;
  @override
  BigInt? beginLockEvent({required frb.BridgeWindowLockEvent event}) {
    final ticket = switch (event) {
      frb.BridgeWindowLockEvent.background => _beginBackgroundLock(),
      frb.BridgeWindowLockEvent.lockUnconfirmed ||
      frb.BridgeWindowLockEvent.connectionInterrupted => _beginLock(hostReceipt: false),
      _ => _beginLock(),
    };
    if (ticket != null) _lockEvent = event;
    return ticket;
  }

  @override
  Future<frb.BridgeWindowLockOutcome> runLockEvent({
    required BigInt ticket,
    required FutureOr<bool> Function() retire, required FutureOr<bool> Function() revokeHost,
    required FutureOr<void> Function() inspect, required FutureOr<bool> Function() isCurrent,
  }) async {
    final event = _lockEvent;
    if (!_pending || ticket != _ticket || event == null) return frb.BridgeWindowLockOutcome.revoked;
    _lockEvent = null;
    final (hostReceipt, requiresHostConfirmation, inspectRecovery) = switch (event) {
      frb.BridgeWindowLockEvent.manual => (null, true, true),
      frb.BridgeWindowLockEvent.systemLock => (true, false, true),
      frb.BridgeWindowLockEvent.lockUnconfirmed ||
      frb.BridgeWindowLockEvent.connectionInterrupted => (false, false, false),
      frb.BridgeWindowLockEvent.background ||
      frb.BridgeWindowLockEvent.detach => (null, true, false),
      frb.BridgeWindowLockEvent.sessionRetired => (null, false, false),
    };
    final local = await retire();
    if (!await isCurrent() || !_pending || ticket != _ticket) return frb.BridgeWindowLockOutcome.revoked;
    final host = hostReceipt ?? (!requiresHostConfirmation || await revokeHost());
    if (!await isCurrent() || ticket != _ticket || !_pending) return frb.BridgeWindowLockOutcome.revoked;
    _pending = false;
    _interrupted |= !local || !host;
    if (_interrupted) return frb.BridgeWindowLockOutcome.unconfirmed;
    final lockEpoch = _authenticationEpoch;
    if (inspectRecovery) await inspect();
    if (!await isCurrent() ||
        _pending ||
        _interrupted ||
        ticket != _ticket ||
        lockEpoch != _authenticationEpoch) {
      return frb.BridgeWindowLockOutcome.revoked;
    }
    return frb.BridgeWindowLockOutcome.locked;
  }
  bool _interrupted = false;
  @override
  bool connectionInterrupted() => _interrupted;
  @override
  void recordLockReceipt({required bool confirmed}) { if (!confirmed) _interrupted = true; }
  String? _selected, _retained;
  @override
  String? selected() => _selected;
  @override
  String? retained() => _retained;
  @override
  void observe({String? selection}) {
    if (selection == null) { _interrupted = false; _pending = false; cancelAuthentication(); }
    if (selection != _selected) {
      if (selection != null) cancelAuthentication();
      _retained = null;
    }
    _selected = selection;
  }
  @override
  void publish({required String selection, required bool refresh}) {
    if (refresh && _retained != selection) throw frb.BridgeReadError.staleEpoch;
    if (!refresh) { _interrupted = false; _pending = false; cancelAuthentication(); }
    _selected = _retained = selection;
  }
  @override
  bool releaseObserved({required String selection}) {
    if (_selected != selection || _retained != null) return false;
    cancelAuthentication();
    _selected = null;
    return true;
  }
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SyntheticSelectionRetirements implements frb.BridgeSelectionRetirements {
  _SyntheticSelectionRetirements(this.owner);
  final _SyntheticDocumentSourceOwner owner;
  @override
  frb.BridgeCreationForm creationForm() => owner.creationForm();
  final _pending = <String>{};

  BigInt _intent = BigInt.zero, _startup = BigInt.zero, _startupIntent = BigInt.zero;
  BigInt _recentList = BigInt.zero, _startupRecentList = BigInt.zero;
  int _recentRemovals = 0;

  BigInt? _beginRecentList(BigInt? startup) {
    if (_recentRemovals != 0 || (startup != null && !restoreCurrent(ticket: startup))) {
      return null;
    }
    _recentList += BigInt.one;
    if (startup != null) _startupRecentList = _recentList;
    return _recentList;
  }

  @override
  Future<BigInt?> refreshRecentList({
    BigInt? startup,
    required FutureOr<void> Function() read,
  }) async {
    final ticket = _beginRecentList(startup);
    if (ticket != null) await read();
    return ticket;
  }

  @override
  Future<void> removeRecentListEntry({required FutureOr<void> Function() remove}) async {
    _recentList += BigInt.one;
    _recentRemovals++;
    try {
      await remove();
    } finally {
      _recentRemovals--;
    }
  }

  @override
  List<String>? publishRecentList({
    required BigInt ticket,
    required frb.BridgeRecentOpenState view,
    required List<String> references,
  }) => ticket != BigInt.zero && ticket == _recentList
      ? (view as _SyntheticRecentOpenState).replaceReferences(references: references)
      : null;

  @override
  List<String>? publishStartupRecentList({
    required BigInt startup,
    required frb.BridgeRecentOpenState view,
    required List<String> references,
  }) => restoreCurrent(ticket: startup)
      ? (view as _SyntheticRecentOpenState).replaceReferences(references: references)
      : null;

  @override
  Future<frb.BridgeRecentStartupOutcome> runRecentStartup({
    required BigInt startup,
    required FutureOr<bool?> Function() preference,
    required FutureOr<List<String>?> Function() history,
    required FutureOr<bool> Function(String) reopen,
    required FutureOr<bool> Function() isCurrent,
  }) async {
    Future<bool> current() async => await isCurrent() && restoreCurrent(ticket: startup);
    if (!await current()) return frb.BridgeRecentStartupOutcome.revoked;
    final enabled = await preference();
    if (!await current()) return frb.BridgeRecentStartupOutcome.revoked;
    if (_beginRecentList(startup) == null) return frb.BridgeRecentStartupOutcome.revoked;
    final references = await history();
    if (!await current()) return frb.BridgeRecentStartupOutcome.revoked;
    if (references == null) return frb.BridgeRecentStartupOutcome.historyUnavailable;
    if (enabled == null) return frb.BridgeRecentStartupOutcome.preferenceUnavailable;
    if (enabled &&
        references.isNotEmpty &&
        !await reopen(references.first) &&
        !await current()) {
      return frb.BridgeRecentStartupOutcome.revoked;
    }
    return frb.BridgeRecentStartupOutcome.complete;
  }

  int _window = 0;
  @override
  BigInt startRestore({required int window}) {
    _window = window;
    _startupIntent = _intent;
    _startupRecentList = _recentList;
    return _startup += BigInt.one;
  }
  @override
  bool latestRestore({required BigInt ticket}) => _startup == ticket;
  @override
  bool restoreCurrent({required BigInt ticket}) =>
      ticket != BigInt.zero && _startup == ticket && _intent == _startupIntent &&
      _recentList == _startupRecentList && _recentRemovals == 0;
  @override
  bool canRestore({required BigInt ticket, required int window, required bool active,
    required bool retained, required bool canReopen}) =>
      restoreCurrent(ticket: ticket) && window == _window && active && !retained && canReopen;
  @override
  BigInt? selectionIntent({required bool resume, BigInt? previous, BigInt? startup}) {
    if (startup != null) return !resume && restoreCurrent(ticket: startup) ? _intent : null;
    if (resume) return previous == _intent ? previous : null;
    return _intent += BigInt.one;
  }
  @override
  bool selectionCurrent({required BigInt intent, BigInt? startup}) =>
    intent == _intent && (startup == null || restoreCurrent(ticket: startup));
  @override
  Future<bool> openReplacement({
    required BigInt intent, BigInt? startup,
    required FutureOr<bool> Function() current, required FutureOr<bool> Function(String) retained,
    required FutureOr<bool> Function(String) release, required FutureOr<bool> Function() prepare,
    required FutureOr<bool> Function(String) releaseCreation,
    required FutureOr<String?> Function() choose, required FutureOr<bool> Function(String) adopt,
  }) async {
    if (!await prepareReplacement(intent: intent, startup: startup, current: current,
        retained: retained, release: release, prepare: prepare)) return false;
    await owner.withdrawCreation(release: releaseCreation);
    if (!selectionCurrent(intent: intent, startup: startup) || !await current()) return false;
    final selection = await choose();
    if (selection == null) return false;
    if (!await current()) {
      if (await this.release(selection: selection, retained: retained, release: release) == false) {
        throw frb.BridgeReadError.retirementUnconfirmed;
      }
      return false;
    }
    return await adopt(selection) && await current();
  }

  @override
  Future<bool> prepareReplacement({
    required BigInt intent, BigInt? startup,
    required FutureOr<bool> Function() current, required FutureOr<bool> Function(String) retained,
    required FutureOr<bool> Function(String) release, required FutureOr<bool> Function() prepare,
  }) async {
    if (!selectionCurrent(intent: intent, startup: startup) || !await current()) return false;
    final retired = await _retry(current: current, retained: retained, release: release);
    if (!selectionCurrent(intent: intent, startup: startup) || !await current()) return false;
    if (retired == false) throw frb.BridgeReadError.retirementUnconfirmed;
    return retired == true && await prepare() && selectionCurrent(intent: intent, startup: startup) && await current();
  }

  @override
  Future<bool?> release({
    required String selection,
    required FutureOr<bool> Function(String) retained,
    required FutureOr<bool> Function(String) release,
  }) async {
    if (await retained(selection)) return null;
    _pending.add(selection);
    return _retire(selection, retained, release);
  }

  Future<bool?> _retire(
    String selection,
    FutureOr<bool> Function(String) retained,
    FutureOr<bool> Function(String) release,
  ) async {
    if (await retained(selection)) return null;
    if (await release(selection)) {
      _pending.remove(selection);
      return true;
    }
    return await retained(selection) ? null : false;
  }

  Future<bool?> _retry({
    required FutureOr<bool> Function() current,
    required FutureOr<bool> Function(String) retained,
    required FutureOr<bool> Function(String) release,
  }) async {
    for (final selection in _pending.toList()) {
      if (!await current()) return null;
      if (await _retire(selection, retained, release) == false) return false;
    }
    return await current() ? true : null;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SyntheticDocumentRetirement implements frb.BridgeDocumentRetirement {
  _SyntheticDocumentRetirement(this._confirm);
  final Future<void> Function() _confirm;
  late final _result = _confirm();
  @override
  Future<void> confirmation() => _result;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SyntheticDocumentSourceOwner implements frb.BridgeDocumentSourceOwner {
  _SyntheticDocumentSourceOwner(this.api);

  final SyntheticRustApi api;
  frb.BridgeDocumentSource? _active;
  ({Object attempt, BigInt host})? _opening;
  final _pending = <BigInt>{};
  SyntheticCreationForm? _creation;
  final _retiredForms = <SyntheticCreationForm>{};

  @override
  frb.BridgeCreationForm creationForm() {
    _withdrawCreation();
    return _creation = SyntheticCreationForm(api, api._creationFlows);
  }

  void _withdrawCreation() {
    final form = _creation;
    if (form == null) return;
    _retiredForms.add(form);
    _creation = null;
    form.withdraw(shuttingDown: true);
  }

  bool _clipboardPending = false;
  final _retiredLocations = <String>{};

  @override
  frb.BridgeSelectionRetirements selectionRetirements() => _SyntheticSelectionRetirements(this);

  Future<void> withdrawCreation({required FutureOr<bool> Function(String) release}) async {
    _withdrawCreation();
    for (final form in _retiredForms.toList()) {
      await form.finish(release: release);
      _retiredForms.remove(form);
    }
  }

  Future<void> _finishRetirement({required bool hasClipboard, required bool sourceRetired, required FutureOr<bool> Function() clear, required FutureOr<bool> Function(String) release, required FutureOr<bool> Function(String) releaseCreation}) async {
    for (final form in _retiredForms.toList()) {
      await form.finish(release: releaseCreation);
      _retiredForms.remove(form);
    }
    for (final selection in _retiredLocations.toList()) {
      if (!await release(selection)) throw frb.BridgeReadError.retirementUnconfirmed;
      _retiredLocations.remove(selection);
    }
    if (!sourceRetired) throw frb.BridgeReadError.retirementUnconfirmed;
    if (!_clipboardPending) return;
    if (hasClipboard && !await clear()) throw frb.BridgeReadError.retirementUnconfirmed;
    _clipboardPending = false;
  }

  @override
  Future<void> adopt({
    required String path,
    required bool hasClipboard, required FutureOr<bool> Function() clear,
    required FutureOr<bool> Function(String) release,
    required FutureOr<bool> Function(String) releaseCreation,
    required String selection,
    required FutureOr<bool> Function() current,
    required FutureOr<bool> Function() present,
  }) async {
    if (!await current()) return;
    retry();
    _cancelOpening();
    final candidate = (attempt: Object(), host: api.crateApiCreateDocumentHost());
    _opening = candidate;
    try {
      final source = await api.crateApiOpenDocumentSource(
        hostHandle: candidate.host,
        encryptedPath: path,
      );
      if (!await current() || _opening != candidate) return;
      final previous = _active?.host;
      _clipboardPending |= previous != null;
      await _finishRetirement(hasClipboard: hasClipboard, sourceRetired: true,
          clear: clear, release: release, releaseCreation: releaseCreation);
      if (!await current() || _opening != candidate || _active?.host != previous) return;
      api.crateApiAdoptVaultSource(
        candidateHost: candidate.host,
        candidateSource: source,
        previousHost: previous,
      );
      _opening = null;
      _active = frb.BridgeDocumentSource(
        host: candidate.host,
        source: source,
        selection: selection,
      );
      if ((!await current() || !await present() || !await current()) && _active?.host == candidate.host) {
        _closeActive(candidate.host);
      }
    } finally {
      if (_opening == candidate) _cancelOpening();
    }
  }

  void _cancelOpening() {
    final candidate = _opening;
    _opening = null;
    if (candidate != null) _close(candidate.host);
  }

  void _close(BigInt host) {
    _pending.add(host);
    api.crateApiCloseDocumentHost(hostHandle: host);
    _pending.remove(host);
  }

  void _closeActive(BigInt host) {
    if (_active?.host == host) _active = null;
    _close(host);
  }

  @override
  frb.BridgeDocumentSource? current() => _active;

  @override
  Future<frb.BridgeUnlockWorkflowResult> runUnlockWorkflow({
    required frb.BridgeWindowSelection window,
    required bool usingPassword,
    required FutureOr<frb.BridgeUnlockPreflight> Function() refreshSource,
    required FutureOr<frb.BridgeUnlockPreflight> Function() prepareSource,
    required FutureOr<frb.BridgeRecoveryDisposition?> Function() readRecovery,
    required FutureOr<frb.BridgeUnlockStepResult> Function(frb.BridgeUnlockStep) perform,
    required FutureOr<bool> Function() isCurrent,
  }) => api._runTrackedUnlockWorkflow(
    window: window, document: this, usingPassword: usingPassword,
    refreshSource: refreshSource, prepareSource: prepareSource,
    readRecovery: readRecovery, perform: perform, isCurrent: isCurrent,
  );

  @override
  frb.BridgeDocumentRetirement retire({
    required bool retain, String? selection, required bool hasClipboard,
    required FutureOr<bool> Function() clear, required FutureOr<bool> Function(String) release,
    required FutureOr<bool> Function(String) releaseCreation,
  }) {
    var confirmed = true;
    try { _retireSource(retain, selection); } catch (_) { confirmed = false; }
    return _SyntheticDocumentRetirement(() => _finishRetirement(hasClipboard: hasClipboard,
        sourceRetired: confirmed, clear: clear, release: release, releaseCreation: releaseCreation));
  }

  void _retireSource(bool retain, String? selection) {
    _withdrawCreation();
    final old = _active?.selection ?? selection;
    if (!retain && old != null) _retiredLocations.add(old);
    _clipboardPending = true;
    try {
      retry();
    } finally {
      try {
        _cancelOpening();
      } finally {
        final host = _active?.host;
        if (host != null) {
          if (retain) {
            api.crateApiLockVaultSessions(hostHandle: host);
          } else {
            _closeActive(host);
          }
        }
      }
    }
  }

  @override
  void retry() {
    for (final host in _pending.toList()) {
      _close(host);
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
