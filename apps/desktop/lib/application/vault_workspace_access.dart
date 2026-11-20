import '../bridge/editing_authorization.dart' show WorkspaceGrantPort;
import 'dart:async';

import '../platform/vault_navigation_store.dart';
import '../bridge/session_write_state.dart';
import 'accepted_mutation_save.dart';
import 'entry_order.dart';
import 'draft_save.dart';
import 'draft_submission.dart';
import 'draft_attachments.dart';
import '../bridge/entry_workspace.dart';
import '../bridge/safe_save.dart';
import '../bridge/mutations.dart';
import '../bridge/structural_undo.dart';
import '../bridge/master_password.dart';
import '../platform/attachment_staging_access.dart' show AttachmentStagingAccess;
import '../platform/safe_write_access.dart';
import '../platform/editing_authorization_access.dart';
import '../platform/contracts.dart' show PlatformServices;

import 'package:flutter/services.dart';

import 'vault_navigation_location.dart';

import '../bridge/local_entry_metadata.dart';
import '../bridge/website.dart';
import '../bridge/vault_settings.dart';
import '../bridge/attachments.dart';
import '../bridge/history.dart';
import '../history_dialog.dart' show HistoryRestoreSaveResult;
import 'history_mutation.dart';
import 'mutation_save.dart';
import '../platform/content_actions.dart';
import '../platform/protected_clipboard.dart';
import '../vault_detail_field.dart' show entryFieldLabel;
import '../platform/attachment_export_access.dart';
import '../bridge/attachment_export.dart';
import '../bridge/totp.dart';
import '../bridge/password_generation.dart';
import '../password_generator.dart' show GeneratedPassword;
import '../bridge/editing_state.dart';
import '../bridge/entry_queries.dart';
import '../bridge/entry_detail.dart';
import '../bridge/entry_field.dart';
import '../bridge/group_queries.dart';
import '../bridge/entry_page.dart';
import '../src/rust/api.dart' as core;

typedef DraftFieldMetadata = ({String name, bool protected});
typedef DraftFieldValue = ({String name, bool protected, String value});

/// Content depends on a session capability, not an OS, channel or file URI.
abstract interface class VaultWorkspaceAccess {
  bool get active;
  bool get canCopy;
  bool get canManageEntryMetadata;
  Future<VaultNavigationLocation?> navigationLocation();
  Future<void> rememberNavigation(VaultNavigationLocation location);
  Future<EntryMetadata> entryMetadata({String? toggle});
  Future<bool> exportAttachment(
    String id, int revision, String name, {
    required bool Function() isSelected,
  });
  Future<bool> openWebsite(
    String id,
    int revision, {
    required bool Function() isSelected,
  });
  Future<bool?> copyField(
    String id,
    String name,
    int revision, {
    required bool Function() isSelected,
  });
  Future<EntryTotp?> totp(String id, int revision, {bool Function()? isSelected});
  Future<GeneratedPassword> generate(
    int revision,
    Map<String, dynamic> options,
  );
  Future<bool> copyGenerated(String value, {required bool Function() isCurrent});
  Future<bool> copyHistoryField(
    String id,
    int revision,
    int index,
    String name, {
    required bool Function() isSelected,
  });
  Future<TotpCopyResult> copyTotp(
    String id,
    int revision, {
    required bool Function() isSelected,
  });
  Future<String> previewAttachment(String id, int revision, String name);

  Future<BridgeEntryPage> entries(
    int offset, {
    String query = '',
    String? group,
    String? tag,
    List<String>? favorites,
    EntryOrder order = EntryOrder.title,
    bool descending = false,
  });
  Future<core.BridgeGroupPage> groups(int offset);
  Future<core.BridgeEntryDetail> detail(String id);
  Future<String> field(
    String id,
    String name,
    int revision, {
    bool Function()? isSelected,
  });
  Future<VaultSettingsSnapshot> settings();
  Future<core.BridgeHistoryPage> history(String id, int revision, int offset);
  Future<core.BridgeHistoryDetail> historyDetail(
    String id,
    int revision,
    int index,
  );
  Future<String> historyField(String id, int revision, int index, String name);
  Future<core.BridgeAttachmentPage> attachments(
    String id,
    int revision,
    int offset,
  );
}

class VaultWorkspaceContent {
  const VaultWorkspaceContent({
    this.clipboard,
    this.clipboardSeconds,
    this.clipboardEntryTitle,
    this.websiteLauncher,
    this.attachmentExportAccess,
  });

  VaultWorkspaceContent.fromServices(
    PlatformServices services,
    FutureOr<int> Function() clipboardSeconds, {
    String? Function(String)? clipboardEntryTitle,
  }) : this(
        clipboard: services.clipboard,
        clipboardSeconds: clipboardSeconds,
        clipboardEntryTitle: clipboardEntryTitle,
        websiteLauncher: services.websiteLauncher,
        attachmentExportAccess: services.attachmentExportAccess,
      );

