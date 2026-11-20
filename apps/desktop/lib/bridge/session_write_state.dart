import 'package:flutter/services.dart';

import '../src/rust/api.dart' as frb;
import 'editing_state.dart';
import 'editing_authorization.dart' show WorkspaceGrantPort;
import '../platform/editing_authorization_access.dart';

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

/// Passes the current writer capability to the shared mutation preflight.
Future<frb.BridgeWorkspaceWriteGrant> prepareWorkspaceMutation(
  BridgeUnlockState session, {
  required bool Function() isCurrent,
  BigInt? expectedRevision,
  required bool requireClean,
  EditingAuthorizationAccess? grant,
  required String conflictMessage,
}) async {
  final ports = WorkspaceGrantPort(grant, session);
  try {
    return await frb.prepareWorkspaceMutation(
      hostHandle: BigInt.from(session.host),
      sessionHandle: BigInt.from(session.handle),
      epoch: BigInt.from(session.epoch),
      expectedRevision: expectedRevision,
      requireClean: requireClean,
      selection: grant == null ? null : session.selection,
      selectGrant: ports.select,
      adoptGrant: ports.adopt,
      closeGrant: ports.close,
      isCurrent: () async => isCurrent(),
    );
  } on frb.BridgeWorkspaceGrantError catch (error) {
    if (error == frb.BridgeWorkspaceGrantError.unavailable && ports.unavailable != null) throw ports.unavailable!;
    throw workspaceGrantException(error, conflictMessage);
  }
}

PlatformException workspaceGrantException(frb.BridgeWorkspaceGrantError error, String conflictMessage) {
    final (code, message) = switch (error) {
      frb.BridgeWorkspaceGrantError.denied => ('save_authorization', '尚未获得保存权限，修改已保留。'),
      frb.BridgeWorkspaceGrantError.revoked => ('core_4', '密码库状态已改变，请重新打开'),
      frb.BridgeWorkspaceGrantError.conflict => ('core_10', conflictMessage),
      frb.BridgeWorkspaceGrantError.externalModification => ('external_modification', '原文件已经改变，请重新打开核对。'),
      frb.BridgeWorkspaceGrantError.recovery => ('core_14', '请重新打开密码库，核对上次保存结果。'),
      frb.BridgeWorkspaceGrantError.unavailable => ('save_scope_unavailable', '暂时无法访问文件，请检查文件夹权限。'),
      frb.BridgeWorkspaceGrantError.uncertain => ('save_grant_unconfirmed', '无法确认保存授权，请重新打开密码库后核对。'),
    };
    return PlatformException(code: code, message: message);
}


/// Bind the window's displayed session and capability receipts to the shared
/// Rust departure flow. Only already submitted changes can be saved here.
Future<bool> finishSubmittedWindowSave({
  required BridgeUnlockState? session,
  required bool workspaceAvailable,
  required bool Function() current,
  int? expectedRevision,
  bool? recoveryCanRenew,
  void Function(frb.BridgeSessionWriteState)? observe,
  Future<bool> Function(int revision)? save,
  Future<void> Function(bool Function())? conflict,
}) async {
  Object? failure;
  StackTrace? trace;
  try {
    final result = await frb.finishSubmittedSave(
      scope: session == null ? null : frb.BridgeEditingSessionIdentity(
        host: BigInt.from(session.host), session: BigInt.from(session.handle), epoch: BigInt.from(session.epoch),
      ),
      workspaceAvailable: workspaceAvailable, isCurrent: current,
      recoveryCanRenew: recoveryCanRenew,
      expectedRevision: expectedRevision == null ? null : BigInt.from(expectedRevision),
      observe: (state) {
        if (!current()) return false;
        observe?.call(state);
        return true;
      },
      save: (revision) async {
        try {
          return await save!(revision.toInt())
              ? frb.BridgeSubmittedSaveResult.complete : frb.BridgeSubmittedSaveResult.cancelled;
        } catch (error, stack) {
          failure = error;
          trace = stack;
          return error is PlatformException && error.code == 'external_modification'
              ? frb.BridgeSubmittedSaveResult.conflict : frb.BridgeSubmittedSaveResult.failed;
        }
      },
      conflict: () async {
        if (conflict == null || !current()) return false;
        try {
          await conflict(current);
          return true;
        } catch (error, stack) {
          failure = error;
          trace = stack;
          return false;
        }
      },
    );
    switch (result) {
      case frb.BridgeSubmittedSaveResult.complete: return current();
      case frb.BridgeSubmittedSaveResult.cancelled: return false;
      case frb.BridgeSubmittedSaveResult.conflict:
      case frb.BridgeSubmittedSaveResult.failed:
        if (failure != null) Error.throwWithStackTrace(failure!, trace!);
        throw PlatformException(code: 'core_15', message: '无法确认修改已保存，请重新打开核对。');
    }
  } on frb.BridgeReadError catch (error) {
    throw switch (error) {
      frb.BridgeReadError.conflict =>
        PlatformException(code: 'core_10', message: '条目已改变，请刷新后重试'),
      frb.BridgeReadError.recoveryRequired =>
        PlatformException(code: 'core_14', message: recoveryCanRenew == null
          ? '上次修改仍需恢复，请锁定后重新解锁密码库。'
          : '恢复状态已改变，请重新打开密码库核对。'),
      frb.BridgeReadError.commitUncertain =>
        PlatformException(code: 'core_15', message: '无法确认修改已保存，请重新打开核对。'),
      _ => PlatformException(code: 'core_4', message: '密码库状态已改变，请重新打开。'),
    };
  }
}
