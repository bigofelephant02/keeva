import 'package:flutter/services.dart';

import '../platform/document_files.dart';
import '../src/rust/api.dart' show BridgeVaultUnlock;
import 'vault_unlock.dart'
    show
        VaultUnlockReceipt,
        abandonUnpublishedUnlock,
        abandonVaultUnlockReceipt,
        authenticateSubmittedSave,
        recoveredVaultUnlock,
        verifyRecoveryWriter,
        verifyVaultUnlockSession;

/// Claim the recovered Rust session while its platform scope is live.
Future<VaultUnlockReceipt> unlockRecoveredDocument({
  required BigInt host,
  required BigInt source,
  required String selection,
  required String password,
  required DocumentRestoreAccess access,
  required bool Function() isCurrent,
}) async {
  PlatformException stale() =>
      PlatformException(code: 'core_4', message: '恢复操作已失效，请重新打开密码库。');
  if (!isCurrent()) throw stale();
  final registration = await access.openRestoreScope(selection, host, source);
  VaultUnlockReceipt? accepted;
  BridgeVaultUnlock? returned;
  try {
    final registrationHandle = BigInt.from(registration);
    final receipt = await authenticateSubmittedSave(
      host: host,
      source: source,
      registration: registrationHandle,
      password: password,
      isCurrent: isCurrent,
    );
    final unlock = recoveredVaultUnlock(receipt);
    returned = unlock;
    final session = verifyVaultUnlockSession(
      unlock,
      host: host,
      source: source,
      selection: selection,
      requestEditable: true,
    );
    // Once the session identity is verified, retire it even if the writer
    // receipt fails validation. Never pass an unverified writer to cleanup.
    accepted = VaultUnlockReceipt(session, vaultName: unlock.vaultName);
    verifyRecoveryWriter(receipt, registration: registrationHandle);
    final writer = receipt.writer.toInt();
    accepted = VaultUnlockReceipt(session, vaultName: unlock.vaultName, writer: writer);
    if (!isCurrent() || !await access.claimRecovery(receipt) || !isCurrent()) {
      throw stale();
    }
  } catch (_) {
    final rejected = accepted;
    accepted = null;
    if (rejected != null) {
      await abandonVaultUnlockReceipt(rejected);
    } else if (returned case final unlock?) {
      await abandonUnpublishedUnlock(unlock, host: host, source: source);
    }
    rethrow;
  } finally {
    try {
      await access.closeRestoreScope(host, registration);
    } catch (_) {
      final rejected = accepted;
      if (rejected != null) await abandonVaultUnlockReceipt(rejected);
      rethrow;
    }
  }
  final restored = accepted!;
  if (!isCurrent()) {
    await abandonVaultUnlockReceipt(restored);
    throw stale();
  }
  return restored;
}