  final GuardedSensitiveClipboard? clipboard;
  final FutureOr<int> Function()? clipboardSeconds;
  final String? Function(String)? clipboardEntryTitle;
  final EntryWebsiteLauncher? websiteLauncher;
  final AttachmentExportAccess? attachmentExportAccess;
}

class RustVaultWorkspaceAccess implements VaultWorkspaceAccess {
  RustVaultWorkspaceAccess(
    this.session,
    this.isCurrent, {
    this.content = const VaultWorkspaceContent(),
    this.platformEntryMetadata,
    this.vaultNavigationStore,
    SafeWriteAccess Function()? writeAccess,
    Future<bool> Function(int?, bool Function())? authorizeWrite,
    this.editingGrant,
    this.onWriteAuthorizationChanged,
  }) : _writeAccess = writeAccess, _authorizeWrite = authorizeWrite;
  final EntryMetadataStore? platformEntryMetadata;
  final VaultNavigationStore? vaultNavigationStore;

  @override
  bool get canManageEntryMetadata => platformEntryMetadata != null;

  EntryMetadataStore _metadata() =>
      platformEntryMetadata ?? _missingPlatformCapability('EntryMetadataStore');

  @override
  Future<VaultNavigationLocation?> navigationLocation() async {
    _current();
    final store = vaultNavigationStore;
    if (store == null) _missingPlatformCapability('VaultNavigationStore');
    return _read(() => store.readLocation(session));
  }

  @override
  Future<void> rememberNavigation(VaultNavigationLocation location) async {
    _current();
    final store = vaultNavigationStore;
    if (store == null) _missingPlatformCapability('VaultNavigationStore');
    await _read(() => store.writeLocation(session, location));
  }

  @override
  Future<EntryMetadata> entryMetadata({String? toggle}) async {
    _current();
    final store = _metadata();
    return _read(() => toggle == null ? store.read(session) : store.toggle(session, toggle));
  }

  final SafeWriteAccess Function()? _writeAccess;
  final EditingAuthorizationAccess? editingGrant;
  final Future<bool> Function(int?, bool Function())? _authorizeWrite;
  Future<bool> Function()? get authorizeWrite {
    final authorize = _authorizeWrite;
    return authorize == null ? null : () => authorize(null, () => active);
  }
  final void Function(bool canSave)? onWriteAuthorizationChanged;
  SafeWriteAccess Function()? get writeAccess {
    if (!active) return null;
    try {
      return core.sessionSaveConflicted(
        host: BigInt.from(session.host),
        session: BigInt.from(session.handle),
        epoch: BigInt.from(session.epoch),
      ) ? null : _writeAccess;
    } on core.BridgeReadError {
      return null;
    }
  }

  Future<core.BridgeSaveState> mutateEntry(
    core.BridgeEntryMutation mutation, {
    int? expectedRevision,
    required bool Function() isCurrent,
    bool Function()? isCommandCurrent,
    void Function(core.BridgeSaveState)? onCommitted,
  }) => _mutate(
    expectedRevision,
    isCurrent,
    (access, confirmed, current, dispatch) => mutateVaultEntries(
      session,
      [mutation],
      access: access,
      expectedRevision: confirmed,
      isCurrent: current,
      canDispatch: dispatch,
    ),
    isCommandCurrent: isCommandCurrent,
    onCommitted: onCommitted,
  );

  Future<core.BridgeSaveState> mutateEntryContent(
    core.BridgeEntryContentMutation mutation,
    int revision, {
    required bool Function() isCurrent,
    bool Function()? isCommandCurrent,
    void Function(core.BridgeSaveState)? onCommitted,
  }) => _mutate(
    revision,
    isCurrent,
    (access, confirmed, current, dispatch) => mutateVaultEntryContent(
      session,
      mutation,
      access: access,
      expectedRevision: confirmed,
      isCurrent: current,
      canDispatch: dispatch,
    ),
    isCommandCurrent: isCommandCurrent,
    onCommitted: onCommitted,
  );

  Future<core.BridgeSaveState> applyRecyclePlan(
    core.BridgeRecycleActionPlan plan, {
    required bool Function() isCurrent,
    required bool Function() isCommandCurrent,
    required void Function(core.BridgeSaveState) onCommitted,
  }) => _mutate(
    plan.revision.toInt(),
    isCurrent,
    (access, _, current, dispatch) =>
        applyRecycleActionPlan(session, plan, access: access, isCurrent: current, canDispatch: dispatch),
    isCommandCurrent: isCommandCurrent,
    onCommitted: onCommitted,
  );

