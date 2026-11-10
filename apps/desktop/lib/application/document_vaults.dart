import '../bridge/editing_state.dart';
import '../bridge/group_queries.dart';
import '../bridge/local_entry_metadata.dart';
import '../bridge/recovery_state.dart' show VaultUnlockRoute;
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
import 'vault_workspace_access.dart';
import 'vault_open_flow.dart';
import 'vault_creation_form_session.dart'
    show VaultCreationSubmission, VaultCreationFormSession, prepareVaultCreationSelection, submitCreatedVault;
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
  Future<void> Function(bool Function() isCurrent) resolveConflict,
  Future<void> Function(RustVaultWorkspaceAccess) initializeWorkspace,
  Future<bool> Function(bool Function()) prepareReplacement,
);

final documentVaultFactoryProvider = Provider<DocumentVaultFactory?>((ref) {
  final services = ref.watch(platformServicesProvider);
  final files = services.vaultFiles;
  if (files is! DocumentFiles) return null;
  final preferences = ref.read(appPreferencesProvider.notifier);
  return (window, resolveConflict, initializeWorkspace, prepareReplacement) => DocumentVaults.forWindow(
    files: files,
    services: services,
    windowSession: window,
    resolveConflict: resolveConflict,
    initializeWorkspace: initializeWorkspace,
    prepareReplacement: prepareReplacement,
    clipboardSeconds: preferences.readClipboardLifetime,
    readSavePolicy: preferences.readSavePolicy,
  );
});

/// Shared entry workflow. No OS branching and no provider overwrite operation.
abstract interface class VaultEntryUseCase implements Listenable {
  VaultOpening get vaultOpenFlow;
  bool get busy;
  String? get error;
  bool get canReselect;
  Future<VaultCreationSubmission?> create(
    String title,
    String password, {
    bool Function()? formIsCurrent,
  });
  void cancelCreation();
  Future<bool> unlock(String password);
  PlatformException? retire();
  void dispose();
}

typedef VaultEntryBinding = ({
  VaultOpening opening,
  bool Function() busy,
  ({String? message, bool canReselect})? Function() feedback,
  Future<void> Function(String) unlock,
  Future<VaultCreationFormSession?> Function() prepareCreation,
  VaultSessionRetirement retirement,
  void Function(VoidCallback)? listen,
  void Function(VoidCallback)? dispose,
});

VaultEntryBinding bindDocumentVaultEntry(VaultEntryUseCase entry) => (
  opening: entry.vaultOpenFlow,
  busy: () => entry.busy,
  feedback: () => (message: entry.error, canReselect: entry.canReselect),
  unlock: (secret) async { await entry.unlock(secret); },
  prepareCreation: () async => _bindDocumentVaultCreation(entry),
  retirement: (retire: entry.retire, confirmHost: null),
  listen: entry.addListener,
  dispose: (listener) {
    entry.removeListener(listener);
    entry.dispose();
  },
);

VaultCreationFormSession _bindDocumentVaultCreation(VaultEntryUseCase entry) => (
  submit: (title, password, formCurrent) =>
      entry.create(title, password, formIsCurrent: formCurrent),
  close: () async => entry.cancelCreation(),
);

class DocumentVaults extends ChangeNotifier implements VaultEntryUseCase {
  DocumentVaults(
    this.files, {
    this.content = const VaultWorkspaceContent(),
    this.documentEntryMetadata,
    this.creationAccess,
    this.recoverySaveAccess,
    this.editingSaveAccess,
    required this.resolveConflict,
    this.initializeWorkspace,
    required this.prepareReplacement,
    required WindowSessionController windowSession,
  }) : _windowSession = windowSession;
  /// Binds one window's vault workflow to the platform's file capabilities.
  factory DocumentVaults.forWindow({
    required DocumentFiles files,
    required PlatformServices services,
    required WindowSessionController windowSession,
    required FutureOr<int> Function() clipboardSeconds,
    required ReadSavePolicy readSavePolicy,
    required Future<void> Function(bool Function() isCurrent) resolveConflict,
    required Future<void> Function(RustVaultWorkspaceAccess) initializeWorkspace,
    required Future<bool> Function(bool Function()) prepareReplacement,
  }) {
    SafeWriteAccess Function(int)? bind(DocumentSaveAccessFactory? factory) =>
        factory == null ? null : (writer) => factory(writer, readSavePolicy);

    return DocumentVaults(
      files,
      windowSession: windowSession,
      content: VaultWorkspaceContent.fromServices(services, clipboardSeconds),
      documentEntryMetadata: services.documentEntryMetadata,
      creationAccess: services.vaultCreationAccess,
      recoverySaveAccess: bind(services.documentRecoverySaveAccess),
      editingSaveAccess: bind(services.documentEditingSaveAccess),
      resolveConflict: resolveConflict,
      initializeWorkspace: initializeWorkspace,
      prepareReplacement: prepareReplacement,
    );
  }

