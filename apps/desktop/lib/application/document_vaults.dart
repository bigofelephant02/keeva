import '../bridge/editing_state.dart';
import '../bridge/group_queries.dart';
import '../bridge/local_entry_metadata.dart';
import '../platform/vault_navigation_store.dart';
import 'vault_navigation_location.dart';
import '../platform/directory_entry_metadata.dart';
import '../bridge/vault_unlock.dart' show unlockDocumentVault;
import 'package:flutter/services.dart';
import '../bridge/vault_creation.dart';
import '../platform/recovery_directory_access.dart';
import '../bridge/document_restore.dart';
import '../bridge/session_write_state.dart';
import '../platform/safe_write_access.dart';
import '../platform/vault_creation_access.dart';
import '../preferences_dialog.dart';
import '../platform/content_actions.dart';
import '../platform/attachment_export_access.dart';
import 'vault_workspace_access.dart';
import 'vault_open_flow.dart';
import 'window_session.dart';

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../platform/contracts.dart';
import '../src/rust/api.dart' as core;

import '../platform/document_files.dart';

enum VaultCreationOutcome { opened, retry, retrySameDestination, selectAnother, checkDestination }

/// Shared entry workflow. No OS branching and no provider overwrite operation.
abstract interface class VaultEntryUseCase implements Listenable {
  bool get restoring;
  Future<void> restoreStartup();
  bool get busy;
  String? get error;
  bool get canReselect;
  String? get name;
  String? get vaultTitle;
  String? get selectedSource;
  bool get unlocked;
  VaultWorkspaceAccess? get workspace;
  Future<bool> open();
  Future<VaultCreationOutcome> create(String title, String password);
  void cancelCreation();
  Future<bool> unlock(String password);
  Future<void> close({bool finishSubmittedChanges = false});
  void lock();
  void dispose();
}

class DocumentVaults extends ChangeNotifier implements VaultEntryUseCase {
  DocumentVaults(
    this.files,
    this.runtime, {
    this.clipboard,
    this.documentEntryMetadata,
    this.websiteLauncher,
    this.attachmentExportAccess,
    this.creationAccess,
    this.preferences,
    this.restoreRecentOnStartup,
    this.recoverySaveAccess,
    this.editingSaveAccess,
    this.confirmConflictExit,
    this.requestApplicationExit,
    WindowSessionController? windowSession,
  }) : _windowSession = windowSession ?? WindowSessionController(),
       _ownsWindowSession = windowSession == null;
  /// Binds one window's vault workflow to the platform's file capabilities.
  factory DocumentVaults.forWindow({
    required DocumentFiles files,
    required PlatformServices services,
    required CoreRuntime runtime,
    required WindowSessionController windowSession,
    required AppPreferences Function() preferences,
    required ReadSavePolicy readSavePolicy,
    required Future<bool> Function() restoreRecentOnStartup,
    required Future<bool> Function(bool Function() isCurrent) confirmConflictExit,
  }) {
    SafeWriteAccess Function(int)? bind(DocumentSaveAccessFactory? factory) =>
        factory == null ? null : (writer) => factory(writer, readSavePolicy);

    return DocumentVaults(
      files,
      runtime,
      windowSession: windowSession,
      clipboard: services.clipboard,
      documentEntryMetadata: services.documentEntryMetadata,
      websiteLauncher: services.websiteLauncher,
      attachmentExportAccess: services.attachmentExportAccess,
      creationAccess: services.vaultCreationAccess,
      recoverySaveAccess: bind(services.documentRecoverySaveAccess),
      editingSaveAccess: bind(services.documentEditingSaveAccess),
      preferences: preferences,
      restoreRecentOnStartup: restoreRecentOnStartup,
      confirmConflictExit: confirmConflictExit,
      requestApplicationExit: services.requestApplicationExit,
    );
  }

  final AppPreferences Function()? preferences;
  final SafeWriteAccess Function(int writer)? recoverySaveAccess;
  final SafeWriteAccess Function(int writer)? editingSaveAccess;
  final Future<bool> Function(bool Function() isCurrent)? confirmConflictExit;
  final Future<void> Function()? requestApplicationExit;
  final Future<bool> Function()? restoreRecentOnStartup;
  final GuardedSensitiveClipboard? clipboard;
  final DocumentEntryMetadataAccess? documentEntryMetadata;
  final EntryWebsiteLauncher? websiteLauncher;
  final AttachmentExportAccess? attachmentExportAccess;
  final VaultCreationAccess? creationAccess;
  final DocumentFiles files;
  final CoreRuntime runtime;
  Future<void>? _initializing;
  BigInt? _host, _source;
  BigInt? _creationHost, _openingHost;
  VaultCreationAttempt? _creationAttempt;
  final WindowSessionController _windowSession;
  final bool _ownsWindowSession;
  SelectedDocument? _document;
  String? _activeRecentId;
  int get _generation => _windowSession.value.operation;
  late final vaultOpenFlow = VaultOpenFlow<SelectedDocument>(
    choose: files.choose,
    reopen: files.reopen,
    readLastOpened: files.lastOpened,
    selectionId: (selected) => selected.id,
    retainedSelection: () => _document?.id,
    release: files.release,
  );
  bool get restoring => vaultOpenFlow.restoring;
  bool _disposed = false;

