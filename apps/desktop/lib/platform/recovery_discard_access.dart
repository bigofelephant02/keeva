import 'package:flutter/services.dart';

/// Borrows the exact file grant for a Rust-owned discard confirmation.
class RecoveryDiscardAccess {
  const RecoveryDiscardAccess(this.channel);

  final MethodChannel channel;

  Future<Map<String, dynamic>?> open(String selection, String attempt) =>
      channel.invokeMapMethod<String, dynamic>('prepareRecoveryDiscardScope', {
        'selection': selection,
        'attempt': attempt,
      });

  Future<bool> revokePresentation(Map<String, Object> receipt) async =>
      await channel.invokeMethod<bool>('revokeDiscardPresentation', receipt) ==
      true;

  Future<void> close(String attempt) async {
    await channel.invokeMethod<bool>('endRecoveryDiscardScope', {
      'attempt': attempt,
    });
  }
}