  final SafeWriteAccess Function(int writer)? recoverySaveAccess;
  final SafeWriteAccess Function(int writer)? editingSaveAccess;
  final Future<void> Function(bool Function() isCurrent) resolveConflict;
  final Future<void> Function(RustVaultWorkspaceAccess)? initializeWorkspace;
  final Future<bool> Function(bool Function()) prepareReplacement;
  final VaultWorkspaceContent content;
  final DocumentEntryMetadataAccess? documentEntryMetadata;
  final VaultCreationAccess? creationAccess;
  final DocumentFiles files;
  ({BigInt host, BigInt source, String selection})? _adoptedSource;
  BigInt? _creationHost, _openingHost;
  final _pendingHostClosures = <BigInt>{};
  VaultCreationAttempt? _creationAttempt;
  final WindowSessionController _windowSession;
  int get _generation => _windowSession.value.operation;
  late final VaultOpenFlow<SelectedDocument> vaultOpenFlow = VaultOpenFlow<SelectedDocument>(
    files: files,
    resolveCreated: (created) => files.refresh(created.selection),
    prepareReplacement: prepareReplacement,
    adopt: _adopt,
    publishSelection: _windowSession.publishSelection,
    windowOperation: () => _generation,
    advanceSelection: _windowSession.advanceKeepingWorkspace,
    canOpen: () => !_disposed && !busy,
    onOpeningChanged: () {
      if (vaultOpenFlow.opening) _clearOperationFeedback();
      notifyListeners();
    },
    onSelectionStarted: cancelCreation,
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

  bool _operationBusy = false;
  @override
  bool get busy => _operationBusy || vaultOpenFlow.opening;
  String? error;
  bool canReselect = false;
  String? get selectedSource => _windowSession.selectedSource;
  @visibleForTesting
  String? get name => _windowSession.vaultTitle ?? _windowSession.selectedFilename;
  bool get unlocked => _windowSession.workspace != null;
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
    final feedback = vaultFileFailureFeedback(failure);
    canReselect = feedback?.canReselect ?? false;
    error = feedback?.message ?? _message(failure);
  }

  Future<bool> _run(
    Future<void> Function(bool Function() isCurrent) action, {
    bool advanceSession = false,
  }) async {
    if (_disposed || busy) return false;
    final generation = advanceSession
        ? _windowSession.advanceKeepingWorkspace()
        : _generation;
    bool current() => !_disposed && generation == _generation;
    _setOperationBusy(true);
    try {
      if (!current()) return false;
      await action(current);
      return current();
    } on UnimplementedError {
      rethrow;
    } catch (e) {
      if (current()) {
        _reportOperationFailure(e);
      }
      return false;
    } finally {
      if (current()) {
        _setOperationBusy(false);
      }
    }
  }

  Future<void> _adopt(
    SelectedDocument selected,
    bool Function() isCurrent,
    CommitVaultSelection commit,
  ) async {
    BigInt? candidate;
    try {
      if (!isCurrent()) return;
      _closeOpeningHosts();
      candidate = core.createDocumentHost();
      _openingHost = candidate;
      final source = await core.openDocumentSource(
        hostHandle: candidate,
        encryptedPath: selected.encryptedPath,
      );
      if (!isCurrent()) return;
      final previousHost = _adoptedSource?.host;
      final revokeClipboard = _windowSession.value.session != null;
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
      if (!commit(revokeCapabilities: revokeCapabilities)) {
        _adoptedSource = null;
        _closeHost(candidate);
      }
      candidate = null;
    } on core.BridgeReadError catch (failure) {
      if (failure != core.BridgeReadError.notFound) rethrow;
      throw const PlatformFailure.reselectVault(
        '文件已无法访问，请重新选择密码库。',
      );
    } finally {
      if (candidate != null && _openingHost == candidate) {
        _revokeOpening();
      }
    }
  }

