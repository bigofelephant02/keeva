import 'package:flutter/services.dart';

import '../bridge/editing_state.dart';

/// Selects a create-only destination and observes a Rust-owned backup request.
abstract interface class ManualBackupAccess {
  Future<Map<String, dynamic>?> open(BridgeUnlockState session);
  Future<Map<String, dynamic>?> renew(String ticket, int request);
  Future<bool> observe(
    BridgeUnlockState session, {
    required int registration,
    required int request,
    required String ticket,
  });
  Future<void> close(String ticket);
}

class ChannelManualBackupAccess implements ManualBackupAccess {
  const ChannelManualBackupAccess(this.channel);

  final MethodChannel channel;

  @override
  Future<Map<String, dynamic>?> open(BridgeUnlockState session) =>
      channel.invokeMapMethod<String, dynamic>('prepareManualBackupScope', {
        'host': session.host,
        'handle': session.handle,
        'epoch': session.epoch,
        'selection': session.selection,
      });

  @override
  Future<Map<String, dynamic>?> renew(String ticket, int request) =>
      channel.invokeMapMethod<String, dynamic>('prepareManualBackupCheckScope', {
        'ticket': ticket,
        'request': request,
      });

  @override
  Future<bool> observe(
    BridgeUnlockState session, {
    required int registration,
    required int request,
    required String ticket,
  }) async =>
      await channel.invokeMethod<bool>('adoptManualBackupRequest', {
        'host': session.host,
        'handle': session.handle,
        'epoch': session.epoch,
        'registration': registration,
        'request': request,
        'ticket': ticket,
      }) == true;

  @override
  Future<void> close(String ticket) async {
    await channel.invokeMethod<bool>('endManualBackupSelection', {'ticket': ticket});
  }
}
