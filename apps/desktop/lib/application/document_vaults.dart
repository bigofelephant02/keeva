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
import '../platform/safe_write_access.dart';
import '../platform/vault_creation_access.dart';
import '../platform/content_actions.dart';
import '../platform/attachment_export_access.dart';
import 'vault_workspace_access.dart';
import 'vault_open_flow.dart';
import 'window_session.dart';

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../platform/composition.dart';
import '../platform/contracts.dart';
import '../src/rust/api.dart' as core;

import '../platform/document_files.dart';
import 'app_preferences.dart';

export '../bridge/vault_creation.dart' show VaultCreationOutcome;

typedef DocumentVaultFactory = VaultEntryUseCase Function(
  WindowSessionController window,
  Future<bool> Function(bool Function() isCurrent) confirmConflictExit,
  Future<void> Function(RustVaultWorkspaceAccess) initializeWorkspace,
  Future<bool> Function(bool Function()) prepareReplacement,
);

final documentVaultFactoryProvider = Provider<DocumentVaultFactory?>((ref) {
  final services = ref.watch(platformServicesProvider);
  final files = services.vaultFiles;
  if (files is! DocumentFiles) return null;
  final preferences = ref.read(appPreferencesProvider.notifier);
  return (window, confirmConflictExit, initializeWorkspace, prepareReplacement) => DocumentVaults.forWindow(
    files: files,
    services: services,
    windowSession: window,
    confirmConflictExit: confirmConflictExit,
    initializeWorkspace: initializeWorkspace,
    prepareReplacement: prepareReplacement,
    clipboardSeconds: preferences.readClipboardLifetime,
    readSavePolicy: preferences.readSavePolicy,
    restoreRecentOnStartup: preferences.restoreRecentOnStartup,
  );
});

/// Shared entry workflow. No OS branching and no provider overwrite operation.
abstract interface class VaultEntryUseCase implements Listenable {
  bool get restoring;
  Future<void> restoreStartup();
  bool get busy;
  String? get error;
  bool get canReselect;
  Future<bool> open();
  Future<VaultCreationOutcome> create(
    String title,
    String password, {
    bool Function()? formIsCurrent,
  });
  void cancelCreation();
  Future<bool> unlock(String password);
  void lock();
  void revokeForConflictExit();
  void dispose();
}

class DocumentVaults extends ChangeNotifier implements VaultEntryUseCase {
  DocumentVaults(
    this.files, {
    this.clipboard,
    this.documentEntryMetadata,
    this.websiteLauncher,
    this.attachmentExportAccess,
    this.creationAccess,
    this.clipboardSeconds,
    required this.restoreRecentOnStartup,
    this.recoverySaveAccess,
    this.editingSaveAccess,
    this.confirmConflictExit,
    this.requestApplicationExit,
    this.initializeWorkspace,
    this.prepareReplacement,
    WindowSessionController? windowSession,
  }) : _windowSession = windowSession ?? WindowSessionController(),
       _ownsWindowSession = windowSession == null;
  /// Binds one window's vault workflow to the platform's file capabilities.
  factory DocumentVaults.forWindow({
    required DocumentFiles files,
    required PlatformServices services,
    required WindowSessionController windowSession,
    required FutureOr<int> Function() clipboardSeconds,
    required ReadSavePolicy readSavePolicy,
    required Future<bool> Function() restoreRecentOnStartup,
    required Future<bool> Function(bool Function() isCurrent) confirmConflictExit,
    Future<void> Function(RustVaultWorkspaceAccess)? initializeWorkspace,
    Future<bool> Function(bool Function())? prepareReplacement,
  }) {
    SafeWriteAccess Function(int)? bind(DocumentSaveAccessFactory? factory) =>
        factory == null ? null : (writer) => factory(writer, readSavePolicy);

    return DocumentVaults(
      files,
      windowSession: windowSession,
      clipboard: services.clipboard,
      documentEntryMetadata: services.documentEntryMetadata,
      websiteLauncher: services.websiteLauncher,
      attachmentExportAccess: services.attachmentExportAccess,
      creationAccess: services.vaultCreationAccess,
      recoverySaveAccess: bind(services.documentRecoverySaveAccess),
      editingSaveAccess: bind(services.documentEditingSaveAccess),
      clipboardSeconds: clipboardSeconds,
      restoreRecentOnStartup: restoreRecentOnStartup,
      confirmConflictExit: confirmConflictExit,
      initializeWorkspace: initializeWorkspace,
      prepareReplacement: prepareReplacement,
      // Check that exit is available before locking the document window.
      requestApplicationExit: services.applicationExit,
    );
  }

