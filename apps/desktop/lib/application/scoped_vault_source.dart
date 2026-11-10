import '../bridge/vault_unlock.dart' show revokePlatformVaultUnlock;
import '../platform/contracts.dart' show PlatformServices;
import '../platform/safe_write_access.dart' show ReadSavePolicy;
import 'window_session.dart';

PreparedUnlockSource bindScopedUnlockSource({
  required PlatformServices services,
  required bool Function() isCurrent,
  required VaultAuthentication authenticate,
  required VaultAuthentication? authenticateRecovery,
  required Future<bool> Function(String, bool Function()) authorizeRecovery,
  required ReadSavePolicy readSavePolicy,
  required UnlockedWorkspaceFactory bindWorkspace,
}) => (
  isCurrent: isCurrent,
  readRecovery: services.recoveryReadAccess,
  cleanupRecovery: services.recoveryCleanupAccess,
  closeOnFailure: null,
  rejectUnlock: (receipt) =>
      revokePlatformVaultUnlock(services.requireVaultUnlockAccess(), receipt),
  bindWriter: (receipt, _) {
    final makeWriteAccess = services.safeWriteAccess;
    if (!receipt.session.editable || makeWriteAccess == null) return null;
    return () => makeWriteAccess(readSavePolicy);
  },
  bindWorkspace: bindWorkspace,
  authenticate: authenticate,
  authenticateRecovery: authenticateRecovery,
  authorizeRecovery: authorizeRecovery,
);
