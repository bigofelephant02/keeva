import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import 'k_action.dart';
import 'k_context.dart';

enum CloseConfirmationChoice { continueEditing, discard, save }

Future<CloseConfirmationChoice> confirmClose(
  BuildContext context, {
  required String title,
  required String cancel,
  required String discard,
  required String? save,
}) async {
  if (save == null) {
    final confirmed = await confirmDiscard(
      context,
      title: title,
      cancel: cancel,
      discard: discard,
    );
    return confirmed
        ? CloseConfirmationChoice.discard
        : CloseConfirmationChoice.continueEditing;
  }
  return _showConfirmation(
    context,
    cancelled: CloseConfirmationChoice.continueEditing,
    builder: (close) => KConfirmation(
      title: title,
      cancel: cancel,
      action: save,
      onCancel: () => close(CloseConfirmationChoice.continueEditing),
      onAction: () => close(CloseConfirmationChoice.save),
      alternative: (
        label: discard,
        onPressed: () => close(CloseConfirmationChoice.discard),
      ),
    ),
  );
}

Future<bool> confirmDiscard(
  BuildContext context, {
  required String title,
  required String cancel,
  required String discard,
}) => _showConfirmation(
  context,
  cancelled: false,
  builder: (close) => KConfirmation(
    title: title,
    cancel: cancel,
    action: discard,
    danger: true,
    onCancel: () => close(false),
    onAction: () => close(true),
  ),
);

Future<T> _showConfirmation<T>(
  BuildContext context, {
  required T cancelled,
  required Widget Function(ValueChanged<T>) builder,
}) async {
  final scrim = KUi.of(context).colors.scrim;
  return await showDialog<T>(
        context: context,
        barrierColor: scrim,
        barrierDismissible: false,
        builder: (context) {
          void close(T result) => Navigator.of(context).pop(result);
          return CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.escape): () =>
                  close(cancelled),
            },
            child: builder(close),
          );
        },
      ) ??
      cancelled;
}

/// Confirmation content can also be contained within a session-bound page.
class KConfirmation extends StatelessWidget {
  const KConfirmation({
    super.key,
    required this.title,
    required this.action,
    required this.onAction,
    this.cancel,
    this.onCancel,
    this.detail,
    this.danger = false,
    this.alternative,
  }) : assert((cancel == null) == (onCancel == null));

  final String title, action;
  final String? cancel, detail;
  final bool danger;
  final VoidCallback? onCancel, onAction;
  final ({String label, VoidCallback onPressed})? alternative;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final inset = ui.metrics.pageInset;
    final triple = alternative != null;
    final compact =
        ui.touch || MediaQuery.sizeOf(context).width < KBreakpoint.medium;
    final cancelButton = switch (cancel) {
      final label? => KButton(
        label,
        kind: KButtonKind.neutral,
        confirmation: true,
        autofocus: true,
        onPressed: onCancel,
      ),
      null => null,
    };
    final discardButton = switch (alternative) {
      final choice? => KButton(
        choice.label,
        kind: KButtonKind.danger,
        confirmation: true,
        onPressed: choice.onPressed,
      ),
      null => null,
    };
    final actionButton = KButton(
      action,
      autofocus: cancel == null,
      kind: danger ? KButtonKind.destructive : KButtonKind.primary,
      confirmation: true,
      onPressed: onAction,
    );
    return Dialog(
      backgroundColor: ui.colors.surface,
      elevation: 0,
      shadowColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(KRadius.dialog),
        side: BorderSide(color: ui.colors.outline, width: KStroke.border),
      ),
      insetPadding: EdgeInsets.all(inset),
      constraints: BoxConstraints(
        maxWidth: compact ? KConfirm.compactMax : KLayout.dialogMax,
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
            if (triple && compact)
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: KConfirm.stackGap,
                children: [actionButton, ?discardButton, ?cancelButton],
              )
            else
              Wrap(
                alignment: triple
                    ? WrapAlignment.spaceBetween
                    : WrapAlignment.end,
                spacing: KSpace.sm,
                runSpacing: KConfirm.stackGap,
                children: [?cancelButton, ?discardButton, actionButton],
              ),
          ],
        ),
      ),
    );
  }
}
