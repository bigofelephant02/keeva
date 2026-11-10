import 'dart:async';

import 'package:flutter/services.dart';

import '../bridge/editing_state.dart';
import '../src/rust/api.dart' show BridgeSafeSavePolicy, BridgeSafeSaveRequest;
import 'attachment_staging_access.dart';

class SafeWriteScope {
  const SafeWriteScope({required this.request});

  factory SafeWriteScope.fromPlatform({
    required BridgeUnlockState session,
    required int host,
    required int writer,
    required int handle,
    required int epoch,
    required int registration,
  }) {
    final scope = SafeWriteScope(
      request: BridgeSafeSaveRequest(
        hostHandle: BigInt.from(host),
        writer: BigInt.from(writer),
        sessionHandle: BigInt.from(handle),
        epoch: BigInt.from(epoch),
        registration: BigInt.from(registration),
      ),
    );
    scope.requireSession(session);
    return scope;
  }

  final BridgeSafeSaveRequest request;

  static final _maximum = BigInt.from(0x7fffffffffffffff);
  static bool _positive(BigInt value) =>
      value > BigInt.zero && value <= _maximum;

  void requireSession(BridgeUnlockState session) {
    if (request.hostHandle != BigInt.from(session.host) ||
        request.sessionHandle != BigInt.from(session.handle) ||
        request.epoch != BigInt.from(session.epoch) ||
        !_positive(request.writer) ||
        !_positive(request.registration)) {
      throw invalidSafeWriteScope();
    }
  }
}

PlatformException invalidSafeWriteScope() => PlatformException(
  code: 'save_scope_invalid',
  message: '保存状态已改变，修改仍保留，请重新打开密码库。',
);

/// The platform lends existing file authority to a Rust transaction.
abstract interface class SafeWriteAccess {
  ReadSavePolicy get readPolicy;

  Future<SafeWriteScope> scope(BridgeUnlockState session);

  /// Releases temporary authority owned by this access object. Session-owned
  /// grants stay live until the window retires the session.
  Future<void> close(BridgeUnlockState session);
}

/// Refreshes a persisted file locator after an atomic replacement.
abstract interface class SavedLocationRefresh {
  /// False means the save was confirmed but its file locator could not be refreshed.
  Future<bool> refresh(
    BridgeUnlockState session, {
    required int writer,
    required int revision,
  });
}

typedef ReadSavePolicy = FutureOr<BridgeSafeSavePolicy> Function();

typedef DocumentSaveAccessFactory = SafeWriteAccess Function(
  int writer,
  ReadSavePolicy readPolicy,
);

abstract interface class AttachmentWriteAccess implements SafeWriteAccess {
  Future<AttachmentStagingAccess> attachmentStaging(BridgeUnlockState session);

  /// Retires the staged files and any temporary authority that owns them.
  Future<void> releaseStaging(BridgeUnlockState session, Iterable<String> tokens);
}

typedef SessionSaveAccessFactory = SafeWriteAccess Function(
  ReadSavePolicy readPolicy,
);

class ChannelSafeWriteAccess implements SafeWriteAccess, SavedLocationRefresh {
  const ChannelSafeWriteAccess(this.channel, this.readPolicy);

  final MethodChannel channel;
  @override
  final ReadSavePolicy readPolicy;

  @override
  Future<SafeWriteScope> scope(BridgeUnlockState session) async {
    final Object? raw;
    try {
      raw = await channel.invokeMethod<Object>('saveScopeIdentity', {
        'handle': session.handle,
        'epoch': session.epoch,
      });
    } on MissingPluginException {
      // TODO: Register the save scope capability on writable hosts.
      throw UnimplementedError('Save scope provider is not registered for this host');
    }
    if (raw is! Map) throw invalidSafeWriteScope();
    final host = raw['host'], writer = raw['writer'];
    final handle = raw['handle'], epoch = raw['epoch'];
    final registration = raw['registration'];
    if (host is! int || writer is! int || handle is! int || epoch is! int ||
        registration is! int) {
      throw invalidSafeWriteScope();
    }
    return SafeWriteScope.fromPlatform(
      session: session,
      host: host,
      writer: writer,
      handle: handle,
      epoch: epoch,
      registration: registration,
    );
  }

  @override
  Future<void> close(BridgeUnlockState session) async {
    // This adapter borrows a writer already owned by the window session.
  }

  @override
  Future<bool> refresh(
    BridgeUnlockState session, {
    required int writer,
    required int revision,
  }) async {
    try {
      final reply = await channel.invokeMethod<Object>('refreshSavedLocation', {
        'host': session.host,
        'writer': writer,
        'handle': session.handle,
        'epoch': session.epoch,
        'revision': revision,
      });
      if (reply is! bool) {
        throw PlatformException(code: 'saved_location_refresh_unconfirmed');
      }
      return reply;
    } on MissingPluginException {
      // TODO: Register bookmark refresh on hosts that persist scoped locators.
      throw UnimplementedError('Saved location refresh is not registered for this host');
    }
  }
}

class MacosSafeWriteAccess extends ChannelSafeWriteAccess
    implements AttachmentWriteAccess {
  const MacosSafeWriteAccess(super.channel, super.readPolicy);

  @override
  Future<AttachmentStagingAccess> attachmentStaging(BridgeUnlockState session) async =>
      ChannelAttachmentStagingAccess(channel, session);

  @override
  Future<void> releaseStaging(BridgeUnlockState session, Iterable<String> tokens) async {
    final staging = ChannelAttachmentStagingAccess(channel, session);
    await Future.wait(tokens.map(staging.discard));
  }
}
