import 'package:flutter/services.dart';

import '../platform/document_files.dart';
import '../platform/safe_write_access.dart';
import '../src/rust/api.dart' as core;
import 'editing_state.dart';
import 'safe_save.dart';
import 'session_write_state.dart';
import 'vault_unlock.dart' show recoveryUnlockError;

typedef RestoredDocument = ({core.BridgeVaultUnlock unlock, int writer});

/// Resume a submitted save using the Rust recovery receipt and scoped writer.
Future<RestoredDocument> restoreDocumentAndSave({
  required BigInt host,
  required BigInt source,
  required String selection,
  required String password,
  required DocumentRestoreAccess access,
  required DocumentSafeWriteAccess Function(int writer) saveAccess,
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
    final receipt = await core.restoreVault(
      hostHandle: host,
      sourceHandle: source,
      registration: BigInt.from(registration),
      password: password,
    );
    final maximum = BigInt.from(0x7fffffffffffffff);
    if (receipt.host != host ||
        receipt.source != source ||
        receipt.registration != BigInt.from(registration) ||
        [
          receipt.sessionHandle,
          receipt.epoch,
          receipt.writer,
          receipt.authority,
        ].any((id) => id <= BigInt.zero || id > maximum)) {
      throw stale();
    }
    accepted = receipt;
    if (!isCurrent() || !await access.claimRecovery(receipt) || !isCurrent()) {
      throw stale();
    }

    final session = BridgeUnlockState(
      host: host.toInt(),
      handle: receipt.sessionHandle.toInt(),
      epoch: receipt.epoch.toInt(),
      editable: true,
      selection: selection,
    );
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
      unlock: core.BridgeVaultUnlock(
        host: host,
        source: source,
        sessionHandle: receipt.sessionHandle,
        epoch: receipt.epoch,
        editable: true,
        vaultName: receipt.vaultName,
      ),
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
