import '../application/vault_navigation_location.dart';
import '../bridge/editing_state.dart';

abstract interface class VaultNavigationStore {
  Future<VaultNavigationLocation?> readLocation(BridgeUnlockState session);
  Future<bool> confirmLocation(BridgeUnlockState session, VaultNavigationLocation location);
  Future<void> writeLocation(BridgeUnlockState session, VaultNavigationLocation location);
}
