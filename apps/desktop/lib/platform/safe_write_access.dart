import 'package:flutter/services.dart';

import '../bridge/editing_state.dart';
import '../src/rust/api.dart' show BridgeSafeSavePolicy;
import 'attachment_staging_access.dart';

/// The platform lends existing file authority and may refresh its location
/// after a confirmed Rust transaction.
abstract interface class SafeWriteAccess {
  Future<Map<String, dynamic>?> scope(BridgeUnlockState session);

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
  Future<Map<String, dynamic>?> scope(BridgeUnlockState session) =>
      channel.invokeMapMethod<String, dynamic>('saveScopeIdentity', {
        'handle': session.handle,
        'epoch': session.epoch,
      });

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