  Future<core.BridgeSaveState> mutateGroup(
    core.BridgeGroupMutation mutation, {
    int? expectedRevision,
    required bool Function() isCurrent,
    bool Function()? isCommandCurrent,
    void Function(core.BridgeSaveState)? onCommitted,
  }) => _mutate(
    expectedRevision,
    isCurrent,
    (access, confirmed, current, dispatch) => mutateVaultGroup(
      session,
      mutation,
      access: access,
      expectedRevision: confirmed,
      isCurrent: current,
      canDispatch: dispatch,
    ),
    isCommandCurrent: isCommandCurrent,
    onCommitted: onCommitted,
  );

  Future<core.BridgeSaveState> _mutate(
    int? revision,
    bool Function() isCurrent,
    Future<core.BridgeSaveState> Function(
      SafeWriteAccess,
      int,
      bool Function() isCurrent,
      bool Function() canDispatch,
    ) run, {
    bool Function()? isCommandCurrent,
    bool requireCleanRevision = false,
    void Function(core.BridgeSaveState)? onCommitted,
  }) async {
    bool current() => active && isCurrent();
    bool canDispatch() => current() && (isCommandCurrent?.call() ?? true);
    if (!canDispatch()) throw PlatformException(code: 'core_4', message: '操作已失效');
    final access = _requireWriteAccess()();
    return withWriteAccess(session, access, () async {
      final confirmed = await _authorizeMutation(
        revision,
        canDispatch,
        requireCleanRevision: requireCleanRevision,
      );
      if (!canDispatch()) throw PlatformException(code: 'core_4', message: '操作已失效');
      final result = await run(access, confirmed, current, canDispatch);
      if (current()) onCommitted?.call(result);
      return result;
    });
  }

  Future<core.BridgeStructuralHistory> structuralHistory({
    required bool Function() isCommandCurrent,
  }) {
    final access = _requireWriteAccess()();
    return withWriteAccess(session, access, () => readStructuralHistory(
      session,
      access: access,
      isCurrent: () => active && isCommandCurrent(),
    ));
  }

  Future<bool> applyStructuralHistory({
    required core.BridgeStructuralHistory expected,
    required bool redo,
    required AcceptedMutationSaveCoordinator coordinator,
    required bool Function() isCommandCurrent,
    required Future<void> Function(int revision) saveRevision,
    void Function(int revision)? onAccepted,
  }) {
    bool current() => active && isCommandCurrent();
    return coordinator.run(
      isCurrent: current,
      execute: () async {
        await _authorizeMutation(
          expected.revision.toInt(),
          current,
          requireCleanRevision: true,
        );
        final access = _requireWriteAccess()();
        return withWriteAccess(session, access, () async {
          final revision = await executeStructuralHistory(
            session,
            expected,
            redo
                ? core.BridgeStructuralHistoryDirection.redo
                : core.BridgeStructuralHistoryDirection.undo,
            access: access,
            isCurrent: current,
          );
          if (current()) coordinator.recordAccepted(revision, onAccepted: onAccepted);
          return revision;
        });
      },
      onAccepted: onAccepted,
      save: saveRevision,
    );
  }

  Future<MutationSaveResult> saveVaultSettings({
    required VaultSettingsSnapshot snapshot,
    required core.BridgeVaultMetadataMutation mutation,
    required MutationSaveCoordinator coordinator,
    required bool staged,
    required bool Function() isSessionCurrent,
    required bool Function() isCommandCurrent,
    required void Function(bool dirty) onStaged,
    required Future<void> Function(int revision) saveRevision,
  }) {
    bool sessionCurrent() => isSessionCurrent() && snapshot.matches(session);
    bool current() => active && sessionCurrent() && isCommandCurrent();
    return coordinator.run(
      staged: staged,
      isCurrent: current,
      submit: () => _mutate(
        snapshot.revision,
        sessionCurrent,
        (access, confirmed, stillCurrent, dispatch) => mutateVaultMetadata(
          session,
          mutation,
          access: access,
          expectedRevision: confirmed,
          isCurrent: stillCurrent,
          canDispatch: dispatch,
        ),
        isCommandCurrent: isCommandCurrent,
        requireCleanRevision: true,
        onCommitted: (result) => coordinator.recordAccepted(result, onStaged),
      ),
      save: saveRevision,
      onStaged: onStaged,
    );
  }



