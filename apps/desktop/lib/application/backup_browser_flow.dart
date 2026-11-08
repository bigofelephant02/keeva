import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../backup_browser_dialog.dart';
import '../bridge/backup_browser.dart';
import '../bridge/editing_state.dart';
import '../platform/backup_read_access.dart';
import '../src/rust/api.dart' show BridgeBackupList, BridgeBackupVerification;
import 'backup_verification_flow.dart';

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

PlatformException _stale() => PlatformException(
  code: 'stale',
  message: '密码库已改变，请重新浏览备份',
);
