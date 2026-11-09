import 'package:flutter/services.dart';

import '../application/vault_navigation_location.dart';
import '../bridge/editing_state.dart';

abstract interface class VaultNavigationStore {
  Future<VaultNavigationLocation?> read(BridgeUnlockState session);
  Future<void> write(BridgeUnlockState session, VaultNavigationLocation location);
}

class ChannelVaultNavigationStore implements VaultNavigationStore {
  const ChannelVaultNavigationStore(this.channel);

  final MethodChannel channel;

  Map<String, Object> _identity(BridgeUnlockState session) => {
    'host': session.host,
    'handle': session.handle,
    'epoch': session.epoch,
    'editable': session.editable,
    'selection': session.selection,
  };

  @override
  Future<VaultNavigationLocation?> read(BridgeUnlockState session) async =>
      VaultNavigationLocation.parse(
        await channel.invokeMapMethod<String, dynamic>(
          'navigationLocation',
          _identity(session),
        ),
      );

  @override
  Future<void> write(
    BridgeUnlockState session,
    VaultNavigationLocation location,
  ) => channel.invokeMethod<void>('rememberNavigation', {
    ..._identity(session),
    'location': location.toMap(),
  });
}
