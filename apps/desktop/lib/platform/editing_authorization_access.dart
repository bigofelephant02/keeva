import 'package:flutter/services.dart';

import '../bridge/editing_state.dart';
import '../src/rust/api.dart' show BridgeEditingAuthorization;

/// Owns the system file picker and the lifetime of its borrowed write scope.
abstract interface class EditingAuthorizationAccess {
  Future<Map<String, dynamic>?> select(
    String selection,
    BridgeUnlockState? session,
  );
  Future<bool> adopt(
    String selection,
    String ticket,
    BridgeEditingAuthorization receipt,
  );
  Future<bool> close(int registration, {required bool complete});
}

class ChannelEditingAuthorizationAccess implements EditingAuthorizationAccess {
  const ChannelEditingAuthorizationAccess(this.channel);

  final MethodChannel channel;

  @override
  Future<Map<String, dynamic>?> select(
    String selection,
    BridgeUnlockState? session,
  ) => channel.invokeMapMethod<String, dynamic>('selectVaultWriteScope', {
    'selection': selection,
    if (session != null) ...{
      'host': session.host,
      'handle': session.handle,
      'epoch': session.epoch,
    },
  });

  @override
  Future<bool> adopt(
    String selection,
    String ticket,
    BridgeEditingAuthorization receipt,
  ) async =>
      await channel.invokeMethod<bool>('adoptEditingAuthorization', {
        'selection': selection,
        'ticket': ticket,
        'registration': receipt.registration.toInt(),
        'host': receipt.host.toInt(),
        'source': receipt.source.toInt(),
        'handle': receipt.sessionHandle.toInt(),
        'epoch': receipt.epoch.toInt(),
        'writer': receipt.writer.toInt(),
        'authority': receipt.authority.toInt(),
        'reusedWriter': receipt.reusedWriter,
      }) ==
      true;

  @override
  Future<bool> close(int registration, {required bool complete}) async =>
      await channel.invokeMethod<bool>('closeEditingAuthorizationScope', {
        'registration': registration,
        'complete': complete,
      }) ==
      true;
}
