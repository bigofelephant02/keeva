import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'package:flutter/services.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';

import '../application/recent_file_history.dart';
import '../bridge/editing_state.dart';
import '../bridge/backup_browser.dart';
import '../src/rust/api.dart' show BridgeEditingAuthorization, BridgeRecoveryUnlock, BridgeSafeSavePolicy;
import 'attachment_staging_access.dart';
import 'backup_read_access.dart';
import 'contracts.dart';
import 'core_runtime.dart';
import 'document_files.dart';
import 'preference_storage.dart';
import 'safe_write_access.dart';

class LinuxDocumentRuntime implements CoreRuntime {
  @override
  Future<void> initialize() {
    final library = File(Platform.resolvedExecutable).parent.uri
        .resolve('lib/libvault_native.so')
        .toFilePath();
    return initializeRustRuntime(ExternalLibrary.open(library));
  }
}

class LinuxWorkspacePaneWidths implements WorkspacePaneWidthStorage {
  const LinuxWorkspacePaneWidths();

  static const _storage = JsonPreferenceStorage(
    MethodChannel('dev.keeplune/linux-documents'),
    readMethod: 'readPaneWidths',
    writeMethod: 'writePaneWidths',
  );

  @override
  Future<WorkspacePaneWidths?> readPaneWidths() async {
    final values = await _storage.read();
    final sidebar = values['sidebar'], entries = values['entries'];
    if (sidebar is! num || entries is! num ||
        !sidebar.isFinite || !entries.isFinite) return null;
    return (sidebar: sidebar.toDouble(), entries: entries.toDouble());
  }

  @override
  Future<void> writePaneWidths(WorkspacePaneWidths widths) async {
    await _storage.write({'sidebar': widths.sidebar, 'entries': widths.entries});
  }
}

class LinuxDocumentFiles implements DocumentFiles, DocumentRestoreAccess, DocumentEditingAccess {
  const LinuxDocumentFiles();

  static const _channel = MethodChannel('dev.keeplune/linux-documents');
  static final _history = RecentFileHistory(
    () => _channel.invokeMethod<String>('readRecent'),
    (value) => _channel.invokeMethod<void>('writeRecent', value),
  );

  String _name(String path) => File(path).uri.pathSegments.last;

  String _recentId(String path) => sha256.convert(utf8.encode(path)).toString();

  Future<String?> _recentPath(String id) async {
    for (final path in await _history.locations()) {
      if (_recentId(path) == id) return path;
    }
    return null;
  }


  @override
  Future<SelectedDocument?> choose() async {
    try {
      final path = await _channel.invokeMethod<String>('choose');
      return path == null ? null : await refresh(path);
    } on PlatformException {
      throw const PlatformFailure('file_access', '无法打开文件选择器，请重试。');
    }
  }

  @override
  Future<SelectedDocument> refresh(String selectionId) async {
    if (await FileSystemEntity.type(selectionId) != FileSystemEntityType.file) {
      throw const PlatformFailure('file_access', '文件已无法访问，请重新选择密码库。');
    }
    final file = File(selectionId);
    return SelectedDocument(selectionId, _name(file.path), file.path);
  }

  @override
  Future<List<RecentLocation>> recent() async => [
    for (final path in await _history.locations())
      RecentLocation(id: _recentId(path), name: _name(path)),
  ];

  @override
  Future<String> remember(String selectionId) async {
    await _history.remember(selectionId);
    return _recentId(selectionId);
  }

  @override
  Future<void> release(String id) async {}

  @override
  Future<void> forget(String id) async {
    final path = await _recentPath(id);
    if (path != null) await _history.forget(path);
  }

  @override
  Future<void> clearRecent() => _history.clear();

  @override
  Future<SelectedDocument> reopen(String id) async {
    final path = await _recentPath(id);
    if (path == null) {
      throw const PlatformFailure('file_access', '最近记录已失效，请重新选择密码库。');
    }
    return refresh(path);
  }

  @override
  Future<int?> openRecoveryRead(String selection, BigInt host, BigInt source) =>
      _channel.invokeMethod<int>('prepareDocumentRecoveryReadScope', {
        'selection': selection,
        'host': host.toInt(),
        'source': source.toInt(),
      });

