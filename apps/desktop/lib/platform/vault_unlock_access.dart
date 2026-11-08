import 'package:flutter/services.dart';

/// Transports the native file scope and the Rust receipts for an unlock.
abstract interface class VaultUnlockAccess {
  Future<Map<String, dynamic>?> prepare(String selection, String? attempt);
  Future<bool> adoptWriter(Map<String, dynamic> receipt);
  Future<bool> activate(Map<String, dynamic> receipt);
  Future<void> endScope({
    required String selection,
    required String ticket,
    required bool restoring,
    int? registration,
  });
  Future<void> revoke(Map<String, dynamic> session);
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
  Future<bool> adoptWriter(Map<String, dynamic> receipt) async =>
      await channel.invokeMethod<bool>('adoptUnlockEditing', receipt) == true;

  @override
  Future<bool> activate(Map<String, dynamic> receipt) async =>
      await channel.invokeMethod<bool>('activateUnlocked', receipt) == true;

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
  Future<void> revoke(Map<String, dynamic> session) =>
      channel.invokeMethod<void>('revokeUnlocked', session);
}
