import '../platform/vault_navigation_store.dart';
import '../bridge/backup_browser.dart';
import 'backup_browser_flow.dart';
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
import '../platform/backup_read_access.dart';
import '../bridge/manual_backup.dart';
import 'manual_backup_flow.dart';
import '../platform/manual_backup_access.dart';
import 'dart:io';

import 'package:flutter/services.dart';

import 'vault_navigation_location.dart';

import '../bridge/directory_entry_metadata.dart';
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
  Future<EntryMetadata> entryMetadata({String? record, String? toggle});
  bool get canCopy;
  bool get canOpenWebsite;
  bool get canExportAttachment;
  Future<bool> exportAttachment(String id, int revision, String name);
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
  Future<bool> copyGenerated(String value);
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
  Future<ManualBackupRequest?> prepareBackup(
    ManualBackupAccess access, {
    required bool Function() isCommandCurrent,
  });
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
    this.entryMetadataDirectory,
    this.platformEntryMetadata,
    this.vaultNavigationStore,
    this.websiteLauncher,
    this.attachmentExportAccess,
    this.clipboardSeconds,
    SafeWriteAccess Function()? writeAccess,
    this.authorizeWrite,
    this.onWriteAuthorizationChanged,
    this.backupReadAccess,
    this.canPrepareManualBackup = true,
    this.onBackupRestored,
    this.onVaultRenamed,
  }) : _writeAccess = writeAccess;
  final bool canPrepareManualBackup;
  final Future<String> Function()? entryMetadataDirectory;
  final LocalEntryMetadataRepository? platformEntryMetadata;
  final ChannelVaultNavigationStore? vaultNavigationStore;
  Future<LocalEntryMetadataRepository>? _metadataRepository;
  Future<DirectoryEntryMetadataStore>? _directoryStore;

  @override
  bool get canManageEntryMetadata =>
      platformEntryMetadata != null || entryMetadataDirectory != null;

  Future<DirectoryEntryMetadataStore> _openDirectoryStore() async {
    final page = await groups(0);
    final root = page.groups.firstWhere(
      (group) => group.depth == 0 && group.parent == null,
    );
    final directory = Directory(await entryMetadataDirectory!());
    _current();
    return DirectoryEntryMetadataStore(directory, root.id, isCurrent);
  }

  Future<DirectoryEntryMetadataStore> _store() =>
      _directoryStore ??= _openDirectoryStore();

  Future<LocalEntryMetadataRepository> _metadata() async =>
      platformEntryMetadata ?? LocalEntryMetadataRepository(await _store());

  @override
  Future<VaultNavigationLocation?> navigationLocation() async {
    _current();
    final store = vaultNavigationStore;
    if (store != null) return _read(() => store.read(session));
    return entryMetadataDirectory != null ? (await _store()).readNavigation() : null;
  }

  @override
  Future<void> rememberNavigation(VaultNavigationLocation location) async {
    _current();
    final store = vaultNavigationStore;
    if (store != null) {
      await store.write(session, location);
    } else if (entryMetadataDirectory != null) {
      await (await _store()).writeNavigation(location);
    }
  }

  @override
  Future<EntryMetadata> entryMetadata({String? record, String? toggle}) async {
    _current();
    final repository = await (_metadataRepository ??= _metadata());
    return record == null && toggle == null
        ? repository.read(session, isCurrent)
        : repository.change(session, isCurrent, record: record, toggle: toggle);
  }

  Future<EntryMetadata> setFavorites(List<String> ids, bool favorited) async {
    _current();
    final repository = await (_metadataRepository ??= _metadata());
    return repository.change(
      session,
      isCurrent,
      favoriteIDs: ids,
      favorited: favorited,
    );
  }

  final SafeWriteAccess Function()? _writeAccess;
  final Future<bool> Function()? authorizeWrite;
  final void Function(bool canSave)? onWriteAuthorizationChanged;
  bool _documentWritesBlocked = false;
  SafeWriteAccess Function()? get writeAccess =>
      _documentWritesBlocked ? null : _writeAccess;

  void blockDocumentWrites() => _documentWritesBlocked = true;

  Future<Map<String, dynamic>> mutateDocumentEntry(
    String id,
    int revision,
    String kind, {
    String? destination,
    required bool Function() isSelected,
  }) => mutateStructure(
    {'kind': kind, 'id': id, if (destination != null) 'group': destination},
    revision,
    isCurrent: isSelected,
  );

  Future<Map<String, dynamic>> mutateStructure(
    Map<String, dynamic> mutation,
    int? revision, {
    required bool Function() isCurrent,
  }) async {
    final access = writeAccess?.call();
    if (access == null) throw _documentWriteUnavailable();
    bool current() => active && isCurrent();
    final confirmed = await _authorizeMutation(revision, current);
    return withWriteAccess(session, access, () => mutateVault(
      session,
      mutation,
      access: access,
      expectedRevision: confirmed,
      isCurrent: current,
    ));
  }
  Future<core.BridgeStructuralHistory> structuralHistory({
    required bool Function() isCommandCurrent,
  }) {
    final access = writeAccess?.call();
    if (access == null) throw _documentWriteUnavailable();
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
        final access = writeAccess?.call();
        if (access == null) throw _documentWriteUnavailable();
        return withWriteAccess(session, access, () => executeStructuralHistory(
          session,
          expected,
          redo
              ? core.BridgeStructuralHistoryDirection.redo
              : core.BridgeStructuralHistoryDirection.undo,
          access: access,
          isCurrent: current,
        ));
      },
      onAccepted: onAccepted,
      save: (revision) =>
          saveDocument(BigInt.from(revision), isCommandCurrent: current),
    );
  }

  Future<MutationSaveResult> saveVaultSettings({
    required VaultSettingsSnapshot snapshot,
    required Map<String, dynamic> mutation,
    required MutationSaveCoordinator coordinator,
    required bool staged,
    required bool Function() isCommandCurrent,
    required void Function(bool dirty) onStaged,
    Future<void> Function(int revision)? saveRevision,
  }) {
    bool current() => active && isCommandCurrent() && snapshot.matches(session);
    return coordinator.run(
      staged: staged,
      method: 'mutate',
      arguments: const {},
      isCurrent: current,
      invoke: (method, arguments) async {
        if (method == 'mutate') {
          if (await documentCleanRevision() != BigInt.from(snapshot.revision)) {
            throw PlatformException(code: 'core_10');
          }
          return mutateStructure(mutation, snapshot.revision, isCurrent: current);
        }
        final revision = arguments['expectedRevision'] as int;
        if (saveRevision == null) {
          await saveDocument(BigInt.from(revision), isCommandCurrent: current);
        } else {
          await saveRevision(revision);
        }
        return {'dirty': false};
      },
      onStaged: onStaged,
    );
  }

  final BackupReadAccess? backupReadAccess;

  final Future<bool> Function({required bool uncertain})? onBackupRestored;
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
  }) async {
    final access = writeAccess?.call();
    if (access is! AttachmentWriteAccess) throw _documentWriteUnavailable();
    bool current() => active && isSelected();
    if (!current()) return null;
    return withWriteAccess(session, access, () async {
      final staging = await access.attachmentStaging(session);
      if (!current()) return null;
      if (staging == null) throw _documentWriteUnavailable();
      final DraftAttachment? attachment;
      try {
        attachment = await stageDraftAttachment(
          access: staging, session: session, isCurrent: current,
        );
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
          // The document port permits only one live registration per writer.
          // The caller saves the accepted revision using a new registration.
          if (access is DocumentSafeWriteAccess) {
            await (access as DocumentSafeWriteAccess).close(session).catchError((Object _) {});
          }
          return revisionAccepted;
        });
      } finally {
        if (!accepted) {
          try {
            await staging.discard(token);
          } catch (_) {
            // Retiring the grant or session also retires its unused tokens.
          }
        }
      }
    });
  }

  Future<int> mutateHistory(
    String id, int revision, int index, {
    required bool deleting,
    required bool Function() isSelected,
  }) async {
    final access = writeAccess?.call();
    if (access == null) throw _documentWriteUnavailable();
    return withWriteAccess(session, access, () => mutateHistoryVersion(
      session, id, revision, index,
      deleting: deleting, access: access,
      isCurrent: () => active && isSelected(),
    ));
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
      execute: () => mutateHistory(
        id, revision, index, deleting: deleting, isSelected: current,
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
    final access = writeAccess?.call();
    if (access == null) throw _documentWriteUnavailable();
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
  }) async {
    final access = writeAccess?.call();
    if (access == null) throw _documentWriteUnavailable();
    return withWriteAccess(session, access, () => changeMasterPasswordCandidate(
      session, expected, password,
      access: access, isCurrent: () => active && isSelected(),
    ));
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

  Future<bool> restoreBackup(
    BackupReadScope read,
    core.BridgeBackupVerification verification,
    String password,
    BigInt revision, {
    required bool Function() isCommandCurrent,
  }) async {
    final factory = writeAccess;
    if (factory == null) throw _documentWriteUnavailable();
    return restoreBackupAfterConfirmation(
      session: session,
      read: read,
      verification: verification,
      revision: revision,
      password: password,
      writeAccess: factory,
      renewAuthorization: authorizeWrite,
      isCurrent: () => active && isCommandCurrent(),
    );
  }

  /// A file-changing command can leave only after an already submitted revision
  /// is clean. Input that has not been submitted never reaches this flow.
  Future<bool> finishSubmittedChanges({
    required bool Function() isCommandCurrent,
    void Function(core.BridgeSessionWriteState)? onObserved,
    Future<bool> Function(int revision)? saveRevision,
  }) async {
    bool current() => active && isCommandCurrent();
    if (!current()) return false;
    final state = await readSessionWriteState(session, isCurrent: current);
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
    final access = writeAccess;
    if (access == null) throw _documentWriteUnavailable();
    bool current() => active && (isCommandCurrent?.call() ?? true);
    final authorize = authorizeWrite;
    return safeSaveVault(
      session,
      expectedRevision: expectedRevision,
      isCurrent: current,
      access: access(),
      renewAuthorization: authorize == null ? null : (revision) async {
        Future<core.BridgeSessionWriteState> verifyRevision() async {
          final state = await readSessionWriteState(session, isCurrent: current);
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
  }) async {
    final access = writeAccess;
    if (access == null) throw _documentWriteUnavailable();
    bool current() => active && isSelected();
    await _authorizeMutation(revision, current);
    return commitEntryWorkspace(
      session,
      revision,
      submission,
      access: attachmentAccess ?? access(),
      retainAccess: attachmentAccess != null,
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
        );
        if (current()) onCommit(committed);
        return committed.revision;
      },
      save: (accepted) => saveDocument(
        BigInt.from(accepted),
        isCommandCurrent: current,
      ),
      onAccepted: onAccepted,
    );
  }

  PlatformException _documentWriteUnavailable() =>
      PlatformException(code: 'file_access', message: '当前密码库无法安全写入。');


  final int Function()? clipboardSeconds;
  final SensitiveClipboard? clipboard;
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
    if (transport == null) return false;
    Future<bool> copy(bool Function() authorityIsCurrent) => copyEntryField(
      session,
      id,
      name,
      revision,
      isCurrent: () => active && isSelected() && authorityIsCurrent(),
      copy: (value) =>
          transport.copy(value, lifetimeSeconds: clipboardSeconds?.call()),
    );
    if (transport is GuardedSensitiveClipboard) {
      // The relay already reports a rejected write while its authority is live.
      return await transport.withCopyAuthority(copy) == true ? true : null;
    }
    return copy(() => true);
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
  Future<bool> copyGenerated(String value) async {
    _current();
    return clipboard == null
        ? false
        : clipboard!.copy(
            value,
            lifetimeSeconds: clipboardSeconds?.call() ?? 30,
          );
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
    if (transport == null) return false;
    Future<bool> copy(bool Function() authorityIsCurrent) async {
      bool current() => active && isSelected() && authorityIsCurrent();
      if (!current()) return false;
      final value = await historyField(id, revision, index, name);
      if (!current()) return false;
      final copied = await transport.copy(
        value,
        lifetimeSeconds: clipboardSeconds?.call(),
      );
      return current() && copied;
    }
    return transport is GuardedSensitiveClipboard
        ? await transport.withCopyAuthority(copy) == true
        : copy(() => true);
  }

  @override
  Future<TotpCopyResult> copyTotp(
    String id,
    int revision, {
    required bool Function() isSelected,
  }) async {
    final transport = clipboard;
    if (transport == null) return TotpCopyResult.unavailable;
    Future<TotpCopyResult> copy(bool Function() authorityIsCurrent) =>
        copyEntryTotp(
          session,
          id,
          revision,
          isCurrent: () => active && isSelected() && authorityIsCurrent(),
          copy: (value, _) => transport.copy(
            value.code,
            lifetimeSeconds: clipboardSeconds?.call(),
            notBeforeUnixSeconds: value.periodStart,
            notAfterUnixSeconds: value.validUntil,
          ),
        );
    if (transport is GuardedSensitiveClipboard) {
      return await transport.withCopyAuthority(copy) ?? TotpCopyResult.revoked;
    }
    return copy(() => true);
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
  Future<bool> exportAttachment(String id, int revision, String name) async {
    final access = attachmentExportAccess;
    if (access == null) return false;
    return exportEntryAttachment(
      session: session,
      access: access,
      entryId: id,
      attachmentName: name,
      expectedRevision: BigInt.from(revision),
      isCurrent: isCurrent,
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
    if (launcher == null) return false;
    await openEntryWebsite(
      session,
      id,
      revision,
      launcher: launcher,
      isCurrent: () => active && isSelected(),
    );
    return true;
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
  Future<BigInt?> prepareBackupRevision({
    required bool Function() isCommandCurrent,
    Future<void> Function(BigInt revision)? save,
  }) => prepareBackupSession(
    session: session,
    isCurrent: () => active && isCommandCurrent(),
    authorize: authorizeWrite,
    save: save ?? (writeAccess == null ? null : saveDocument),
  );

  @override
  Future<ManualBackupRequest?> prepareBackup(
    ManualBackupAccess access, {
    required bool Function() isCommandCurrent,
    Future<void> Function(BigInt revision)? save,
  }) async {
    bool current() => active && isCommandCurrent();
    final revision = await prepareBackupRevision(
      isCommandCurrent: current,
      save: save,
    );
    if (revision == null || !current()) return null;
    return prepareManualBackup(
      access: access,
      session: session,
      expectedRevision: revision,
      isCurrent: current,
    );
  }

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