  Future<void> restoreStartup() async {
    final generation = _generation;
    await vaultOpenFlow.restore(
      readPreference: () async => await restoreRecentOnStartup?.call() ?? true,
      active: () => !_disposed,
      isCurrent: () => generation == _generation,
      changed: notifyListeners,
      onFailure: (failure) => error = _message(failure),
      canReopen: () => _document == null && !busy,
      open: (id) async { await openRecent(id); },
    );
  }

  Future<bool> openRecent(String id) => _open(id);
  bool busy = false;
  String? error;
  bool canReselect = false;
  String? get vaultTitle => _windowSession.vaultTitle;
  String? get selectedSource => _windowSession.selectedSource;
  String? get name => vaultTitle ?? _windowSession.selectedFilename;
  bool get unlocked => _windowSession.value.session != null;
  VaultWorkspaceAccess? get workspace => _windowSession.workspace;

  Future<void> _initialize() => _initializing ??= runtime.initialize();
  String _message(Object e) => switch (e) {
    PlatformFailure() => e.message,
    PlatformException() => e.message ?? '无法完成操作，请重试。',
    core.BridgeReadError.notFound => '文件已无法访问，请重新选择密码库。',
    core.BridgeReadError.conflict => '读取期间密码库文件已改变，请重新打开。',
    core.BridgeReadError.invalidHandle ||
    core.BridgeReadError.locked ||
    core.BridgeReadError.staleEpoch => '解锁操作已失效，请重试',
    core.BridgeReadError.invalidDatabase => '这不是有效的密码库文件。',
    core.BridgeReadError.resourceLimit => '密码库超出当前可处理范围。',
    core.BridgeReadError.unsupportedFormat => '暂不支持此密码库格式。',
    _ => '无法完成操作，请重试。',
  };
  Future<bool> _run(
    Future<void> Function(int generation) action, {
    bool beforeReplacing = false,
  }) async {
    if (busy) return false;
    final generation = _generation;
    busy = true;
    error = null;
    canReselect = false;
    notifyListeners();
    try {
      await _initialize();
      if (generation != _generation) return false;
      if (beforeReplacing && !await _finishSubmittedChanges(generation)) return false;
      if (generation != _generation) return false;
      await action(generation);
      return generation == _generation;
    } on UnimplementedError {
      rethrow;
    } catch (e) {
      if (generation == _generation) {
        canReselect = e is PlatformFailure && e.canReselect;
        error = canReselect ? vaultReselectionMessage : _message(e);
      }
      return false;
    } finally {
      if (generation == _generation) {
        busy = false;
        notifyListeners();
      }
    }
  }

  Future<bool> _finishSubmittedChanges(int generation) =>
      _windowSession.finishSubmittedChanges(
        isCurrent: () => !_disposed && generation == _generation,
      );

  Future<bool> open() => _open(null);

  Future<bool> _open(String? recentId) async {
    var finished = false;
    final ran = await _run((generation) async {
      bool current() => !_disposed && generation == _generation;
      finished = await vaultOpenFlow.open(
        recentId: recentId,
        isCurrent: current,
        prepare: () => _finishSubmittedChanges(generation),
        onPrepared: cancelCreation,
        adopt: (selected) => _adopt(selected, generation, recentId: recentId),
      );
    });
    return ran && finished;
  }