  Future<bool> addStagedEntryAttachment(
    String entry, int revision, {
    required bool Function() isSelected,
    required Future<void> Function(int) save,
    required void Function(int) onAccepted,
    required Future<bool> Function(core.BridgeMutationRetryNotice) confirmRetry,
  }) async {
    final writer = requireAttachmentWriteAccess(_requireWriteAccess()());
    AttachmentStagingAccess? staging;
    Object? platformFailure;
    (Object, StackTrace)? presentationFailure;
    String code(Object error) {
      platformFailure = error;
      return error is PlatformException ? error.code : error is UnimplementedError ? 'unavailable' : 'unknown';
    }
    final result = await core.addStagedEntryAttachment(
      scope: attachmentRetirementScope(session), entry: entry, revision: BigInt.from(revision),
      current: () => active && isSelected(),
      open: () async {
        try {
          staging = await writer.attachmentStaging(session);
          return core.BridgeSaveScopeReply(request: staging!.request);
        } catch (error) { return core.BridgeSaveScopeReply(failure: code(error)); }
      },
      select: () async {
        try {
          final raw = await staging!.select();
          if (raw == null) return const core.BridgeAttachmentPickReply();
          final name = raw['name'], bytes = raw['bytes'], token = raw['token'];
          return core.BridgeAttachmentPickReply(item: core.BridgeStagedAttachment(
            name: name is String ? name : null, token: token is String ? token : null,
            bytes: bytes is int && bytes >= 0 ? BigInt.from(bytes) : null,
          ));
        } catch (error) { return core.BridgeAttachmentPickReply(failure: code(error)); }
      },
      close: () async {
        try { await closeWriteAccess(session, writer); return true; }
        catch (_) { return false; }
      },
      accepted: (value) {
        try {
          onAccepted(value.toInt());
        } catch (error, trace) {
          presentationFailure ??= (error, trace);
        }
      },
      save: (value) async {
        try { await save(value.toInt()); return null; }
        catch (error) { return code(error); }
      },
      confirmRetry: (notice) async {
        try {
          return await confirmRetry(notice);
        } catch (error, trace) {
          presentationFailure ??= (error, trace);
          return false;
        }
      },
    );
    if (result.failure case final issue?) {
      final cause = platformFailure;
      if (cause is PlatformException && cause.code == issue || cause is UnimplementedError && issue == 'unavailable') throw cause!;
      throw PlatformException(code: issue, message: '暂时无法完成附件修改，请检查文件权限和密码库状态。');
    }
    // Rust has now completed retirement or reported its failure. A failed
    // view callback must never unwind across the Rust attachment owner.
    if (presentationFailure case (final error, final trace)) {
      Error.throwWithStackTrace(error, trace);
    }
    return result.changed;
  }

  Future<int> _mutateHistory(
    String id, int revision, int index, {
    required bool deleting,
    required bool Function() isSelected,
    required void Function(int) recordAccepted,
  }) async {
    final access = _requireWriteAccess()();
    return withWriteAccess(session, access, () async {
      final accepted = await mutateHistoryVersion(
        session, id, revision, index,
        deleting: deleting, access: access,
        isCurrent: () => active && isSelected(),
      );
      recordAccepted(accepted);
      return accepted;
    });
  }

  Future<HistoryRestoreSaveResult> applyHistoryMutation({
    required HistoryMutation mutation,
    required String id,
    required int index,
    required int revision,
    required bool deleting,
    required bool Function() isCommandCurrent,
    required void Function(core.BridgeSessionWriteState) observe,
    required void Function() onAccepted,
    required Future<void> Function(int revision) saveRevision,
    required void Function() onConflict,
    void Function()? onUnconfirmed,
  }) {
    bool current() => active && isCommandCurrent();
    return mutation.apply(
      inputs: (
        target: core.BridgeHistoryMutationTarget(
          host: BigInt.from(session.host), session: BigInt.from(session.handle), epoch: BigInt.from(session.epoch),
          entryId: id, index: BigInt.from(index), revision: BigInt.from(revision), deleting: deleting,
        ),
        observe: observe, renew: authorizeWrite,
      ),
      deleting: deleting,
      isCurrent: current,
      execute: (recordAccepted) => _mutateHistory(
        id, revision, index, deleting: deleting, isSelected: current,
        recordAccepted: recordAccepted,
      ),
      save: saveRevision,
      onAccepted: onAccepted,
      onConflict: onConflict,
      onUnconfirmed: onUnconfirmed,
    );
  }

  Future<core.BridgeSaveState> credentialState({
    bool Function()? isCommandCurrent,
  }) async {
    final access = _requireWriteAccess()();
    return withWriteAccess(session, access, () => readSaveState(
      session,
      access: access,
      isCurrent: () => active && (isCommandCurrent?.call() ?? true),
    ));
  }

