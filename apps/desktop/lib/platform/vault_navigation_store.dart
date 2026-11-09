import 'package:flutter/services.dart';

import '../application/vault_navigation_location.dart';
import '../bridge/editing_state.dart';

abstract interface class VaultNavigationStore {
  Future<VaultNavigationLocation?> readLocation(BridgeUnlockState session);
  Future<void> writeLocation(BridgeUnlockState session, VaultNavigationLocation location);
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

  Future<T?> _invoke<T>(String method, Map<String, Object> arguments) async {
    try {
      return await channel.invokeMethod<T>(method, arguments);
    } on MissingPluginException {
      // TODO: Register navigation persistence when bringing up a new host.
      throw UnimplementedError('Navigation storage method $method is not registered');
    }
  }

  @override
  Future<VaultNavigationLocation?> readLocation(BridgeUnlockState session) async {
    final raw = await _invoke<Object>('navigationLocation', _identity(session));
    if (raw == null) return null;
    final location = VaultNavigationLocation.parse(raw);
    if (location == null) throw PlatformException(code: 'navigation_invalid');
    return location;
  }

  @override
  Future<void> writeLocation(
    BridgeUnlockState session,
    VaultNavigationLocation location,
  ) async {
    final saved = await _invoke<Object>('rememberNavigation', {
      ..._identity(session),
      'location': location.toMap(),
    });
    if (saved is! bool) throw PlatformException(code: 'navigation_invalid');
    if (!saved) throw PlatformException(code: 'navigation_write_refused');
  }
}
