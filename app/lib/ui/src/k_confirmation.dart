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
        builder: (context) => CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.escape): () =>
                Navigator.of(context).pop(false),
          },
          child: KConfirmation(
            title: title,
            cancel: cancel,
            action: discard,
            danger: true,
            onCancel: () => Navigator.of(context).pop(false),
            onAction: () => Navigator.of(context).pop(true),
          ),
        ),
      ) ??
      false;
}

/// Confirmation content can also be contained within a session-bound page.
class KConfirmation extends StatelessWidget {
  const KConfirmation({
    super.key,
    required this.title,
    required this.cancel,
    required this.action,
    required this.onCancel,
    required this.onAction,
    this.detail,
    this.danger = false,
  });

  final String title, cancel, action;
  final String? detail;
  final bool danger;
  final VoidCallback onCancel, onAction;

  @override
  Widget build(BuildContext context) {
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
      child: SingleChildScrollView(
        padding: EdgeInsets.all(inset),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: ui.style(KTypeTokens.dialogTitle)),
            if (detail case final message?) ...[
              const SizedBox(height: KSpace.sm),
              Text(message, style: ui.style(ui.type.body)),
            ],
            const SizedBox(height: KSpace.lg),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: KSpace.sm,
              runSpacing: KConfirm.stackGap,
              children: [
                KButton(cancel, autofocus: true, onPressed: onCancel),
                KButton(
                  action,
                  kind: danger ? KButtonKind.danger : KButtonKind.primary,
                  onPressed: onAction,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
