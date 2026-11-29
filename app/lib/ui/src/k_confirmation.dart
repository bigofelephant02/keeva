import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import 'k_action.dart';
import 'k_context.dart';

Future<bool> confirmDiscard(
  BuildContext context, {
  required String title,
  required String cancel,
  required String discard,
}) async {
  final scrim = KUi.of(context).colors.scrim;
  return await showDialog<bool>(
        context: context,
        barrierColor: scrim,
        barrierDismissible: false,
        builder: (context) {
          final ui = KUi.of(context);
          final inset = ui.metrics.pageInset;
          return Dialog(
            backgroundColor: ui.colors.surface,
            surfaceTintColor: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(KRadius.dialog),
              side: BorderSide(color: ui.colors.outline, width: KStroke.border),
            ),
            insetPadding: EdgeInsets.all(inset),
            constraints: BoxConstraints(
              maxWidth: ui.touch ? KConfirm.compactMax : KLayout.dialogMax,
            ),
            child: CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.escape): () =>
                    Navigator.of(context).pop(false),
              },
              child: SingleChildScrollView(
                padding: EdgeInsets.all(inset),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(title, style: ui.style(KTypeTokens.dialogTitle)),
                    const SizedBox(height: KSpace.lg),
                    Wrap(
                      alignment: WrapAlignment.end,
                      spacing: KSpace.sm,
                      runSpacing: KConfirm.stackGap,
                      children: [
                        KButton(
                          cancel,
                          autofocus: true,
                          onPressed: () => Navigator.of(context).pop(false),
                        ),
                        KButton(
                          discard,
                          kind: KButtonKind.danger,
                          onPressed: () => Navigator.of(context).pop(true),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ) ??
      false;
}
