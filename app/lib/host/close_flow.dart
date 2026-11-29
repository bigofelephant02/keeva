import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../pages/draft_save_feedback.dart';
import '../pages/unlock_page.dart' show CloseAuthentication;
import '../src/rust/api/session.dart' as session;
import '../src/rust/api/workspace_save.dart' show DraftSaveIssueView;
import '../ui/ui.dart';
import 'effect_host.dart';

Future<bool> handleCloseRequest(
  EffectHost host,
  GlobalKey<NavigatorState> navigator,
  ValueNotifier<CloseAuthentication?> authentication,
  String id,
  session.CloseScopeView scope,
) async {
  final window = scope == session.CloseScopeView.window;
  session.CloseReplyView poll() =>
      session.requestClose(requestId: id, scope: scope);
  session.CloseReplyView cancel() => session.decideClose(
    requestId: id,
    decision: session.CloseDecisionView.continueEditing,
  );
  try {
    var result = poll();
    while (true) {
      switch (result.status) {
        case session.CloseStatusView.allow:
        case session.CloseStatusView.cancel:
          if (result.reply case final reply?) await host.run(reply);
          return result.status == session.CloseStatusView.allow;
        case session.CloseStatusView.confirm:
          final context = navigator.currentState?.overlay?.context;
          final canSave = result.canSave;
          final choice = context == null || !context.mounted
              ? CloseConfirmationChoice.continueEditing
              : await confirmClose(
                  context,
                  title: window
                      ? (canSave ? '关闭窗口前保存修改？' : '放弃修改并关闭窗口？')
                      : (canSave ? '退出应用前保存修改？' : '放弃修改并退出应用？'),
                  cancel: '继续编辑',
                  discard: window ? '放弃并关闭' : '放弃并退出',
                  save: canSave ? (window ? '保存并关闭' : '保存并退出') : null,
                );
          result = session.decideClose(
            requestId: id,
            decision: switch (choice) {
              CloseConfirmationChoice.continueEditing =>
                session.CloseDecisionView.continueEditing,
              CloseConfirmationChoice.discard =>
                session.CloseDecisionView.discard,
              CloseConfirmationChoice.save => session.CloseDecisionView.save,
            },
          );
        case session.CloseStatusView.authenticate:
          result = await _waitForCloseAuthentication(
            host,
            authentication,
            result.reply,
            window ? '取消关闭' : '取消退出',
            poll,
            cancel,
          );
        case session.CloseStatusView.startSave:
          final saved = await host.runDraftSave(Future.value(result.save!));
          if (saved?.issue case final issue?
              when issue != DraftSaveIssueView.externalModification) {
            final overlay = navigator.currentState?.overlay;
            if (overlay != null && overlay.mounted) {
              KStatusToast.showIn(overlay, draftSaveIssueText(issue));
            }
          }
          result = poll();
        case session.CloseStatusView.waitForSave:
          await host.drainDraftSaves();
          result = poll();
          if (result.status == session.CloseStatusView.waitForSave) {
            result = cancel();
          }
      }
    }
  } on Exception {
    final result = cancel();
    if (result.reply case final reply?) await host.run(reply);
    return false;
  }
}

Future<session.CloseReplyView> _waitForCloseAuthentication(
  EffectHost host,
  ValueNotifier<CloseAuthentication?> authentication,
  session.ReplyView? reply,
  String cancelLabel,
  session.CloseReplyView Function() poll,
  session.CloseReplyView Function() cancel,
) async {
  final result = Completer<session.CloseReplyView>();
  void observe() {
    if (result.isCompleted) return;
    final status = poll();
    if (status.status != session.CloseStatusView.authenticate) {
      result.complete(status);
    }
  }

  final changes = host.changes.listen((_) => observe());
  authentication.value = (
    cancel: cancelLabel,
    onCancel: () {
      if (!result.isCompleted) result.complete(cancel());
    },
  );
  try {
    if (reply != null) {
      unawaited(
        host
            .run(reply)
            .then<void>(
              (_) => observe(),
              onError: (Object error, StackTrace stack) {
                if (!result.isCompleted) result.completeError(error, stack);
              },
            ),
      );
    }
    observe();
    return await result.future;
  } finally {
    authentication.value = null;
    unawaited(changes.cancel());
  }
}

Future<void> showExternalModificationConflict(
  BuildContext context, {
  required bool Function() acknowledge,
  required Future<void> Function() requestTermination,
}) => showDialog<void>(
  context: context,
  barrierColor: KUi.of(context).colors.scrim,
  barrierDismissible: false,
  builder: (_) => PopScope(
    canPop: false,
    child: _ExternalModificationConfirmation(
      acknowledge: acknowledge,
      requestTermination: requestTermination,
    ),
  ),
);

class _ExternalModificationConfirmation extends StatefulWidget {
  const _ExternalModificationConfirmation({
    required this.acknowledge,
    required this.requestTermination,
  });

  final bool Function() acknowledge;
  final Future<void> Function() requestTermination;

  @override
  State<_ExternalModificationConfirmation> createState() =>
      _ExternalModificationConfirmationState();
}

class _ExternalModificationConfirmationState
    extends State<_ExternalModificationConfirmation> {
  var _requested = false;
  var _failed = false;

  Future<void> _exit() async {
    if (_requested) return;
    setState(() {
      _requested = true;
      _failed = false;
    });
    try {
      if (widget.acknowledge()) {
        await widget.requestTermination();
        return;
      }
    } on Exception {
      // Keep the notice available if the platform could not accept the request.
    }
    if (!mounted) return;
    setState(() {
      _requested = false;
      _failed = true;
    });
  }

  @override
  Widget build(BuildContext context) => KConfirmation(
    title: '密码库已被其他应用修改',
    detail: _failed
        ? '本次修改尚未保存。退出后，未保存的修改将丢失。\n无法退出应用。'
        : '本次修改尚未保存。退出后，未保存的修改将丢失。',
    action: '退出应用',
    onAction: _requested ? null : _exit,
  );
}