  Future<core.BridgeSaveState?> prepareCredentialChange({
    required bool Function() isCommandCurrent,
    required Future<void> Function(BigInt revision) save,
  }) async {
    bool current() => active && isCommandCurrent();
    Object? failure;
    StackTrace? trace;
    void observe(Object error, StackTrace stack) {
      failure = error;
      trace = stack;
    }
    try {
      final state = await core.prepareCredentialChange(
        host: BigInt.from(session.host),
        session: BigInt.from(session.handle),
        epoch: BigInt.from(session.epoch),
        renew: () async {
          try {
            return await authorizeWrite?.call() ?? false;
          } catch (error, stack) {
            observe(error, stack);
            return false;
          }
        },
        read: () async {
          try {
            return await credentialState(isCommandCurrent: current);
          } catch (error, stack) {
            observe(error, stack);
            return null;
          }
        },
        save: (revision) async {
          try {
            await save(revision);
            return true;
          } catch (error, stack) {
            observe(error, stack);
            return false;
          }
        },
        isCurrent: current,
      );
      if (failure != null) Error.throwWithStackTrace(failure!, trace!);
      return state;
    } on core.BridgeCredentialPreparationError catch (error) {
      if (failure != null) Error.throwWithStackTrace(failure!, trace!);
      throw PlatformException(code: switch (error) {
        core.BridgeCredentialPreparationError.dirty => 'dirty',
        core.BridgeCredentialPreparationError.uncertain => 'core_15',
        core.BridgeCredentialPreparationError.stateUnavailable => 'credential_state_unavailable',
      });
    }
  }

  Future<int> changeMasterPassword(
    core.BridgeSaveState expected,
    String password, {
    required bool Function() isSelected,
    void Function(int revision)? onAccepted,
  }) async {
    final access = _requireWriteAccess()();
    bool current() => active && isSelected();
    return withWriteAccess(session, access, () async {
      final revision = await changeMasterPasswordCandidate(
        session, expected, password, access: access, isCurrent: current,
      );
      if (current()) onAccepted?.call(revision);
      return revision;
    });
  }

  Future<bool> runAttachmentChange(
    int revision, {
    required bool Function() isCommandCurrent,
    required void Function(core.BridgeSessionWriteState) observe,
    required Future<void> Function(int) saveRevision,
    required Future<bool?> Function() submit,
  }) async {
    final grants = WorkspaceGrantPort(editingGrant, session);
    bool current() => active && isCommandCurrent();
    (Object, StackTrace)? failure;
    try {
      final outcome = await core.runAttachmentChange(
        scope: core.BridgeEditingSessionIdentity(host: BigInt.from(session.host),
            session: BigInt.from(session.handle), epoch: BigInt.from(session.epoch)),
        revision: BigInt.from(revision),
        selection: editingGrant == null ? null : session.selection,
        selectGrant: grants.select, adoptGrant: grants.adopt, closeGrant: grants.close,
        isCurrent: current,
        observe: (state) {
          if (!current()) return false;
          observe(state);
          return true;
        },
        save: (accepted) async {
          try {
            await saveRevision(accepted.toInt());
            return core.BridgeSubmittedSaveResult.complete;
          } catch (error, trace) {
            failure = (error, trace);
            return core.BridgeSubmittedSaveResult.failed;
          }
        },
        submit: () async {
          try {
            return await submit() == true ? core.BridgeAttachmentChangeOutcome.changed
                : core.BridgeAttachmentChangeOutcome.cancelled;
          } catch (error, trace) {
            failure = (error, trace);
            return core.BridgeAttachmentChangeOutcome.changeFailed;
          }
        },
      );
      switch (outcome) {
        case core.BridgeAttachmentChangeOutcome.changed: return true;
        case core.BridgeAttachmentChangeOutcome.cancelled: return false;
        case core.BridgeAttachmentChangeOutcome.saveFailed:
        case core.BridgeAttachmentChangeOutcome.changeFailed:
          if (failure case (final error, final trace)) Error.throwWithStackTrace(error, trace);
          throw PlatformException(code: 'core_15', message: '无法确认附件操作结果，请重新打开密码库核对。');
      }
    } on core.BridgeWorkspaceGrantError catch (error) {
      if (error == core.BridgeWorkspaceGrantError.unavailable && grants.unavailable != null) throw grants.unavailable!;
      throw workspaceGrantException(error, '条目已改变，请刷新附件列表后重试。');
    }
  }

  Future<int> prepareEntryEditor({
    int? observedRevision,
    required bool Function() isCommandCurrent,
  }) => _authorizeMutation(
    observedRevision,
    () => active && isCommandCurrent(),
    requireCleanRevision: true,
    conflictMessage: observedRevision == null
        ? '密码库状态已改变，请重试打开编辑器'
        : '条目已改变，请重新选择条目后编辑',
  );

  Future<int> _authorizeMutation(
    int? revision,
    bool Function() current, {
    bool requireCleanRevision = false,
    String conflictMessage = '密码库状态已改变，请重新打开后重试。',
  }) async {
    final grant = await prepareWorkspaceMutation(
      session,
      isCurrent: current,
      expectedRevision: revision == null ? null : BigInt.from(revision),
      requireClean: requireCleanRevision,
      grant: editingGrant,
      conflictMessage: conflictMessage,
    );
    if (!current()) throw PlatformException(code: 'core_4', message: '操作已失效');
    if (grant.newlyObservedWritable case final writable?) {
      onWriteAuthorizationChanged?.call(writable);
    }
    return grant.revision.toInt();
  }

