import 'package:flutter/services.dart';

import '../src/rust/api.dart' as frb;

const _platform = MethodChannel('dev.keeplune/core');
const _maxInteger = 0x7fffffffffffffff;
bool _identity(Object? value) =>
    value is int && value > 0 && value <= _maxInteger;
PlatformException _uncertain() =>
    PlatformException(code: 'core_15', message: '无法确认恢复记录的清理结果，请重新打开密码库后核对。');

/// Retire a redundant encrypted draft in Rust without transmitting credentials.
/// Native only lends the persisted same-directory grant and private scope.
Future<void> cleanupSavedRecovery({
  required String? selection,
  required bool Function() isCurrent,
}) async {
  if (!isCurrent() || selection == null) {
    throw PlatformException(code: 'core_4', message: '操作已失效，请重新打开密码库');
  }
  final scope = await _platform.invokeMapMethod<String, dynamic>(
    'prepareCleanupRecoveryScope',
    {'selection': selection},
  );
  if (scope == null || !_identity(scope['registration'])) {
    throw PlatformException(code: 'core_1', message: '无法确认文件授权，请重新打开密码库');
  }
  final registration = scope['registration'] as int;
  try {
    if (!_identity(scope['host']) || !_identity(scope['source'])) {
      throw PlatformException(code: 'core_1', message: '无法确认文件授权，请重新打开密码库');
    }
    final host = scope['host'] as int, source = scope['source'] as int;
    if (!isCurrent() || scope['selection'] != selection) {
      throw PlatformException(code: 'core_4', message: '操作已失效，请重新打开密码库');
    }
    await cleanupSavedRecoveryWithScope(
      host: BigInt.from(host),
      source: BigInt.from(source),
      registration: BigInt.from(registration),
      isCurrent: isCurrent,
    );
  } finally {
    // A late close only withdraws this exact registration, never a newer source.
    try {
      await _platform.invokeMethod<bool>('closeCleanupRecoveryScope', {
        'registration': registration,
      });
    } catch (_) {
      /* Source reset may already have withdrawn the capability. */
    }
  }
}


Future<void> cleanupSavedRecoveryWithScope({
  required BigInt host,
  required BigInt source,
  required BigInt registration,
  required bool Function() isCurrent,
}) async {
  if (!isCurrent()) {
    throw PlatformException(code: 'core_4', message: '操作已失效，请重新打开密码库');
  }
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