  Future<void> _adopt(
    SelectedDocument selected,
    int generation, {
    bool remember = true,
    String? recentId,
  }) async {
    BigInt? candidate;
    try {
      if (generation != _generation) return;
      candidate = core.createDocumentHost();
      _openingHost = candidate;
      final source = await core.openDocumentSource(
        hostHandle: candidate,
        encryptedPath: selected.encryptedPath,
      );
      if (generation != _generation) return;
      final previous = _document, previousHost = _host;
      final revokeClipboard = unlocked;
      _host = candidate;
      _openingHost = null;
      candidate = null;
      _source = source;
      _document = selected;
      if (recentId != null || previous?.id != selected.id) {
        _activeRecentId = recentId;
      }
      try {
        if (previousHost != null) core.closeDocumentHost(hostHandle: previousHost);
      } finally {
        _windowSession.clearSession(
          selection: (id: selected.id, filename: selected.name),
          revokeCapabilities: revokeClipboard ? _revokeClipboard : null,
        );
      }
      if (previous != null && previous.id != selected.id) {
        await releaseRetiredVaultSelection(() => files.release(previous.id));
      }
      if (!remember) return;
      final id = await vaultOpenFlow.rememberAdoptedSelection(
        selected,
        isCurrent: () => !_disposed && generation == _generation &&
            identical(_document, selected),
        remember: files.remember,
        onFailure: (message) {
          error = message;
          notifyListeners();
        },
      );
      if (id != null && !_disposed && generation == _generation && identical(_document, selected)) {
        _activeRecentId = id;
      }
    } finally {
      if (candidate != null && _openingHost == candidate) {
        _openingHost = null;
        core.closeDocumentHost(hostHandle: candidate);
      }
    }
  }

  Future<VaultCreationOutcome> create(String title, String password) async {
    final access = creationAccess;
    if (access == null) {
      // TODO: Implement the create-only destination contract on remaining hosts.
      throw UnimplementedError('VaultCreationAccess is not configured for this host');
    }
    var outcome = VaultCreationOutcome.retry;
    await _run((generation) async {
      try {
        if (await _createWithDestination(access, title, password, generation)) {
          outcome = VaultCreationOutcome.opened;
        }
      } on PlatformException catch (failure) {
        if (_disposed || generation != _generation) return;
        final creation = _creationAttempt;
        if (failure.code == vaultCreatedNotOpenedCode) {
          outcome = VaultCreationOutcome.checkDestination;
          cancelCreation();
        } else if (creation != null && creation.hasRequest && !creation.created) {
          outcome = VaultCreationOutcome.retrySameDestination;
        } else {
          final selectAnother = creation?.selectAnother == true;
          cancelCreation();
          if (failure.code == 'core_15') {
            outcome = VaultCreationOutcome.checkDestination;
            throw const PlatformFailure(
              'creation_unconfirmed',
              '无法确认密码库是否已创建，请先检查保存位置。',
            );
          }
          if (selectAnother) outcome = VaultCreationOutcome.selectAnother;
        }
        rethrow;
      }
    }, beforeReplacing: true);
    return outcome;
  }

  Future<bool> _createWithDestination(
    VaultCreationAccess access,
    String title,
    String password,
    int generation,
  ) async {
    bool current() => generation == _generation && !_disposed;
    final owner = _creationHost ??= core.createDocumentHost();
    final creation = _creationAttempt ??= VaultCreationAttempt(
      access: access,
      destinationHost: owner.toInt(),
      selection: null,
      isCurrent: current,
    );
    try {
      final location = await creation.run(
        title: title.trim(),
        password: password,
        canOpen: current,
      );
      if (location == null || !current()) {
        if (identical(_creationAttempt, creation)) cancelCreation();
        return false;
      }
      final selected = await _reloadCurrent(location.selection, generation);
      if (selected == null) return false;
      if (!await vaultOpenFlow.adoptSelection(
        selected,
        isCurrent: current,
        adopt: (selected) => _adopt(selected, generation),
      )) return false;
    } on UnimplementedError {
      if (identical(_creationAttempt, creation)) cancelCreation();
      rethrow;
    } catch (_) {
      if (!creation.created) rethrow;
      throw vaultCreatedNotOpened();
    }
    if (identical(_creationAttempt, creation)) cancelCreation();
    if (!current()) return false;
    try {
      await _unlock(password, generation);
    } on UnimplementedError {
      rethrow;
    } catch (failure) {
      if (current()) error = _message(failure);
    }
    return current();
  }

  Future<SelectedDocument?> _reloadCurrent(String selection, int generation) =>
      vaultOpenFlow.reloadCurrent(
        selection,
        read: files.refresh,
        isCurrent: () => !_disposed && generation == _generation,
      );