  final FutureOr<int> Function()? clipboardSeconds;
  final SafeWriteAccess Function(int writer)? recoverySaveAccess;
  final SafeWriteAccess Function(int writer)? editingSaveAccess;
  final Future<bool> Function(bool Function() isCurrent)? confirmConflictExit;
  final Future<void> Function()? requestApplicationExit;
  final Future<void> Function(RustVaultWorkspaceAccess)? initializeWorkspace;
  final Future<bool> Function(bool Function())? prepareReplacement;
  final Future<bool> Function() restoreRecentOnStartup;
  final GuardedSensitiveClipboard? clipboard;
  final DocumentEntryMetadataAccess? documentEntryMetadata;
  final EntryWebsiteLauncher? websiteLauncher;
  final AttachmentExportAccess? attachmentExportAccess;
  final VaultCreationAccess? creationAccess;
  final DocumentFiles files;
  ({BigInt host, BigInt source, String selection})? _adoptedSource;
  BigInt? _creationHost, _openingHost;
  final _pendingHostClosures = <BigInt>{};
  VaultCreationAttempt? _creationAttempt;
  final WindowSessionController _windowSession;
  final bool _ownsWindowSession;
  int get _generation => _windowSession.value.operation;
  late final VaultOpenFlow<SelectedDocument> vaultOpenFlow = VaultOpenFlow<SelectedDocument>(
    files: files,
    prepareReplacement: prepareReplacement ?? (current) =>
        _windowSession.finishSubmittedChanges(isCurrent: current),
    adopt: _adopt,
    windowOperation: () => _generation,
    canOpen: () => !_disposed && !busy,
    onOpeningChanged: () {
      if (vaultOpenFlow.opening) _clearOperationFeedback();
      notifyListeners();
    },
    onSelectingChanged: (selecting) {
      if (selecting) cancelCreation();
    },
    onOpenFailure: _reportOperationFailure,
    currentSelection: () => selectedSource,
    retainedSelection: () => selectedSource,
    onReleaseFailure: (message) {
      if (_disposed) return;
      error = message;
      notifyListeners();
    },
    onRememberFailure: (message) {
      error = message;
      notifyListeners();
    },
  );
  bool get restoring => vaultOpenFlow.restoring;
  bool _disposed = false;

  Future<void> restoreStartup() => vaultOpenFlow.restore(
      readPreference: restoreRecentOnStartup,
      active: () => !_disposed,
      changed: notifyListeners,
      onFailure: (failure) => error = failure.message,
      canReopen: () => !busy,
    );

  bool _operationBusy = false;
  @override
  bool get busy => _operationBusy || vaultOpenFlow.opening;
  String? error;
  bool canReselect = false;
  String? get selectedSource => _windowSession.selectedSource;
  @visibleForTesting
  String? get name => _windowSession.vaultTitle ?? _windowSession.selectedFilename;
  bool get unlocked => _windowSession.value.session != null;
  @visibleForTesting
  VaultWorkspaceAccess? get workspace => _windowSession.workspace;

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
  void _setOperationBusy(bool value) {
    _operationBusy = value;
    if (value) _clearOperationFeedback();
    notifyListeners();
  }

  void _clearOperationFeedback() {
    error = null;
    canReselect = false;
  }

  void _reportOperationFailure(Object failure) {
    canReselect = failure is PlatformFailure && failure.canReselect;
    error = canReselect ? vaultReselectionMessage : _message(failure);
  }

  Future<bool> _run(
    Future<void> Function(int generation) action,
  ) async {
    if (_disposed || busy) return false;
    final generation = _generation;
    _setOperationBusy(true);
    try {
      if (generation != _generation) return false;
      await action(generation);
      return generation == _generation;
    } on UnimplementedError {
      rethrow;
    } catch (e) {
      if (generation == _generation) {
        _reportOperationFailure(e);
      }
      return false;
    } finally {
      if (generation == _generation) {
        _setOperationBusy(false);
      }
    }
  }

