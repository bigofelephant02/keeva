import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import '../bridge/manual_backup.dart';
import '../bridge/reconcile_output.dart';
import '../src/rust/api.dart' show BridgeManualBackupOutcome;

/// Own the destination request through completion, including cancellation
/// while the platform picker is open or while an output is being reconciled.
Future<bool> runManualBackupFlow({
  required Future<ManualBackupRequest?> Function() prepare,
  required bool Function() isCurrent,
  required Future<bool?> Function(WidgetBuilder) presentRetry,
}) async {
  if (!isCurrent()) return false;
  final request = await prepare();
  if (request == null) return false;
  try {
    return await _completeManualBackup(request, isCurrent, presentRetry);
  } finally {
    await request.close();
  }
}

/// Continue only the original Rust backup request after an uncertain result.
Future<bool> _completeManualBackup(
  ManualBackupRequest request,
  bool Function() isCurrent,
  Future<bool?> Function(WidgetBuilder) presentRetry,
) async {
  var shouldRun = true;
  var explicitRetry = false;
  var message = '';
  while (isCurrent()) {
    if (shouldRun) {
      try {
        final outcome = await runOutputWithReconciliation(
          run: (check) => request.run(reconcile: check),
          reconcile: false,
          explicitRetry: explicitRetry,
          readyToCreate: (value) =>
              value == BridgeManualBackupOutcome.readyToCreate,
          isCurrent: isCurrent,
        );
        if (!isCurrent()) return false;
        if (outcome == BridgeManualBackupOutcome.created) return true;
        message = '尚未生成备份。可以在刚才选择的位置重试保存。';
      } on PlatformException catch (error) {
        if (!isCurrent()) return false;
        if (error.code != 'manual_backup_pending') rethrow;
        message = '暂时无法完成备份，可以重试保存。';
      }
      shouldRun = false;
    }

    final retry = await presentRetry((context) => KAlertDialog(
      title: const Text('保存未完成'),
      content: Text('$message\n结束备份不会删除已经保存的文件。'),
      actions: [
        KTextAction(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('稍后'),
        ),
        KPrimaryAction(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('重试保存'),
        ),
      ],
    ));
    if (!isCurrent() || retry != true) return false;
    try {
      if (await request.selectCheckScope()) {
        explicitRetry = true;
        shouldRun = true;
      } else {
        message = '备份暂时无法完成，可以重试保存或稍后处理。';
      }
    } on PlatformException catch (error) {
      if (!isCurrent()) return false;
      if (error.code != 'manual_backup_pending') rethrow;
      message = error.message ?? '暂时无法完成备份，请检查保存位置的连接和权限后重试。';
    }
  }
  return false;
}
