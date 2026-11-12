import 'package:flutter/services.dart';

import '../src/rust/api.dart' as frb;
import '../platform/contracts.dart' show PlatformFailure, vaultAccessCanReselect;
import '../platform/recovery_directory_access.dart';
import 'recovery_cleanup.dart';

PlatformException _stale() =>
    PlatformException(code: 'core_4', message: '操作已失效，请重新打开密码库');
PlatformException _unavailable() => PlatformException(
  code: 'recovery_unavailable',
  message: '暂时无法检查此前保留的修改。请重试解锁，或重新选择密码库。',
);

typedef VaultRecoveryStatus = frb.BridgeRecoveryDisposition;

enum VaultUnlockRoute {
  ordinary(VaultRecoveryStatus.none),
  resumeSubmittedSave(VaultRecoveryStatus.unsaved),
  requirePassword(VaultRecoveryStatus.unsaved),
  externalConflict(VaultRecoveryStatus.conflict);

  const VaultUnlockRoute(this.recoveryStatus);
  final VaultRecoveryStatus recoveryStatus;
}

bool shouldRecheckUnlockRecovery(VaultRecoveryStatus status) {
  final action = frb.planUnlockRecovery(
    disposition: status,
    canAuthenticateRecovery: true,
    recheckingAuthenticationConflict: true,
  );
  return action != frb.BridgeUnlockRecoveryAction.reportAuthenticationConflict;
}

/// Inspect before authenticating. Only Rust's confirmed saved disposition can
/// retire the old record and continue to ordinary unlock.
Future<VaultUnlockRoute?> prepareRecoveryForUnlock({
  required String? selection,
  required RecoveryDirectoryAccess? readAccess,
  required RecoveryDirectoryAccess? cleanupAccess,
  required bool Function() isCurrent,
  bool canAuthenticateRecovery = true,
}) async {
  if (!isCurrent()) return null;
  try {
    final status = await readRecoveryState(
      selection: selection,
      access: readAccess,
      isCurrent: isCurrent,
    );
    if (!isCurrent()) return null;
    switch (frb.planUnlockRecovery(
      disposition: status,
      canAuthenticateRecovery: canAuthenticateRecovery,
      recheckingAuthenticationConflict: false,
    )) {
      case frb.BridgeUnlockRecoveryAction.authenticate:
        return VaultUnlockRoute.ordinary;
      case frb.BridgeUnlockRecoveryAction.resumeSubmittedSave:
        return VaultUnlockRoute.resumeSubmittedSave;
      case frb.BridgeUnlockRecoveryAction.requirePassword:
        return VaultUnlockRoute.requirePassword;
      case frb.BridgeUnlockRecoveryAction.reportExternalConflict:
        return VaultUnlockRoute.externalConflict;
      case frb.BridgeUnlockRecoveryAction.retireSavedRecord:
        break;
      case frb.BridgeUnlockRecoveryAction.reportAuthenticationConflict:
        throw StateError('Invalid recovery action for a new unlock');
    }
    try {
      await cleanupSavedRecovery(
        selection: selection,
        access: cleanupAccess,
        isCurrent: isCurrent,
      );
    } on UnimplementedError {
      rethrow;
    } catch (_) {
      if (!isCurrent()) return null;
      throw PlatformException(
        code: 'recovery_unavailable',
        message: '暂时无法确认上次修改是否已保存，请重新打开密码库后重试。',
      );
    }
    return isCurrent() ? VaultUnlockRoute.ordinary : null;
  } on UnimplementedError {
    rethrow;
  } catch (_) {
    if (!isCurrent()) return null;
    rethrow;
  }
}

/// Native supplies only a refreshed source and private-directory capability.
/// A failed inspection must never be interpreted as "no recovery record".
Future<VaultRecoveryStatus> readRecoveryState({
  required String? selection,
  required RecoveryDirectoryAccess? access,
  required bool Function() isCurrent,
}) async {
  if (selection == null || !isCurrent()) throw _stale();
  if (access == null) {
    // TODO: Supply scoped recovery reads when bringing up each host.
    throw UnimplementedError('Recovery read access is not configured for this host');
  }
  final RecoveryDirectoryLease lease;
  try {
    lease = await access(selection);
  } on PlatformException catch (failure) {
    if (!isCurrent() || failure.code == 'core_4') throw _stale();
    if (vaultAccessCanReselect(failure.code, failure.details)) rethrow;
    throw _unavailable();
  } on PlatformFailure catch (failure) {
    if (!isCurrent()) throw _stale();
    if (failure.canReselect) {
      throw PlatformException(
        code: failure.code,
        message: failure.message,
        details: failure.details,
      );
    }
    throw _unavailable();
  } on UnimplementedError {
    rethrow;
  } catch (_) {
    if (!isCurrent()) throw _stale();
    throw _unavailable();
  }
  final status = await lease.use(
    () => _queryRecoveryDisposition(lease, isCurrent),
    isCurrent: isCurrent,
    stale: _stale,
    invalidIdentity: _unavailable,
    withdrawalFailure: () => isCurrent() ? _unavailable() : _stale(),
  );
  if (!isCurrent()) throw _stale();
  return status;
}

Future<VaultRecoveryStatus> _queryRecoveryDisposition(
  RecoveryDirectoryLease lease,
  bool Function() isCurrent,
) async {
  if (!isCurrent()) throw _stale();
  frb.BridgeRecoveryState result;
  try {
    result = await frb.queryRecoveryState(
      hostHandle: lease.host,
      sourceHandle: lease.source,
      registration: lease.registration,
    );
  } on frb.BridgeRecoveryStateError catch (error) {
    throw switch (error) {
      frb.BridgeRecoveryStateError.invalidHandle ||
      frb.BridgeRecoveryStateError.locked ||
      frb.BridgeRecoveryStateError.staleEpoch => _stale(),
      _ => _unavailable(),
    };
  } on UnimplementedError {
    rethrow;
  } catch (_) {
    throw _unavailable();
  }
  if (!isCurrent()) throw _stale();
  if (!lease.matchesReceipt(
    host: result.host,
    source: result.source,
    registration: result.registration,
    sourceEpoch: result.sourceEpoch,
  )) {
    throw _unavailable();
  }
  return result.disposition;
}
