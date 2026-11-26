import '../application/vault_navigation_location.dart';
import '../bridge/editing_state.dart';

abstract interface class VaultNavigationStore {
  Future<VaultNavigationLocation?> restoreLocation(
    BridgeUnlockState session,
    Future<bool> Function(VaultNavigationLocation) prepare,
  );
  Future<void> writeLocation(
    BridgeUnlockState session,
    VaultNavigationLocation location,
  );
}
