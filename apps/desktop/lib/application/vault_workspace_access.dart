import '../platform/vault_navigation_store.dart';
import '../bridge/session_write_state.dart';
import 'accepted_mutation_save.dart';
import 'draft_save.dart';
import 'draft_submission.dart';
import 'draft_attachments.dart';
import '../bridge/entry_workspace.dart';
import '../bridge/safe_save.dart';
import '../bridge/mutations.dart';
import '../bridge/structural_undo.dart';
import '../bridge/master_password.dart';
import '../platform/safe_write_access.dart';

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
  bool get canManageEntryMetadata;
  Future<VaultNavigationLocation?> navigationLocation();
  Future<void> rememberNavigation(VaultNavigationLocation location);
  Future<EntryMetadata> entryMetadata({String? toggle});
  bool get canCopy;
  bool get canOpenWebsite;
  bool get canExportAttachment;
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

class RustVaultWorkspaceAccess implements VaultWorkspaceAccess {
  RustVaultWorkspaceAccess(
    this.session,
    this.isCurrent, {
    this.clipboard,
    this.platformEntryMetadata,
    this.vaultNavigationStore,
    this.websiteLauncher,
    this.attachmentExportAccess,
    this.clipboardSeconds,
    SafeWriteAccess Function()? writeAccess,
    this.authorizeWrite,
    this.onWriteAuthorizationChanged,
    this.onVaultRenamed,
  }) : _writeAccess = writeAccess;
  final LocalEntryMetadataRepository? platformEntryMetadata;
  final VaultNavigationStore? vaultNavigationStore;

  @override
  bool get canManageEntryMetadata => platformEntryMetadata != null;

