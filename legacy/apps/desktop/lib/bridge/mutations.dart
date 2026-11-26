import 'package:flutter/services.dart';

import '../platform/editing_authorization_access.dart';
import '../platform/safe_write_access.dart';
import '../src/rust/api.dart' as frb;
import 'editing_authorization.dart' show WorkspaceGrantPort;
import 'editing_state.dart';
import 'safe_save.dart' show ReadSavePolicy, saveError;
import 'session_write_state.dart' show workspaceGrantException;

Future<frb.BridgeSaveState> submitWorkspaceMutation(
  BridgeUnlockState session,
  frb.BridgeWorkspaceMutation mutation, {
  required SafeWriteAccess Function() access,
  required ReadSavePolicy readPolicy,
  required bool Function() isCurrent,
  bool Function()? canDispatch,
  int? expectedRevision,
  EditingAuthorizationAccess? grant,
  void Function(bool)? onAuthorizationChanged,
  void Function(frb.BridgeSaveState)? onCommitted,
}) async {
  final ports = WorkspaceGrantPort(grant, session);
  SafeWriteAccess? writer;
  UnimplementedError? unavailable;
  final frb.BridgeWorkspaceMutationResult result;
  try {
    result = await frb.runWorkspaceMutation(
      scope: attachmentRetirementScope(session),
      expectedRevision: expectedRevision == null
          ? null
          : BigInt.from(expectedRevision),
      mutation: mutation,
      selection: grant == null ? null : session.selection,
      selectGrant: ports.select,
      adoptGrant: ports.adopt,
      closeGrant: ports.close,
      current: isCurrent,
      canDispatch: canDispatch ?? () => true,
      open: () async {
        if (!isCurrent() || canDispatch?.call() == false) {
          return const frb.BridgeSaveScopeReply(failure: 'core_4');
        }
        try {
          final scope = await (writer ??= access()).scope(session);
          return frb.BridgeSaveScopeReply(request: scope.request);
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
          return await readPolicy();
        } on UnimplementedError catch (error) {
          unavailable = error;
          return null;
        } catch (_) {
          return null;
        }
      },
      close: () async {
        try {
          await writer?.close(session);
          return true;
        } catch (_) {
          return false;
        }
      },
    );
  } catch (_) {
    throw PlatformException(
      code: 'mutation_unconfirmed',
      message: '无法确认修改结果，请重新打开密码库核对',
    );
  }
  if (!isCurrent()) {
    throw PlatformException(code: 'core_4', message: '修改操作已失效，请重新解锁密码库');
  }
  if (result.accepted case final accepted?) onCommitted?.call(accepted);
  if (result.authorization case final writable?)
    onAuthorizationChanged?.call(writable);
  if (result.grantError case final error?) {
    if (error == frb.BridgeWorkspaceGrantError.unavailable &&
        ports.unavailable != null) {
      throw ports.unavailable!;
    }
    throw workspaceGrantException(error, '密码库状态已改变，请刷新后重试。');
  }
  if (result.failure case final code?) {
    if (unavailable != null &&
        (code == 'unavailable' || code == 'preferences')) {
      throw unavailable!;
    }
    if (code == 'save_scope_invalid') throw invalidSafeWriteScope();
    throw PlatformException(
      code: code,
      message: switch (code) {
        'group_edit_reopen' => '分组已更新，请关闭后重新打开。',
        'move_reselect' => '密码库已更新，请重新选择移动位置。',
        'core_4' || 'closed' || 'stale' => '修改操作已失效，请重新解锁密码库',
        'preferences' => '无法读取保存设置，请重试。',
        'vault_settings_invalid' => '请输入有效的库名称和非负整数上限；上限过大时请使用“不限”',
        'vault_settings_unavailable' => '无法读取密码库设置，请重新打开密码库',
        'vault_settings_unchanged' => '没有需要保存的设置更改',
        'vault_settings_confirmation_required' => '请先确认历史修剪，再保存更改',
        'attachment_unavailable' => '无法完成上次附件暂存的清理，请重试。',
        'save_grant_unconfirmed' => '无法确认保存授权，请重新打开密码库后核对。',
        _ => '暂时无法完成修改，请检查文件权限和密码库状态。',
      },
    );
  }
  if (result.saveError case final error?) {
    final stable = saveError(error);
    throw PlatformException(
      code: stable.code,
      message: switch (error) {
        frb.BridgeSaveError.storageUnavailable => '无法保留修改，请检查空间与权限后重试',
        frb.BridgeSaveError.conflict => '密码库状态已改变，请刷新后重试；如文件在外部更改，请先处理保存冲突',
        frb.BridgeSaveError.internal => '无法完成修改，请重新打开密码库核对',
        _ => stable.message,
      },
    );
  }
  if (result.accepted case final accepted?) return accepted;
  throw PlatformException(
    code: 'mutation_unconfirmed',
    message: '无法确认修改结果，请重新打开密码库核对',
  );
}
