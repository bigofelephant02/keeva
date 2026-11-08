import 'package:flutter/services.dart';

import '../platform/safe_write_access.dart';
import '../src/rust/api.dart' as frb;
import 'backup_browser.dart';
import 'editing_state.dart';
import 'safe_save.dart';

PlatformException _uncertain() =>
    PlatformException(code: 'core_15', message: '文件可能已恢复，请重新打开密码库并核对内容。');

/// Restore the verified bytes through the same Rust writer and owned scope port.
/// A success receipt intentionally outlives its now-closed session; do not query
/// the old session after completion or retry this command automatically.
Future<void> restoreVerifiedBackup({
  required BridgeUnlockState session,
  required BackupReadScope read,
  required frb.BridgeBackupVerification verification,
  required BigInt expectedRevision,
  required String password,
  required SafeWriteAccess access,
  required bool Function() isCurrent,
}) => withWriteAccess(session, access, () async {
  if (!isCurrent()) throw PlatformException(code: 'core_4', message: '恢复操作已失效');
  if (read.request.hostHandle != BigInt.from(session.host) ||
      read.request.sessionHandle != BigInt.from(session.handle) ||
      read.request.epoch != BigInt.from(session.epoch) ||
      verification.registration != read.request.registration ||
      verification.sourceEpoch != read.request.sourceEpoch ||
      verification.verifiedToken <= BigInt.zero ||
      expectedRevision < BigInt.zero) {
    throw PlatformException(code: 'core_4', message: '备份选择已改变，请重新浏览并校验备份');
  }
  final scope = await prepareSafeWriteScope(
    session,
    isCurrent: isCurrent,
    access: access,
  );
  if (!isCurrent()) throw PlatformException(code: 'core_4', message: '恢复操作已失效');
  try {
    final result = await frb.restoreVerifiedBackup(
      request: scope.request,
      read: read.request,
      verifiedToken: verification.verifiedToken,
      expectedRevision: expectedRevision,
      retentionLimit: scope.policy.retentionLimit,
      password: password,
    );
    if (!isCurrent() ||
        result.host != scope.request.hostHandle ||
        result.writer != scope.request.writer ||
        result.sessionHandle != scope.request.sessionHandle ||
        result.epoch != scope.request.epoch ||
        result.readRegistration != read.request.registration ||
        result.verifiedToken != verification.verifiedToken)
      throw _uncertain();
  } on frb.BridgeBackupRestoreError catch (error) {
    throw switch (error) {
      frb.BridgeBackupRestoreError.authenticationFailed => PlatformException(
        code: 'core_5',
        message: '无法验证该备份，请使用保存时的主密码。当前版本仅支持主密码。',
      ),
      frb.BridgeBackupRestoreError.conflict => PlatformException(
        code: 'core_10',
        message: '密码库、备份文件或备份位置已改变，请重新浏览并校验备份',
      ),
      frb.BridgeBackupRestoreError.storageUnavailable => PlatformException(
        code: 'core_13',
        message: '无法访问文件，请检查磁盘空间和文件授权后重试',
      ),
      frb.BridgeBackupRestoreError.backupFailed ||
      frb.BridgeBackupRestoreError.recoveryRequired => PlatformException(
        code: 'core_14',
        message: '无法完成恢复前的安全保护，请保留当前文件并重新打开核对',
      ),
      frb.BridgeBackupRestoreError.resourceLimit => PlatformException(
        code: 'core_9',
        message: '该备份超出当前安全处理范围',
      ),
      frb.BridgeBackupRestoreError.unsupportedFormat ||
      frb.BridgeBackupRestoreError.invalidKeyFile => PlatformException(
        code: 'core_7',
        message: '当前版本无法恢复此备份，请使用兼容的解锁方式和客户端',
      ),
      frb.BridgeBackupRestoreError.invalidDatabase => PlatformException(
        code: 'core_6',
        message: '备份文件无法读取，请重新校验文件完整性',
      ),
      frb.BridgeBackupRestoreError.notFound => PlatformException(
        code: 'core_11',
        message: '备份文件或校验结果已不存在，请重新浏览',
      ),
      frb.BridgeBackupRestoreError.invalidHandle ||
      frb.BridgeBackupRestoreError.locked ||
      frb.BridgeBackupRestoreError.staleEpoch => PlatformException(
        code: 'core_4',
        message: '恢复操作已失效，请重新打开密码库',
      ),
      frb.BridgeBackupRestoreError.invalidArgument => PlatformException(
        code: 'core_1',
        message: '恢复信息无效，请重新浏览并校验备份',
      ),
      _ => _uncertain(),
    };
  } catch (_) {
    // Once dispatched, an unknown transport failure cannot prove no write.
    throw _uncertain();
  }
});
