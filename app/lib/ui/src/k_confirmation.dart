import 'dart:async' show Completer;

import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import 'k_action.dart';
import 'k_chrome.dart';
import 'k_context.dart';
import 'k_surface.dart';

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
  Completer<bool>? _cancel;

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
    final cancelled = Completer<bool>();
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
    _cancel = cancelled;
    try {
      return await Future.any<bool>([
        navigator.push(route).then((value) => value ?? false),
        cancelled.future,
      ]);
    } finally {
      if (identical(_route, route)) _route = null;
      if (identical(_cancel, cancelled)) _cancel = null;
    }
  }

  /// Immediately dismisses any active confirmation route and clears state.
  void dismiss() {
    final route = _route;
    final cancelled = _cancel;
    _route = null;
    _cancel = null;
    if (cancelled != null && !cancelled.isCompleted) {
      cancelled.complete(false);
    }
    if (route == null) return;
    final routeNav = route.navigator;
    if (route.isActive && routeNav != null && routeNav.mounted) {
      routeNav.removeRoute(route);
    }
  }

  void dispose() {
    final route = _route;
    final cancelled = _cancel;
    _route = null;
    _cancel = null;
    if (cancelled != null && !cancelled.isCompleted) {
      cancelled.complete(false);
    }
    if (route == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final routeNav = route.navigator;
      if (route.isActive && routeNav != null && routeNav.mounted) {
        routeNav.removeRoute(route);
      }
    });
  }
}

const _confirmLabelFitCacheLimit = 64;
final _confirmLabelFitCache =
    <(String, TextStyle, double, TextScaler, TextDirection), bool>{};

bool _confirmationLabelFits(
  String text,
  TextStyle labelStyle,
  double labelBudget,
  TextScaler textScaler,
  TextDirection direction,
) {
  final key = (text, labelStyle, labelBudget, textScaler, direction);
  final cached = _confirmLabelFitCache.remove(key);
  if (cached != null) {
    _confirmLabelFitCache[key] = cached;
    return cached;
  }
  final painter = TextPainter(
    text: TextSpan(text: text, style: labelStyle),
    textDirection: direction,
    textScaler: textScaler,
    maxLines: 1,
  )..layout(maxWidth: labelBudget);
  final ok = !painter.didExceedMaxLines;
  painter.dispose();
  if (_confirmLabelFitCache.length >= _confirmLabelFitCacheLimit) {
    _confirmLabelFitCache.remove(_confirmLabelFitCache.keys.first);
  }
  return _confirmLabelFitCache[key] = ok;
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
    this.detail,
    this.danger = false,
    this.alternative,
    this.error,
    this.cancelKey,
    this.actionKey,
  }) : assert((cancel == null) == (onCancel == null));

  final String title, action;
  final String? cancel, subject, detail;
  final String? error;
  final Key? cancelKey, actionKey;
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
        key: cancelKey,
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
      key: actionKey,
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
                Text(subject, style: ui.style(KTypeTokens.confirmSubject)),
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
              if (error case final message?) ...[
                const SizedBox(height: KSpace.md),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    message,
                    style: ui.style(
                      KTypeTokens.entrySubtitle,
                      color: ui.colors.error,
                    ),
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
              else if (compact && cancelButton != null)
                LayoutBuilder(
                  builder: (context, constraints) {
                    final slotWidth = (constraints.maxWidth - KSpace.sm) / 2;
                    final labelBudget = slotWidth - 2 * KSpace.lg;
                    final labelStyle = ui.style(ui.type.confirmAction);
                    final textScaler = MediaQuery.textScalerOf(context);
                    final direction = Directionality.of(context);
                    bool fits(String text) => _confirmationLabelFits(
                      text,
                      labelStyle,
                      labelBudget,
                      textScaler,
                      direction,
                    );

                    if (labelBudget > 0 && fits(cancel!) && fits(action)) {
                      return Row(
                        spacing: KSpace.sm,
                        children: [
                          Expanded(child: cancelButton),
                          Expanded(child: actionButton),
                        ],
                      );
                    }
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: KConfirm.stackGap,
                      children: [actionButton, cancelButton],
                    );
                  },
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
