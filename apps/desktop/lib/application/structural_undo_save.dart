import 'package:material_ui/material_ui.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import 'accepted_mutation_save.dart';

/// Compatibility name for the same receipt-only lifecycle shared by mutations.
typedef StructuralUndoSaveCoordinator = AcceptedMutationSaveCoordinator;

Widget structuralHistoryRetryDialog(
  BuildContext context, {
  required bool redo,
  required bool backupFailed,
}) => KAlertDialog(
  title: Text(redo ? '重做尚未保存' : '撤销尚未保存'),
  content: Text(
    backupFailed
        ? '无法创建备份，修改已保留，尚未写入密码库。请检查备份位置、磁盘连接、空间与权限后重试保存。'
        : '修改已保留，尚未写入密码库。请检查空间与权限后重试保存。',
  ),
  actions: [
    KTextAction(
      onPressed: () => Navigator.pop(context, false),
      child: const Text('保留并关闭'),
    ),
    KPrimaryAction(
      onPressed: () => Navigator.pop(context, true),
      child: const Text('重试保存'),
    ),
  ],
);
