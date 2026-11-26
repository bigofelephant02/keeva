import '../bridge/local_entry_metadata.dart';
import '../bridge/editing_authorization.dart';
import '../platform/editing_authorization_access.dart';
import '../bridge/recovery_state.dart' show VaultUnlockRoute;
import '../platform/vault_navigation_store.dart';
import '../bridge/vault_unlock.dart'
    show unlockDocumentVault, unlockRecoveredDocument;

import 'package:flutter/services.dart';

import '../platform/recovery_directory_access.dart';
import '../platform/safe_write_access.dart';
import '../bridge/safe_save.dart' show ReadSavePolicy;
import '../platform/vault_creation_access.dart';
import 'vault_workspace_access.dart';
import 'vault_open_flow.dart';
import 'vault_entry_binding.dart';
import 'vault_creation_form_session.dart'
    show VaultCreationFlow, VaultCreationSubmission, VaultCreationFormSession;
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
  return (window, resolveConflict, initializeWorkspace, prepareReplacement) =>
      DocumentVaults.forWindow(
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
  FutureOr<void> cancelCreation();
  Future<bool> unlock(String password);
  FutureOr<PlatformException?> retire({bool retainSelection = true});
  void dispose();
}

VaultEntryBinding bindDocumentVaultEntry(VaultEntryUseCase entry) => (
  opening: entry.vaultOpenFlow,
  busy: () => entry.busy,
  feedback: () => (message: entry.error, canReselect: entry.canReselect),
  unlock: (secret) async {
    await entry.unlock(secret);
  },
  unlockQuick: entry is DocumentVaults && entry.quickUnlockContext != null
      ? () async {
          await entry.unlockQuick();
        }
      : null,
  quickUnlockContext: entry is DocumentVaults ? entry.quickUnlockContext : null,
  prepareCreation: () async => _bindDocumentVaultCreation(entry),
  retireDocumentForClose: entry is DocumentVaults
      ? entry._retireForClose
      : () async {
          return await entry.retire(retainSelection: false) == null;
        },
  retirement: (
    retire: entry.retire,
    confirmHost: null,
    // TODO(Windows): Bind scoped recovery inspection after session retirement.
    readLockedRecovery: null,
  ),
  listen: entry.addListener,
  dispose: (listener) {
    entry.removeListener(listener);
    entry.dispose();
  },
);

VaultCreationFormSession _bindDocumentVaultCreation(VaultEntryUseCase entry) =>
    (
      submit: (title, password, formCurrent) =>
          entry.create(title, password, formIsCurrent: formCurrent),
      close: () async => entry.cancelCreation(),
    );

class DocumentVaults extends ChangeNotifier implements VaultEntryUseCase {
  DocumentVaults(
    this.files, {
    this.content = const VaultWorkspaceContent(),
    this.recentHistory,
    this.entryMetadataStore,
    this.vaultNavigationStore,
    this.creationAccess,
    this.recoverySaveAccess,
    this.editingSaveAccess,
    this.readSavePolicy,
    this.editingAuthorizationAccess,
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
    required Future<void> Function(RustVaultWorkspaceAccess)
    initializeWorkspace,
    required Future<bool> Function(bool Function()) prepareReplacement,
  }) {
    return DocumentVaults(
      files,
      windowSession: windowSession,
      recentHistory: services.recentHistory,
      content: VaultWorkspaceContent.fromServices(services, clipboardSeconds),
      entryMetadataStore: services.entryMetadataStore,
      vaultNavigationStore: services.vaultNavigationStore,
      creationAccess: services.vaultCreationAccess,
      recoverySaveAccess: services.documentRecoverySaveAccess,
      editingSaveAccess: services.documentEditingSaveAccess,
      readSavePolicy: readSavePolicy,
      editingAuthorizationAccess: services.editingAuthorizationAccess,
      resolveConflict: resolveConflict,
      initializeWorkspace: initializeWorkspace,
      prepareReplacement: prepareReplacement,
    );
  }