  Future<bool> open() => vaultOpenFlow.requestOpen();

  Future<void> _adopt(
    SelectedDocument selected,
    bool Function() isCurrent,
    void Function() committing,
    bool refreshing,
  ) async {
    BigInt? candidate;
    try {
      if (!isCurrent()) return;
      _retryPendingHostClosures();
      // A superseded open must release its Rust host before replacing the slot.
      _revokeOpening();
      candidate = core.createDocumentHost();
      _openingHost = candidate;
      final source = await core.openDocumentSource(
        hostHandle: candidate,
        encryptedPath: selected.encryptedPath,
      );
      if (!isCurrent()) return;
      final previousHost = _adoptedSource?.host;
      final revokeClipboard = unlocked;
      committing();
      final revokeCapabilities = revokeClipboard ? _revokeClipboard : null;
      try {
        if (previousHost != null) _closeHost(previousHost);
      } catch (_) {
        _adoptedSource = null;
        _windowSession.requireReopeningAfterConnectionLoss();
        _windowSession.retireSession(
          retainSelection: true,
          revokeCapabilities: revokeCapabilities,
        );
        rethrow;
      }
      _adoptedSource = (host: candidate, source: source, selection: selected.id);
      _openingHost = null;
      candidate = null;
      _windowSession.publishSelection(
        selected,
        refreshing: refreshing,
        revokeCapabilities: revokeCapabilities,
      );
    } finally {
      if (candidate != null && _openingHost == candidate) {
        _openingHost = null;
        _closeHost(candidate);
      }
    }
  }

  Future<VaultCreationOutcome> create(
    String title,
    String password, {
    bool Function()? formIsCurrent,
  }) async {
    final access = creationAccess;
    if (access == null) {
      // TODO: Implement the create-only destination contract on remaining hosts.
      throw UnimplementedError('VaultCreationAccess is not configured for this host');
    }
    var outcome = VaultCreationOutcome.retry;
    await _run((generation) async {
      bool active() =>
          !_disposed && generation == _generation && (formIsCurrent?.call() ?? true);
      final attempt = _creationAttempt;
      final resume = attempt?.isCurrent;
      final canResume = resume?.call() == true;
      try {
        if (attempt != null && !canResume) await _finishCreation();
        final current = await vaultOpenFlow.prepareSelectionChange(
          isCurrent: active,
          resume: canResume ? resume : null,
        );
        if (current == null || !current()) return;
        outcome = await _createWithDestination(access, title, password, current);
      } on PlatformException catch (failure) {
        if (!active()) return;
        outcome = nextVaultCreationOutcome(_creationAttempt, failure: failure);
        if (!outcome.keepsDestination) cancelCreation();
        rethrow;
      }
    });
    return outcome;
  }

  Future<VaultCreationOutcome> _createWithDestination(
    VaultCreationAccess access,
    String title,
    String password,
    bool Function() current,
  ) async {
    _retryPendingHostClosures();
    final owner = _creationHost ??= core.createDocumentHost();
    final creation = _creationAttempt ??= VaultCreationAttempt(
      access: access,
      destinationHost: owner.toInt(),
      selection: null,
      isCurrent: current,
    );
    try {
      final submission = await creation.submit(
        title: title,
        password: password,
        canOpen: current,
      );
      final location = submission.location;
      if (location == null) {
        final outcome = submission.outcome;
        if (identical(_creationAttempt, creation)) {
          if (!current()) {
            cancelCreation();
          } else if (!outcome.keepsDestination) {
            await _finishCreation();
          }
        }
        if (current()) error = submission.message;
        return outcome;
      }
      try {
        final adopted = await vaultOpenFlow.adoptCreated(
          location,
          resolve: (created) => files.refresh(created.selection),
          isCurrent: current,
          finishTransfer: () async {
            if (identical(_creationAttempt, creation)) await _finishCreation();
          },
          afterAdoption: (retained) async {
            try {
              await _unlock(password, retained);
            } on UnimplementedError {
              rethrow;
            } catch (failure) {
              if (retained()) error = _message(failure);
            }
          },
        );
        return adopted ? VaultCreationOutcome.opened : VaultCreationOutcome.retry;
      } finally {
        if (!current() && identical(_creationAttempt, creation)) cancelCreation();
      }
    } on UnimplementedError {
      if (identical(_creationAttempt, creation)) cancelCreation();
      rethrow;
    }
  }

