import 'package:flutter/services.dart';

import '../bridge/editing_state.dart';
import '../src/rust/api.dart'
    show BridgeEditingAuthorization, BridgeVaultUnlock;

/// Transports the native file scope and the Rust receipts for an unlock.
abstract interface class VaultUnlockAccess {
  Future<Map<String, dynamic>?> prepare(String selection, String? attempt);
  Future<bool> adoptWriter(
    BridgeEditingAuthorization receipt, {
    required String selection,
    required String ticket,
  });
  Future<bool> activate(
    BridgeVaultUnlock receipt, {
    required String selection,
    required String ticket,
    int? unlockAttempt,
    int? registration,
    int? writer,
    int? authority,
  });
  Future<void> endScope({
    required String selection,
    required String ticket,
    required bool restoring,
    int? registration,
  });
  Future<void> revoke(BridgeUnlockState session);
}

class ChannelVaultUnlockAccess implements VaultUnlockAccess {
  const ChannelVaultUnlockAccess(this.channel);

  final MethodChannel channel;

  @override
  Future<Map<String, dynamic>?> prepare(String selection, String? attempt) =>
      channel.invokeMapMethod<String, dynamic>(
        attempt == null ? 'prepareRestoreUnlock' : 'prepareUnlock',
        {'selection': selection, if (attempt != null) 'attempt': attempt},
      );

  @override
  Future<bool> adoptWriter(
    BridgeEditingAuthorization receipt, {
    required String selection,
    required String ticket,
  }) async =>
      await channel.invokeMethod<bool>('adoptUnlockEditing', {
        'selection': selection,
        'ticket': ticket,
        'host': receipt.host.toInt(),
        'source': receipt.source.toInt(),
        'registration': receipt.registration.toInt(),
        'handle': receipt.sessionHandle.toInt(),
        'epoch': receipt.epoch.toInt(),
        'writer': receipt.writer.toInt(),
        'authority': receipt.authority.toInt(),
        'reusedWriter': receipt.reusedWriter,
      }) == true;

  @override
  Future<bool> activate(
    BridgeVaultUnlock receipt, {
    required String selection,
    required String ticket,
    int? unlockAttempt,
    int? registration,
    int? writer,
    int? authority,
  }) async =>
      await channel.invokeMethod<bool>('activateUnlocked', {
        'selection': selection,
        'ticket': ticket,
        'host': receipt.host.toInt(),
        'source': receipt.source.toInt(),
        'handle': receipt.sessionHandle.toInt(),
        'epoch': receipt.epoch.toInt(),
        'editable': receipt.editable,
        'vaultName': receipt.vaultName,
        if (unlockAttempt != null) 'unlockAttempt': unlockAttempt,
        if (registration != null) 'registration': registration,
        if (writer != null) 'writer': writer,
        if (authority != null) 'authority': authority,
      }) == true;

  @override
  Future<void> endScope({
    required String selection,
    required String ticket,
    required bool restoring,
    int? registration,
  }) => channel.invokeMethod<void>(
    restoring ? 'endRestoreUnlockScope' : 'endUnlockEditingScope',
    {'selection': selection, 'ticket': ticket, 'registration': registration},
  );

  @override
  Future<void> revoke(BridgeUnlockState session) =>
      channel.invokeMethod<void>('revokeUnlocked', {
        'selection': session.selection,
        'host': session.host,
        'handle': session.handle,
        'epoch': session.epoch,
      });
}
