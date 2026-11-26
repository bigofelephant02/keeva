import 'package:flutter/services.dart';

import '../platform/safe_write_access.dart';
import '../src/rust/api.dart' as frb;
import 'editing_state.dart';
import 'safe_save.dart';

PlatformException _unconfirmed() =>
    PlatformException(code: 'undo_unconfirmed', message: '无法确认撤销状态，请重新打开密码库核对');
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
  UnimplementedError? unavailable;
  try {
    return await frb.readStructuralHistoryScoped(
      scope: attachmentRetirementScope(session),
      current: isCurrent,
      open: () async {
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
      close: () async {
        try {
          await access.close(session);
          return true;
        } catch (_) {
          return false;
        }
      },
    );
  } on frb.BridgeSaveError catch (error) {
    if (error == frb.BridgeSaveError.storageUnavailable &&
        unavailable != null) {
      throw unavailable!;
    }
    if (error == frb.BridgeSaveError.invalidArgument)
      throw invalidSafeWriteScope();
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
