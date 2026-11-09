import 'package:flutter/services.dart';

import '../src/rust/api.dart' as frb;
import '../platform/recovery_directory_access.dart';
import 'recovery_cleanup.dart';

const _maxInteger = 0x7fffffffffffffff;

PlatformException _stale() =>
    PlatformException(code: 'core_4', message: '操作已失效，请重新打开密码库');
PlatformException _unavailable() => PlatformException(
  code: 'recovery_unavailable',
  message: '暂时无法检查此前保留的修改。请重试解锁，或重新选择密码库。',
);

enum VaultRecoveryStatus { none, unsaved, alreadySaved, conflict }

/// Inspect before authenticating. Only Rust's confirmed saved disposition can
/// retire the old record and continue to ordinary unlock.
Future<VaultRecoveryStatus?> prepareRecoveryForUnlock({
  required String? selection,
  required RecoveryDirectoryAccess? readAccess,
  required RecoveryDirectoryAccess? cleanupAccess,
  required bool Function() isCurrent,
}) async {
  if (!isCurrent()) return null;
  try {
    final status = await readRecoveryState(
      selection: selection,
      access: readAccess,
      isCurrent: isCurrent,
    );
    if (!isCurrent()) return null;
    if (status != VaultRecoveryStatus.alreadySaved) return status;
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
    return isCurrent() ? VaultRecoveryStatus.none : null;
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
  } on MissingPluginException {
    // TODO: Register private recovery reads when bringing up a new host.
    throw UnimplementedError('Recovery read provider is not registered for this host');
  } on PlatformException catch (failure) {
    if (!isCurrent() || failure.code == 'core_4') throw _stale();
    throw _unavailable();
  } on UnimplementedError {
    rethrow;
  } catch (_) {
    if (!isCurrent()) throw _stale();
    throw _unavailable();
  }
  final VaultRecoveryStatus status;
  try {
    if (!isCurrent()) throw _stale();
    final maximum = BigInt.from(_maxInteger);
    if ([lease.host, lease.source, lease.registration]
        .any((identity) => identity <= BigInt.zero || identity > maximum)) {
      throw _unavailable();
    }
    status = await _queryRecoveryDisposition(
      host: lease.host,
      source: lease.source,
      registration: lease.registration,
      isCurrent: isCurrent,
    );
  } finally {
    try {
      await lease.release();
    } catch (_) {
      // A stale grant cannot alter the result of the current inspection.
    }
  }
  if (!isCurrent()) throw _stale();
  return status;
}

Future<VaultRecoveryStatus> _queryRecoveryDisposition({
  required BigInt host,
  required BigInt source,
  required BigInt registration,
  required bool Function() isCurrent,
}) async {
  if (!isCurrent()) throw _stale();
  frb.BridgeRecoveryState result;
  try {
    result = await frb.queryRecoveryState(
      hostHandle: host,
      sourceHandle: source,
      registration: registration,
    );
  } on frb.BridgeRecoveryStateError catch (error) {
    throw switch (error) {
      frb.BridgeRecoveryStateError.invalidHandle ||
      frb.BridgeRecoveryStateError.locked ||
      frb.BridgeRecoveryStateError.staleEpoch => _stale(),
      _ => _unavailable(),
    };
  } catch (_) {
    throw _unavailable();
  }
  if (!isCurrent()) throw _stale();
  if (result.host != host ||
      result.source != source ||
      result.registration != registration ||
      result.sourceEpoch <= BigInt.zero ||
      result.sourceEpoch > BigInt.from(_maxInteger)) {
    throw _unavailable();
  }
  return switch (result.disposition) {
    frb.BridgeRecoveryDisposition.none => VaultRecoveryStatus.none,
    frb.BridgeRecoveryDisposition.unsaved => VaultRecoveryStatus.unsaved,
    frb.BridgeRecoveryDisposition.alreadySaved => VaultRecoveryStatus.alreadySaved,
    frb.BridgeRecoveryDisposition.conflict => VaultRecoveryStatus.conflict,
  };
}