  Future<core.BridgeSessionWriteState> writeState({
    required bool Function() isCommandCurrent,
  }) => readSessionWriteState(
    session,
    isCurrent: () => active && isCommandCurrent(),
  );

  /// A file-changing command can leave only after an already submitted revision
  /// is clean. Input that has not been submitted never reaches this flow.
  Future<bool> finishSubmittedChanges({
    required bool Function() isCommandCurrent,
    int? expectedRevision,
    bool resumeRecovery = false,
    void Function(core.BridgeSessionWriteState)? onObserved,
    Future<bool> Function(int revision)? saveRevision,
    Future<void> Function(bool Function() isCurrent)? onSaveConflict,
  }) async {
    bool current() => active && isCommandCurrent();
    return finishSubmittedWindowSave(
      session: session, workspaceAvailable: true, current: current, expectedRevision: expectedRevision,
      recoveryCanRenew: resumeRecovery ? editingGrant != null : null,
      observe: onObserved, conflict: onSaveConflict,
      save: saveRevision ?? (revision) async {
        await saveWorkspace(expectedRevision: revision, isCommandCurrent: current);
        return true;
      },
    );
  }

  Future<core.BridgeSaveState> saveWorkspace({
    required int expectedRevision,
    bool Function()? isCommandCurrent,
  }) async {
    final access = _requireWriteAccess();
    bool current() => active && (isCommandCurrent?.call() ?? true);
    final saved = await safeSaveVault(
      session,
      expectedRevision: expectedRevision,
      isCurrent: current,
      access: access(),
      grant: editingGrant,
    );
    if (current()) onWriteAuthorizationChanged?.call(true);
    return saved;
  }

  Future<({List<DraftFieldValue> fields, core.BridgeAttachmentPage attachments})?>
  loadDraft(
    String id,
    int revision,
    List<DraftFieldMetadata> metadata, {
    required bool Function() isSelected,
  }) async {
    bool current() => active && isSelected();
    if (!current()) return null;
    final fields = <DraftFieldValue>[];
    for (final item in metadata) {
      final value = await field(id, item.name, revision, isSelected: current);
      if (!current()) return null;
      fields.add((name: item.name, protected: item.protected, value: value));
    }
    final attachments = await readEntryAttachments(
      session,
      id,
      revision,
      0,
      isCurrent: current,
    );
    return current() ? (fields: fields, attachments: attachments) : null;
  }

  /// Prepares fields and the first attachment page from one detail revision.
  Future<({
    List<DraftFieldValue> fields,
    List<DraftAttachment> attachments,
    int attachmentTotal,
  })?> readEntryDraft(
    core.BridgeEntryDetail detail, {
    required bool Function() isSelected,
  }) async {
    bool current() => active && isSelected();
    if (!current()) return null;
    final draft = await loadDraft(
      detail.id,
      detail.revision.toInt(),
      [
        for (final field in detail.fields)
          (name: field.name, protected: field.protected),
      ],
      isSelected: current,
    );
    if (draft == null || !current()) return null;
    return (
      fields: draft.fields,
      attachments: [
        for (final item in draft.attachments.attachments)
          DraftAttachment(name: item.name, bytes: item.bytes.toInt()),
      ],
      attachmentTotal: draft.attachments.total.toInt(),
    );
  }

  Future<WorkspaceCommitReceipt> commitDraft(
    int revision,
    DraftSubmission submission, {
    required bool Function() isSelected,
    DraftAttachmentGrant? attachmentGrant,
    void Function(WorkspaceCommitReceipt)? onCommitted,
  }) async {
    final access = _requireWriteAccess();
    bool current() => active && isSelected();
    if (!current()) throw PlatformException(code: 'core_4', message: '编辑操作已失效');
    if (submission.attachmentTokens.isNotEmpty && attachmentGrant == null) {
      throw PlatformException(
        code: 'attachment_unavailable',
        message: '附件暂存授权已失效，请移除后重新添加附件。',
      );
    }
    await _authorizeMutation(revision, current);
    return commitEntryWorkspace(
      session,
      revision,
      submission,
      access: attachmentGrant?.writer ?? access(),
      retainedScope: attachmentGrant?.scope,
      onCommitted: onCommitted,
      isCurrent: current,
    );
  }