  Future<VaultCreationSubmission?> create(
    String title,
    String password, {
    bool Function()? formIsCurrent,
  }) async {
    final access = creationAccess;
    if (access == null) {
      // TODO: Implement the create-only destination contract on remaining hosts.
      throw UnimplementedError('VaultCreationAccess is not configured for this host');
    }
    VaultCreationSubmission? result;
    await _run((currentOperation) async {
      bool active() => currentOperation() && (formIsCurrent?.call() ?? true);
      final attempt = _creationAttempt;
      try {
        final current = await prepareVaultCreationSelection(
          openFlow: vaultOpenFlow,
          isCurrent: active,
          previous: attempt == null
              ? null
              : (attempt: attempt, retire: _finishCreation),
        );
        if (current == null || !current()) return;
        result = await _createWithDestination(access, title, password, current);
      } on PlatformException catch (failure) {
        if (!active()) return;
        final outcome = nextVaultCreationOutcome(_creationAttempt, failure: failure);
        if (!outcome.keepsDestination) cancelCreation();
        result = (
          outcome: outcome,
          error: vaultFileFailureFeedback(failure)?.message ?? _message(failure),
        );
        rethrow;
      } on UnimplementedError {
        rethrow;
      } catch (failure) {
        if (active()) {
          result = (
            outcome: VaultCreationOutcome.retry,
            error: vaultFileFailureFeedback(failure)?.message ?? _message(failure),
          );
        }
        rethrow;
      }
    });
    return result;
  }

