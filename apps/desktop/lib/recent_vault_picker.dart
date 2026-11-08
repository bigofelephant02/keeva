import 'package:keeplune_ui/keeplune_ui.dart';
import 'package:flutter/material.dart';

class RecentVaultChoice {
  const RecentVaultChoice._({
    this.id,
    this.retry = false,
    this.chooseFile = false,
    this.create = false,
    this.forget = false,
  });
  const RecentVaultChoice.open(String id) : this._(id: id);
  const RecentVaultChoice.retry() : this._(retry: true);
  const RecentVaultChoice.chooseFile() : this._(chooseFile: true);
  const RecentVaultChoice.create() : this._(create: true);
  const RecentVaultChoice.forget(String id) : this._(id: id, forget: true);

  final String? id;
  final bool retry, chooseFile, create, forget;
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
  });
  final List<({String id, String name})> vaults;
  final bool failed;
  final bool loading, allowOpen, allowCreate, allowForget;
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
      KTextAction(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      if (failed)
        KPrimaryAction(
          onPressed: loading ? null : onRetry ?? () =>
              Navigator.pop(context, const RecentVaultChoice.retry()),
          child: const Text('重试'),
        ),
    ],
  );
}
