import 'package:flutter/services.dart';

import '../platform/document_files.dart';
import '../platform/safe_write_access.dart';
import '../src/rust/api.dart' as core;
import 'safe_save.dart';
import 'session_write_state.dart';
import 'vault_unlock.dart'
    show
        recoveredVaultUnlock,
        recoveryUnlockError,
        verifyRecoveryWriter,
        verifyVaultUnlockSession;

typedef RestoredDocument = ({core.BridgeVaultUnlock unlock, int writer});

/// Resume a submitted save using the Rust recovery receipt and scoped writer.
Future<RestoredDocument> restoreDocumentAndSave({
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
  core.BridgeRecoveryUnlock? accepted;
  late final RestoredDocument restored;
  try {
    if (!isCurrent()) throw stale();
    final registrationHandle = BigInt.from(registration);
    final receipt = await core.restoreVault(
      hostHandle: host,
      sourceHandle: source,
      registration: registrationHandle,
      password: password,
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
    accepted = receipt;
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
      access: saveAccess(receipt.writer.toInt()),
    );
    restored = (
      unlock: unlock,
      writer: receipt.writer.toInt(),
    );
  } on core.BridgeRecoveryUnlockError catch (error) {
    throw recoveryUnlockError(error);
  } catch (_) {
    if (accepted != null) {
      try {
        await core.abandonRecoveryUnlock(
          hostHandle: host,
          sessionHandle: accepted.sessionHandle,
          epoch: accepted.epoch,
          writer: accepted.writer,
        );
      } catch (_) {
        // A revoked host or scope may already have reclaimed the receipt.
      }
    }
    rethrow;
  } finally {
    try {
      await access.closeRestoreScope(host, registration);
    } catch (_) {
      // A lost close acknowledgement does not change the Rust save outcome.
    }
  }
  if (!isCurrent()) throw stale();
  return restored;
}
