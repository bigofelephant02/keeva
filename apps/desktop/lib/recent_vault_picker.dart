import 'application/action_registry.dart';
import 'platform/contracts.dart';

import 'package:keeplune_ui/keeplune_ui.dart';
import 'package:flutter/material.dart';

class RecentVaultChoice {
  const RecentVaultChoice._({
    this.id,
    this.chooseFile = false,
    this.create = false,
    this.forget = false,
    this.close = false,
  });
  const RecentVaultChoice.open(String id) : this._(id: id);
  const RecentVaultChoice.chooseFile() : this._(chooseFile: true);
  const RecentVaultChoice.create() : this._(create: true);
  const RecentVaultChoice.forget(String id) : this._(id: id, forget: true);
  const RecentVaultChoice.close() : this._(close: true);

  final String? id;
  final bool chooseFile, create, forget, close;
}

Future<RecentVaultChoice?> showRecentVaultPicker({
  required BuildContext context,
  required List<RecentLocation> Function() records,
  required bool Function() unavailable,
  required Future<void> Function() refresh,
  required bool Function() isCurrent,
  bool useRootNavigator = true,
  bool allowOpen = false,
  bool allowCreate = false,
  bool allowForget = false,
  bool allowClose = false,
  ValueChanged<BuildContext>? onDialogOpened,
}) => showDialog<RecentVaultChoice>(
  context: context,
  useRootNavigator: useRootNavigator,
  builder: (dialog) {
    onDialogOpened?.call(dialog);
    var vaults = records();
    var failed = unavailable();
    var loading = false;
    return StatefulBuilder(
      builder: (context, update) => RecentVaultPicker(
        vaults: [for (final vault in vaults) (id: vault.id, name: vault.name)],
        failed: failed,
        loading: loading,
        allowOpen: allowOpen,
        allowCreate: allowCreate,
        allowForget: allowForget,
        allowClose: allowClose,
        onRetry: () async {
          if (loading || !isCurrent()) return;
          update(() => loading = true);
          try {
            await refresh();
            if (!context.mounted || !isCurrent()) return;
            update(() {
              vaults = records();
              failed = unavailable();
            });
          } finally {
            if (context.mounted && isCurrent()) update(() => loading = false);
          }
        },
      ),
    );
  },
);

Future<void> dispatchRecentVaultChoice(
  RecentVaultChoice choice,
  ActionRegistry commands,
) async {
  if (choice.chooseFile) {
    await commands.invoke(AppCommand.open);
  } else if (choice.create) {
    await commands.invoke(AppCommand.newVault);
  } else if (choice.close) {
    await commands.invoke(AppCommand.closeVault);
  } else if (choice.id case final id?) {
    await commands.invokeArgument(
      choice.forget ? forgetRecentVaultCommand : selectRecentVaultCommand,
      id,
    );
  }
}

class RecentVaultPicker extends StatelessWidget {
  const RecentVaultPicker({
    super.key,
    required this.vaults,
    this.failed = false,
    this.loading = false,
    this.onRetry,
    this.allowOpen = false,
    this.allowCreate = false,
    this.allowForget = false,
    this.allowClose = false,
  });
  final List<({String id, String name})> vaults;
  final bool failed;
  final bool loading, allowOpen, allowCreate, allowForget, allowClose;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => KAlertDialog(
    title: const Text('最近打开的密码库'),
    content: SizedBox(
      width: 400,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 280),
        child: loading
            ? const Center(child: CircularProgressIndicator())
            : failed
            ? const Text('无法读取最近记录。请重试，或使用“打开密码库”重新选择文件。')
            : vaults.isEmpty
            ? const Text('尚无最近打开的密码库。')
            : SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final vault in vaults)
                      KItem(
                        autofocus: vault.id == vaults.first.id,
                        leading: const Icon(Icons.lock_outline),
                        title: Text(
                          vault.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: allowForget
                            ? KIconButton(
                                tooltip: '移除记录',
                                icon: const Icon(Icons.close, size: 18),
                                onPressed: () => Navigator.pop(
                                  context, RecentVaultChoice.forget(vault.id),
                                ),
                              )
                            : null,
                        onTap: () => Navigator.pop(
                          context,
                          RecentVaultChoice.open(vault.id),
                        ),
                      ),
                  ],
                ),
              ),
      ),
    ),
    actions: [
      if (failed || allowOpen)
        KTextAction(
          onPressed: loading ? null : () => Navigator.pop(
            context, const RecentVaultChoice.chooseFile(),
          ),
          child: const Text('打开密码库…'),
        ),
      if (allowCreate && !failed)
        KTextAction(
          onPressed: loading ? null : () => Navigator.pop(
            context, const RecentVaultChoice.create(),
          ),
          child: const Text('新建密码库'),
        ),
      if (allowClose)
        KTextAction(
          onPressed: loading ? null : () => Navigator.pop(
            context, const RecentVaultChoice.close(),
          ),
          child: const Text('关闭密码库'),
        ),
      KTextAction(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      if (failed)
        KPrimaryAction(
          onPressed: loading ? null : onRetry,
          child: const Text('重试'),
        ),
    ],
  );
}
