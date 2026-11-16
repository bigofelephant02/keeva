import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import '../bridge/editing_state.dart';
import '../src/rust/api.dart' as core;
import 'mutation_save.dart';

Future<core.BridgeTrashPlan?> readRecycleBinPolicy({
  required BridgeUnlockState session,
  required bool Function() isCurrent,
  required bool trashOnly,
}) async {
  if (!isCurrent()) return null;
  try {
    final plan = await core.planRecycleTrash(
      hostHandle: BigInt.from(session.host),
      sessionHandle: BigInt.from(session.handle),
      epoch: BigInt.from(session.epoch),
      trashOnly: trashOnly,
    );
    if (!isCurrent()) return null;
    if (plan.disposition == core.BridgeTrashDisposition.recycleDisabled) {
      throw PlatformException(
        code: 'recycle_disabled',
        message: '回收站已关闭，无法移入回收站。请先在当前密码库设置中启用回收站。',
      );
    }
    return plan;
  } on core.BridgeReadError catch (error) {
    throw PlatformException(
      code: switch (error) {
        core.BridgeReadError.invalidHandle || core.BridgeReadError.locked ||
        core.BridgeReadError.staleEpoch => 'core_4',
        _ => 'recycle_unavailable',
      },
      message: '无法确认回收站状态，请刷新后重试。',
    );
  }
}

Widget recycleMutationDialog({
  required String title,
  required String label,
  String? subject,
  required bool emptyBin,
  int? recycledEntryCount,
  required bool permanent,
  required bool restoring,
  required bool group,
  required bool recycleDisabled,
  required bool Function() isCurrent,
  required bool Function() isStaged,
  required bool Function() retryBlocked,
  required Future<MutationSaveResult> Function(bool Function()) confirm,
  required VoidCallback onConflict,
}) {
  var saving = false;
  String? dialogError;

  return StatefulBuilder(
    builder: (dialog, update) {
      bool current() => dialog.mounted && isCurrent();
      void showFailure(String message) {
        update(() {
          saving = false;
          dialogError = message;
        });
      }

      const unconfirmed = '无法确认修改结果，请关闭后重新打开密码库核对';
      const retrySave = '修改已保留，尚未写入密码库，请重试保存';
      return KAlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (subject != null) ...[
                Text(subject, style: Theme.of(dialog).textTheme.titleSmall),
                const SizedBox(height: 8),
              ],
              if (recycleDisabled) ...[
                const Text('此密码库已停用回收站，删除内容将无法从回收站恢复。'),
                const SizedBox(height: 12),
              ],
              Text(
                emptyBin
                    ? recycledEntryCount == null
                      ? '将永久删除回收站中的全部分组、条目、历史和附件，无法撤销。'
                      : '将永久删除回收站中的 $recycledEntryCount 个条目及其历史、附件和所有分组，无法撤销。'
                    : permanent
                    ? '将删除${!group
                          ? '此条目及其历史和附件'
                          : '此分组及其全部子分组、条目、历史和附件'}。此操作不能通过回收站撤销。'
                    : restoring
                    ? '恢复到已确定的位置。'
                    : '可在回收站中恢复${!group
                          ? '此条目'
                          : '此分组及其内容'}。',
              ),
              const SizedBox(height: 12),
              Text(
                isStaged()
                    ? '修改已保留，尚未写入密码库。重试保存不会再次执行删除或恢复。'
                    : permanent
                    ? '操作前会创建安全备份，确认后安全保存。备份失败时不会删除内容。'
                    : '确认后安全保存到密码库。',
              ),
              if (dialogError != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      dialogError!,
                      style: TextStyle(
                        color: Theme.of(dialog).colorScheme.error,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          KTextAction(
            autofocus: permanent,
            onPressed: saving
                ? null
                : () => Navigator.pop(dialog, false),
            child: Text(isStaged() ? '保留修改并关闭' : '取消'),
          ),
          KPrimaryAction(
            key: const Key('confirm-recycle'),
            style: permanent
                ? FilledButton.styleFrom(
                    backgroundColor: Theme.of(dialog).colorScheme.error,
                  )
                : null,
            onPressed: saving || retryBlocked()
                ? null
                : () async {
                    if (!current()) return;
                    update(() {
                      saving = true;
                      dialogError = null;
                    });
                    try {
                      final result = await confirm(current);
                      if (!current()) return;
                      if (result == MutationSaveResult.saved) {
                        Navigator.pop(dialog, true);
                      } else {
                        showFailure(
                          retryBlocked() || !isStaged()
                              ? unconfirmed
                              : retrySave,
                        );
                      }
                    } on PlatformException catch (error) {
                      if (!current()) return;
                      if (isStaged() && error.code == 'external_modification') {
                        onConflict();
                        Navigator.pop(dialog, false);
                        return;
                      }
                      showFailure(
                        retryBlocked()
                            ? unconfirmed
                            : isStaged()
                            ? error.message ?? retrySave
                            : const {'core_1', 'core_10', 'core_11'}.contains(error.code)
                            ? '内容或回收站配置已改变，请取消后重新选择。'
                            : error.message ?? '无法完成操作，请重试',
                      );
                    }
                  },
            child: Text(
              saving
                  ? '正在保存…'
                  : isStaged()
                  ? '重试保存'
                  : label,
            ),
          ),
        ],
      );
    },
  );
}