  @override
  Future<void> closeRecoveryRead(BigInt host, int registration) async {
    try {
      await _channel.invokeMethod<bool>('closeDocumentRecoveryReadScope', {
        'host': host.toInt(),
        'registration': registration,
      });
    } on PlatformException {
      // Lock or host retirement may already have closed the registration.
    }
  }

  @override
  Future<int> openRestoreScope(String selection, BigInt host, BigInt source) async {
    final registration = await _channel.invokeMethod<int>('prepareDocumentRestoreScope', {
      'selection': selection,
      'host': host.toInt(),
      'source': source.toInt(),
    });
    if (registration == null || registration <= 0) {
      throw const PlatformFailure('file_access', '无法取得密码库恢复目录授权。');
    }
    return registration;
  }

  @override
  Future<void> closeRestoreScope(BigInt host, int registration) async {
    try {
      await _channel.invokeMethod<bool>('closeDocumentRestoreScope', {
        'host': host.toInt(),
        'registration': registration,
      });
    } on PlatformException {
      // Lock or host retirement may already have closed the registration.
    }
  }

  @override
  Future<bool> claimRecovery(BridgeRecoveryUnlock receipt) async =>
      await _channel.invokeMethod<bool>('claimDocumentRecovery', {
        'host': receipt.host.toInt(),
        'source': receipt.source.toInt(),
        'registration': receipt.registration.toInt(),
        'writer': receipt.writer.toInt(),
        'authority': receipt.authority.toInt(),
        'handle': receipt.sessionHandle.toInt(),
        'epoch': receipt.epoch.toInt(),
      }) == true;

  @override
  Future<bool> claimEditing(BridgeEditingAuthorization receipt) async =>
      await _channel.invokeMethod<bool>('claimDocumentEditing', {
        'host': receipt.host.toInt(),
        'source': receipt.source.toInt(),
        'registration': receipt.registration.toInt(),
        'writer': receipt.writer.toInt(),
        'authority': receipt.authority.toInt(),
        'handle': receipt.sessionHandle.toInt(),
        'epoch': receipt.epoch.toInt(),
      }) == true;

  @override
  Future<StagedDocument> stage() async => _unavailable();

  @override
  Future<SelectedDocument?> publish(StagedDocument stage, String name) async =>
      _unavailable();

  Never _unavailable() =>
      throw const PlatformFailure('unsupported', '此版本仅支持打开现有密码库。');
}


class LinuxDocumentBackupReadAccess implements BackupReadAccess {
  const LinuxDocumentBackupReadAccess(
    this.source, {
    this.channel = LinuxDocumentFiles._channel,
  });

  final int source;
  final MethodChannel channel;

  @override
  Future<BackupReadScope?> open({
    required String? selection,
    required BridgeUnlockState? session,
  }) async {
    if (session == null || selection == null || session.selection != selection) {
      return null;
    }
    final value = await channel.invokeMapMethod<String, dynamic>(
      'prepareDocumentBackupReadScope',
      {
        'selection': selection,
        'host': session.host,
        'source': source,
        'handle': session.handle,
        'epoch': session.epoch,
      },
    );
    final scope = BackupReadScope.parse(value, session);
    if (scope != null && scope.request.sourceHandle != BigInt.from(source)) {
      await close(scope);
      throw PlatformException(code: 'backup', message: '密码库已改变，请重新浏览备份');
    }
    return scope;
  }

  @override
  Future<void> close(BackupReadScope scope) async {
    await channel.invokeMethod<bool>('closeDocumentBackupReadScope', {
      'host': scope.request.hostHandle.toInt(),
      'registration': scope.request.registration.toInt(),
    });
  }
}

/// Attachment tokens belong to the registration that will submit the draft.
class LinuxDocumentAttachmentStagingAccess implements AttachmentStagingAccess {
  const LinuxDocumentAttachmentStagingAccess({
    required this.session,
    required this.writer,
    required this.registration,
    this.channel = LinuxDocumentFiles._channel,
  });

  final BridgeUnlockState session;
  final int writer, registration;
  final MethodChannel channel;

  Map<String, int> get _identity => {
    'host': session.host,
    'handle': session.handle,
    'epoch': session.epoch,
    'writer': writer,
    'registration': registration,
  };

