import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'package:flutter/services.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';

import 'last_opened_file.dart';
import '../bridge/editing_state.dart';
import '../src/rust/api.dart' show BridgeEditingAuthorization, BridgeRecoveryUnlock, BridgeSafeSaveRequest;
import 'attachment_staging_access.dart';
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
    if (values.isEmpty) return null;
    final sidebar = values['sidebar'], entries = values['entries'];
    if (sidebar is! num || entries is! num ||
        !sidebar.isFinite || !entries.isFinite) {
      throw PlatformException(code: 'window_preferences');
    }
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
  static final _history = LastOpenedFile(
    () async {
      final reply = await _channel.invokeMethod<Object>('readLastOpened');
      if (reply == null || reply is String) return reply as String?;
      throw const FormatException('Invalid startup locator response');
    },
    (value) async {
      final reply = await _channel.invokeMethod<Object>('writeLastOpened', value);
      if (reply != value) {
        throw const PlatformFailure('invalid', '无法确认上次打开位置是否已保存。');
      }
    },
  );

  String _name(String path) => File(path).uri.pathSegments.last;

  String _recentId(String path) => sha256.convert(utf8.encode(path)).toString();

  @override
  Future<SelectedDocument?> choose({String? currentSelection}) async {
    try {
      final path = await _channel.invokeMethod<Object>('choose');
      if (path == null) return null;
      if (path is! String || path.isEmpty) {
        throw const PlatformFailure('invalid', '无法确认所选文件，请重新选择');
      }
      return await refresh(path);
    } on MissingPluginException {
      // TODO: Register the native Linux file picker.
      throw UnimplementedError('Linux document picker is not registered');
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
  Future<String?> lastOpened() async {
    final path = await _readLastOpened();
    return path == null ? null : _recentId(path);
  }

  Future<String?> _readLastOpened() async {
    try {
      return await _history.lastOpened();
    } on MissingPluginException {
      // TODO: Register last-opened location storage on the Linux host.
      throw UnimplementedError('Linux startup location reader is not registered');
    } on PlatformException catch (failure) {
      throw PlatformFailure(failure.code, failure.message ?? '暂时无法读取上次打开的密码库');
    } on FormatException {
      throw const PlatformFailure('invalid', '暂时无法读取上次打开的密码库');
    }
  }

  @override
  Future<void> remember(String selectionId) async {
    try {
      await _history.remember(selectionId);
    } on MissingPluginException {
      // TODO: Register last-opened location storage on the Linux host.
      throw UnimplementedError('Linux startup location writer is not registered');
    } on PlatformException catch (failure) {
      throw PlatformFailure(failure.code, '未能记住本次打开的密码库。');
    }
  }

  @override
  Future<bool> release(String id) async {
    // The selection owns no persistent grant. Borrowed file scopes close independently.
    return false;
  }

  @override
  Future<SelectedDocument> reopen(String id, {String? currentSelection}) async {
    final path = await _readLastOpened();
    if (path == null || _recentId(path) != id) {
      throw const PlatformFailure('file_access', '无法重新打开上次使用的密码库，请重新选择文件。');
    }
    return refresh(path);
  }

  Future<T?> _invokeScope<T>(String method, Map<String, Object?> arguments) async {
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on MissingPluginException {
      // TODO: Register the document scope capability on the Linux host.
      throw UnimplementedError('Linux document scope method $method is not registered');
    }
  }

  @override
  Future<int> openRecoveryRead(String selection, BigInt host, BigInt source) async {
    final registration = await _invokeScope<int>(
      'prepareDocumentRecoveryReadScope',
      {'selection': selection, 'host': host.toInt(), 'source': source.toInt()},
    );
    if (registration == null || registration <= 0) {
      throw PlatformException(code: 'recovery_unavailable');
    }
    return registration;
  }

  @override
  Future<void> closeRecoveryRead(BigInt host, int registration) =>
      _closeRecoveryScope('closeDocumentRecoveryReadScope', host, registration);

  @override
  Future<int> openRestoreScope(String selection, BigInt host, BigInt source) async {
    final registration = await _invokeScope<int>('prepareDocumentRestoreScope', {
      'selection': selection,
      'host': host.toInt(),
      'source': source.toInt(),
    });
    if (registration == null || registration <= 0) {
      throw PlatformException(code: 'core_1', message: '无法确认密码库恢复目录授权。');
    }
    return registration;
  }

  @override
  Future<void> closeRestoreScope(BigInt host, int registration) =>
      _closeRecoveryScope('closeDocumentRestoreScope', host, registration);

  Future<void> _closeRecoveryScope(String method, BigInt host, int registration) async {
    final reply = await _invokeScope<Object>(method, {
      'host': host.toInt(),
      'registration': registration,
    });
    if (reply is! bool) {
      throw PlatformException(code: 'recovery_release_unconfirmed');
    }
  }

  @override
  Future<bool> claimRecovery(BridgeRecoveryUnlock receipt) =>
      _claimRecoveryScope('claimDocumentRecovery', {
        'host': receipt.host.toInt(),
        'source': receipt.source.toInt(),
        'registration': receipt.registration.toInt(),
        'writer': receipt.writer.toInt(),
        'authority': receipt.authority.toInt(),
        'handle': receipt.sessionHandle.toInt(),
        'epoch': receipt.epoch.toInt(),
      });

  @override
  Future<bool> claimEditing(BridgeEditingAuthorization receipt) =>
      _claimRecoveryScope('claimDocumentEditing', {
        'host': receipt.host.toInt(),
        'source': receipt.source.toInt(),
        'registration': receipt.registration.toInt(),
        'writer': receipt.writer.toInt(),
        'authority': receipt.authority.toInt(),
        'handle': receipt.sessionHandle.toInt(),
        'epoch': receipt.epoch.toInt(),
      });

  Future<bool> _claimRecoveryScope(String method, Map<String, Object?> arguments) async {
    final reply = await _invokeScope<Object>(method, arguments);
    if (reply is! bool) {
      throw PlatformException(code: 'recovery_claim_unconfirmed');
    }
    return reply;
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
  Future<Map<Object?, Object?>?> select() async {
    try {
      final reply = await channel.invokeMethod<Object>(
        'stageDocumentAttachment',
        _identity,
      );
      return decodeAttachmentSelection(reply);
    } on MissingPluginException {
      // TODO: Register attachment selection on Linux document hosts.
      throw UnimplementedError('Linux attachment staging picker is not registered');
    }
  }

  @override
  Future<void> discard(String token) async {
    try {
      final discarded = await channel.invokeMethod<Object>('discardDocumentAttachment', {
        ..._identity,
        'token': token,
      });
      if (discarded is! bool) throw PlatformException(code: 'attachment_unavailable');
    } on MissingPluginException {
      // TODO: Register staging withdrawal on Linux document hosts.
      throw UnimplementedError('Linux attachment staging withdrawal is not registered');
    }
  }
}

/// Linux keeps the original path after replacement, with no bookmark refresh.
class LinuxDocumentSafeWriteAccess implements AttachmentWriteAccess {
  LinuxDocumentSafeWriteAccess(
    this.writer,
    this.readPolicy, {
    this.channel = LinuxDocumentFiles._channel,
  });

  final MethodChannel channel;
  final int writer;
  @override
  final ReadSavePolicy readPolicy;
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
    try {
      return await channel.invokeMethod<int>(
        'prepareDocumentSaveScope',
        {..._arguments(session), 'selection': session.selection},
      );
    } on MissingPluginException {
      // TODO: Register save scope preparation on Linux document hosts.
      throw UnimplementedError('Linux document save scope preparation is not registered');
    }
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
  Future<SafeWriteScope> scope(BridgeUnlockState session) async {
    final owner = _identity(session);
    if (_closing != null || (_owner != null && _owner != owner)) {
      throw PlatformException(code: 'stale');
    }
    _owner = owner;
    final request = _registration ??= _register(session);
    final id = await request;
    if (_closing != null) throw PlatformException(code: 'stale');
    if (id == null || id <= 0) throw invalidSafeWriteScope();
    return SafeWriteScope(
      request: BridgeSafeSaveRequest(
        hostHandle: BigInt.from(session.host),
        writer: BigInt.from(writer),
        sessionHandle: BigInt.from(session.handle),
        epoch: BigInt.from(session.epoch),
        registration: BigInt.from(id),
      ),
    );
  }

  @override
  Future<AttachmentStagingAccess> attachmentStaging(BridgeUnlockState session) async {
    final grant = await scope(session);
    if (_closing != null) throw PlatformException(code: 'stale');
    return LinuxDocumentAttachmentStagingAccess(
      session: session,
      writer: writer,
      registration: grant.request.registration.toInt(),
      channel: channel,
    );
  }

  @override
  Future<void> releaseStaging(BridgeUnlockState session, Iterable<String> tokens) =>
      close(session);

  @override
  Future<void> close(BridgeUnlockState session) {
    if (_owner != null && _owner != _identity(session)) {
      return Future<void>.error(PlatformException(
        code: 'stale',
        message: '写入授权已不属于当前密码库会话。',
      ));
    }
    return _closing ??= _close(session);
  }

  Future<void> _close(BridgeUnlockState session) async {
    try {
      final id = await _registration;
      if (id == null || id <= 0) return;
      final reply = await channel.invokeMethod<Object>('closeDocumentSaveScope', {
        ..._arguments(session),
        'registration': id,
      });
      if (reply is! bool) {
        throw PlatformException(
          code: 'file_access',
          message: '无法确认密码库写入授权已撤销，请重新打开密码库。',
        );
      }
    } on MissingPluginException {
      // TODO: Register save scope withdrawal on Linux document hosts.
      throw UnimplementedError('Linux document save scope withdrawal is not registered');
    } finally {
      final released = _released;
      if (released != null) {
        final key = _queueKey(session);
        if (identical(_queued[key], released.future)) _queued.remove(key);
        released.complete();
      }
    }
  }

}
