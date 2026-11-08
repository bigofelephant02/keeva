import 'package:flutter/services.dart';

import '../application/vault_navigation_location.dart';
import '../bridge/editing_state.dart';

class ChannelVaultNavigationStore {
  const ChannelVaultNavigationStore(this.channel);

  final MethodChannel channel;

  Map<String, Object> _identity(BridgeUnlockState session) => {
    'host': session.host,
    'handle': session.handle,
    'epoch': session.epoch,
    'editable': session.editable,
    'selection': session.selection,
  };

  Future<VaultNavigationLocation?> read(BridgeUnlockState session) async =>
      VaultNavigationLocation.parse(
        await channel.invokeMapMethod<String, dynamic>(
          'navigationLocation',
          _identity(session),
        ),
      );

  Future<void> write(
    BridgeUnlockState session,
    VaultNavigationLocation location,
  ) => channel.invokeMethod<void>('rememberNavigation', {
    ..._identity(session),
    'location': location.toMap(),
  });
}
