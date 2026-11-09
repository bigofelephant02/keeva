import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import '../bridge/manual_backup.dart';
import '../bridge/editing_state.dart';
import '../bridge/session_write_state.dart';
import '../bridge/reconcile_output.dart';
import '../src/rust/api.dart' show BridgeManualBackupOutcome, BridgeSessionWriteState;

/// Bind backup operations to one clean Rust revision. A host that can publish
/// pending changes supplies its existing authorization and save operations.
Future<BigInt?> prepareBackupSession({
  required BridgeUnlockState session,
  required bool Function() isCurrent,
  Future<bool> Function()? authorize,
  Future<void> Function(BigInt revision)? save,
}) async {
  if (!isCurrent()) return null;
  Future<BridgeSessionWriteState> read() =>
      readSessionWriteState(session, isCurrent: isCurrent);
  final state = await read();
  if (!isCurrent()) return null;
  if (state.needsRecovery) {
    throw PlatformException(
      code: 'core_14',
      message: '请重新打开密码库以完成上次保存，再使用备份。',
    );
  }
  final revision = state.revision;
  if (!state.dirty) return revision;
  if (save == null) {
    throw PlatformException(code: 'backup', message: '请先保存当前密码库，再使用备份。');
  }
  final changed = PlatformException(
    code: 'core_10',
    message: '密码库状态已改变，请重新确认备份操作。',
  );
  if (!state.canSave) {
    if (authorize == null || !await authorize() || !isCurrent()) return null;
    final authorized = await read();
    if (!isCurrent()) return null;
    if (authorized.needsRecovery || authorized.revision != revision ||
        !authorized.canSave) throw changed;
  }
  await save(revision);
  if (!isCurrent()) return null;
  final saved = await read();
  if (!isCurrent()) return null;
  if (saved.dirty || saved.needsRecovery || saved.revision != revision) throw changed;
  return revision;
}

/// Own the destination request through completion, including cancellation
/// while the platform picker is open or while an output is being reconciled.
Future<void> runManualBackupFlow({
  required BuildContext context,
  required Future<ManualBackupRequest?> Function() prepare,
  required bool Function() isCurrent,
  required Future<bool?> Function(WidgetBuilder) presentRetry,
}) async {
  if (!isCurrent()) return;
  final request = await prepare();
  if (request == null) return;
  final bool saved;
  try {
    saved = await _completeManualBackup(request, isCurrent, presentRetry);
  } finally {
    await request.close();
  }
  if (saved && context.mounted && isCurrent()) {
    ScaffoldMessenger.of(context).showSnackBar(
      const KToast(content: Text('备份已保存，当前密码库保持打开。')),
    );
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
      content: Text(
        '$message\n如果已有同名文件，点击“稍后”结束本次备份，再选择新的文件名。'
        '\n结束备份不会删除已经保存的文件。',
      ),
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