  Future<VaultCreationSubmission?> _createWithDestination(
    VaultCreationAccess access,
    String title,
    String password,
    bool Function() current,
  ) async {
    final originalSelection = selectedSource;
    _retryPendingHostClosures();
    final owner = _creationHost ??= core.createDocumentHost();
    final creation = _creationAttempt ??= VaultCreationAttempt(
      access: access,
      destinationHost: owner.toInt(),
      selection: null,
      isCurrent: current,
    );
    try {
      final result = await submitCreatedVault(
        attempt: creation,
        openFlow: vaultOpenFlow,
        session: _windowSession,
        title: title,
        password: password,
        originalSelection: originalSelection,
        canOpen: current,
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
      final outcome = result?.outcome ?? VaultCreationOutcome.retry;
      if (outcome != VaultCreationOutcome.opened && identical(_creationAttempt, creation)) {
        if (!current()) {
          cancelCreation();
        } else if (result != null && !outcome.keepsDestination) {
          await _finishCreation();
        }
      }
      if (result != null && outcome != VaultCreationOutcome.opened && current()) {
        error = result.error;
      }
      return result;
    } on UnimplementedError {
      if (identical(_creationAttempt, creation)) cancelCreation();
      rethrow;
    } finally {
      if (!current() && identical(_creationAttempt, creation)) cancelCreation();
    }
  }

  Future<bool> unlock(String password) async {
    if (!_windowSession.canAuthenticateSelection) return false;
    final completed = await _run((current) async {
      if (!_windowSession.canAuthenticateSelection) return;
      await _unlock(
        password,
        current,
        refreshSource: _refreshUnlockSource,
      );
    }, advanceSession: true);
    return completed && unlocked;
  }

  Future<void> _unlock(
    String password,
    bool Function() isCurrent, {
    Future<bool> Function(String selection, bool Function() isCurrent)?
        refreshSource,
  }) async {
    final Object recovery = files;
    if (recovery is! DocumentRecoveryAccess) {
      // TODO: Implement scoped recovery reads for document hosts without this capability.
      throw UnimplementedError('Document recovery read access is not configured for this host');
    }
    final cleanup = switch (files) {
      DocumentRestoreScopeAccess access => access,
      _ => null,
    };
    void closePreparedSource(({BigInt host, BigInt source, String selection}) prepared) {
      if (_adoptedSource != prepared) return;
      _adoptedSource = null;
      _windowSession.withdrawFailedUnlockSource(
        host: prepared.host.toInt(),
        selection: prepared.selection,
        closeSource: () => _closeHost(prepared.host),
      );
    }
    final UnlockedWorkspaceFactory bindWorkspace = (receipt, sessionCurrent, writeAccess) {
      final metadataAccess = documentEntryMetadata;
      final metadata = metadataAccess == null
          ? null
          : _DocumentWorkspaceMetadata(metadataAccess, sessionCurrent);
      return RustVaultWorkspaceAccess(
        receipt.session,
        sessionCurrent,
        writeAccess: writeAccess,
        content: content,
        platformEntryMetadata: metadata == null
            ? null
            : LocalEntryMetadataRepository(metadata),
        vaultNavigationStore: metadata,
      );
    };
    final initialize = initializeWorkspace;
    await _windowSession.unlockWorkspace(
      isCurrent: isCurrent,
      refreshSource: refreshSource,
      prepareSource: (selection, current) {
        if (!current()) return null;
        final prepared = _adoptedSource;
        if (prepared == null || prepared.selection != selection) {
          throw StateError('Document unlock requires an adopted Rust source');
        }
        final owner = prepared.host, source = prepared.source;
        final directories = DocumentRecoveryDirectoryAccess(recovery, owner, source);
        return (
          isCurrent: () => _adoptedSource == prepared,
          readRecovery: directories.borrowRead,
          cleanupRecovery: cleanup == null
              ? null
              : (selection) => directories.borrowCleanup(cleanup, selection),
          closeOnFailure: () => closePreparedSource(prepared),
          bindWriter: (receipt, route) {
            final saveAccess = route == VaultUnlockRoute.resumeSubmittedSave
                ? recoverySaveAccess
                : editingSaveAccess;
            final writer = receipt.writer;
            return writer == null || saveAccess == null
                ? null
                : () => saveAccess(writer);
          },
          bindWorkspace: bindWorkspace,
          rejectUnlock: (_) async {
            if (isCurrent()) closePreparedSource(prepared);
          },
          authorizeRecovery: null,
          authenticateRecovery: (selection, current) {
            if (recovery is! DocumentRestoreAccess || recoverySaveAccess == null) {
              // TODO: Implement recovery writer grants on remaining hosts.
              throw UnimplementedError(
                'Document recovery save access is not configured for this host',
              );
            }
            final DocumentRestoreAccess access = recovery;
            return unlockRecoveredDocument(
              host: owner,
              source: source,
              selection: selection,
              password: password,
              access: access,
              isCurrent: current,
            );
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
        );
      },
      onConflict: resolveConflict,
      initialize: initialize == null ? null : (workspace, _) => initialize(workspace),
      onRecoveredSave: (resume) {
        if (resume.message case final message?) error = message;
      },
    );
  }

  Future<bool> _refreshUnlockSource(
    String selection,
    bool Function() isCurrent,
  ) => vaultOpenFlow.reloadAndAdopt(
    selection,
    read: files.refresh,
    isCurrent: isCurrent,
    remember: false,
    refreshing: true,
  );

  void _closeHost(BigInt host) {
    _pendingHostClosures.add(host);
    core.closeDocumentHost(hostHandle: host);
    _pendingHostClosures.remove(host);
  }

  void _retryPendingHostClosures() {
    (Object, StackTrace)? firstFailure;
    for (final host in _pendingHostClosures.toList()) {
      try {
        _closeHost(host);
      } catch (error, stack) {
        firstFailure ??= (error, stack);
      }
    }
    if (firstFailure case final failure?) {
      Error.throwWithStackTrace(failure.$1, failure.$2);
    }
  }

  void _revokeOpening() {
    final owner = _openingHost;
    _openingHost = null;
    if (owner != null) _closeHost(owner);
  }

  void _closeOpeningHosts() {
    try {
      _retryPendingHostClosures();
    } finally {
      _revokeOpening();
    }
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
        _reportCleanupFailure(failure, generation);
      }));
    }
    final owner = creation.host;
    if (owner != null) _closeHost(owner);
  }

  void _revokeClipboard() {
    final transport = content.clipboard;
    if (transport != null) {
      final generation = _generation;
      unawaited(transport.clearOwned().catchError(
        (Object failure) => _reportCleanupFailure(failure, generation),
        test: (error) => error is Exception,
      ));
    }
  }

  void _reportCleanupFailure(Object failure, int generation) {
    if (_disposed || generation != _generation) return;
    error ??= _message(failure);
    notifyListeners();
  }

  void _closeDocumentSources() {
    final host = _adoptedSource?.host;
    _adoptedSource = null;
    try {
      try {
        _closeOpeningHosts();
      } finally {
        cancelCreation();
      }
    } finally {
      if (host != null) _closeHost(host);
    }
  }

  @override
  PlatformException? retire() {
    _clearOperationFeedback();
    PlatformException? unconfirmed;
    try {
      _windowSession.retireSession(
        retainSelection: true,
        closeSource: _closeDocumentSources,
        onSourceRevocationFailure: (failure) {
          unconfirmed = failure;
          error = failure.message;
        },
        revokeCapabilities: _revokeClipboard,
      );
    } finally {
      _operationBusy = false;
      notifyListeners();
    }
    return unconfirmed;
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
