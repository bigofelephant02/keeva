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
      return Dialog(
        backgroundColor: d.elevated,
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
                Text('修改尚未保存', style: d.typography.title),
                const SizedBox(height: 12),
                Text('可以另存一份，保留这次修改。', style: d.typography.body.copyWith(color: d.secondary)),
                const SizedBox(height: 24),
                KButton('另存一份…', kind: KButtonKind.primary,
                  onPressed: () => Navigator.pop(context, 'copy')),
                if (canReload) ...[
                  const SizedBox(height: 12),
                  KButton('重新载入', kind: KButtonKind.secondary,
                    onPressed: () => Navigator.pop(context, 'reload')),
                  const SizedBox(height: 8),
                  Text('重新载入将放弃这次修改。', style: d.typography.caption.copyWith(color: d.secondary), textAlign: TextAlign.left),
                ],
                const SizedBox(height: 16),
                Align(alignment: Alignment.centerRight,
                  child: KButton('取消', kind: KButtonKind.quiet, autofocus: true,
                    onPressed: () => Navigator.pop(context, 'cancel'))),
              ],
            ),
          ),
        ),
      );
    }),
  );
}
