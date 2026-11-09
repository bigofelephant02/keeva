import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart' show kDebugMode, debugPrint;

import '../src/rust/api.dart' as frb;
import '../platform/safe_write_access.dart';
import 'editing_state.dart';

const _maxTransportInteger = 0x7fffffffffffffff;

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
  final SafeWriteScope scope;
  try {
    scope = await access.scope(session);
  } on UnimplementedError {
    rethrow;
  } on MissingPluginException {
    // TODO: Register a save scope provider on hosts with writable sessions.
    throw UnimplementedError('Save scope provider is not registered for this host');
  } on PlatformException catch (error) {
    if (error.code == 'save_scope_invalid') rethrow;
    if (['stale', 'closed', 'core_2', 'core_3', 'core_4'].contains(error.code))
      throw _revoked();
    throw PlatformException(
      code: 'save_scope_unavailable',
      message: '保存权限暂时不可用，修改仍保留，请重试保存。',
    );
  } catch (_) {
    throw PlatformException(
      code: 'save_scope_unavailable',
      message: '保存权限暂时不可用，修改仍保留，请重试保存。',
    );
  }
  if (!isCurrent()) throw _revoked();
  final request = scope.request;
  final maximum = BigInt.from(_maxTransportInteger);
  if (request.hostHandle != BigInt.from(session.host) ||
      request.sessionHandle != BigInt.from(session.handle) ||
      request.epoch != BigInt.from(session.epoch) ||
      request.writer <= BigInt.zero ||
      request.writer > maximum ||
      request.registration <= BigInt.zero ||
      request.registration > maximum) {
    throw invalidSafeWriteScope();
  }
  return scope;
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
  int? expectedRevision,
  Future<bool> Function(int revision)? renewAuthorization,
}) async {
  var accepted = false;
  final frb.BridgeSaveState saved;
  try {
    saved = await withWriteAccess(session, access, () async {
      final result = await _saveAuthorizedVault(
        session,
        isCurrent: isCurrent,
        access: access,
        expectedRevision: expectedRevision,
        renewAuthorization: renewAuthorization,
      );
      accepted = true;
      return result;
    });
  } on Exception {
    if (accepted) throw _unconfirmed();
    rethrow;
  }
  if (!isCurrent()) throw _revoked();
  return saved;
}

Future<frb.BridgeSaveState> _saveAuthorizedVault(
  BridgeUnlockState session, {
  required bool Function() isCurrent,
  required SafeWriteAccess access,
  int? expectedRevision,
  Future<bool> Function(int revision)? renewAuthorization,
}) async {
  if (!isCurrent()) throw _revoked();
  if (expectedRevision == null) {
    try {
      final current = await frb.queryVaultSettings(
        hostHandle: BigInt.from(session.host),
        sessionHandle: BigInt.from(session.handle),
        epoch: BigInt.from(session.epoch),
      );
      if (current.epoch != BigInt.from(session.epoch) ||
          current.revision < BigInt.zero ||
          current.revision > BigInt.from(_maxTransportInteger))
        throw _unconfirmed();
      expectedRevision = current.revision.toInt();
    } on UnimplementedError {
      rethrow;
    } catch (_) {
      throw _unconfirmed();
    }
  }
  if (expectedRevision < 0 || expectedRevision > _maxTransportInteger)
    throw _unconfirmed();
  if (!isCurrent()) throw _revoked();
  late SafeWriteScope scope;
  try {
    scope = await prepareSafeWriteScope(
      session,
      isCurrent: isCurrent,
      access: access,
    );
  } on PlatformException catch (error) {
    // No Rust save has run at this point. Renew only this unavailable platform
    // capability, once, while keeping the original session and revision.
    if (error.code != 'save_scope_unavailable' || renewAuthorization == null)
      rethrow;
    if (!isCurrent()) throw _revoked();
    if (!await renewAuthorization(expectedRevision)) rethrow;
    if (!isCurrent()) throw _revoked();
    scope = await prepareSafeWriteScope(
      session,
      isCurrent: isCurrent,
      access: access,
    );
  }
  if (!isCurrent()) throw _revoked();
  final policy = await readSafeWritePolicy(access, isCurrent);
  if (!isCurrent()) throw _revoked();
  final frb.BridgeSaveState saved;
  if (kDebugMode) debugPrint('[save] stage=write begin');
  try {
    saved = await frb.safeSave(
      request: scope.request,
      policy: policy,
      expectedRevision: BigInt.from(expectedRevision),
    );
  } on frb.BridgeSaveError catch (error) {
    if (kDebugMode) debugPrint('[save] stage=write error=${error.name}');
    throw saveError(error);
  } on UnimplementedError {
    rethrow;
  } catch (_) {
    throw _unconfirmed();
  }
  if (kDebugMode) debugPrint('[save] stage=write completed');
  final maximum = BigInt.from(_maxTransportInteger);
  if (saved.epoch != BigInt.from(session.epoch) ||
      saved.revision != BigInt.from(expectedRevision) ||
      saved.revision > maximum ||
      saved.savedRevision < BigInt.zero ||
      saved.savedRevision > maximum ||
      saved.phase != frb.BridgeSavePhase.clean ||
      saved.revision != saved.savedRevision) {
    throw _unconfirmed();
  }
  if (!isCurrent()) throw _revoked();
  if (access is! SavedLocationRefresh) return saved;
  String? name;
  var nameVerified = false;
  (UnimplementedError, StackTrace)? missingMetadata;
  try {
    final metadata = await frb.queryVaultSettings(
      hostHandle: BigInt.from(session.host),
      sessionHandle: BigInt.from(session.handle),
      epoch: BigInt.from(session.epoch),
    );
    if (metadata.epoch == saved.epoch &&
        metadata.revision == saved.revision &&
        (metadata.name == null ||
            utf8.encode(metadata.name!).length <= 32768)) {
      name = metadata.name;
      nameVerified = true;
    }
  } on UnimplementedError catch (error, stack) {
    missingMetadata = (error, stack);
  } catch (_) {
    // A title projection failure cannot undo the already verified write.
  }
  if (!isCurrent()) throw _revoked();
  // Atomic replacement may invalidate the old file bookmark even when the
  // title cannot be read. Native separately proves this exact saved revision.
  bool refreshed;
  try {
    refreshed = await access.refresh(
      session,
      writer: scope.request.writer.toInt(),
      revision: saved.revision.toInt(),
      name: name,
      nameVerified: nameVerified,
    );
  } on Exception {
    refreshed = false;
  }
  if (!refreshed && kDebugMode) {
    // The write is confirmed. Only future access to its location is affected.
    debugPrint('[save] stage=location_refresh unavailable');
  }
  if (missingMetadata case (final error, final stack)) {
    Error.throwWithStackTrace(error, stack);
  }
  if (!isCurrent()) throw _revoked();
  return saved;
}


Future<T> withWriteAccess<T>(
  BridgeUnlockState session,
  SafeWriteAccess access,
  Future<T> Function() run,
) async {
  var completed = false;
  try {
    final result = await run();
    completed = true;
    return result;
  } finally {
    try {
      await closeWriteAccess(session, access);
    } on Exception {
      // Preserve the operation's failure, especially an uncertain commit.
      if (completed) rethrow;
    }
  }
}

Future<void> closeWriteAccess(BridgeUnlockState session, SafeWriteAccess access) =>
    access.close(session);
