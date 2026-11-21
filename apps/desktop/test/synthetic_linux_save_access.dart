import 'dart:async';

import 'package:flutter/services.dart';
import 'package:keeplune/bridge/editing_state.dart';
import 'package:keeplune/platform/attachment_staging_access.dart';
import 'package:keeplune/platform/safe_write_access.dart';

/// Exercises the temporary save-scope callback contract against a mock host.
class SyntheticLinuxSaveAccess implements AttachmentWriteAccess {
  SyntheticLinuxSaveAccess(
    this.writer, {
    this.channel = const MethodChannel('dev.keeplune/linux-documents'),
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
