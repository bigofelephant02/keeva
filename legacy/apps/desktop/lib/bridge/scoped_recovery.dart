import 'package:flutter/services.dart';

import '../platform/contracts.dart'
    show PlatformFailure, vaultAccessCanReselect;
import '../platform/recovery_directory_access.dart';
import '../src/rust/api.dart' as frb;

/// Binds exact OS directory grants and presents the result selected by Core.
Future<frb.BridgeRecoveryDisposition?> scopedRecovery(
  frb.BridgeRecoveryDirectoryTask task,
  String? selection,
  RecoveryDirectoryAccess? access,
  bool Function() current,
) async {
  RecoveryDirectoryLease? lease;
  UnimplementedError? missing;
  PlatformException? borrowError;
  try {
    return await frb.runScopedRecovery(
      task: task,
      selection: selection,
      current: current,
      needsRefresh: access?.refresh != null,
      refresh: (selected) async {
        try {
          await access!.refresh!(selected);
          return const frb.BridgeRecoveryDirectoryBorrow(canReselect: false);
        } on UnimplementedError catch (error) {
          missing = error;
        } on PlatformException catch (error) {
          borrowError = error;
        } catch (_) {
          borrowError = PlatformException(code: 'recovery_unavailable');
        }
        final error = borrowError;
        return frb.BridgeRecoveryDirectoryBorrow(
          error: error?.code ?? 'unavailable',
          canReselect:
              error != null &&
              vaultAccessCanReselect(error.code, error.details),
        );
      },
      borrow: (selected) async {
        try {
          if (access == null) {
            // TODO: Supply a directory capability when bringing up this host.
            throw UnimplementedError(
              'Recovery directory access is not configured',
            );
          }
          final value = lease = await access.borrow(selected);
          return frb.BridgeRecoveryDirectoryBorrow(
            grant: frb.BridgeRecoveryDirectoryGrant(
              host: value.host,
              source: value.source,
              registration: value.registration,
              selection: value.selection,
            ),
            canReselect: false,
          );
        } on PlatformFailure catch (error) {
          borrowError = PlatformException(
            code: error.code,
            message: error.message,
            details: error.details,
          );
        } on PlatformException catch (error) {
          borrowError = error;
        } on UnimplementedError catch (error) {
          missing = error;
        } catch (_) {
          borrowError = PlatformException(code: 'recovery_unavailable');
        }
        final error = borrowError;
        return frb.BridgeRecoveryDirectoryBorrow(
          error: error?.code ?? 'unavailable',
          canReselect:
              error != null &&
              vaultAccessCanReselect(error.code, error.details),
        );
      },
      release: () async {
        try {
          await lease!.release();
          return true;
        } catch (_) {
          // Core must classify an unconfirmed release after a possible mutation.
          return false;
        }
      },
    );
  } on frb.BridgeRecoveryDirectoryError catch (error) {
    if (error == frb.BridgeRecoveryDirectoryError.borrowFailed ||
        error == frb.BridgeRecoveryDirectoryError.unavailable) {
      if (missing case final unavailable?) throw unavailable;
    }
    final (code, message) = switch (error) {
      frb.BridgeRecoveryDirectoryError.borrowFailed when borrowError != null =>
        throw borrowError!,
      frb.BridgeRecoveryDirectoryError.stale => ('core_4', '操作已失效，请重新打开密码库'),
      frb.BridgeRecoveryDirectoryError.invalidScope => (
        'core_1',
        '无法确认文件授权，请重新打开密码库',
      ),
      frb.BridgeRecoveryDirectoryError.uncertain => (
        'core_15',
        '无法确认恢复记录的清理结果，请重新打开密码库后核对。',
      ),
      frb.BridgeRecoveryDirectoryError.unlockUnavailable => (
        'recovery_unavailable',
        '暂时无法确认上次修改是否已保存，请重新打开密码库后重试。',
      ),
      frb.BridgeRecoveryDirectoryError.conflict => (
        'core_10',
        '文件或保留的修改已改变，请重新打开密码库核对',
      ),
      frb.BridgeRecoveryDirectoryError.notFound => (
        'core_11',
        '文件或保留的修改不可用，请重新打开密码库核对',
      ),
      frb.BridgeRecoveryDirectoryError.resourceLimit => (
        'core_9',
        '保留的修改超出当前安全处理范围',
      ),
      frb.BridgeRecoveryDirectoryError.storageUnavailable => (
        'core_13',
        '无法访问文件，请检查磁盘和文件权限后重试',
      ),
      frb.BridgeRecoveryDirectoryError.recoveryRequired => (
        'core_14',
        '保留的修改需要恢复，请重新打开密码库核对',
      ),
      _ => ('recovery_unavailable', '暂时无法检查此前保留的修改。请重试解锁，或重新选择密码库。'),
    };
    throw PlatformException(code: code, message: message);
  }
}
