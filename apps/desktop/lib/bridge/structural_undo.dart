import 'package:flutter/services.dart';

import '../platform/safe_write_access.dart';
import '../src/rust/api.dart' as frb;
import 'editing_state.dart';
import 'safe_save.dart';

PlatformException _unconfirmed() =>
    PlatformException(code: 'undo_unconfirmed', message: '无法确认撤销状态，请重新打开密码库核对');
void _current(bool Function() current) {
  if (!current())
    throw PlatformException(code: 'core_4', message: '密码库已锁定或切换，请重新解锁');
}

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
      expected: expected,
      direction: direction,
      policy: policy,
    );
    _current(isCurrent);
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