  Future<DraftSaveResult> saveDraft({
    required int revision,
    required DraftSubmission submission,
    required AcceptedMutationSaveCoordinator receipt,
    required bool Function() isCurrent,
    required Future<void> Function(int revision) saveRevision,
    required void Function(WorkspaceCommitReceipt) onCommit,
    required void Function(int) onAccepted,
    DraftAttachmentGrant? attachmentGrant,
  }) {
    bool current() => active && isCurrent();
    return const DraftSaveCoordinator().run(
      submission: submission,
      receipt: receipt,
      isCurrent: current,
      accept: (draft) async {
        final committed = await commitDraft(
          revision,
          draft,
          isSelected: current,
          attachmentGrant: attachmentGrant,
          onCommitted: (committed) {
            receipt.recordAccepted(committed.revision, onAccepted: (revision) {
              onCommit(committed);
              onAccepted(revision);
            });
          },
        );
        return committed.revision;
      },
      save: saveRevision,
      onAccepted: onAccepted,
    );
  }

  SafeWriteAccess Function() _requireWriteAccess() {
    _current();
    final access = writeAccess;
    if (!session.editable || (access == null && _writeAccess != null)) {
      throw _documentWriteUnavailable();
    }
    return access ?? _missingPlatformCapability('SafeWriteAccess');
  }

  PlatformException _documentWriteUnavailable() =>
      PlatformException(code: 'file_access', message: '当前密码库无法安全写入。');


  final VaultWorkspaceContent content;
  FutureOr<int> _clipboardLifetime() =>
      content.clipboardSeconds?.call() ?? _missingPlatformCapability('Clipboard lifetime preference');
  ClipboardCopySource _copySource(String id, String field) =>
      (entry: content.clipboardEntryTitle?.call(id), field: field);

  Future<bool> _copyWithNotice(
    GuardedSensitiveClipboard transport,
    String value,
    int lifetime,
    ClipboardCopySource source, {
    int? notBefore,
    int? notAfter,
  }) {
    if (transport is ClipboardRelay) {
      return transport.copy(
        value,
        lifetimeSeconds: lifetime,
        notBeforeUnixSeconds: notBefore,
        notAfterUnixSeconds: notAfter,
        noticeSource: source,
      );
    }
    return transport.copy(
      value,
      lifetimeSeconds: lifetime,
      notBeforeUnixSeconds: notBefore,
      notAfterUnixSeconds: notAfter,
    );
  }

  final BridgeUnlockState session;
  final bool Function() isCurrent;
  @override
  bool get active => isCurrent();
  @override
  bool get canCopy => content.clipboard != null;
  @override
  Future<bool?> copyField(
    String id,
    String name,
    int revision, {
    required bool Function() isSelected,
  }) async {
    final transport = content.clipboard;
    if (transport == null) _missingPlatformCapability('GuardedSensitiveClipboard');
    final source = _copySource(id, entryFieldLabel(name));
    Future<bool> copy(bool Function() authorityIsCurrent) async {
      final lifetime = await _clipboardLifetime();
      return copyEntryField(
        session,
        id,
        name,
        revision,
        isCurrent: () => active && isSelected() && authorityIsCurrent(),
        copy: (value) => _copyWithNotice(transport, value, lifetime, source),
      );
    }
    // The relay already reports a rejected write while its authority is live.
    return await transport.withCopyAuthority(copy) == true ? true : null;
  }

  @override
  Future<EntryTotp?> totp(
    String id,
    int revision, {
    bool Function()? isSelected,
  }) => _read(() => readEntryTotp(
    session,
    id,
    revision,
    isCurrent: () => active && (isSelected?.call() ?? true),
  ));
  @override
  Future<GeneratedPassword> generate(
    int revision,
    Map<String, dynamic> options,
  ) => _read(
    () =>
        generateDraftPassword(session, revision, options, isCurrent: isCurrent),
  );
  @override
  Future<bool> copyGenerated(
    String value, {
    required bool Function() isCurrent,
  }) async {
    _current();
    if (!isCurrent()) return false;
    final transport = content.clipboard;
    if (transport == null) _missingPlatformCapability('GuardedSensitiveClipboard');
    return await transport.withCopyAuthority((current) async {
      final lifetime = await _clipboardLifetime();
      return current() && active && isCurrent() &&
          await _copyWithNotice(transport, value, lifetime, (entry: null, field: '生成的密码'));
    }) == true;
  }

  @override
  Future<bool> copyHistoryField(
    String id,
    int revision,
    int index,
    String name, {
    required bool Function() isSelected,
  }) async {
    final transport = content.clipboard;
    if (transport == null) _missingPlatformCapability('GuardedSensitiveClipboard');
    final source = _copySource(id, '${entryFieldLabel(name)}（历史版本）');
    Future<bool> copy(bool Function() authorityIsCurrent) async {
      bool current() => active && isSelected() && authorityIsCurrent();
      final lifetime = await _clipboardLifetime();
      if (!current()) return false;
      final value = await historyField(id, revision, index, name);
      if (!current()) return false;
      final copied = await _copyWithNotice(transport, value, lifetime, source);
      return current() && copied;
    }
    return await transport.withCopyAuthority(copy) == true;
  }