  LocalEntryMetadataRepository _metadata() =>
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
    await store.writeLocation(session, location);
  }

  @override
  Future<EntryMetadata> entryMetadata({String? toggle}) async {
    _current();
    final repository = _metadata();
    return toggle == null
        ? repository.read(session, isCurrent)
        : repository.change(session, isCurrent, toggle: toggle);
  }

  final SafeWriteAccess Function()? _writeAccess;
  final Future<bool> Function()? authorizeWrite;
  final void Function(bool canSave)? onWriteAuthorizationChanged;
  bool _documentWritesBlocked = false;
  SafeWriteAccess Function()? get writeAccess =>
      _documentWritesBlocked ? null : _writeAccess;

  void blockDocumentWrites() => _documentWritesBlocked = true;

  Future<core.BridgeSaveState> mutateEntry(
    core.BridgeEntryMutation mutation, {
    int? expectedRevision,
    required bool Function() isCurrent,
    bool Function()? isCommandCurrent,
    void Function(core.BridgeSaveState)? onCommitted,
  }) => _mutate(
    expectedRevision,
    isCurrent,
    (access, confirmed, current) => mutateVaultEntries(
      session,
      [mutation],
      access: access,
      expectedRevision: confirmed,
      isCurrent: current,
      isCommandCurrent: isCommandCurrent,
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
    (access, _, current) => mutateVaultEntryContent(
      session,
      mutation,
      access: access,
      expectedRevision: revision,
      isCurrent: current,
      isCommandCurrent: isCommandCurrent,
    ),
    isCommandCurrent: isCommandCurrent,
    onCommitted: onCommitted,
  );

  Future<core.BridgeSaveState> emptyRecycleBin({
    int? expectedRevision,
    required bool Function() isCurrent,
    bool Function()? isCommandCurrent,
    void Function(core.BridgeSaveState)? onCommitted,
  }) => _mutate(
    expectedRevision,
    isCurrent,
    (access, confirmed, current) => emptyVaultRecycleBin(
      session,
      access: access,
      expectedRevision: confirmed,
      isCurrent: current,
      isCommandCurrent: isCommandCurrent,
    ),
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
    (access, confirmed, current) => mutateVaultGroup(
      session,
      mutation,
      access: access,
      expectedRevision: confirmed,
      isCurrent: current,
      isCommandCurrent: isCommandCurrent,
    ),
    isCommandCurrent: isCommandCurrent,
    onCommitted: onCommitted,
  );

  Future<core.BridgeSaveState> _mutate(
    int? revision,
    bool Function() isCurrent,
    Future<core.BridgeSaveState> Function(SafeWriteAccess, int?, bool Function()) run, {
    bool Function()? isCommandCurrent,
    void Function(core.BridgeSaveState)? onCommitted,
  }) async {
    bool current() => active && isCurrent();
    bool canDispatch() => current() && (isCommandCurrent?.call() ?? true);
    if (!canDispatch()) throw PlatformException(code: 'core_4', message: '操作已失效');
    final access = _requireWriteAccess()();
    return withWriteAccess(session, access, () async {
      final confirmed = await _authorizeMutation(revision, canDispatch);
      final result = await run(access, confirmed, current);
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
    Future<void> Function()? beforeExecute,
    void Function(int revision)? onAccepted,
  }) {
    bool current() => active && isCommandCurrent();
    return coordinator.run(
      isCurrent: current,
      execute: () async {
        if (beforeExecute != null) await beforeExecute();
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
      save: (revision) =>
          saveDocument(BigInt.from(revision), isCommandCurrent: current),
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
    Future<void> Function(int revision)? saveRevision,
  }) {
    bool sessionCurrent() => isSessionCurrent() && snapshot.matches(session);
    bool current() => active && sessionCurrent() && isCommandCurrent();
    void accepted(bool dirty) {
      if (mutation.name case final name?) onVaultRenamed?.call(name);
      onStaged(dirty);
    }

    return coordinator.run(
      staged: staged,
      isCurrent: current,
      submit: () async {
        if (await documentCleanRevision() != BigInt.from(snapshot.revision)) {
          throw PlatformException(code: 'core_10');
        }
        return _mutate(
          snapshot.revision,
          sessionCurrent,
          (access, _, stillCurrent) => mutateVaultMetadata(
            session,
            mutation,
            access: access,
            expectedRevision: snapshot.revision,
            isCurrent: stillCurrent,
            isCommandCurrent: isCommandCurrent,
          ),
          isCommandCurrent: isCommandCurrent,
          onCommitted: (result) => coordinator.recordAccepted(result, accepted),
        );
      },
      save: saveRevision ??
          (revision) => saveDocument(BigInt.from(revision), isCommandCurrent: current),
      onStaged: accepted,
    );
  }


  final void Function(String name)? onVaultRenamed;

  bool get canStageDocumentAttachment =>
      writeAccess?.call() is AttachmentWriteAccess;

  Future<int?> addDocumentAttachment(
    String id,
    int revision, {
    required bool Function() isSelected,
  }) => withStagedEntryAttachment(
    id,
    revision,
    isSelected: isSelected,
    use: (accept) => accept(),
  );

  Future<T?> withStagedEntryAttachment<T>(
    String id,
    int revision, {
    required bool Function() isSelected,
    required Future<T?> Function(Future<int> Function() accept) use,
    void Function(int revision)? onAccepted,
  }) async {
    bool current() => active && isSelected();
    if (!current()) return null;
    final access = _requireWriteAccess()();
    if (access is! AttachmentWriteAccess) {
      // TODO: Supply attachment staging when enabling editing on a new host.
      throw UnimplementedError('Attachment staging access is not configured for this host');
    }
    return withWriteAccess(session, access, () async {
      final staging = await access.attachmentStaging(session);
      if (!current()) return null;
      final DraftAttachment? attachment;
      try {
        attachment = await stageDraftAttachment(
          access: staging, isCurrent: current,
        );
      } on UnimplementedError {
        rethrow;
      } catch (error) {
        if (error is PlatformException && error.code == 'attachment_unavailable') {
          rethrow;
        }
        throw PlatformException(
          code: 'attachment_unavailable',
          message: '无法读取所选附件，请重新选择文件后重试',
        );
      }
      if (attachment == null) return null;
      final token = attachment.token!;
      var accepted = false;
      try {
        if (!current()) return null;
        return await use(() async {
          final revisionAccepted = await addEntryAttachment(
            session, revision, id, token, access: access, isCurrent: current,
          );
          accepted = true;
          if (current()) onAccepted?.call(revisionAccepted);
          // A temporary grant must end before saving the accepted revision.
          await closeWriteAccess(session, access);
          return revisionAccepted;
        });
      } finally {
        if (!accepted) {
          await staging.discard(token);
        }
      }
    });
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
    required Future<String?> Function(bool staged) prepare,
    required void Function() onAccepted,
    required void Function() onSaved,
    required void Function() onConflict,
    void Function()? onUnconfirmed,
  }) {
    bool current() => active && isCommandCurrent();
    return mutation.apply(
      index: index,
      revision: revision,
      deleting: deleting,
      isCurrent: current,
      prepare: prepare,
      execute: (recordAccepted) => _mutateHistory(
        id, revision, index, deleting: deleting, isSelected: current,
        recordAccepted: recordAccepted,
      ),
      save: (accepted) => saveDocument(
        BigInt.from(accepted),
        isCommandCurrent: current,
      ),
      onAccepted: onAccepted,
      onSaved: onSaved,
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
    Future<void> Function(BigInt revision)? save,
  }) async {
    bool current() => active && isCommandCurrent();
    if (!current()) return null;
    var state = await credentialState(isCommandCurrent: current);
    if (!current()) return null;
    if (state.phase == core.BridgeSavePhase.uncertain) {
      throw PlatformException(code: 'core_15');
    }
    if (state.phase == core.BridgeSavePhase.dirty &&
        state.revision > state.savedRevision) {
      final revision = state.revision;
      if (save == null) {
        await saveDocument(revision, isCommandCurrent: current);
      } else {
        await save(revision);
      }
      if (!current()) return null;
      state = await credentialState(isCommandCurrent: current);
      if (!current()) return null;
      if (state.revision != revision ||
          state.phase != core.BridgeSavePhase.clean ||
          state.savedRevision != revision) {
        throw PlatformException(code: 'credential_state_unavailable');
      }
    }
    if (state.phase != core.BridgeSavePhase.clean ||
        state.revision != state.savedRevision) {
      throw PlatformException(code: 'dirty');
    }
    return state;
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

  Future<BigInt> documentCleanRevision() async {
    final state = await readCleanSessionWriteState(
      session,
      isCurrent: isCurrent,
      requireWriter: authorizeWrite == null,
      conflictMessage: '密码库状态已改变，请重新打开后重试。',
    );
    return state.revision;
  }

  Future<int?> _authorizeMutation(int? revision, bool Function() current) async {
    final authorize = authorizeWrite;
    // Scoped writers obtained during unlock already carry their file grant.
    if (authorize == null) return revision;
    final state = await authorizeCleanSessionWrite(
      session,
      isCurrent: current,
      expectedRevision: revision == null ? null : BigInt.from(revision),
      renewAuthorization: authorize,
      conflictMessage: '密码库状态已改变，请重新打开后重试。',
    );
    if (!current()) throw PlatformException(code: 'core_4', message: '操作已失效');
    if (state == null) throw _documentWriteUnavailable();
    onWriteAuthorizationChanged?.call(state.canSave);
    return state.revision.toInt();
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
    void Function(core.BridgeSessionWriteState)? onObserved,
    Future<bool> Function(int revision)? saveRevision,
  }) async {
    bool current() => active && isCommandCurrent();
    if (!current()) return false;
    final state = await writeState(isCommandCurrent: current);
    if (!current()) return false;
    onObserved?.call(state);
    if (!current()) return false;
    if (state.needsRecovery) {
      throw PlatformException(
        code: 'core_14',
        message: '上次修改仍需恢复，请锁定后重新解锁密码库。',
      );
    }
    if (!state.dirty) return true;
    if (saveRevision != null) {
      return await saveRevision(state.revision.toInt()) && current();
    }
    await saveDocument(state.revision, isCommandCurrent: current);
    return current();
  }

  Future<void> saveDocument(
    BigInt revision, {
    bool Function()? isCommandCurrent,
  }) async {
    await saveWorkspace(
      expectedRevision: revision.toInt(),
      isCommandCurrent: isCommandCurrent,
    );
  }

  Future<core.BridgeSaveState> saveWorkspace({
    int? expectedRevision,
    bool Function()? isCommandCurrent,
  }) {
    final access = _requireWriteAccess();
    bool current() => active && (isCommandCurrent?.call() ?? true);
    final authorize = authorizeWrite;
    return safeSaveVault(
      session,
      expectedRevision: expectedRevision,
      isCurrent: current,
      access: access(),
      renewAuthorization: authorize == null ? null : (revision) async {
        Future<core.BridgeSessionWriteState> verifyRevision() async {
          final state = await writeState(isCommandCurrent: current);
          if (state.needsRecovery) {
            throw PlatformException(
              code: 'core_14',
              message: '上次保存尚未完成，修改仍保留，请重新打开密码库。',
            );
          }
          if (state.revision != BigInt.from(revision)) {
            throw PlatformException(
              code: 'core_10',
              message: '密码库已改变，修改仍保留。',
            );
          }
          return state;
        }

        await verifyRevision();
        if (!current() || !await authorize()) return false;
        final confirmed = await verifyRevision();
        if (current()) onWriteAuthorizationChanged?.call(confirmed.canSave);
        return confirmed.canSave;
      },
    );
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
    AttachmentWriteAccess? attachmentAccess,
    void Function(WorkspaceCommitReceipt)? onCommitted,
  }) async {
    final access = _requireWriteAccess();
    bool current() => active && isSelected();
    if (!current()) throw PlatformException(code: 'core_4', message: '编辑操作已失效');
    if (submission.attachmentTokens.isNotEmpty && attachmentAccess == null) {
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
      access: attachmentAccess ?? access(),
      retainAccess: attachmentAccess != null,
      onCommitted: onCommitted,
      isCurrent: current,
    );
  }

  Future<DraftSaveResult> saveDraft({
    required int revision,
    required DraftSubmission submission,
    required AcceptedMutationSaveCoordinator receipt,
    required bool Function() isCurrent,
    required void Function(WorkspaceCommitReceipt) onCommit,
    required void Function(int) onAccepted,
    AttachmentWriteAccess? attachmentAccess,
  }) {
    bool current() => active && isCurrent();
    return const DraftSaveCoordinator().run(
      submission: submission,
      receipt: receipt,
      isCurrent: current,
      validateTotp: validateTotpUri,
      accept: (draft) async {
        final committed = await commitDraft(
          revision,
          draft,
          isSelected: current,
          attachmentAccess: attachmentAccess,
          onCommitted: (committed) {
            receipt.recordAccepted(committed.revision, onAccepted: (revision) {
              onCommit(committed);
              onAccepted(revision);
            });
          },
        );
        return committed.revision;
      },
      save: (accepted) => saveDocument(
        BigInt.from(accepted),
        isCommandCurrent: current,
      ),
      onAccepted: onAccepted,
    );
  }

  SafeWriteAccess Function() _requireWriteAccess() {
    _current();
    if (_documentWritesBlocked || !session.editable) {
      throw _documentWriteUnavailable();
    }
    return _writeAccess ?? _missingPlatformCapability('SafeWriteAccess');
  }

  PlatformException _documentWriteUnavailable() =>
      PlatformException(code: 'file_access', message: '当前密码库无法安全写入。');


  final int Function()? clipboardSeconds;
  int _clipboardLifetime() =>
      clipboardSeconds?.call() ?? _missingPlatformCapability('Clipboard lifetime preference');
  final GuardedSensitiveClipboard? clipboard;
  final EntryWebsiteLauncher? websiteLauncher;
  final AttachmentExportAccess? attachmentExportAccess;
  final BridgeUnlockState session;
  final bool Function() isCurrent;
  @override
  bool get active => isCurrent();
  @override
  bool get canCopy => clipboard != null;
  @override
  Future<bool?> copyField(
    String id,
    String name,
    int revision, {
    required bool Function() isSelected,
  }) async {
    final transport = clipboard;
    if (transport == null) _missingPlatformCapability('GuardedSensitiveClipboard');
    Future<bool> copy(bool Function() authorityIsCurrent) => copyEntryField(
      session,
      id,
      name,
      revision,
      isCurrent: () => active && isSelected() && authorityIsCurrent(),
      copy: (value) =>
          transport.copy(value, lifetimeSeconds: _clipboardLifetime()),
    );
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
    final transport = clipboard;
    if (transport == null) _missingPlatformCapability('GuardedSensitiveClipboard');
    return await transport.withCopyAuthority((current) async =>
        current() && active && isCurrent() &&
        await transport.copy(value, lifetimeSeconds: _clipboardLifetime())) == true;
  }

  @override
  Future<bool> copyHistoryField(
    String id,
    int revision,
    int index,
    String name, {
    required bool Function() isSelected,
  }) async {
    final transport = clipboard;
    if (transport == null) _missingPlatformCapability('GuardedSensitiveClipboard');
    Future<bool> copy(bool Function() authorityIsCurrent) async {
      bool current() => active && isSelected() && authorityIsCurrent();
      if (!current()) return false;
      final value = await historyField(id, revision, index, name);
      if (!current()) return false;
      final copied = await transport.copy(
        value,
        lifetimeSeconds: _clipboardLifetime(),
      );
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
    final transport = clipboard;
    if (transport == null) _missingPlatformCapability('GuardedSensitiveClipboard');
    Future<TotpCopyResult> copy(bool Function() authorityIsCurrent) =>
        copyEntryTotp(
          session,
          id,
          revision,
          isCurrent: () => active && isSelected() && authorityIsCurrent(),
          copy: (value, _) => transport.copy(
            value.code,
            lifetimeSeconds: _clipboardLifetime(),
            notBeforeUnixSeconds: value.periodStart,
            notAfterUnixSeconds: value.validUntil,
          ),
        );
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
  bool get canExportAttachment => attachmentExportAccess != null;

  @override
  Future<bool> exportAttachment(
    String id, int revision, String name, {
    required bool Function() isSelected,
  }) async {
    final access = attachmentExportAccess;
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
  bool get canOpenWebsite => websiteLauncher != null;
  @override
  Future<bool> openWebsite(
    String id,
    int revision, {
    required bool Function() isSelected,
  }) async {
    final launcher = websiteLauncher;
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
  }) => _read(() => readEntryPage(session, offset, query: query, group: group, tag: tag));
  @override
  Future<core.BridgeGroupPage> groups(int offset) =>
      _read(() => readGroupPage(session, offset));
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