  final EditingAuthorizationAccess? editingAuthorizationAccess;
  final ReadSavePolicy? readSavePolicy;
  final SafeWriteAccess Function(int writer)? recoverySaveAccess;
  final SafeWriteAccess Function(int writer)? editingSaveAccess;
  final Future<void> Function(bool Function() isCurrent) resolveConflict;
  final Future<void> Function(RustVaultWorkspaceAccess)? initializeWorkspace;
  final Future<bool> Function(bool Function()) prepareReplacement;
  final VaultWorkspaceContent content;
  final EntryMetadataStore? entryMetadataStore;
  final VaultNavigationStore? vaultNavigationStore;
  final VaultCreationAccess? creationAccess;
  final DocumentFiles files;
  final VaultRecentHistory? recentHistory;
  late final _sourceOwner = core.BridgeDocumentSourceOwner();

  ({BigInt host, BigInt source, String selection})? get _adoptedSource {
    final source = _sourceOwner.current();
    return source == null
        ? null
        : (
            host: source.host,
            source: source.source,
            selection: source.selection,
          );
  }

  VaultCreationFlow<SelectedDocument>? _creation;
  VaultCreationFlow<SelectedDocument> _creationFlow() =>
      _creation ??= VaultCreationFlow(
        access: requireVaultCreationAccess(creationAccess),
        openFlow: vaultOpenFlow,
        session: _windowSession,
        beforeDestination: _sourceOwner.retry,
        unlock: (password, retained) async {
          try {
            return await _unlock(password, retained);
          } on UnimplementedError {
            rethrow;
          } catch (failure) {
            if (retained()) _reportOperationFailure(failure);
            return null;
          }
        },
      );
  final WindowSessionController _windowSession;
  int get _generation => _windowSession.value.operation;
  @override
  late final VaultOpenFlow<SelectedDocument> vaultOpenFlow =
      VaultOpenFlow<SelectedDocument>.forWindow(
        session: _windowSession,
        isWindowActive: () => !_disposed,
        files: files,
        history: recentHistory,
        recentSource: (selected) {
          final binding = _adoptedSource;
          if (binding == null || binding.selection != selected.selection)
            return null;
          return core.BridgeRecentSource(
            host: binding.host,
            source: binding.source,
          );
        },
        selectedFormat: (selected) async {
          final binding = _adoptedSource;
          if (binding == null || binding.selection != selected.selection)
            return null;
          try {
            return await core.vaultSourceFormat(
              hostHandle: binding.host,
              sourceHandle: binding.source,
            );
          } on core.BridgeReadError {
            return null;
          }
        },
        resolveCreated: (created) => files.refresh(created.selection),
        prepareReplacement: prepareReplacement,
        adopt: _adopt,
        canOpen: () => !_disposed && !busy,
        onOpeningChanged: () {
          if (vaultOpenFlow.opening) _clearOperationFeedback();
          notifyListeners();
        },
        onSelectionStarted: () {
          _creation = null;
        },
        releaseCreation: _releaseCreation,
        sourceOwner: _sourceOwner,
        onOpenFailure: _reportOperationFailure,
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
  String? get name =>
      _windowSession.vaultTitle ?? _windowSession.selectedFilename;
  bool get unlocked => _windowSession.workspace != null;
  @visibleForTesting
  VaultWorkspaceAccess? get workspace => _windowSession.workspace;

  String _message(Object e) => switch (e) {
    PlatformFailure() => e.message,
    PlatformException() => e.message ?? '无法完成操作，请重试。',
    core.BridgeReadError.notFound => '文件已无法访问，请重新选择密码库。',
    core.BridgeReadError.conflict => '读取期间密码库文件已改变，请重新打开。',
    core.BridgeReadError.permissionDenied => '没有权限读取所选密码库。',
    core.BridgeReadError.storageUnavailable => '暂时无法访问密码库文件，请重试。',
    core.BridgeReadError.recoveryRequired => '无法确认上次保存的状态。备份和恢复记录已保留。',
    core.BridgeReadError.commitUncertain => '已尝试恢复文件，但暂时无法确认结果。请重新打开密码库核对。',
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
      if (current() && (e is! PlatformException || e.code != 'cancelled')) {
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
    try {
      Object? presentationError;
      StackTrace? presentationTrace;
      await _sourceOwner.adopt(
        path: selected.encryptedPath,
        hasClipboard: content.clipboard != null,
        clear: _clearClipboard,
        release: _releaseRetired,
        releaseCreation: _releaseCreation,
        selection: selected.id,
        current: isCurrent,
        present: () {
          try {
            return commit();
          } catch (error, trace) {
            presentationError = error;
            presentationTrace = trace;
            return false;
          }
        },
      );
      if (presentationError != null)
        Error.throwWithStackTrace(presentationError!, presentationTrace!);
    } on core.BridgeReadError catch (failure) {
      if (failure != core.BridgeReadError.notFound) rethrow;
      throw const PlatformFailure.reselectVault('文件已无法访问，请重新选择密码库。');
    }
  }

  Future<VaultCreationSubmission?> create(
    String title,
    String password, {
    bool Function()? formIsCurrent,
  }) async {
    final flow = _creationFlow();
    VaultCreationSubmission? result;
    await _run((currentOperation) async {
      bool active() => currentOperation() && (formIsCurrent?.call() ?? true);
      try {
        result = await flow.submit(
          title,
          password,
          isCurrent: active,
          canOpen: active,
        );
        final message = result?.error;
        if (active() && message != null) error = message;
      } finally {
        if (!active() && identical(_creation, flow)) await cancelCreation();
      }
    });
    return result;
  }

  ReadQuickUnlockContext? get quickUnlockContext {
    final Object transport = files;
    if (transport is! DocumentQuickUnlockAccess) return null;
    return (selection) async {
      final adopted = _adoptedSource;
      if (adopted == null || adopted.selection != selection) {
        throw PlatformException(code: 'core_4');
      }
      final result = await transport.readQuickUnlockContext(
        selection,
        adopted.host,
        adopted.source,
      );
      if (_adoptedSource != adopted) throw PlatformException(code: 'core_4');
      return result;
    };
  }

  Future<bool> unlockQuick() => _submitUnlock(null);

  Future<bool> unlock(String password) => _submitUnlock(password);

  Future<bool> _submitUnlock(String? password) async {
    if (!_windowSession.canAuthenticateSelection) return false;
    final completed = await _run((current) async {
      if (!_windowSession.canAuthenticateSelection) return;
      await _unlock(password, current, refreshSource: _refreshUnlockSource);
    }, advanceSession: true);
    return completed && unlocked;
  }

  Future<PublishedVaultUnlock?> _unlock(
    String? password,
    bool Function() isCurrent, {
    Future<bool> Function(String selection, bool Function() isCurrent)?
    refreshSource,
  }) async {
    final recovery = files.requireRecoveryRead();
    final cleanup = files.recoveryCleanup;
    final recoveryWriter = files.recoveryWriter;
    final authorization = editingAuthorizationAccess;
    final UnlockedWorkspaceFactory bindWorkspace =
        (receipt, sessionCurrent, writeAccess) {
          return RustVaultWorkspaceAccess(
            receipt.session,
            sessionCurrent,
            writeAccess: writeAccess,
            readSavePolicy: readSavePolicy,
            editingGrant: authorization,
            authorizeWrite: authorization == null
                ? null
                : (revision, commandCurrent) => authorizeVaultEditing(
                    expectedRevision: revision,
                    access: authorization,
                    selection: receipt.session.selection,
                    session: receipt.session,
                    isCurrent: () => sessionCurrent() && commandCurrent(),
                  ),
            content: content,
            platformEntryMetadata: entryMetadataStore,
            vaultNavigationStore: vaultNavigationStore,
          );
        };
    final initialize = initializeWorkspace;
    return _windowSession.unlockWorkspace(
      usingPassword: password != null,
      document: _sourceOwner,
      isCurrent: isCurrent,
      refreshSource: refreshSource,
      prepareSource: (selection, current) async {
        if (!current()) return null;
        final prepared = _adoptedSource;
        if (prepared == null || prepared.selection != selection) {
          throw StateError('Document unlock requires an adopted Rust source');
        }
        final owner = prepared.host, source = prepared.source;
        final readQuick = quickUnlockContext;
        final directories = DocumentRecoveryDirectoryAccess(
          recovery,
          owner,
          source,
        );
        return (
          isCurrent: () => _adoptedSource == prepared,
          readRecovery: directories.borrowRead,
          cleanupRecovery: cleanup == null
              ? null
              : directories.borrowCleanup(cleanup),
          prepareQuickMetadata: readQuick == null
              ? null
              : () async {
                  await readQuick(selection);
                },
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
          rejectUnlock: null,
          authorizeRecovery: null,
          authenticateRecovery:
              password == null ||
                  recoveryWriter == null ||
                  recoverySaveAccess == null
              ? null
              : (selection, current) => unlockRecoveredDocument(
                  host: owner,
                  source: source,
                  selection: selection,
                  password: password,
                  access: recoveryWriter,
                  isCurrent: current,
                ),
          authenticate: (selection, isCurrent, {required allowWriter}) =>
              unlockDocumentVault(
                host: owner,
                source: source,
                selection: selection,
                password: password,
                editingAccess: allowWriter && editingSaveAccess != null
                    ? files.requireEditingWriter()
                    : null,
                isCurrent: isCurrent,
              ),
        );
      },
      onConflict: resolveConflict,
      initialize: initialize == null
          ? null
          : (workspace, _) => initialize(workspace),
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

  @override
  Future<void> cancelCreation() async {
    final creation = _creation;
    _creation = null;
    await creation?.close();
  }

  Future<bool> _releaseCreation(String ticket) async {
    try {
      await requireVaultCreationAccess(creationAccess).close(ticket);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _clearClipboard() async {
    try {
      await content.clipboard!.clearOwned();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _releaseRetired(String selection) async {
    try {
      return await vaultOpenFlow.releaseUnretainedSelection(selection);
    } catch (_) {
      return false;
    }
  }

  core.BridgeDocumentRetirement _beginRetirement(
    bool retainSelection, {
    Future<bool> Function(String)? release,
  }) {
    _creation = null;
    return _sourceOwner.retire(
      retain: retainSelection,
      selection: selectedSource,
      hasClipboard: content.clipboard != null,
      clear: _clearClipboard,
      release: release ?? _releaseRetired,
      releaseCreation: _releaseCreation,
    );
  }

  Future<PlatformException?> _retireWindow(bool retainSelection) async {
    final retirement = _beginRetirement(retainSelection);
    // Rust has already fenced every source and creation ticket synchronously.
    PlatformException? issue;
    try {
      _windowSession.retireSession(retainSelection: retainSelection);
      _operationBusy = false;
      if (!_disposed) notifyListeners();
    } finally {
      try {
        await retirement.confirmation();
      } on core.BridgeReadError {
        issue = PlatformException(
          code: 'vault_revocation_unconfirmed',
          message: '无法确认密码库已锁定，请重新打开密码库。',
        );
      }
    }
    return issue;
  }

  @override
  Future<PlatformException?> retire({bool retainSelection = true}) {
    _clearOperationFeedback();
    return _retireWindow(retainSelection);
  }

  Future<bool> _retireForClose() async {
    try {
      await _beginRetirement(
        false,
        release: (selection) async {
          try {
            await files.release(selection);
            return true;
          } catch (_) {
            return false;
          }
        },
      ).confirmation();
      return !_disposed;
    } on core.BridgeReadError {
      return false;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_retireWindow(false));
    super.dispose();
  }
}
