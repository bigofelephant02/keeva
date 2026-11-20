import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import '../bridge/editing_state.dart';
import 'attachment_staging_access.dart';
import 'contracts.dart';
import '../src/rust/api.dart' show BridgeLegacyReferenceFormat;
import 'rust_recent_vaults.dart' show importLegacyReferences;
import 'document_files.dart';
import 'recovery_directory_access.dart'
    show isRecoveryScopeHandle, requireRecoveryWithdrawalReceipt;
import 'safe_write_access.dart';

class LinuxDocumentFiles
    implements
        DocumentFiles,
        DocumentRecoveryAccess,
        DocumentRestoreAccess,
        DocumentEditingAccess,
        VaultFileReferenceAccess {
  const LinuxDocumentFiles();

  static const _channel = MethodChannel('dev.keeplune/linux-documents');
  String _name(String path) => File(path).uri.pathSegments.last;

  VaultFileReference _reference(String path) {
    final file = File(path).absolute;
    return (
      reference: file.path,
      filename: _name(file.path),
      directory: file.parent.path,
      // TODO: Attach a conditional writer before advertising editing on Linux.
      readOnly: true,
      title: null,
      format: null,
    );
  }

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
    final file = File(selectionId);
    return SelectedDocument(selectionId, _name(file.path), file.path);
  }

  @override
  Future<VaultFileReference> retainFileReference(String selection, {String? expectedReference}) async =>
      _reference(selection);

  @override
  Future<List<VaultFileReference>> legacyFileReferences() async {
    try {
      final stored = await _channel.invokeMethod<String>('readLastOpened');
      return await importLegacyReferences(BridgeLegacyReferenceFormat.localPaths, stored, (path) async => _reference(path));
    } on PlatformException {
      throw const PlatformFailure('recent_history', '无法读取以前打开的密码库。');
    }
  }

  @override
  Future<void> release(String id) async {
    // Local paths own no persistent grant.
  }

  @override
  Future<SelectedDocument> reopen(
    String reference, {
    String? currentSelection,
  }) => refresh(reference);

  Future<T?> _invokeScope<T>(
    String method,
    Map<String, Object?> arguments,
  ) async {
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on MissingPluginException {
      // TODO: Register the document scope capability on the Linux host.
      throw UnimplementedError(
        'Linux document scope method $method is not registered',
      );
    }
  }

  @override
  Future<int> openRecoveryRead(String selection, BigInt host, BigInt source) =>
      _openRecoveryScope(
        'prepareDocumentRecoveryReadScope',
        selection,
        host,
        source,
        invalidCode: 'recovery_unavailable',
      );

  @override
  Future<void> closeRecoveryRead(BigInt host, int registration) =>
      _closeRecoveryScope('closeDocumentRecoveryReadScope', host, registration);

  @override
  Future<int> openRestoreScope(String selection, BigInt host, BigInt source) =>
      _openRecoveryScope(
        'prepareDocumentRestoreScope',
        selection,
        host,
        source,
        invalidCode: 'core_1',
        invalidMessage: '无法确认密码库恢复目录授权。',
      );

  Future<int> _openRecoveryScope(
    String method,
    String selection,
    BigInt host,
    BigInt source, {
    required String invalidCode,
    String? invalidMessage,
  }) async {
    final registration = await _invokeScope<Object>(method, {
      'selection': selection,
      'host': host.toInt(),
      'source': source.toInt(),
    });
    if (!isRecoveryScopeHandle(registration)) {
      throw PlatformException(code: invalidCode, message: invalidMessage);
    }
    return registration as int;
  }

  @override
  Future<void> closeRestoreScope(BigInt host, int registration) =>
      _closeRecoveryScope('closeDocumentRestoreScope', host, registration);

  Future<void> _closeRecoveryScope(
    String method,
    BigInt host,
    int registration,
  ) async {
    final reply = await _invokeScope<Object>(method, {
      'host': host.toInt(),
      'registration': registration,
    });
    requireRecoveryWithdrawalReceipt(reply);
  }
}

/// Linux keeps the original path after replacement, with no bookmark refresh.
class LinuxDocumentSafeWriteAccess implements AttachmentWriteAccess {
  LinuxDocumentSafeWriteAccess(
    this.writer, {
    this.channel = LinuxDocumentFiles._channel,
  });

  final MethodChannel channel;
  final int writer;
  ({int host, int handle, int epoch, String selection})? _owner;
  Future<int?>? _registration;
  bool _registrationRefused = false;
  Future<void>? _closing;
  bool _retired = false;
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
    if (_retired) return null;
    try {
      return await channel.invokeMethod<int>('prepareDocumentSaveScope', {
        ..._arguments(session),
        'selection': session.selection,
      });
    } on MissingPluginException {
      _registrationRefused = true;
      // TODO: Register save scope preparation on Linux document hosts.
      throw UnimplementedError(
        'Linux document save scope preparation is not registered',
      );
    } on PlatformException catch (issue) {
      _registrationRefused = issue.code == 'file_access' &&
          issue.details == 'save_scope_not_registered';
      rethrow;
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
    if (_retired || (_owner != null && _owner != owner)) {
      throw PlatformException(code: 'stale');
    }
    _owner = owner;
    final request = _registration ??= _register(session);
    final id = await request;
    if (_retired) throw PlatformException(code: 'stale');
    if (id == null) throw invalidSafeWriteScope();
    return SafeWriteScope.fromPlatform(
      session: session,
      host: session.host,
      writer: writer,
      handle: session.handle,
      epoch: session.epoch,
      registration: id,
    );
  }

  @override
  Future<AttachmentStagingAccess> attachmentStaging(
    BridgeUnlockState session,
  ) async {
    final grant = await scope(session);
    if (_retired) throw PlatformException(code: 'stale');
    return ChannelAttachmentStagingAccess(channel, grant.request);
  }

  @override
  Future<void> close(BridgeUnlockState session) {
    if (_owner != null && _owner != _identity(session)) {
      return Future<void>.error(
        PlatformException(code: 'stale', message: '写入授权已不属于当前密码库会话。'),
      );
    }
    _retired = true;
    return _closing ??= _close(session).onError((Object error, StackTrace trace) {
      _closing = null;
      Error.throwWithStackTrace(error, trace);
    });
  }

  Future<void> _close(BridgeUnlockState session) async {
    try {
      final id = await _registration?.onError((Object issue, StackTrace trace) {
        if (!_registrationRefused) Error.throwWithStackTrace(issue, trace);
        return null;
      });
      if (id == null || id <= 0) return;
      final reply = await channel.invokeMethod<Object>(
        'closeDocumentSaveScope',
        {..._arguments(session), 'registration': id},
      );
      if (reply is! bool) {
        throw PlatformException(
          code: 'file_access',
          message: '无法确认密码库写入授权已撤销，请重新打开密码库。',
        );
      }
    } on MissingPluginException {
      // TODO: Register save scope withdrawal on Linux document hosts.
      throw UnimplementedError(
        'Linux document save scope withdrawal is not registered',
      );
    } finally {
      final released = _released;
      _released = null;
      if (released != null) {
        final key = _queueKey(session);
        if (identical(_queued[key], released.future)) _queued.remove(key);
        released.complete();
      }
    }
  }
}