  Future<bool> unlock(String password) =>
      _run((generation) async {
        final document = _document;
        if (document == null) return;
        final recentId = _activeRecentId;
        final refreshed = await _reloadCurrent(document.id, generation);
        if (refreshed == null) return;
        final adopted = await vaultOpenFlow.adoptSelection(
          refreshed,
          isCurrent: () => !_disposed && generation == _generation,
          adopt: (selected) => _adopt(
            selected, generation, remember: false, recentId: recentId,
          ),
        );
        if (adopted) await _unlock(password, generation);
      });
  Future<void> _unlock(String password, int generation) async {
    if (_document == null) return;
    final recovery = files;
    if (recovery is! DocumentRecoveryAccess) {
      // TODO: Implement scoped recovery reads for document hosts without this capability.
      throw UnimplementedError('Document recovery read access is not configured for this host');
    }
    final owner = _host ??= core.createDocumentHost();
    try {
      if (_source == null) {
        final source = await core.openDocumentSource(
          hostHandle: owner,
          encryptedPath: _document!.encryptedPath,
        );
        if (generation != _generation || _host != owner) return;
        _source = source;
      }
      final source = _source!;
      final selection = _document!.id;
      bool current() => !_disposed && generation == _generation &&
          _host == owner && _source == source;
      final directories = DocumentRecoveryDirectoryAccess(recovery, owner, source);
      var resumingSave = false;
      var authenticationStarted = false;
      final receipt = await _windowSession.unlockAndPublish(
        selection: selection,
        operation: generation,
        isCurrent: current,
        readAccess: directories.borrowRead,
        cleanupAccess: directories.borrowCleanup,
        onConflict: () => _reportSaveConflict(current),
        authenticate: (restoring) {
          authenticationStarted = true;
          resumingSave = restoring;
          if (resumingSave) {
            if (recovery is! DocumentRestoreAccess || recoverySaveAccess == null) {
              // TODO: Implement recovery writer grants on remaining hosts.
              throw UnimplementedError(
                'Document recovery save access is not configured for this host',
              );
            }
            return unlockRecoveredDocument(
              host: owner,
              source: source,
              selection: selection,
              password: password,
              access: recovery,
              isCurrent: current,
            );
          }
          return unlockDocumentVault(
            host: owner,
            source: source,
            selection: selection,
            password: password,
            editingAccess: switch (files) {
              DocumentEditingAccess access when editingSaveAccess != null => access,
              _ => null,
            },
            isCurrent: current,
          );
        },
        onRejected: (_) async {
          if (_host != owner || generation != _generation) return;
          _host = null;
          _source = null;
          core.closeDocumentHost(hostHandle: owner);
        },
        createWorkspace: (receipt, sessionCurrent) {
          final writer = receipt.writer;
          final readPreferences = preferences;
          final metadataAccess = documentEntryMetadata;
          final metadata = metadataAccess == null
              ? null
              : _DocumentWorkspaceMetadata(metadataAccess, sessionCurrent);
          final sessionSaveAccess = resumingSave ? recoverySaveAccess : editingSaveAccess;
          return RustVaultWorkspaceAccess(
            receipt.session,
            sessionCurrent,
            writeAccess: writer == null || sessionSaveAccess == null
                ? null
                : () => sessionSaveAccess(writer),
            onVaultRenamed: (name) {
              if (!sessionCurrent()) return;
              _windowSession.vaultTitle = name;
              notifyListeners();
            },
            clipboard: clipboard,
            platformEntryMetadata: metadata == null
                ? null
                : LocalEntryMetadataRepository(metadata),
            vaultNavigationStore: metadata,
            websiteLauncher: websiteLauncher,
            attachmentExportAccess: attachmentExportAccess,
            clipboardSeconds: readPreferences == null
                ? null
                : () => readPreferences().clipboardSeconds,
          );
        },
      );
      if (receipt == null) {
        if (authenticationStarted && !_disposed && generation == _generation) {
          throw PlatformException(code: 'core_4', message: '解锁操作已失效，请重试');
        }
        return;
      }
      final recoveredWorkspace = workspace;
      if (resumingSave && recoveredWorkspace is RustVaultWorkspaceAccess) {
        bool sameSession() => current() && identical(workspace, recoveredWorkspace);
        try {
          await _windowSession.resumePublishedSave(
            receipt,
            isCurrent: current,
            requireWriter: true,
            save: (revision, saveCurrent) async {
              await recoveredWorkspace.saveWorkspace(
                expectedRevision: revision,
                isCommandCurrent: saveCurrent,
              );
            },
          );
        } on PlatformException catch (issue) {
          if (!sameSession()) return;
          error = submittedSaveFailureMessage(issue);
          if (issue.code == 'core_10') {
            recoveredWorkspace.blockDocumentWrites();
            await _reportSaveConflict(sameSession);
          }
        }
      }
    } catch (_) {
      if (_host == owner) {
        core.closeDocumentHost(hostHandle: owner);
        _host = null;
        _source = null;
        _windowSession.clearSession(preserveVaultTitle: true);
      }
      rethrow;
    }
  }

