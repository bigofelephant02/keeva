import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import 'k_action.dart';
import 'k_chrome.dart';
import 'k_context.dart';
import 'k_surface.dart';

enum CloseConfirmationChoice { continueEditing, discard, save }

Future<CloseConfirmationChoice> confirmClose(
  BuildContext context, {
  required String title,
  String? subject,
  String? detail,
  required String cancel,
  required String discard,
  required String? save,
}) async {
  if (save == null) {
    final confirmed = await confirmDiscard(
      context,
      title: title,
      subject: subject,
      detail: detail,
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
      subject: subject,
      detail: detail,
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
  String? subject,
  String? detail,
  required String cancel,
  required String discard,
}) => _showConfirmation(
  context,
  cancelled: false,
  builder: (close) => KConfirmation(
    title: title,
    subject: subject,
    detail: detail,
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
  final route = confirmationRoute<T>(
    context,
    cancelled: cancelled,
    builder: builder,
  );
  return await Navigator.of(context, rootNavigator: true).push(route) ??
      cancelled;
}

/// Calls that must revoke a pending confirmation keep this route handle.
DialogRoute<T> confirmationRoute<T>(
  BuildContext context, {
  required T cancelled,
  required Widget Function(ValueChanged<T> close) builder,
}) => DialogRoute<T>(
  context: context,
  themes: InheritedTheme.capture(
    from: context,
    to: Navigator.of(context, rootNavigator: true).context,
  ),
  useSafeArea: false,
  barrierColor: Colors.transparent,
  barrierDismissible: false,
  traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
  builder: (context) {
    void close(T result) => Navigator.of(context).pop(result);
    return Stack(
      fit: StackFit.expand,
      children: [
        const KModalScrim(dismissible: false),
        CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.escape): () =>
                close(cancelled),
          },
          child: builder(close),
        ),
      ],
    );
  },
);

/// Dismisses the confirmation when its owning page or session is disposed.
class KConfirmationController {
  DialogRoute<bool>? _route;

  Future<bool> ask(
    BuildContext context, {
    required String title,
    String? subject,
    String? detail,
    required String action,
    String cancel = '取消',
    bool danger = false,
  }) async {
    if (_route != null) return false;
    final navigator = Navigator.of(context);
    final route = confirmationRoute<bool>(
      context,
      cancelled: false,
      builder: (close) => KConfirmation(
        title: title,
        subject: subject,
        detail: detail,
        cancel: cancel,
        action: action,
        danger: danger,
        onCancel: () => close(false),
        onAction: () => close(true),
      ),
    );
    _route = route;
    try {
      return await navigator.push(route) ?? false;
    } finally {
      _route = null;
    }
  }

  void dispose() {
    final route = _route;
    if (route == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (route.isActive) route.navigator?.removeRoute(route);
    });
  }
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
    this.subject,
    this.subjectStyle,
    this.detail,
    this.danger = false,
    this.alternative,
  }) : assert((cancel == null) == (onCancel == null));

  final String title, action;
  final String? cancel, subject, detail;
  final TextStyle? subjectStyle;
  final bool danger;
  final VoidCallback? onCancel, onAction;
  final ({String label, VoidCallback onPressed})? alternative;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final triple = alternative != null;
    final compact = MediaQuery.sizeOf(context).width < KBreakpoint.medium;
    final inset = compact
        ? KControlMetrics.touch.pageInset
        : KControlMetrics.pointer.pageInset;
    final cancelButton = switch (cancel) {
      final label? => KButton(
        label,
        kind: KButtonKind.neutral,
        layout: KButtonLayout.confirmation,
        autofocus: true,
        onPressed: onCancel,
      ),
      null => null,
    };
    final discardButton = switch (alternative) {
      final choice? => KButton(
        choice.label,
        kind: KButtonKind.danger,
        layout: KButtonLayout.confirmation,
        onPressed: choice.onPressed,
      ),
      null => null,
    };
    final actionButton = KButton(
      action,
      autofocus: cancel == null,
      kind: danger ? KButtonKind.destructive : KButtonKind.primary,
      layout: KButtonLayout.confirmation,
      onPressed: onAction,
    );
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      shadowColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      insetPadding:
          KWindowChrome.paddingOf(context) +
          EdgeInsets.all(compact ? KSpace.xl : KSpace.lg),
      constraints: BoxConstraints(
        maxWidth: compact ? KConfirm.compactMax : KLayout.dialogMax,
      ),
      child: KGlassSurface(
        kind: KGlassKind.dialog,
        child: SingleChildScrollView(
          padding: EdgeInsets.all(inset),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(title, style: ui.style(KTypeTokens.dialogTitle)),
              if (subject case final subject?) ...[
                const SizedBox(height: KSpace.md),
                Text(
                  subject,
                  style: subjectStyle ?? ui.style(KTypeTokens.confirmSubject),
                ),
              ],
              if (detail case final message?) ...[
                SizedBox(height: subject == null ? KSpace.md : KSpace.xs),
                Text(
                  message,
                  style: ui.style(
                    KTypeTokens.entrySubtitle,
                    color: ui.colors.onSurfaceVariant,
                  ),
                ),
              ],
              SizedBox(height: compact ? KSpace.lg : KSpace.xl),
              if (triple && compact)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: KConfirm.stackGap,
                  children: [actionButton, ?discardButton, ?cancelButton],
                )
              else if (triple)
                OverflowBar(
                  alignment: MainAxisAlignment.spaceBetween,
                  spacing: KSpace.sm,
                  overflowAlignment: OverflowBarAlignment.end,
                  overflowSpacing: KConfirm.stackGap,
                  children: [
                    ?cancelButton,
                    Wrap(
                      alignment: WrapAlignment.end,
                      spacing: KSpace.sm,
                      runSpacing: KConfirm.stackGap,
                      children: [?discardButton, actionButton],
                    ),
                  ],
                )
              else
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: KSpace.sm,
                  runSpacing: KConfirm.stackGap,
                  children: [?cancelButton, actionButton],
                ),
            ],
          ),
        ),
      ),
    );
  }
}
