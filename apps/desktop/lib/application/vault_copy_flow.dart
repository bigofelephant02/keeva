import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import '../bridge/reconcile_output.dart';
import '../platform/contracts.dart' show VaultLocation;

enum VaultCopyChoice { retry, open }

/// Runs a pinned copy candidate and rechecks its destination before any retry.
Future<VaultLocation?> runVaultCopy<T>({
  required Future<T> Function(bool reconcile) run,
  required T readyToCreate,
  required Future<void> Function({required void Function() onClosing}) finish,
  required Future<VaultLocation> Function() open,
  required Future<bool> Function() regrant,
  required bool Function() copyAvailable,
  required bool Function() isCurrent,
  required VoidCallback onClosing,
  required Future<VaultCopyChoice?> Function(WidgetBuilder) presentRetry,
}) async {
  var execute = true, explicitRetry = false, created = false;
  var presentationClosed = false;
  var message = '';
  while (isCurrent()) {
    if (execute) {
      try {
        if (!created) {
          final outcome = await runOutputWithReconciliation(
            run: run,
            reconcile: false,
            explicitRetry: explicitRetry,
            readyToCreate: (value) => value == readyToCreate,
            isCurrent: isCurrent,
          );
          if (!isCurrent()) return null;
          created = outcome != readyToCreate;
          if (!created) message = '尚未生成副本。可以在刚才选择的位置重试保存。';
        }
        if (created) {
          await finishOutputWithRetry(
            finish: () => finish(onClosing: () {
              if (!presentationClosed && isCurrent()) {
                presentationClosed = true;
                onClosing();
              }
            }),
            isCurrent: isCurrent,
          );
          return isCurrent() ? await open() : null;
        }
      } on PlatformException catch (failure) {
        // The location may have transferred before a saved file fails to open.
        if (failure.code == 'saved_not_opened') rethrow;
        if (!isCurrent()) return null;
        if (failure.code == 'core_4') rethrow;
        message = created
            ? '副本已保存，暂时无法打开。可以重试打开或稍后处理；原文件不会被覆盖。'
            : '暂时无法完成保存，可以重试；原文件不会被覆盖。';
      }
    }
    execute = false;
    final choice = await presentRetry((context) {
      final available = copyAvailable();
      return KAlertDialog(
        title: Text(created ? '副本已保存但暂时无法打开' : '保存未完成'),
        content: Text('$message\n取消不会删除已经保存的文件。'),
        actions: [
          KTextAction(
            onPressed: () => Navigator.pop(context),
            child: Text(created ? '稍后' : '取消另存'),
          ),
          KPrimaryAction(
            onPressed: () => Navigator.pop(
              context,
              available ? VaultCopyChoice.open : VaultCopyChoice.retry,
            ),
            child: Text(
              available ? '打开已保存副本' : created ? '重试打开' : '重试保存',
            ),
          ),
        ],
      );
    });
    if (!isCurrent()) return null;
    if (choice == VaultCopyChoice.open) return open();
    if (choice != VaultCopyChoice.retry) return null;
    try {
      if (await regrant()) {
        execute = true;
        explicitRetry = true;
      } else {
        message = '保存暂时无法完成，可以重试保存或稍后处理。';
      }
    } on PlatformException catch (failure) {
      if (!isCurrent()) return null;
      if (failure.code == 'core_4') rethrow;
      message = failure.message ?? '保存暂时无法完成，请检查保存位置的连接和权限后重试。';
    }
  }
  return null;
}
