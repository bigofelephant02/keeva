import 'package:flutter/services.dart';

import '../src/rust/api.dart' as frb;
import 'editing_state.dart';

Future<frb.BridgeSessionWriteState> readSessionWriteState(
  BridgeUnlockState session, {
  required bool Function() isCurrent,
}) async {
  PlatformException stale() =>
      PlatformException(code: 'core_4', message: '密码库状态已改变，请重新打开');
  if (!isCurrent()) throw stale();
  try {
    final value = await frb.querySessionWriteState(
      hostHandle: BigInt.from(session.host),
      sessionHandle: BigInt.from(session.handle),
      epoch: BigInt.from(session.epoch),
    );
    if (!isCurrent() || value.epoch != BigInt.from(session.epoch))
      throw stale();
    if (value.revision < BigInt.zero ||
        value.revision > BigInt.from(0x7fffffffffffffff) ||
        (value.canSave && value.readOnlyReasons.isNotEmpty))
      throw StateError('Invalid state response');
    return value;
  } on UnimplementedError {
    rethrow;
  } on PlatformException {
    rethrow;
  } on frb.BridgeReadError catch (e) {
    if ({
      frb.BridgeReadError.locked,
      frb.BridgeReadError.staleEpoch,
      frb.BridgeReadError.invalidHandle,
      frb.BridgeReadError.conflict,
    }.contains(e))
      throw stale();
    throw PlatformException(code: 'state', message: '无法读取密码库状态，请重试');
  } catch (_) {
    throw PlatformException(code: 'state', message: '无法读取密码库状态，请重试');
  }
}

Future<frb.BridgeSessionWriteState> readCleanSessionWriteState(
  BridgeUnlockState session, {
  required bool Function() isCurrent,
  BigInt? expectedRevision,
  bool requireWriter = false,
  required String conflictMessage,
}) async {
  PlatformException stale() =>
      PlatformException(code: 'core_4', message: '密码库状态已改变，请重新打开');
  if (!isCurrent()) throw stale();
  try {
    final state = await frb.queryCleanSessionWriteState(
      hostHandle: BigInt.from(session.host),
      sessionHandle: BigInt.from(session.handle),
      epoch: BigInt.from(session.epoch),
      expectedRevision: expectedRevision,
      requireWriter: requireWriter,
    );
    if (!isCurrent()) throw stale();
    return state;
  } on frb.BridgeReadError catch (error) {
    if (error == frb.BridgeReadError.conflict) {
      throw PlatformException(code: 'core_10', message: conflictMessage);
    }
    if (error == frb.BridgeReadError.locked ||
        error == frb.BridgeReadError.staleEpoch ||
        error == frb.BridgeReadError.invalidHandle) throw stale();
    throw PlatformException(code: 'state', message: '无法读取密码库状态，请重试');
  }
}

String submittedSaveFailureMessage(PlatformException issue, {bool saved = false}) {
  if (saved) {
    return '上次修改已保存，但暂时无法刷新界面。${issue.message ?? '请稍后重试。'}';
  }
  if (issue.code == 'external_modification') {
    return '已找回上次修改，但文件随后被其他应用更新，未覆盖原文件。修改仍保留。';
  }
  if (issue.code == 'core_15' || issue.code == 'save_unconfirmed') {
    return '已找回上次修改，但暂时无法确认保存结果。内容仍保留，请稍后重试。';
  }
  return '已找回上次修改，但暂时无法保存。${issue.message ?? '请稍后重试。'} 内容仍保留。';
}

/// Acquires write authority for the exact clean revision observed before the
/// system prompt. A revoked command or a refused grant never reaches a write.
Future<frb.BridgeSessionWriteState?> authorizeCleanSessionWrite(
  BridgeUnlockState session, {
  required bool Function() isCurrent,
  BigInt? expectedRevision,
  Future<bool> Function()? renewAuthorization,
  required String conflictMessage,
}) async {
  Object? renewalFailure;
  try {
    final state = await frb.authorizeCleanSessionWrite(
      hostHandle: BigInt.from(session.host),
      sessionHandle: BigInt.from(session.handle),
      epoch: BigInt.from(session.epoch),
      expectedRevision: expectedRevision,
      canRenew: renewAuthorization != null,
      renew: () async {
        try {
          return await renewAuthorization!();
        } catch (error) {
          renewalFailure = error;
          return false;
        }
      },
      isCurrent: () async => isCurrent(),
    );
    if (renewalFailure != null && isCurrent()) throw renewalFailure!;
    return isCurrent() ? state : null;
  } on frb.BridgeReadError catch (error) {
    if (error == frb.BridgeReadError.conflict) {
      throw PlatformException(code: 'core_10', message: conflictMessage);
    }
    if ({
      frb.BridgeReadError.locked,
      frb.BridgeReadError.staleEpoch,
      frb.BridgeReadError.invalidHandle,
    }.contains(error)) {
      throw PlatformException(code: 'core_4', message: '密码库状态已改变，请重新打开');
    }
    throw PlatformException(code: 'state', message: '无法读取密码库状态，请重试');
  }
}
