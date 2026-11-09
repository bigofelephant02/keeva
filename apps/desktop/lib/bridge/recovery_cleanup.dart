import 'package:flutter/services.dart';

import '../platform/recovery_directory_access.dart';
import '../src/rust/api.dart' as frb;

const _maxInteger = 0x7fffffffffffffff;
bool _identity(BigInt value) =>
    value > BigInt.zero && value <= BigInt.from(_maxInteger);
PlatformException _invalidScope() =>
    PlatformException(code: 'core_1', message: '无法确认文件授权，请重新打开密码库');
PlatformException _uncertain() =>
    PlatformException(code: 'core_15', message: '无法确认恢复记录的清理结果，请重新打开密码库后核对。');

/// Retire a redundant encrypted draft in Rust without transmitting credentials.
/// Native only lends the persisted same-directory grant and private scope.
Future<void> cleanupSavedRecovery({
  required String? selection,
  required RecoveryDirectoryAccess? access,
  required bool Function() isCurrent,
}) async {
  if (!isCurrent() || selection == null) {
    throw PlatformException(code: 'core_4', message: '操作已失效，请重新打开密码库');
  }
  if (access == null) {
    // TODO: Supply scoped recovery cleanup when bringing up each host.
    throw UnimplementedError('Recovery cleanup access is not configured for this host');
  }
  final RecoveryDirectoryLease lease;
  try {
    lease = await access(selection);
  } on MissingPluginException {
    // TODO: Register scoped cleanup when bringing up a new host.
    throw UnimplementedError('Recovery cleanup provider is not registered for this host');
  }
  try {
    if (!isCurrent()) {
      throw PlatformException(code: 'core_4', message: '操作已失效，请重新打开密码库');
    }
    if (!_identity(lease.host) ||
        !_identity(lease.source) ||
        !_identity(lease.registration))
      throw _invalidScope();
    await _cleanupWithScope(lease, isCurrent);
  } finally {
    try {
      await lease.release();
    } catch (_) {
      // The exact source may already have been retired.
    }
  }
  if (!isCurrent()) throw _uncertain();
}

Future<void> _cleanupWithScope(
  RecoveryDirectoryLease lease,
  bool Function() isCurrent,
) async {
  final host = lease.host,
      source = lease.source,
      registration = lease.registration;
  try {
    final result = await frb.cleanupSavedRecovery(
      hostHandle: host,
      sourceHandle: source,
      registration: registration,
    );
    if (!isCurrent() ||
        result.host != host ||
        result.source != source ||
        result.registration != registration ||
        result.sourceEpoch <= BigInt.zero ||
        result.sourceEpoch > BigInt.from(_maxInteger)) {
      throw _uncertain();
    }
  } on frb.BridgeRecoveryCleanupError catch (error) {
    throw switch (error) {
      frb.BridgeRecoveryCleanupError.conflict => PlatformException(
        code: 'core_10',
        message: '文件或保留的修改已改变，请重新打开密码库核对',
      ),
      frb.BridgeRecoveryCleanupError.invalidHandle ||
      frb.BridgeRecoveryCleanupError.locked ||
      frb.BridgeRecoveryCleanupError.staleEpoch => PlatformException(
        code: 'core_4',
        message: '操作已失效，请重新打开密码库',
      ),
      frb.BridgeRecoveryCleanupError.notFound => PlatformException(
        code: 'core_11',
        message: '文件或保留的修改不可用，请重新打开密码库核对',
      ),
      frb.BridgeRecoveryCleanupError.resourceLimit => PlatformException(
        code: 'core_9',
        message: '保留的修改超出当前安全处理范围',
      ),
      frb.BridgeRecoveryCleanupError.storageUnavailable => PlatformException(
        code: 'core_13',
        message: '无法访问文件，请检查磁盘和文件权限后重试',
      ),
      frb.BridgeRecoveryCleanupError.recoveryRequired => PlatformException(
        code: 'core_14',
        message: '保留的修改需要恢复，请重新打开密码库核对',
      ),
      frb.BridgeRecoveryCleanupError.invalidArgument => PlatformException(
        code: 'core_1',
        message: '清理信息无效，请重新打开密码库',
      ),
      _ => _uncertain(),
    };
  } catch (_) {
    throw _uncertain();
  }
}
