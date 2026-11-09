import 'package:flutter/services.dart';

import '../platform/safe_write_access.dart';
import '../src/rust/api.dart' as frb;
import 'editing_state.dart';
import 'safe_save.dart';

const _maximum = 0x7fffffffffffffff;
PlatformException _unconfirmed() =>
    PlatformException(code: 'undo_unconfirmed', message: '无法确认撤销状态，请重新打开密码库核对');
void _current(bool Function() current) {
  if (!current())
    throw PlatformException(code: 'core_4', message: '密码库已锁定或切换，请重新解锁');
}

bool _bounded(BigInt value) =>
    value >= BigInt.zero && value <= BigInt.from(_maximum);
String structuralActionTitle(frb.BridgeStructuralActionKind? kind) =>
    switch (kind) {
      frb.BridgeStructuralActionKind.entryMove => '移动条目',
      frb.BridgeStructuralActionKind.entryTags => '修改标签',
      frb.BridgeStructuralActionKind.entryTrash => '移入回收站',
      frb.BridgeStructuralActionKind.entryRestore => '恢复条目',
      frb.BridgeStructuralActionKind.entryCopy => '复制条目',
      frb.BridgeStructuralActionKind.groupCreate => '新建分组',
      frb.BridgeStructuralActionKind.groupRename => '修改分组',
      frb.BridgeStructuralActionKind.groupMove => '移动分组',
      frb.BridgeStructuralActionKind.groupTrash => '分组移入回收站',
      frb.BridgeStructuralActionKind.groupRestore => '恢复分组',
      frb.BridgeStructuralActionKind.batch => '批量操作',
      null => '',
    };
Future<frb.BridgeStructuralHistory> readStructuralHistory(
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
    final state = await frb.queryStructuralHistory(request: scope.request);
    _current(isCurrent);
    if (state.epoch != BigInt.from(session.epoch) ||
        !_bounded(state.revision) ||
        !_bounded(state.savedRevision) ||
        !_bounded(state.cursor) ||
        state.savedRevision > state.revision ||
        state.undoCount < 0 ||
        state.undoCount > 0xffffffff ||
        state.redoCount < 0 ||
        state.redoCount > 0xffffffff ||
        (state.canUndo && (state.undoKind == null || state.undoCount == 0)) ||
        (state.canRedo && (state.redoKind == null || state.redoCount == 0)))
      throw _unconfirmed();
    return state;
  } on frb.BridgeSaveError catch (error) {
    if (error == frb.BridgeSaveError.conflict)
      throw PlatformException(
        code: 'core_10',
        message: '撤销记录或密码库状态已改变，请刷新后重试；如文件在外部修改，请先处理保存冲突',
      );
    throw saveError(error);
  } on UnimplementedError {
    rethrow;
  } on PlatformException {
    rethrow;
  } catch (_) {
    throw _unconfirmed();
  }
}

Future<int> executeStructuralHistory(
  BridgeUnlockState session,
  frb.BridgeStructuralHistory expected,
  frb.BridgeStructuralHistoryDirection direction, {
  required SafeWriteAccess access,
  required bool Function() isCurrent,
}) async {
  _current(isCurrent);
  if (expected.blocked == frb.BridgeStructuralHistoryBlocked.commitUncertain) {
    throw PlatformException(
      code: 'core_15',
      message: '保存结果需要检查，请重新打开密码库核对，不要重复撤销或重做',
    );
  }
  if (expected.epoch != BigInt.from(session.epoch) ||
      expected.pending ||
      expected.blocked != frb.BridgeStructuralHistoryBlocked.none ||
      !(direction == frb.BridgeStructuralHistoryDirection.undo
          ? expected.canUndo
          : expected.canRedo)) {
    throw PlatformException(
      code: 'undo_blocked',
      message: '请先保存或处理尚未写入的修改，再撤销或重做',
    );
  }
  final scope = await prepareSafeWriteScope(
    session,
    isCurrent: isCurrent,
    access: access,
  );
  final policy = await readSafeWritePolicy(access, isCurrent);
  _current(isCurrent);
  try {
    final state = await frb.executeStructuralHistory(
      request: scope.request,
      expectedRevision: expected.revision,
      cursor: expected.cursor,
      direction: direction,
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
    if (error == frb.BridgeSaveError.conflict)
      throw PlatformException(
        code: 'core_10',
        message: '撤销记录或密码库状态已改变，请刷新后重试；如文件在外部修改，请先处理保存冲突',
      );
    throw saveError(error);
  } on UnimplementedError {
    rethrow;
  } on PlatformException {
    rethrow;
  } catch (_) {
    throw _unconfirmed();
  }
}