  @override
  Future<TotpCopyResult> copyTotp(
    String id,
    int revision, {
    required bool Function() isSelected,
  }) async {
    final transport = content.clipboard;
    if (transport == null) _missingPlatformCapability('GuardedSensitiveClipboard');
    final source = _copySource(id, '验证码');
    Future<TotpCopyResult> copy(bool Function() authorityIsCurrent) async {
      final lifetime = await _clipboardLifetime();
      return copyEntryTotp(
        session,
        id,
        revision,
        isCurrent: () => active && isSelected() && authorityIsCurrent(),
        copy: (value) => _copyWithNotice(
          transport,
          value.code,
          lifetime,
          source,
          notBefore: value.periodStart,
          notAfter: value.validUntil,
        ),
      );
    }
    return await transport.withCopyAuthority(copy) ?? TotpCopyResult.revoked;
  }

  @override
  Future<String> previewAttachment(String id, int revision, String name) =>
      _read(
        () => previewEntryAttachmentText(
          session,
          id,
          revision,
          name,
          isCurrent: isCurrent,
        ),
      );

  @override
  Future<bool> exportAttachment(
    String id, int revision, String name, {
    required bool Function() isSelected,
  }) async {
    final access = content.attachmentExportAccess;
    if (access == null) _missingPlatformCapability('AttachmentExportAccess');
    return exportEntryAttachment(
      session: session,
      access: access,
      entryId: id,
      attachmentName: name,
      expectedRevision: BigInt.from(revision),
      isCurrent: () => active && isSelected(),
    );
  }

  @override
  Future<bool> openWebsite(
    String id,
    int revision, {
    required bool Function() isSelected,
  }) async {
    final launcher = content.websiteLauncher;
    if (launcher == null) _missingPlatformCapability('EntryWebsiteLauncher');
    await openEntryWebsite(
      session,
      id,
      revision,
      launcher: launcher,
      isCurrent: () => active && isSelected(),
    );
    return true;
  }

  Never _missingPlatformCapability(String name) {
    // TODO: Wire the missing adapter when bringing up each host.
    throw UnimplementedError('$name is not configured for this host');
  }

  void _current() {
    if (!active) {
      throw PlatformException(code: 'core_4', message: '密码库已锁定或切换，请重新解锁');
    }
  }

  Future<T> _read<T>(Future<T> Function() read) async {
    _current();
    final result = await read();
    _current();
    return result;
  }

  @override
  Future<BridgeEntryPage> entries(
    int offset, {
    String query = '',
    String? group,
    String? tag,
    List<String>? favorites,
    EntryOrder order = EntryOrder.title,
    bool descending = false,
  }) => _read(() => readEntryPage(
    session, offset, query: query, group: group, tag: tag,
    favorites: favorites, order: order, descending: descending,
  ));

  Future<List<String>> tags() => _read(() => core.queryTagCatalog(
    hostHandle: BigInt.from(session.host),
    sessionHandle: BigInt.from(session.handle),
    epoch: BigInt.from(session.epoch),
  ));

  @override
  Future<core.BridgeGroupPage> groups(int offset) =>
      _read(() => readGroupPage(session, offset));

  Future<core.BridgeGroupSlice> workspaceGroups({
    required int count,
    List<String> previousIDs = const [],
    BigInt? previousRevision,
    int? previousTotal,
  }) => _read(() => readWorkspaceGroups(
    session,
    count: count,
    previousIDs: previousIDs,
    previousRevision: previousRevision,
    previousTotal: previousTotal,
  ));
  @override
  Future<core.BridgeEntryDetail> detail(String id) =>
      _read(() => readEntryDetail(session, id));
  @override
  Future<String> field(
    String id,
    String name,
    int revision, {
    bool Function()? isSelected,
  }) => _read(() => readEntryField(
    session,
    id,
    name,
    revision,
    isCurrent: () => active && (isSelected?.call() ?? true),
  ));
  @override
  Future<VaultSettingsSnapshot> settings() =>
      _read(() => readVaultSettings(session));
  @override
  Future<core.BridgeHistoryPage> history(String id, int revision, int offset) =>
      readHistoryPage(session, id, revision, offset, isCurrent: isCurrent);

  @override
  Future<core.BridgeHistoryDetail> historyDetail(
    String id,
    int revision,
    int index,
  ) => readHistoryDetail(session, id, revision, index, isCurrent: isCurrent);

  @override
  Future<String> historyField(
    String id,
    int revision,
    int index,
    String name,
  ) => readHistoryField(
    session,
    id,
    revision,
    index,
    name,
    isCurrent: isCurrent,
  );

  @override
  Future<core.BridgeAttachmentPage> attachments(
    String id,
    int revision,
    int offset,
  ) => readEntryAttachments(session, id, revision, offset, isCurrent: isCurrent);
}
