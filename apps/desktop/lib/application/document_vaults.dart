import 'accepted_mutation_save.dart';
import '../bridge/session_write_state.dart';
import 'backup_browser_flow.dart' show backupRestoreNeedsReopen;
import '../bridge/vault_unlock.dart' show vaultAuthenticationFailure;
import 'package:flutter/services.dart';
import '../bridge/vault_creation.dart';
import '../bridge/recovery_state.dart';
import '../bridge/recovery_cleanup.dart';
import '../bridge/document_restore.dart';
import '../platform/safe_write_access.dart';
import '../platform/backup_read_access.dart';
import '../platform/vault_creation_access.dart';
import '../preferences_dialog.dart';
import '../platform/content_actions.dart';
import '../platform/attachment_export_access.dart';
import 'vault_workspace_access.dart';
import 'vault_open_flow.dart';
import 'window_session.dart';
import '../bridge/editing_state.dart';
import '../bridge/editing_authorization.dart';

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../platform/contracts.dart';
import '../src/rust/api.dart' as core;

import '../platform/document_files.dart';

enum VaultCreationOutcome { opened, retry, checkDestination }

/// Shared entry workflow. No OS branching and no provider overwrite operation.
abstract interface class VaultEntryUseCase implements Listenable {
  bool get restoring;
  List<RecentLocation> get recent;
  String? get recentError;
  Future<void> loadRecent({bool restoreOnStartup = false});
  Future<bool> openRecent(String id);
  Future<void> forgetRecent(String id);
  Future<void> clearRecent();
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
    this.entryMetadataDirectory,
    this.websiteLauncher,
    this.attachmentExportAccess,
    this.creationAccess,
    this.preferences,
    this.restoreRecentOnStartup,
    this.recoverySaveAccess,
    this.editingSaveAccess,
    this.backupReadAccess,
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
    required Future<bool> Function() restoreRecentOnStartup,
    SensitiveClipboard? clipboard,
  }) {
    core.BridgeSafeSavePolicy readPolicy() {
      final current = preferences();
      return core.BridgeSafeSavePolicy(
        automaticEnabled: current.backupEnabled,
        retentionLimit: current.backupLimit,
      );
    }

    DocumentSafeWriteAccess Function(int)? bind(DocumentSaveAccessFactory? factory) =>
        factory == null ? null : (writer) => factory(writer, readPolicy);

    return DocumentVaults(
      files,
      runtime,
      windowSession: windowSession,
      clipboard: clipboard ?? services.clipboard,
      entryMetadataDirectory: services.entryMetadataDirectory,
      websiteLauncher: services.websiteLauncher,
      attachmentExportAccess: services.attachmentExportAccess,
      creationAccess: services.vaultCreationAccess,
      recoverySaveAccess: bind(services.documentRecoverySaveAccess),
      editingSaveAccess: bind(services.documentEditingSaveAccess),
      backupReadAccess: services.documentBackupReadAccess,
      preferences: preferences,
      restoreRecentOnStartup: restoreRecentOnStartup,
    );
  }

  final AppPreferences Function()? preferences;
  final BackupReadAccess Function(int source)? backupReadAccess;
  final DocumentSafeWriteAccess Function(int writer)? recoverySaveAccess;
  final DocumentSafeWriteAccess Function(int writer)? editingSaveAccess;
  final Future<bool> Function()? restoreRecentOnStartup;
  final SensitiveClipboard? clipboard;
  final Future<String> Function()? entryMetadataDirectory;
  final EntryWebsiteLauncher? websiteLauncher;
  final AttachmentExportAccess? attachmentExportAccess;
  final VaultCreationAccess? creationAccess;
  final DocumentFiles files;
  final CoreRuntime runtime;
  Future<void>? _initializing;
  BigInt? _host, _source;
  BigInt? _creationHost, _openingHost;
  StagedDocument? _creationStage;
  final WindowSessionController _windowSession;
  final bool _ownsWindowSession;
  SelectedDocument? _document;
  String? _activeRecentId;
  int get _generation => _windowSession.value.operation;
  late final vaultOpenFlow = VaultOpenFlow<SelectedDocument>(
    choose: files.choose,
    reopen: (id) => _readExistingSelection(() => files.reopen(id)),
    reload: (id) => _readExistingSelection(() => files.refresh(id)),
    readRecent: files.recent,
  );
  Future<SelectedDocument> _readExistingSelection(
    Future<SelectedDocument> Function() read,
  ) async {
    try {
      return await read();
    } on PlatformFailure catch (error) {
      if (error.code != 'file_access') rethrow;
      throw PlatformFailure(
        error.code,
        error.message,
        details: const {'canReselect': true},
      );
    }
  }

  bool get restoring => vaultOpenFlow.restoring;
  List<RecentLocation> get recent => vaultOpenFlow.records;
  String? get recentError => _recentWriteError ?? vaultOpenFlow.error;
  String? _recentWriteError;
  bool _disposed = false;

  Future<void> loadRecent({bool restoreOnStartup = false}) async {
    _recentWriteError = null;
    final generation = _generation;
    if (!restoreOnStartup) {
      await vaultOpenFlow.refresh(active: () => !_disposed, changed: notifyListeners);
      return;
    }
    await vaultOpenFlow.restore(
      readPreference: () async => await restoreRecentOnStartup?.call() ?? true,
      active: () => !_disposed,
      isCurrent: () => generation == _generation,
      changed: notifyListeners,
      canReopen: () => _document == null && !busy,
      open: (id) async { await openRecent(id); },
    );
  }

  Future<bool> openRecent(String id) => _open(id);
  Future<void> forgetRecent(String id) async {
    if (busy) return;
    final generation = _generation, selection = _document;
    final removingCurrent = _activeRecentId == id;
    try {
      await vaultOpenFlow.forget(
        remove: () async {
          await files.forget(id);
          _recentWriteError = null;
          return removingCurrent;
        },
        active: () => !_disposed,
        changed: notifyListeners,
        canClose: () => !_disposed && !busy && generation == _generation &&
            identical(selection, _document) && _activeRecentId == id,
        close: () async {
          await close(finishSubmittedChanges: true);
          return !_disposed && _generation == generation + 1 && _document == null;
        },
        open: (next) async { await openRecent(next); },
      );
    } catch (_) {
      if (!_disposed) {
        _recentWriteError = '未能移除记录，请重试';
        notifyListeners();
      }
    }
  }

  @override
  Future<void> clearRecent() async {
    await _run((generation) => vaultOpenFlow.clear(
      removeAll: files.clearRecent,
      active: () => !_disposed && generation == _generation,
      changed: notifyListeners,
      onCleared: () {
        _activeRecentId = null;
        _recentWriteError = null;
      },
    ));
  }

  bool busy = false;
  String? error;
  bool canReselect = false;
  String? get vaultTitle => _windowSession.vaultTitle;
  String? get selectedSource => _windowSession.selectedSource;
  String? get name => vaultTitle ?? _windowSession.selectedFilename;
  bool get unlocked => _windowSession.value.session != null;
  VaultWorkspaceAccess? _workspace;
  VaultWorkspaceAccess? get workspace => _workspace;

  Future<void> _initialize() => _initializing ??= runtime.initialize();
  String _message(Object e) => switch (e) {
    PlatformFailure() => e.message,
    PlatformException() => e.message ?? '无法完成操作，请重试。',
    core.BridgeReadError.authenticationFailed => vaultAuthenticationFailure(e)!.message!,
    core.BridgeReadError.notFound => '文件已无法访问，请重新选择密码库。',
    core.BridgeReadError.conflict => '读取期间密码库文件已改变，请重新打开。',
    core.BridgeReadError.invalidHandle ||
    core.BridgeReadError.locked ||
    core.BridgeReadError.staleEpoch => '解锁操作已失效，请重试',
    core.BridgeReadError.invalidDatabase => '这不是有效的密码库文件。',
    core.BridgeReadError.resourceLimit => '密码库超出当前可处理范围。',
    core.BridgeReadError.unsupportedFormat => '暂不支持此密码库格式。',
    core.BridgeDocumentStageError.storageUnavailable => '无法创建文件，请检查可用空间后重试。',
    core.BridgeDocumentStageError.resourceLimit => '暂时无法创建密码库，请关闭其他应用后重试。',
    core.BridgeDocumentStageError.invalidArgument => '请检查密码库名称和主密码。',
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
    } catch (e) {
      if (generation == _generation) {
        error = _message(e);
        canReselect = e is PlatformFailure &&
            e.code == 'file_access' &&
            e.details is Map &&
            (e.details as Map)['canReselect'] == true;
      }
      return false;
    } finally {
      if (generation == _generation) {
        busy = false;
        notifyListeners();
      }
    }
  }

  Future<bool> _finishSubmittedChanges(int generation) async {
    final access = _workspace;
    if (access is! RustVaultWorkspaceAccess) return true;
    bool current() => !_disposed && generation == _generation &&
        access.active && identical(access, _workspace);
    late BigInt revision;
    return finishSubmittedVaultChanges(
      isCurrent: current,
      hasSubmittedChanges: () async {
        final state = await readSessionWriteState(access.session, isCurrent: current);
        if (state.needsRecovery) {
          throw PlatformException(
            code: 'core_14',
            message: '上次修改仍需恢复，请锁定后重新解锁密码库。',
          );
        }
        revision = state.revision;
        return state.dirty;
      },
      save: () async {
        await access.saveDocument(revision);
        return true;
      },
    );
  }

  Future<bool> open() => _open(null);

  Future<bool> _open(String? recentId) => _run((generation) =>
    vaultOpenFlow.open(
      recentId: recentId,
      isCurrent: () => !_disposed && generation == _generation,
      adopt: (selected) => _adopt(selected, generation, recentId: recentId),
      release: (selected) async {
        if (_document?.id != selected.id) await files.release(selected.id);
      },
    ),
    beforeReplacing: true,
  );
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
      final previous = _document;
      if (_windowSession.value.session != null) _revokeClipboard();
      if (_host != null) core.closeDocumentHost(hostHandle: _host!);
      _host = candidate;
      _openingHost = null;
      candidate = null;
      _source = source;
      _windowSession.clearSession();
      _workspace = null;
      _document = selected;
      _windowSession.selectSource(selected.id, filename: selected.name);
      if (recentId != null || previous?.id != selected.id) {
        _activeRecentId = recentId;
      }
      if (previous != null && previous.id != selected.id) {
        await releaseRetiredVaultSelection(() => files.release(previous.id));
      }
      if (!remember || generation != _generation) return;
      try {
        final id = await files.remember(selected.id);
        if (_disposed || generation != _generation) return;
        _activeRecentId = id;
        _recentWriteError = null;
        await vaultOpenFlow.refresh(
          active: () => !_disposed,
          changed: notifyListeners,
        );
      } catch (_) {
        if (!_disposed && generation == _generation) {
          _recentWriteError = '未能保存最近记录';
          notifyListeners();
        }
      }
    } finally {
      if (candidate != null && _openingHost == candidate) {
        _openingHost = null;
        core.closeDocumentHost(hostHandle: candidate);
      }
      if (_document?.id != selected.id) {
        await releaseRetiredVaultSelection(() => files.release(selected.id));
      }
    }
  }

  Future<VaultCreationOutcome> create(String title, String password) async {
    var outcome = VaultCreationOutcome.retry;
    await _run((generation) async {
      final access = creationAccess;
      if (access != null) {
        try {
          if (await _createWithDestination(access, title, password, generation)) {
            outcome = VaultCreationOutcome.opened;
          }
        } on PlatformFailure catch (failure) {
          if (failure.code == 'created_not_opened') {
            outcome = VaultCreationOutcome.checkDestination;
          }
          rethrow;
        } on PlatformException catch (failure) {
          if (failure.code == 'core_15') {
            outcome = VaultCreationOutcome.checkDestination;
            throw const PlatformFailure(
              'creation_unconfirmed',
              '无法确认密码库是否已创建，请先检查保存位置。',
            );
          }
          rethrow;
        }
        return;
      }
      final staging = await files.stage();
      if (generation != _generation) {
        await files.release(staging.id);
        return;
      }
      _creationStage = staging;
      BigInt? owner;
      try {
        owner = core.createDocumentHost();
        _creationHost = owner;
        await core.stageNewDocument(
          hostHandle: owner,
          directory: staging.directory,
          title: title.trim(),
          password: password,
        );
        if (generation != _generation) return;
        final published = await files.publish(staging, title.trim());
        if (published == null) return;
        if (generation != _generation) {
          if (published.id != staging.id && published.id != _document?.id) {
            await files.release(published.id);
          }
          return;
        }
        outcome = VaultCreationOutcome.checkDestination;
        try {
          await _adopt(published, generation);
        } catch (_) {
          throw const PlatformFailure(
            'created_not_opened',
            '密码库已创建，请从保存位置重新打开。',
          );
        }
        if (generation != _generation) return;
        outcome = VaultCreationOutcome.opened;
        await _unlock(password, generation);
      } finally {
        if (owner != null && _creationHost == owner) {
          _creationHost = null;
          core.closeDocumentHost(hostHandle: owner);
        }
        if (identical(_creationStage, staging)) {
          _creationStage = null;
          if (_document?.id != staging.id) await files.release(staging.id);
        }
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
    final owner = core.createDocumentHost();
    _creationHost = owner;
    VaultCreationRequest? request;
    bool current() => generation == _generation && !_disposed;
    try {
      request = await prepareVaultCreation(
        access: access,
        destinationHost: owner.toInt(),
        selection: null,
        title: title.trim(),
        password: password,
        isCurrent: current,
      );
      if (request == null || !current()) return false;
      try {
        final location = await request.createAndOpen(canOpen: current);
        if (location == null || !current()) return false;
        final selected = await vaultOpenFlow.reload(location['selection'] as String);
        await _adopt(selected, generation);
      } catch (_) {
        if (!request.created) rethrow;
        throw const PlatformFailure(
          'created_not_opened',
          '密码库已创建，请从保存位置重新打开。',
        );
      }
      if (!current()) return false;
      try {
        await _unlock(password, generation);
      } catch (failure) {
        if (current()) error = _message(failure);
      }
      return current();
    } finally {
      await request?.close();
      if (_creationHost == owner) {
        _creationHost = null;
        core.closeDocumentHost(hostHandle: owner);
      }
    }
  }

  Future<bool> unlock(String password) =>
      _run((generation) async {
        final document = _document;
        if (document == null) return;
        final recentId = _activeRecentId;
        final refreshed = await vaultOpenFlow.reload(document.id);
        await _adopt(refreshed, generation, remember: false, recentId: recentId);
        if (generation == _generation) await _unlock(password, generation);
      });
  Future<void> _unlock(String password, int generation) async {
    if (_document == null) return;
    final owner = _host ??= core.createDocumentHost();
    RestoredDocument? restored;
    try {
      if (_source == null) {
        final source = await core.openDocumentSource(
          hostHandle: owner,
          encryptedPath: _document!.encryptedPath,
        );
        if (generation != _generation || _host != owner) return;
        _source = source;
      }
      if (files case final DocumentRecoveryAccess recovery) {
        final source = _source!;
        final selection = _document!.id;
        bool current() => !_disposed && generation == _generation &&
            _host == owner && _source == source;
        final registration = await recovery.openRecoveryRead(selection, owner, source);
        var disposition = 0;
        if (registration != null) {
          try {
            disposition = await queryRecoveryDisposition(
              host: owner,
              source: source,
              registration: BigInt.from(registration),
              isCurrent: current,
            );
          } finally {
            await recovery.closeRecoveryRead(owner, registration);
          }
        }
        if (!current()) return;
        if (disposition == 2) {
          final cleanup = await recovery.openRestoreScope(selection, owner, source);
          try {
            await cleanupSavedRecoveryWithScope(
              host: owner,
              source: source,
              registration: BigInt.from(cleanup),
              isCurrent: current,
            );
          } finally {
            await recovery.closeRestoreScope(owner, cleanup);
          }
        } else if (disposition == 1 &&
            recovery is DocumentRestoreAccess &&
            recoverySaveAccess != null) {
          restored = await restoreDocumentAndSave(
            host: owner,
            source: source,
            selection: selection,
            password: password,
            access: recovery,
            saveAccess: recoverySaveAccess!,
            isCurrent: current,
          );
        } else if (disposition != 0) {
          throw PlatformException(
            code: 'recovery_required',
            message: '此密码库有待处理的恢复记录。请保留原文件和恢复记录，当前无法继续解锁。',
          );
        }
        if (!current()) return;
      }
      final source = _source!;
      final selection = _document!.id;
      bool openingCurrent() => !_disposed &&
          generation == _generation && _host == owner && _source == source;
      final editingAccess = switch (files) {
        DocumentEditingAccess access => access,
        _ => null,
      };
      final saveAccess = editingSaveAccess;
      final core.BridgeVaultUnlock result;
      try {
        result = restored?.unlock ?? await core.unlockDocumentSource(
          hostHandle: owner,
          sourceHandle: source,
          password: password,
          requestEditable: editingAccess != null && saveAccess != null,
        );
      } on core.BridgeReadError catch (error) {
        throw vaultAuthenticationFailure(error) ?? error;
      }
      if (!openingCurrent()) return;
      final maximum = BigInt.from(0x7fffffffffffffff);
      if (result.host != owner ||
          result.source != source ||
          [result.sessionHandle, result.epoch].any((value) => value <= BigInt.zero || value > maximum)) {
        throw PlatformException(code: 'core_4', message: '解锁操作已失效，请重新打开密码库。');
      }
      final session = BridgeUnlockState(
        host: result.host.toInt(),
        handle: result.sessionHandle.toInt(),
        epoch: result.epoch.toInt(),
        editable: result.editable,
        selection: selection,
      );
      final authorization = restored == null && editingAccess != null &&
              saveAccess != null && result.editable
          ? await authorizeDocumentEditing(
              access: editingAccess,
              session: session,
              source: source.toInt(),
              isCurrent: openingCurrent,
            )
          : null;
      final writer = restored?.writer ?? authorization?.writer.toInt();
      if (!openingCurrent()) return;
      bool sessionCurrent() => openingCurrent() && identical(_windowSession.value.session, session);
      final published = await _windowSession.confirmAndPublish(
        session,
        operation: generation,
        isCurrent: openingCurrent,
      );
      if (!published || !sessionCurrent()) return;
      _windowSession.vaultTitle = result.vaultName;
      _workspace = RustVaultWorkspaceAccess(
        session,
        sessionCurrent,
        documentWriteAccess: writer == null || saveAccess == null
            ? null
            : () => saveAccess(writer),
        backupReadAccess: backupReadAccess?.call(source.toInt()),
        onVaultRenamed: (name) {
          if (!sessionCurrent()) return;
          _windowSession.vaultTitle = name;
          notifyListeners();
        },
        onBackupRestored: ({required uncertain}) async {
          if (!sessionCurrent()) return false;
          lock();
          final retiredGeneration = _generation;
          if (!uncertain) {
            final reloaded = await _run((generation) async {
              final recentId = _activeRecentId;
              final refreshed = await vaultOpenFlow.reload(selection);
              await _adopt(refreshed, generation, remember: false, recentId: recentId);
            });
            if (reloaded) return true;
          }
          if (_disposed || retiredGeneration != _generation) return false;
          final closing = close();
          final closedGeneration = _generation;
          try {
            await closing;
          } catch (_) {
            // The selection is already gone even if its grant was revoked.
          }
          if (!_disposed && closedGeneration == _generation) {
            error = backupRestoreNeedsReopen;
            notifyListeners();
          }
          return false;
        },
        clipboard: clipboard,
        entryMetadataDirectory: entryMetadataDirectory,
        websiteLauncher: websiteLauncher,
        attachmentExportAccess: attachmentExportAccess,
        clipboardSeconds: () => preferences?.call().clipboardSeconds ?? 30,
      );
    } catch (_) {
      core.closeDocumentHost(hostHandle: owner);
      if (_host == owner) {
        _host = null;
        _source = null;
        _windowSession.clearSession(preserveVaultTitle: true);
        _workspace = null;
      }
      rethrow;
    }
  }

  void _revokeOpening() {
    final owner = _openingHost;
    _openingHost = null;
    if (owner != null) core.closeDocumentHost(hostHandle: owner);
  }

  void _revokeCreation() {
    final owner = _creationHost;
    _creationHost = null;
    if (owner != null) core.closeDocumentHost(hostHandle: owner);
    final staging = _creationStage;
    _creationStage = null;
    if (staging != null && _document?.id != staging.id) {
      unawaited(files.release(staging.id).catchError((Object _) {}));
    }
  }

  void _revokeClipboard() {
    final transport = clipboard;
    if (transport != null) {
      unawaited(transport.clearOwned().catchError((Object _) {}));
    }
  }

  @override
  void lock() {
    _windowSession.clearSession(revokePending: true, preserveVaultTitle: true);
    _revokeOpening();
    _revokeCreation();
    _revokeClipboard();
    if (_host != null) core.closeDocumentHost(hostHandle: _host!);
    _host = null;
    _source = null;
    _workspace = null;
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
    _windowSession.clearSession(revokePending: true);
    _revokeOpening();
    _revokeCreation();
    _revokeClipboard();
    if (_host != null) core.closeDocumentHost(hostHandle: _host!);
    _host = null;
    _source = null;
    _workspace = null;
    final old = _document;
    _document = null;
    _windowSession.selectSource(null);
    _activeRecentId = null;
    busy = false;
    error = null;
    canReselect = false;
    notifyListeners();
    if (old != null) await releaseRetiredVaultSelection(() => files.release(old.id));
  }

  @override
  void dispose() {
    _disposed = true;
    _windowSession.clearSession(revokePending: true);
    _revokeOpening();
    _revokeCreation();
    _revokeClipboard();
    if (_host != null) core.closeDocumentHost(hostHandle: _host!);
    final selection = _document;
    if (selection != null) {
      unawaited(releaseRetiredVaultSelection(() => files.release(selection.id)));
    }
    _windowSession.selectSource(null);
    if (_ownsWindowSession) _windowSession.dispose();
    super.dispose();
  }
}