  Future<void> _reportSaveConflict(bool Function() isCurrent) async {
    if (!isCurrent()) return;
    final confirm = confirmConflictExit;
    if (confirm == null) {
      throw StateError('The document window must handle save conflicts');
    }
    if (!await confirm(isCurrent) || !isCurrent()) return;
    final exit = requestApplicationExit;
    if (exit == null) {
      // TODO: Supply application termination when composing a new document host.
      throw UnimplementedError('Application exit is not configured for this host');
    }
    // A conflict exit must not run the normal close path that finishes saves.
    lock();
    await exit();
  }

  void _revokeOpening() {
    final owner = _openingHost;
    _openingHost = null;
    if (owner != null) core.closeDocumentHost(hostHandle: owner);
  }

  @override
  void cancelCreation() {
    final attempt = _creationAttempt;
    _creationAttempt = null;
    if (attempt != null) unawaited(attempt.close());
    final owner = _creationHost;
    _creationHost = null;
    if (owner != null) core.closeDocumentHost(hostHandle: owner);
  }

  void _revokeClipboard() {
    final transport = clipboard;
    if (transport != null) {
      unawaited(transport.clearOwned().catchError((Object _) {}));
    }
  }

  void _retireHost({bool preserveVaultTitle = false, bool clearSelection = false}) {
    final host = _host;
    _host = null;
    _source = null;
    try {
      _revokeOpening();
      cancelCreation();
      if (host != null) core.closeDocumentHost(hostHandle: host);
    } finally {
      _windowSession.clearSession(
        revokePending: true,
        preserveVaultTitle: preserveVaultTitle,
        selection: clearSelection ? (id: null, filename: null) : null,
        revokeCapabilities: _revokeClipboard,
      );
    }
  }

  @override
  void lock() {
    _retireHost(preserveVaultTitle: true);
    busy = false;
    error = null;
    canReselect = false;
    notifyListeners();
  }

  Future<void> close({bool finishSubmittedChanges = false}) async {
    final generation = _generation;
    if (finishSubmittedChanges &&
        (!await _run((_) async {}, beforeReplacing: true) ||
            generation != _generation)) {
      return;
    }
    final old = _document;
    _document = null;
    _activeRecentId = null;
    _retireHost(clearSelection: true);
    busy = false;
    error = null;
    canReselect = false;
    notifyListeners();
    if (old != null) await releaseRetiredVaultSelection(() => files.release(old.id));
  }

  @override
  void dispose() {
    _disposed = true;
    _retireHost(clearSelection: true);
    final selection = _document;
    if (selection != null) {
      unawaited(releaseRetiredVaultSelection(() => files.release(selection.id)));
    }
    if (_ownsWindowSession) _windowSession.dispose();
    super.dispose();
  }
}

/// Binds both presentation stores to the same authorized document root.
class _DocumentWorkspaceMetadata implements EntryMetadataStore, VaultNavigationStore {
  _DocumentWorkspaceMetadata(this.access, this.isCurrent);

  final DocumentEntryMetadataAccess access;
  final bool Function() isCurrent;
  Future<DocumentEntryMetadataStore>? _pendingStore;

  Future<DocumentEntryMetadataStore> _open(BridgeUnlockState session) async {
    final page = await readGroupPage(session, 0);
    if (!isCurrent()) throw PlatformException(code: 'metadata_stale');
    final root = page.groups.firstWhere(
      (group) => group.depth == 0 && group.parent == null,
    );
    return access.open(root.id, isCurrent);
  }

  Future<DocumentEntryMetadataStore> _store(BridgeUnlockState session) async {
    final pending = _pendingStore ??= _open(session);
    try {
      final store = await pending;
      if (!isCurrent()) throw PlatformException(code: 'metadata_stale');
      return store;
    } catch (_) {
      if (identical(_pendingStore, pending)) _pendingStore = null;
      rethrow;
    }
  }

  @override
  Future<Object?> read(BridgeUnlockState session) async =>
      (await _store(session)).read(session);

  @override
  Future<Object?> write(BridgeUnlockState session, EntryMetadata value) async =>
      (await _store(session)).write(session, value);

  @override
  Future<VaultNavigationLocation?> readLocation(BridgeUnlockState session) async =>
      (await _store(session)).readNavigation();

  @override
  Future<void> writeLocation(
    BridgeUnlockState session,
    VaultNavigationLocation location,
  ) async => (await _store(session)).writeNavigation(location);
}
