import 'package:flutter/material.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import 'entry_theme.dart';

enum VaultConflictChoice { reload, copy }

class SaveConflictDialog extends StatelessWidget {
  const SaveConflictDialog({
    super.key,
    required this.canCopy,
    required this.canReload,
    this.recovering = false,
  });
  final bool canCopy, canReload, recovering;

  @override
  Widget build(BuildContext context) => EntryTheme(
    child: Builder(
      builder: (context) {
        final d = KDesign.of(context);
        return KDialog(
          backgroundColor: d.elevated,
          clipBehavior: Clip.antiAlias,
          insetPadding: const EdgeInsets.all(24),
          shape: RoundedSuperellipseBorder(
            borderRadius: BorderRadius.circular(KRadius.dialog),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: KLayout.dialogMax),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    recovering ? '密码库文件已改变' : '修改尚未保存',
                    style: d.typography.dialogTitle,
                  ),
                  const SizedBox(height: 12),
                  Text(switch ((canCopy, canReload)) {
                    (true, true) => recovering
                        ? '文件已被其他应用更新。可以将本次修改另存为副本，保留两边的内容；重新载入会放弃本次修改，打开磁盘上的文件。'
                        : '你可以将修改保存为新文件，也可以放弃修改，重新打开密码库。',
                    (true, false) => '你可以将这次修改保存为新文件。',
                    (false, true) => '你可以放弃修改，重新打开密码库。',
                    (false, false) => '文件已改变，当前修改仍保留。请重新打开密码库核对。',
                  }, style: d.typography.body.copyWith(color: d.secondary)),
                  const SizedBox(height: 24),
                  Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      KButton(
                        '取消',
                        kind: KButtonKind.quiet,
                        autofocus: !d.profile.touch,
                        onPressed: () => Navigator.pop(context),
                      ),
                      if (canReload || recovering)
                        KButton(
                          recovering ? '重新载入' : '放弃修改并重新打开',
                          kind: KButtonKind.quiet,
                          onPressed: canReload
                              ? () => Navigator.pop(context, VaultConflictChoice.reload)
                              : null,
                        ),
                      if (canCopy || recovering)
                        KButton(
                          recovering ? '保留修改另存' : '另存为新文件…',
                          kind: KButtonKind.tonal,
                          onPressed: canCopy
                              ? () => Navigator.pop(context, VaultConflictChoice.copy)
                              : null,
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    ),
  );
}
