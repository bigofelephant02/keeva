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
  final state = await readSessionWriteState(session, isCurrent: isCurrent);
  if (state.dirty ||
      state.needsRecovery ||
      (requireWriter && !state.canSave) ||
      (expectedRevision != null && state.revision != expectedRevision)) {
    throw PlatformException(code: 'core_10', message: conflictMessage);
  }
  return state;
}

/// Resume only the candidate Rust recovered for this session. A caller that
/// can renew its writer must still save the same revision after renewal.
Future<void> resumeSubmittedVaultSave(
  BridgeUnlockState session, {
  required bool Function() isCurrent,
  required bool requireWriter,
  required Future<void> Function(int revision) save,
}) async {
  final state = await readSessionWriteState(session, isCurrent: isCurrent);
  if (!isCurrent()) {
    throw PlatformException(code: 'core_4', message: '恢复操作已失效，请重新打开密码库。');
  }
  if (!state.dirty || state.needsRecovery || (requireWriter && !state.canSave)) {
    throw PlatformException(code: 'core_14', message: '恢复状态已改变，请重新打开密码库核对。');
  }
  await save(state.revision.toInt());
}

String submittedSaveFailureMessage(PlatformException issue, {bool saved = false}) {
  if (saved) {
    return '上次修改已保存，但暂时无法刷新界面。${issue.message ?? '请稍后重试。'}';
  }
  if (issue.code == 'core_10') {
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
  if (!isCurrent()) return null;
  final state = await readCleanSessionWriteState(
    session,
    isCurrent: isCurrent,
    expectedRevision: expectedRevision,
    requireWriter: renewAuthorization == null,
    conflictMessage: conflictMessage,
  );
  if (state.canSave) return state;
  if (!isCurrent() || !await renewAuthorization!() || !isCurrent()) return null;
  return readCleanSessionWriteState(
    session,
    isCurrent: isCurrent,
    expectedRevision: state.revision,
    requireWriter: true,
    conflictMessage: conflictMessage,
  );
}
