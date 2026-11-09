import 'package:flutter/services.dart';

import '../bridge/editing_state.dart';
import '../src/rust/api.dart' show BridgeSafeSavePolicy, BridgeSafeSaveRequest;
import 'attachment_staging_access.dart';

class SafeWriteScope {
  const SafeWriteScope({required this.request, required this.policy});

  final BridgeSafeSaveRequest request;
  final BridgeSafeSavePolicy policy;
}

PlatformException invalidSafeWriteScope() => PlatformException(
  code: 'save_scope_invalid',
  message: '保存状态已改变，修改仍保留，请重新打开密码库。',
);

/// The platform lends existing file authority and may refresh its location
/// after a confirmed Rust transaction.
abstract interface class SafeWriteAccess {
  Future<SafeWriteScope?> scope(BridgeUnlockState session);

  /// Releases temporary authority owned by this access object. Session-owned
  /// grants stay live until the window retires the session.
  Future<void> close(BridgeUnlockState session);

  Future<void> refresh(
    BridgeUnlockState session, {
    required int writer,
    required int revision,
    required String? name,
    required bool nameVerified,
  });
}

typedef DocumentSaveAccessFactory = SafeWriteAccess Function(
  int writer,
  BridgeSafeSavePolicy Function() readPolicy,
);

abstract interface class AttachmentWriteAccess implements SafeWriteAccess {
  Future<AttachmentStagingAccess?> attachmentStaging(BridgeUnlockState session);

  /// Retires the staged files and any temporary authority that owns them.
  Future<void> releaseStaging(BridgeUnlockState session, Iterable<String> tokens);
}

class ChannelSafeWriteAccess implements SafeWriteAccess {
  const ChannelSafeWriteAccess(this.channel);

  final MethodChannel channel;

  @override
  Future<SafeWriteScope?> scope(BridgeUnlockState session) async {
    final raw = await channel.invokeMapMethod<String, dynamic>('saveScopeIdentity', {
      'handle': session.handle,
      'epoch': session.epoch,
    });
    if (raw == null) return null;
    final host = raw['host'], writer = raw['writer'];
    final handle = raw['handle'], epoch = raw['epoch'];
    final registration = raw['registration'];
    final backupEnabled = raw['backupEnabled'], backupLimit = raw['backupLimit'];
    if (host is! int || writer is! int || handle is! int || epoch is! int ||
        registration is! int || backupEnabled is! bool || backupLimit is! int) {
      throw invalidSafeWriteScope();
    }
    return SafeWriteScope(
      request: BridgeSafeSaveRequest(
        hostHandle: BigInt.from(host),
        writer: BigInt.from(writer),
        sessionHandle: BigInt.from(handle),
        epoch: BigInt.from(epoch),
        registration: BigInt.from(registration),
      ),
      policy: BridgeSafeSavePolicy(
        automaticEnabled: backupEnabled,
        retentionLimit: backupLimit,
      ),
    );
  }

  @override
  Future<void> close(BridgeUnlockState session) async {
    // This adapter borrows a writer already owned by the window session.
  }

  @override
  Future<void> refresh(
    BridgeUnlockState session, {
    required int writer,
    required int revision,
    required String? name,
    required bool nameVerified,
  }) async {
    await channel.invokeMethod<bool>('refreshSavedLocation', {
      'host': session.host,
      'writer': writer,
      'handle': session.handle,
      'epoch': session.epoch,
      'revision': revision,
      'vaultName': name,
      'vaultNameVerified': nameVerified,
    });
  }
}

class MacosSafeWriteAccess extends ChannelSafeWriteAccess
    implements AttachmentWriteAccess {
  const MacosSafeWriteAccess(super.channel);

  @override
  Future<AttachmentStagingAccess> attachmentStaging(BridgeUnlockState session) async =>
      ChannelAttachmentStagingAccess(channel);

  @override
  Future<void> releaseStaging(BridgeUnlockState session, Iterable<String> tokens) async {
    final staging = ChannelAttachmentStagingAccess(channel);
    await Future.wait(tokens.map(staging.discard));
  }
}

const macosSafeWriteAccess = MacosSafeWriteAccess(
  MethodChannel('dev.keeplune/core'),
);
