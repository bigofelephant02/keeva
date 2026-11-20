import 'package:flutter/services.dart';

import '../src/rust/api.dart' as frb;
import '../platform/safe_write_access.dart';
import 'editing_state.dart';
import 'editing_authorization.dart' show WorkspaceGrantPort;
import '../platform/editing_authorization_access.dart';

const _maxTransportInteger = 0x7fffffffffffffff;

extension ConfirmedSaveState on frb.BridgeSaveState {
  bool get isClean =>
      phase == frb.BridgeSavePhase.clean && revision == savedRevision;
}

bool _positive(Object? value) =>
    value is int && value > 0 && value <= _maxTransportInteger;

PlatformException _revoked() =>
    PlatformException(code: 'core_4', message: '保存操作已失效，请重新解锁密码库');
PlatformException _unconfirmed() =>
    PlatformException(code: 'save_unconfirmed', message: '无法确认保存结果，请重新打开密码库核对');

PlatformException saveError(frb.BridgeSaveError error) => switch (error) {
  frb.BridgeSaveError.invalidArgument => PlatformException(
    code: 'core_1',
    message: '保存参数无效，请重新打开密码库',
  ),
  frb.BridgeSaveError.invalidHandle => PlatformException(
    code: 'core_2',
    message: '密码库已关闭，请重新打开',
  ),
  frb.BridgeSaveError.locked => PlatformException(
    code: 'core_3',
    message: '密码库已锁定，请重新解锁',
  ),
  frb.BridgeSaveError.staleEpoch => _revoked(),
  frb.BridgeSaveError.unsupportedFormat => PlatformException(
    code: 'core_7',
    message: '当前密码库不支持安全保存',
  ),
  frb.BridgeSaveError.conflict => PlatformException(
    code: 'core_10',
    message: '保存状态已改变，请刷新后重试。',
  ),
  frb.BridgeSaveError.externalModification => PlatformException(
    code: 'external_modification',
    message: '密码库文件已改变，不能覆盖，请处理保存冲突',
  ),
  frb.BridgeSaveError.notFound => PlatformException(
    code: 'core_11',
    message: '密码库文件已不存在，请重新选择保存位置',
  ),
  frb.BridgeSaveError.resourceLimit => PlatformException(
    code: 'core_9',
    message: '密码库内容超出当前可处理范围',
  ),
  frb.BridgeSaveError.storageUnavailable => PlatformException(
    code: 'core_13',
    message: '无法保存密码库，请检查空间与权限后重试',
  ),
  frb.BridgeSaveError.recoveryRequired => PlatformException(
    code: 'core_14',
    message: '发现未完成的保存，请重新打开密码库并恢复',
  ),
  frb.BridgeSaveError.backupFailed => PlatformException(
    code: 'backup',
    message: '无法创建备份，未执行保存。请检查备份位置、磁盘连接、空间与权限后重试保存。',
  ),
  frb.BridgeSaveError.commitUncertain => PlatformException(
    code: 'core_15',
    message: '文件可能已更新，请重新打开密码库核对，不要重复提交修改',
  ),
  frb.BridgeSaveError.internal => PlatformException(
    code: 'core_255',
    message: '无法完成保存，请重新打开密码库核对',
  ),
};

/// Rust performs the save and backup transaction. Native only lends the exact
/// existing scope identity and refreshes optional location metadata afterwards.
/// An unavailable scope is known to precede the Rust save call. Unknown save
/// results and invalid scope replies never qualify for automatic write retry.
Future<SafeWriteScope> prepareSafeWriteScope(
  BridgeUnlockState session, {
  required bool Function() isCurrent,
  required SafeWriteAccess access,
}) async {
  if (!isCurrent()) throw _revoked();
  if (!_positive(session.host) ||
      !_positive(session.handle) ||
      !_positive(session.epoch)) {
    throw PlatformException(code: 'core_1', message: '保存会话无效，请重新打开密码库');
  }
  if (!session.editable) throw saveError(frb.BridgeSaveError.unsupportedFormat);
  final request = await openPreparedWriteScope(
    session,
    isCurrent: isCurrent,
    open: () async => (await access.scope(session)).request,
  );
  return SafeWriteScope(request: request);
}

Future<frb.BridgeSafeSaveRequest> openPreparedWriteScope(
  BridgeUnlockState session, {
  required bool Function() isCurrent,
  required Future<frb.BridgeSafeSaveRequest> Function() open,
}) async {
  UnimplementedError? unavailable;
  final reply = await frb.prepareSessionWriteScope(
    scope: attachmentRetirementScope(session),
    current: isCurrent,
    open: () async {
      try {
        return frb.BridgeSaveScopeReply(request: await open());
      } on UnimplementedError catch (error) {
        unavailable = error;
        return const frb.BridgeSaveScopeReply(failure: 'unavailable');
      } on MissingPluginException {
        // TODO: Register a save scope provider on hosts with writable sessions.
        unavailable = UnimplementedError(
          'Save scope provider is not registered for this host',
        );
        return const frb.BridgeSaveScopeReply(failure: 'unavailable');
      } on PlatformException catch (error) {
        return frb.BridgeSaveScopeReply(failure: error.code);
      } catch (_) {
        return const frb.BridgeSaveScopeReply(failure: 'save_scope_unavailable');
      }
    },
  );
  if (reply.request case final request?) return request;
  if (reply.failure == 'unavailable' && unavailable != null) throw unavailable!;
  throw switch (reply.failure) {
    'stale' || 'closed' || 'core_2' || 'core_3' || 'core_4' => _revoked(),
    'save_scope_invalid' => invalidSafeWriteScope(),
    'attachment_unavailable' => PlatformException(
      code: 'attachment_unavailable',
      message: '无法完成上次附件暂存的清理，请重试。',
    ),
    _ => PlatformException(
      code: 'save_scope_unavailable',
      message: '保存权限暂时不可用，修改仍保留，请重试保存。',
    ),
  };
}

