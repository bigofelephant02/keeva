import 'dart:convert';

import 'package:flutter/services.dart';

import '../platform/safe_write_access.dart';
import '../src/rust/api.dart' as frb;
import 'editing_state.dart';
import 'safe_save.dart';

const _maximum = 0x7fffffffffffffff;
PlatformException _unconfirmed() => PlatformException(
  code: 'credential_unconfirmed',
  message: '无法确认主密码修改结果，请关闭后重新打开密码库核对',
);
PlatformException _stateUnavailable() => PlatformException(
  code: 'credential_state_unavailable',
  message: '无法读取当前密码库状态，请重新打开密码库后重试',
);
void _current(bool Function() current) {
  if (!current())
    throw PlatformException(code: 'core_4', message: '密码库已锁定或切换，请重新解锁');
}

bool _bounded(BigInt value) =>
    value >= BigInt.zero && value <= BigInt.from(_maximum);
Future<frb.BridgeSaveState> readSaveState(
  BridgeUnlockState session, {
  required SafeWriteAccess access,
  required bool Function() isCurrent,
}) async {
  final scope = await prepareSafeWriteScope(
    session,
    isCurrent: isCurrent,
    access: access,
  );
  try {
    final state = await frb.querySaveState(request: scope.request);
    _current(isCurrent);
    if (state.epoch != BigInt.from(session.epoch) ||
        !_bounded(state.revision) ||
        !_bounded(state.savedRevision) ||
        state.savedRevision > state.revision)
      throw _stateUnavailable();
    return state;
  } on frb.BridgeSaveError catch (error) {
    if (error == frb.BridgeSaveError.internal) throw _stateUnavailable();
    throw saveError(error);
  } on UnimplementedError {
    rethrow;
  } on PlatformException {
    rethrow;
  } catch (_) {
    throw _stateUnavailable();
  }
}

Future<int> changeMasterPasswordCandidate(
  BridgeUnlockState session,
  frb.BridgeSaveState expected,
  String password, {
  required SafeWriteAccess access,
  required bool Function() isCurrent,
}) async {
  _current(isCurrent);
  if (frb.checkMasterPasswordInput(
        bytes: utf8.encode(password).length,
        confirmationMatches: true,
      ) !=
      frb.BridgeInputCheck.valid)
    throw PlatformException(
      code: 'master_password_required',
      message: '请输入有效的新主密码',
    );
  if (expected.epoch != BigInt.from(session.epoch) ||
      !_bounded(expected.revision) ||
      !expected.isClean) {
    throw PlatformException(code: 'dirty', message: '请先保存或处理尚未写入的修改，再更改主密码');
  }
  final scope = await prepareSafeWriteScope(
    session,
    isCurrent: isCurrent,
    access: access,
  );
  final policy = await readSafeWritePolicy(access, isCurrent);
  _current(isCurrent);
  try {
    final state = await frb.changeMasterPassword(
      request: scope.request,
      expectedRevision: expected.revision,
      newPassword: password,
      policy: policy,
    );
    _current(isCurrent);
    if (state.epoch != expected.epoch ||
        state.phase != frb.BridgeSavePhase.dirty ||
        state.revision != expected.revision + BigInt.one ||
        !_bounded(state.revision) ||
        state.savedRevision != expected.savedRevision)
      throw _unconfirmed();
    return state.revision.toInt();
  } on frb.BridgeSaveError catch (error) {
    throw saveError(error);
  } on UnimplementedError {
    rethrow;
  } on PlatformException {
    rethrow;
  } catch (_) {
    throw _unconfirmed();
  }
}
