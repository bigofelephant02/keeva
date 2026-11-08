import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import '../backup_browser_dialog.dart';
import '../bridge/backup_browser.dart';
import '../bridge/backup_restore.dart';
import '../bridge/session_write_state.dart';
import '../bridge/editing_state.dart';
import '../platform/backup_read_access.dart';
import '../platform/safe_write_access.dart';
import '../src/rust/api.dart' show BridgeBackupList, BridgeBackupVerification;
import 'backup_verification_flow.dart';

/// A failed save leaves the accepted revision in place. A retry prepares the
/// same session again before a backup read grant is opened.
Future<bool> prepareBackupBrowser({
  required Future<BigInt?> Function() prepare,
  required bool Function() isCurrent,
  required Future<bool?> Function(WidgetBuilder) presentRetry,
  ValueChanged<bool>? onBusyChanged,
}) async {
  while (isCurrent()) {
    onBusyChanged?.call(true);
    try {
      return await prepare() != null && isCurrent();
    } on PlatformException catch (error) {
      if (!isCurrent()) return false;
      final retry = await presentRetry((dialog) => KAlertDialog(
        key: const Key('backup-browse-preparation-error'),
        title: const Text('暂时无法打开备份列表'),
        content: Text(
          '${error.message ?? '无法保存当前修改，请稍后重试。'}\n当前修改仍保留，请修复保存问题后重试。',
        ),
        actions: [
          KTextAction(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('取消'),
          ),
          KPrimaryAction(
            key: const Key('backup-browse-preparation-retry'),
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('重试'),
          ),
        ],
      ));
      if (retry != true) return false;
    } finally {
      if (isCurrent()) onBusyChanged?.call(false);
    }
  }
  return false;
}

/// Owns the read grant for one browser and its nested verification dialogs.
Future<void> browseBackups({
  required BackupReadAccess access,
  required String? selection,
  required BridgeUnlockState? session,
  required bool Function() isCurrent,
  required Future<T?> Function<T>(WidgetBuilder) present,
  Future<void> Function(BackupReadScope, BridgeBackupVerification, String)?
      restore,
  String? unavailableRestoreHint,
}) async {
  if (!isCurrent()) return;
  final scope = await access.open(selection: selection, session: session);
  var open = true;
  var verifying = false;
  bool current() => open && isCurrent();
  try {
    if (!current()) return;
    final first = scope == null
        ? BridgeBackupList(
            registration: BigInt.zero,
            sourceEpoch: BigInt.zero,
            total: BigInt.zero,
            offset: BigInt.zero,
            items: const [],
          )
        : await scope.page(0);
    if (!current()) return;
    await present<void>((_) => BackupBrowserDialog(
      initial: first,
      loadPage: (offset) async {
        if (!current() || scope == null) throw _stale();
        final next = await scope.page(offset);
        if (!current()) throw _stale();
        return next;
      },
      onOpen: (item) {
        if (scope == null || !current() || verifying) return;
        verifying = true;
        unawaited(verifyBackupFlow(
          scope: scope,
          item: item,
          isCurrent: current,
          present: present,
          restore: restore == null
              ? null
              : (value, password) => restore(scope, value, password),
          unavailableRestoreHint: unavailableRestoreHint,
        ).whenComplete(() => verifying = false));
      },
    ));
  } finally {
    open = false;
    if (scope != null) {
      try {
        await access.close(scope);
      } catch (_) {
        // The host may already have released the grant on lock or shutdown.
      }
    }
  }
}

/// Read the revision the user is confirming before presenting the dialog.
Future<bool> confirmAndRestoreBackup({
  required BridgeUnlockState session,
  required bool Function() isCurrent,
  required Future<bool?> Function(WidgetBuilder) present,
  required Future<bool> Function(BigInt revision) restore,
  bool requireWriter = false,
  void Function(PlatformException)? onPreparationFailure,
}) async {
  if (!isCurrent()) return false;
  final BigInt revision;
  try {
    final state = await readCleanSessionWriteState(
      session,
      isCurrent: isCurrent,
      requireWriter: requireWriter,
      conflictMessage: '当前密码库状态已改变，请重新浏览备份。',
    );
    revision = state.revision;
  } on PlatformException catch (error) {
    if (onPreparationFailure == null) rethrow;
    if (isCurrent()) onPreparationFailure(error);
    return false;
  }
  if (!isCurrent()) return false;
  final confirmed = await present(backupRestoreConfirmation);
  return confirmed == true && isCurrent() && await restore(revision);
}

/// The confirmation is valid only for the exact clean revision it observed.
Future<bool> restoreBackupAfterConfirmation({
  required BridgeUnlockState session,
  required BackupReadScope read,
  required BridgeBackupVerification verification,
  required BigInt revision,
  required String password,
  required SafeWriteAccess Function() writeAccess,
  required bool Function() isCurrent,
  Future<bool> Function()? renewAuthorization,
}) async {
  final state = await authorizeCleanSessionWrite(
    session,
    isCurrent: isCurrent,
    expectedRevision: revision,
    renewAuthorization: renewAuthorization,
    conflictMessage: '密码库状态已改变，请重新确认恢复。',
  );
  if (state == null || !isCurrent()) return false;
  await restoreVerifiedBackup(
    session: session,
    read: read,
    verification: verification,
    expectedRevision: revision,
    password: password,
    access: writeAccess(),
    isCurrent: isCurrent,
  );
  return true;
}

/// Reopen only after a confirmed restore, and retire a location whose result
/// cannot be confirmed. Late operations cannot close a newer selection.
Future<bool> reopenRestoredVault({
  required bool uncertain,
  required bool Function() isCurrent,
  required Future<bool> Function() reopen,
  required Future<void> Function() closeUncertain,
}) async {
  if (!isCurrent()) return false;
  if (!uncertain) {
    try {
      if (await reopen()) return true;
    } catch (_) {
      // Replacement succeeded, but the restored location could not be reopened.
    }
  }
  if (isCurrent()) await closeUncertain();
  return false;
}

/// Report success only after the restored selection reaches its unlock page.
Future<void> finishRestoredBackup({
  required BuildContext context,
  required Future<bool> Function() reopen,
}) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (await reopen() && messenger?.mounted == true) {
    messenger!.showSnackBar(
      const KToast(content: Text('备份已恢复，请使用该备份密码解锁')),
    );
  }
}

const backupRestoreNeedsReopen =
    '文件可能已恢复，已关闭密码库。请重新打开并核对内容。';

Widget backupRestoreFailureDialog(
  BuildContext context,
  PlatformException error, {
  bool uncertain = false,
}) {
  final changed = error.code == 'core_10';
  return KAlertDialog(
    key: const Key('backup-restore-error'),
    title: Text(
      uncertain
          ? '恢复结果需要确认'
          : changed
          ? '密码库或备份状态已改变'
          : '无法恢复备份',
    ),
    content: Text(
      uncertain
          ? backupRestoreNeedsReopen
          : changed
          ? '恢复前检测到密码库、备份文件或备份位置发生变化，未执行替换。请重新打开密码库并重新浏览、校验备份。'
          : error.message ?? '无法完成恢复，请检查备份位置与文件权限后重试',
    ),
    actions: [
      KTextAction(
        onPressed: () => Navigator.pop(context),
        child: const Text('关闭'),
      ),
    ],
  );
}

PlatformException _stale() => PlatformException(
  code: 'stale',
  message: '密码库已改变，请重新浏览备份',
);
