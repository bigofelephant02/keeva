import 'package:flutter/services.dart';

import '../platform/document_files.dart';
import '../platform/safe_write_access.dart';
import 'safe_save.dart';
import 'session_write_state.dart';
import 'vault_unlock.dart'
    show
        VaultUnlockReceipt,
        abandonVaultUnlockReceipt,
        authenticateSubmittedSave,
        recoveredVaultUnlock,
        verifyRecoveryWriter,
        verifyVaultUnlockSession;

/// Resume a submitted save using the Rust recovery receipt and scoped writer.
Future<VaultUnlockReceipt> restoreDocumentAndSave({
  required BigInt host,
  required BigInt source,
  required String selection,
  required String password,
  required DocumentRestoreAccess access,
  required SafeWriteAccess Function(int writer) saveAccess,
  required bool Function() isCurrent,
}) async {
  PlatformException stale() =>
      PlatformException(code: 'core_4', message: '恢复操作已失效，请重新打开密码库。');
  if (!isCurrent()) throw stale();
  final registration = await access.openRestoreScope(selection, host, source);
  VaultUnlockReceipt? accepted;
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
    final session = verifyVaultUnlockSession(
      unlock,
      host: host,
      source: source,
      selection: selection,
      requestEditable: true,
    );
    verifyRecoveryWriter(receipt, registration: registrationHandle);
    final writer = receipt.writer.toInt();
    accepted = VaultUnlockReceipt(session, vaultName: unlock.vaultName, writer: writer);
    if (!isCurrent() || !await access.claimRecovery(receipt) || !isCurrent()) {
      throw stale();
    }

    final state = await readSessionWriteState(session, isCurrent: isCurrent);
    if (!state.dirty || !state.canSave || state.needsRecovery) {
      throw PlatformException(code: 'core_14', message: '恢复状态已改变，请重新打开密码库核对。');
    }
    await safeSaveVault(
      session,
      expectedRevision: state.revision.toInt(),
      isCurrent: isCurrent,
      access: saveAccess(writer),
    );
  } catch (_) {
    if (accepted != null) await abandonVaultUnlockReceipt(accepted);
    rethrow;
  } finally {
    try {
      await access.closeRestoreScope(host, registration);
    } catch (_) {
      // A lost close acknowledgement does not change the Rust save outcome.
    }
  }
  final restored = accepted!;
  if (!isCurrent()) {
    await abandonVaultUnlockReceipt(restored);
    throw stale();
  }
  return restored;
}