  Future<bool> unlock(String password) async {
    if (selectedSource == null || _windowSession.connectionInterrupted) return false;
    final completed = await _run((generation) async {
      if (selectedSource == null || _windowSession.connectionInterrupted) return;
      await _unlock(
        password,
        () => !_disposed && generation == _generation,
        refreshSource: true,
      );
    });
    return completed && unlocked;
  }

  Future<void> _unlock(
    String password,
    bool Function() isCurrent, {
    bool refreshSource = false,
  }) async {
    final Object recovery = files;
    if (recovery is! DocumentRecoveryAccess) {
      // TODO: Implement scoped recovery reads for document hosts without this capability.
      throw UnimplementedError('Document recovery read access is not configured for this host');
    }
    ({BigInt host, BigInt source, String selection})? adopted;
    late final BigInt owner, source;
    late final DocumentRecoveryDirectoryAccess directories;
    DocumentRestoreAccess? restoreAccess;
    void closePreparedSource() {
      if (adopted == null || _adoptedSource != adopted) return;
      _adoptedSource = null;
      try {
        _closeHost(owner);
      } finally {
        _windowSession.clearFailedUnlockSource(owner.toInt());
      }
    }
    final PublishedVaultUnlock? result;
    try {
      result = await _windowSession.unlockAndPublish(
        isCurrent: isCurrent,
        prepareSource: (selection, current) async {
          if (refreshSource && !await vaultOpenFlow.reloadAndAdopt(
            selection,
            read: files.refresh,
            isCurrent: current,
            remember: false,
            refreshing: true,
          )) return null;
          if (!current()) return null;
          final prepared = _adoptedSource;
          if (prepared == null || prepared.selection != selection) {
            throw StateError('Document unlock requires an adopted Rust source');
          }
          adopted = prepared;
          owner = prepared.host;
          source = prepared.source;
          directories = DocumentRecoveryDirectoryAccess(recovery, owner, source);
          return () => _adoptedSource == prepared;
        },
        readAccess: (selection) => directories.borrowRead(selection),
        cleanupAccess: (selection) => directories.borrowCleanup(selection),
        onConflict: () => _reportSaveConflict(
          () => isCurrent() && adopted != null && _adoptedSource == adopted,
        ),
        prepareRecoveryWrite: (_, current) async {
          if (!current()) return false;
          if (recovery is! DocumentRestoreAccess || recoverySaveAccess == null) {
            // TODO: Implement recovery writer grants on remaining hosts.
            throw UnimplementedError(
              'Document recovery save access is not configured for this host',
            );
          }
          restoreAccess = recovery;
          return true;
        },
        authenticate: (selection, isCurrent) => unlockDocumentVault(
          host: owner,
          source: source,
          selection: selection,
          password: password,
          editingAccess: switch (files) {
            DocumentEditingAccess access when editingSaveAccess != null => access,
            _ => null,
          },
          isCurrent: isCurrent,
        ),
        authenticateRecovery: (selection, isCurrent) => unlockRecoveredDocument(
          host: owner,
          source: source,
          selection: selection,
          password: password,
          access: restoreAccess!,
          isCurrent: isCurrent,
        ),
        onRejected: (_) async {
          if (isCurrent()) closePreparedSource();
        },
        createWorkspace: (receipt, sessionCurrent, restoring) {
          final writer = receipt.writer;
          final metadataAccess = documentEntryMetadata;
          final metadata = metadataAccess == null
              ? null
              : _DocumentWorkspaceMetadata(metadataAccess, sessionCurrent);
          final sessionSaveAccess = restoring ? recoverySaveAccess : editingSaveAccess;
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
            clipboardSeconds: clipboardSeconds,
          );
        },
      );
      if (result == null || !result.isCurrent()) return;
      if (result.recoveredSave case final resume?) {
        if (resume.message case final message?) error = message;
        if (resume.conflict) await _reportSaveConflict(result.isCurrent);
      }
    } catch (_) {
      closePreparedSource();
      rethrow;
    }
    if (result != null && result.isCurrent()) {
      await initializeWorkspace?.call(result.workspace);
    }
  }

  Future<void> _reportSaveConflict(bool Function() isCurrent) =>
      _windowSession.resolveSaveConflict(
        isCurrent: isCurrent,
        confirmExit: (current) {
          final confirm = confirmConflictExit;
          if (confirm == null) {
            throw StateError('The document window must handle save conflicts');
          }
          return confirm(current);
        },
        exit: () async {
          final exit = requestApplicationExit;
          if (exit == null) {
            // TODO: Supply application termination when composing a new document host.
            throw UnimplementedError('Application exit is not configured for this host');
          }
          // Conflict exits skip the normal close path that finishes saves.
          revokeForConflictExit();
          await exit();
        },
      );

  void _closeHost(BigInt host) {
    _pendingHostClosures.add(host);
    core.closeDocumentHost(hostHandle: host);
    _pendingHostClosures.remove(host);
  }

  void _retryPendingHostClosures() {
    for (final host in _pendingHostClosures.toList()) {
      _closeHost(host);
    }
  }

  void _revokeOpening() {
    final owner = _openingHost;
    _openingHost = null;
    if (owner != null) _closeHost(owner);
  }

  ({VaultCreationAttempt? attempt, BigInt? host}) _takeCreation() {
    final attempt = _creationAttempt;
    final host = _creationHost;
    _creationAttempt = null;
    _creationHost = null;
    return (attempt: attempt, host: host);
  }

  Future<void> _finishCreation() async {
    final creation = _takeCreation();
    try {
      await creation.attempt?.close();
    } finally {
      final host = creation.host;
      if (host != null) _closeHost(host);
    }
  }

  @override
  void cancelCreation() {
    final creation = _takeCreation();
    final attempt = creation.attempt;
    if (attempt != null) {
      final generation = _generation;
      unawaited(attempt.close().onError<PlatformException>((failure, _) {
        if (_disposed || generation != _generation) return;
        error ??= _message(failure);
        notifyListeners();
      }));
    }
    final owner = creation.host;
    if (owner != null) _closeHost(owner);
  }

  void _revokeClipboard() {
    final transport = clipboard;
    if (transport != null) {
      final generation = _generation;
      unawaited(transport.clearOwned().catchError(
        (Object failure) {
          if (_disposed || generation != _generation) return;
          error ??= _message(failure);
          notifyListeners();
        },
        test: (error) => error is Exception,
      ));
    }
  }

  void _closeDocumentSources() {
    final host = _adoptedSource?.host;
    _adoptedSource = null;
    try {
      try {
        try {
          _retryPendingHostClosures();
        } finally {
          _revokeOpening();
        }
      } finally {
        cancelCreation();
      }
    } finally {
      if (host != null) _closeHost(host);
    }
  }

  @override
  void lock() => _lock(requireConfirmation: false);

  @override
  void revokeForConflictExit() => _lock(requireConfirmation: true);

  void _lock({required bool requireConfirmation}) {
    _clearOperationFeedback();
    try {
      PlatformException? revocationFailure;
      _windowSession.retireSession(
        retainSelection: true,
        closeSource: () {
          _windowSession.confirmLockRevocation(
            _closeDocumentSources,
            onFailure: (failure) => revocationFailure = failure,
          );
        },
        revokeCapabilities: _revokeClipboard,
      );
      if (revocationFailure case final failure?) {
        error = failure.message;
        if (requireConfirmation) throw failure;
      }
    } finally {
      _operationBusy = false;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    final selection = selectedSource;
    try {
      _windowSession.retireSession(
        retainSelection: false,
        closeSource: _closeDocumentSources,
        revokeCapabilities: _revokeClipboard,
      );
    } finally {
      if (selection != null) {
        unawaited(vaultOpenFlow.releaseUnretainedSelection(selection));
      }
      if (_ownsWindowSession) _windowSession.dispose();
      super.dispose();
    }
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
