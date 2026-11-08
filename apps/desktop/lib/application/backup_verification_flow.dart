import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import '../bridge/backup_browser.dart';
import '../secure_input.dart';
import '../src/rust/api.dart' show BridgeBackupItem, BridgeBackupVerification;

Future<void> verifyBackupFlow({
  required BackupReadScope scope,
  required BridgeBackupItem item,
  required bool Function() isCurrent,
  required Future<T?> Function<T>(WidgetBuilder) present,
  Future<void> Function(BridgeBackupVerification, String)? restore,
  String? unavailableRestoreHint,
}) async {
  if (!isCurrent()) return;
  final password = await present<String>((_) => const _BackupPasswordDialog());
  if (password == null || !isCurrent()) return;
  try {
    final value = await scope.verify(item, password);
    if (!isCurrent()) return;
    final name = value.name?.trim().isNotEmpty == true ? value.name : '未命名';
    final accepted = await present<bool>((context) => KAlertDialog(
      key: const Key('backup-verify-result'),
      title: const Text('备份可用'),
      content: Text(
        '库名：$name\n条目数：${value.total}'
        '${unavailableRestoreHint == null ? '' : '\n$unavailableRestoreHint'}',
      ),
      actions: [
        KTextAction(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('关闭'),
        ),
        if (restore != null)
          KPrimaryAction(
            key: const Key('backup-restore'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('恢复此备份…'),
          ),
      ],
    ));
    if (accepted == true && isCurrent() && restore != null) {
      await restore(value, password);
    }
  } on PlatformException catch (error) {
    if (!isCurrent()) return;
    await present<void>((context) => KAlertDialog(
      title: const Text('无法校验备份'),
      content: Text(error.message ?? '密码不正确或备份已损坏'),
      actions: [
        KTextAction(
          onPressed: () => Navigator.pop(context),
          child: const Text('关闭'),
        ),
      ],
    ));
  }
}

Widget backupRestoreConfirmation(BuildContext context) => KAlertDialog(
  key: const Key('backup-restore-confirm-dialog'),
  title: const Text('恢复此备份？'),
  content: const Text('当前版本会先备份，再替换为所选备份。完成后请使用该备份的主密码解锁。'),
  actions: [
    KTextAction(
      onPressed: () => Navigator.pop(context, false),
      child: const Text('取消'),
    ),
    KPrimaryAction(
      key: const Key('backup-restore-confirm'),
      onPressed: () => Navigator.pop(context, true),
      child: const Text('恢复'),
    ),
  ],
);

class _BackupPasswordDialog extends StatefulWidget {
  const _BackupPasswordDialog();

  @override
  State<_BackupPasswordDialog> createState() => _BackupPasswordDialogState();
}

class _BackupPasswordDialogState extends State<_BackupPasswordDialog> {
  final controller = TextEditingController();

  @override
  void dispose() {
    controller.clear();
    controller.dispose();
    super.dispose();
  }

  void submit() {
    final password = controller.text;
    controller.clear();
    Navigator.pop(context, password);
  }

  @override
  Widget build(BuildContext context) => KAlertDialog(
    key: const Key('backup-password-dialog'),
    title: const Text('校验备份'),
    content: protectedTextField(
      KTextInput(
        key: const Key('backup-password'),
        controller: controller,
        obscureText: true,
        autofocus: true,
        autofillHints: null,
        enableIMEPersonalizedLearning: false,
        enableSuggestions: false,
        autocorrect: false,
        smartDashesType: SmartDashesType.disabled,
        smartQuotesType: SmartQuotesType.disabled,
        decoration: const InputDecoration(
          labelText: '该备份的主密码',
          border: OutlineInputBorder(),
        ),
        onSubmitted: (_) => submit(),
      ),
      semanticLabel: '该备份的主密码',
    ),
    actions: [
      KTextAction(
        onPressed: () {
          controller.clear();
          Navigator.pop(context);
        },
        child: const Text('取消'),
      ),
      KPrimaryAction(
        key: const Key('backup-verify'),
        onPressed: submit,
        child: const Text('校验'),
      ),
    ],
  );
}
