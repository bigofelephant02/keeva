import 'package:flutter/services.dart';

import '../bridge/editing_state.dart';
import 'attachment_staging_access.dart';

/// The platform lends existing file authority and may refresh its location
/// after a confirmed Rust transaction.
abstract interface class SafeWriteAccess {
  Future<Map<String, dynamic>?> scope(BridgeUnlockState session);

  Future<void> refresh(
    BridgeUnlockState session, {
    required int writer,
    required int revision,
    required String? name,
    required bool nameVerified,
  });
}

/// A file-provider grant that is retained only for a single save operation.
abstract interface class DocumentSafeWriteAccess implements SafeWriteAccess {
  Future<void> close(BridgeUnlockState session);
}

abstract interface class DocumentAttachmentWriteAccess
    implements DocumentSafeWriteAccess {
  Future<AttachmentStagingAccess?> attachmentStaging(BridgeUnlockState session);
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

const macosSafeWriteAccess = ChannelSafeWriteAccess(
  MethodChannel('dev.keeplune/core'),
);
