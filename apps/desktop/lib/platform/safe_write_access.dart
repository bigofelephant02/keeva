import 'package:flutter/services.dart';

import '../bridge/editing_state.dart';
import '../src/rust/api.dart' show BridgeSafeSavePolicy;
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

typedef DocumentSaveAccessFactory = DocumentSafeWriteAccess Function(
  int writer,
  BridgeSafeSavePolicy Function() readPolicy,
);

abstract interface class AttachmentWriteAccess implements SafeWriteAccess {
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

abstract interface class DocumentAttachmentWriteAccess
    implements DocumentSafeWriteAccess, AttachmentWriteAccess {}

class MacosSafeWriteAccess extends ChannelSafeWriteAccess
    implements AttachmentWriteAccess {
  const MacosSafeWriteAccess(super.channel);

  @override
  Future<AttachmentStagingAccess> attachmentStaging(BridgeUnlockState session) async =>
      ChannelAttachmentStagingAccess(channel);
}

const macosSafeWriteAccess = MacosSafeWriteAccess(
  MethodChannel('dev.keeplune/core'),
);