Future<frb.BridgeSafeSavePolicy> readSafeWritePolicy(
  SafeWriteAccess access,
  bool Function() isCurrent,
) async {
  if (!isCurrent()) throw _revoked();
  final policy = await access.readPolicy();
  if (!isCurrent()) throw _revoked();
  if (policy.retentionLimit < 1 || policy.retentionLimit > 0xffffffff) {
    throw PlatformException(code: 'preferences', message: '备份保留数量无效，请检查应用设置。');
  }
  return policy;
}

Future<frb.BridgeSaveState> safeSaveVault(
  BridgeUnlockState session, {
  required bool Function() isCurrent,
  required SafeWriteAccess access,
  required int expectedRevision,
  EditingAuthorizationAccess? grant,
}) async {
  Object? unavailable;
  final grants = WorkspaceGrantPort(grant, session);
  final result = await frb.runSaveHandoff(
    host: BigInt.from(session.host),
    session: BigInt.from(session.handle),
    epoch: BigInt.from(session.epoch),
    revision: BigInt.from(expectedRevision),
    scope: () async {
      try {
        return frb.BridgeSaveScopeReply(
          request: (await access.scope(session)).request,
        );
      } on UnimplementedError catch (error) {
        unavailable = error;
        return const frb.BridgeSaveScopeReply(failure: 'unavailable');
      } on PlatformException catch (error) {
        return frb.BridgeSaveScopeReply(failure: error.code);
      } catch (_) {
        return const frb.BridgeSaveScopeReply(
          failure: 'save_scope_unavailable',
        );
      }
    },
    policy: () async {
      try {
        return await access.readPolicy();
      } on UnimplementedError catch (error) {
        unavailable = error;
        return null;
      } catch (_) {
        return null;
      }
    },
    selection: grant == null ? null : session.selection,
    selectGrant: grants.select,
    adoptGrant: grants.adopt,
    closeGrant: grants.close,
    refresh: (writer, revision) async {
      final Object value = access;
      if (value is! SavedLocationRefresh) return true;
      try {
        return await value.refresh(
          session,
          writer: writer.toInt(),
          revision: revision.toInt(),
        );
      } catch (_) {
        return false;
      }
    },
    close: () async {
      try {
        await access.close(session);
        return true;
      } catch (_) {
        return false;
      }
    },
    isCurrent: isCurrent,
  );
  if (const {'save_scope_unavailable', 'preferences'}.contains(result.failure)) {
    final missing = unavailable ?? grants.unavailable;
    if (missing != null) throw missing;
  }
  if (result.error case final error?) throw saveError(error);
  if (result.saved case final saved?) return saved;
  throw switch (result.failure) {
    'core_4' => _revoked(),
    'core_10' => saveError(frb.BridgeSaveError.conflict),
    'core_14' => saveError(frb.BridgeSaveError.recoveryRequired),
    'save_grant_unconfirmed' => PlatformException(
      code: result.failure!, message: '无法确认保存授权，请重新打开密码库后核对。',
    ),
    'save_authorization' => PlatformException(
      code: 'save_authorization',
      message: '尚未获得保存权限，修改已保留。',
    ),
    'save_scope_invalid' => invalidSafeWriteScope(),
    'save_scope_unavailable' => PlatformException(
      code: 'save_scope_unavailable',
      message: '保存权限暂时不可用，修改仍保留，请重试保存。',
    ),
    'preferences' => PlatformException(
      code: 'preferences',
      message: '无法读取保存设置，请重试。',
    ),
    _ => _unconfirmed(),
  };
}

Future<T> withWriteAccess<T>(
  BridgeUnlockState session,
  SafeWriteAccess access,
  Future<T> Function() run,
) async {
  late T value;
  late (Object, StackTrace) operationError, releaseError;
  final outcome = await frb.withWriteScope(
    operation: () async {
      try {
        value = await run();
        return true;
      } catch (error, trace) {
        operationError = (error, trace);
        return false;
      }
    },
    release: () async {
      try {
        await closeWriteAccess(session, access);
        return true;
      } catch (error, trace) {
        releaseError = (error, trace);
        return false;
      }
    },
  );
  switch (outcome) {
    case frb.BridgeWriteScopeOutcome.completed:
      return value;
    case frb.BridgeWriteScopeOutcome.operationFailed:
      Error.throwWithStackTrace(operationError.$1, operationError.$2);
    case frb.BridgeWriteScopeOutcome.releaseFailed:
      Error.throwWithStackTrace(releaseError.$1, releaseError.$2);
  }
}

Future<void> closeWriteAccess(
  BridgeUnlockState session,
  SafeWriteAccess access,
) => access.close(session);