  @override
  Future<Map<String, dynamic>?> select(BridgeUnlockState current) {
    if (session.host != current.host ||
        session.handle != current.handle ||
        session.epoch != current.epoch ||
        session.selection != current.selection) {
      return Future.value();
    }
    return channel.invokeMapMethod<String, dynamic>(
      'stageDocumentAttachment',
      _identity,
    );
  }

  @override
  Future<void> discard(String token) async {
    final discarded = await channel.invokeMethod<bool>('discardDocumentAttachment', {
      ..._identity,
      'token': token,
    });
    if (discarded != true) throw PlatformException(code: 'attachment_unavailable');
  }
}

/// Linux keeps the original path after replacement, with no bookmark refresh.
class LinuxDocumentSafeWriteAccess implements DocumentAttachmentWriteAccess {
  LinuxDocumentSafeWriteAccess(
    this.writer,
    this.readPolicy, {
    this.channel = LinuxDocumentFiles._channel,
  });

  final MethodChannel channel;
  final int writer;
  final BridgeSafeSavePolicy Function() readPolicy;
  ({int host, int handle, int epoch, String selection})? _owner;
  Future<int?>? _registration;
  Future<void>? _closing;
  Completer<void>? _released;

  // Rust registers a single port per writer, including temporary read scopes.
  static final _queued = <(MethodChannel, int, int, int, int), Future<void>>{};

  (MethodChannel, int, int, int, int) _queueKey(BridgeUnlockState session) =>
      (channel, session.host, writer, session.handle, session.epoch);

  Future<int?> _register(BridgeUnlockState session) async {
    final key = _queueKey(session);
    final previous = _queued[key];
    final released = _released = Completer<void>();
    _queued[key] = released.future;
    if (previous != null) await previous;
    if (_closing != null) return null;
    return channel.invokeMethod<int>(
      'prepareDocumentSaveScope',
      {..._arguments(session), 'selection': session.selection},
    );
  }

  ({int host, int handle, int epoch, String selection}) _identity(
    BridgeUnlockState session,
  ) => (
    host: session.host,
    handle: session.handle,
    epoch: session.epoch,
    selection: session.selection,
  );

  Map<String, dynamic> _arguments(BridgeUnlockState session) => {
    'host': session.host,
    'handle': session.handle,
    'epoch': session.epoch,
    'writer': writer,
  };

  @override
  Future<Map<String, dynamic>?> scope(BridgeUnlockState session) async {
    final owner = _identity(session);
    if (_closing != null || (_owner != null && _owner != owner)) return null;
    _owner = owner;
    final arguments = _arguments(session);
    final request = _registration ??= _register(session);
    final id = await request;
    if (_closing != null || id == null || id <= 0) return null;
    final policy = readPolicy();
    return {
      ...arguments,
      'registration': id,
      'backupEnabled': policy.automaticEnabled,
      'backupLimit': policy.retentionLimit,
    };
  }

  @override
  Future<AttachmentStagingAccess?> attachmentStaging(BridgeUnlockState session) async {
    final grant = await scope(session);
    if (grant == null || _closing != null) return null;
    return LinuxDocumentAttachmentStagingAccess(
      session: session,
      writer: writer,
      registration: grant['registration'] as int,
      channel: channel,
    );
  }

  @override
  Future<void> close(BridgeUnlockState session) {
    if (_owner != null && _owner != _identity(session)) return Future.value();
    return _closing ??= _close(session);
  }

  Future<void> _close(BridgeUnlockState session) async {
    try {
      final id = await _registration;
      if (id == null || id <= 0) return;
      await channel.invokeMethod<bool>('closeDocumentSaveScope', {
        ..._arguments(session),
        'registration': id,
      });
    } catch (_) {
      // Host retirement can release the scope before this exact close arrives.
    } finally {
      final released = _released;
      if (released != null) {
        final key = _queueKey(session);
        if (identical(_queued[key], released.future)) _queued.remove(key);
        released.complete();
      }
    }
  }

  @override
  Future<void> refresh(
    BridgeUnlockState session, {
    required int writer,
    required int revision,
    required String? name,
    required bool nameVerified,
  }) async {}
}
