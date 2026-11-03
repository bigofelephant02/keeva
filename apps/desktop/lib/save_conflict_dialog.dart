import 'package:flutter/material.dart';
import 'package:keeplune_ui/keeplune_ui.dart';
import 'entry_theme.dart';

class SaveConflictDialog extends StatelessWidget {
  const SaveConflictDialog({super.key, required this.canReload});
  final bool canReload;

  @override
  Widget build(BuildContext context) => EntryTheme(
    child: Builder(builder: (context) {
      final d = KDesign.of(context);
      return KDialog(
        backgroundColor: d.elevated,
        clipBehavior: Clip.antiAlias,
        insetPadding: const EdgeInsets.all(24),
        shape: RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(KRadius.dialog)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: KLayout.dialogMax),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('修改尚未保存', style: d.typography.dialogTitle),
                const SizedBox(height: 12),
                Text(canReload
                    ? '你可以将修改保存为新文件，也可以放弃修改，重新打开密码库。'
                    : '你可以将这次修改保存为新文件。',
                  style: d.typography.body.copyWith(color: d.secondary)),
                const SizedBox(height: 24),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    KButton('取消', kind: KButtonKind.quiet, autofocus: !d.profile.touch,
                      onPressed: () => Navigator.pop(context, 'cancel')),
                    if (canReload)
                      KButton('放弃修改并重新打开', kind: KButtonKind.quiet,
                        onPressed: () => Navigator.pop(context, 'reload')),
                    KButton('另存为新文件…', kind: KButtonKind.tonal,
                      onPressed: () => Navigator.pop(context, 'copy')),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    }),
  );
}
