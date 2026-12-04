import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../pages/draft_save_feedback.dart';
import '../platform/platform_channel.dart';
import '../src/rust/api/session.dart';
import '../src/rust/api/workspace_save.dart';
import '../ui/ui.dart';
import 'effect_host.dart';

Future<bool> handleCloseRequest(
  EffectHost host,
  GlobalKey<NavigatorState> navigator,
  PlatformChannel platform,
  String id,
  CloseScopeView scope, {
  required bool Function() canRequestClose,
  required bool Function() hasUnsubmittedInput,
}) async {
  if (!canRequestClose()) return false;
  final cancelled = Completer<void>();
  DialogRoute<CloseDecisionView>? dialog;

  CloseReplyView request() => requestClose(
    requestId: id,
    scope: scope,
    unsubmitted: hasUnsubmittedInput(),
  );
  CloseReplyView decide(CloseDecisionView decision) =>
      decideClose(requestId: id, decision: decision);

  CloseReplyView resumeRequest() =>
      canRequestClose() ? request() : decide(CloseDecisionView.continueEditing);

  final subscription = platform.closeRequestCancellations().listen((
    cancelledId,
  ) {
    if (cancelledId != id || cancelled.isCompleted) return;
    cancelled.complete();
    decide(CloseDecisionView.continueEditing);
    if (dialog case final route? when route.isActive) {
      route.navigator?.removeRoute(route);
    }
  });

  try {
    var result = request();
    while (!cancelled.isCompleted) {
      switch (result) {
        case CloseReplyView_Allow(:final reply):
          await host.run(reply);
          return !cancelled.isCompleted;
        case CloseReplyView_Cancel():
          return false;
        case CloseReplyView_Confirm(:final canSave):
          final nav = navigator.currentState;
          final context = nav?.overlay?.context;
          if (nav == null || context == null || !context.mounted) {
            decide(CloseDecisionView.continueEditing);
            return false;
          }
          final route = closeConfirmationRoute(
            context,
            scope: scope,
            canSave: canSave,
          );
          dialog = route;
          final choice = await Future.any<CloseDecisionView?>([
            nav.push(route),
            cancelled.future.then((_) => null),
          ]);
          dialog = null;
          if (cancelled.isCompleted) return false;
          result = decide(
            canRequestClose() && choice != null
                ? choice
                : CloseDecisionView.continueEditing,
          );
        case CloseReplyView_StartSave(:final reply):
          final events = await Future.any<List<EventView>>([
            host.runSave(reply),
            cancelled.future.then((_) => const []),
          ]);
          if (cancelled.isCompleted) return false;
          final overlay = navigator.currentState?.overlay;
          if (overlay != null && overlay.mounted) {
            for (final event in events) {
              if (event
                  case EventView_Save(event: SaveEventView_Failed(:final issue))
                  when !draftSaveIssueBlocksSave(issue: issue)) {
                KStatusToast.showIn(
                  overlay,
                  draftSaveIssueText(issue),
                  tone: KToastTone.error,
                );
              }
            }
          }
          result = resumeRequest();
        case CloseReplyView_WaitForSave():
          await Future.any([host.drainSaves(), cancelled.future]);
          if (cancelled.isCompleted) return false;
          result = resumeRequest();
          if (result is CloseReplyView_WaitForSave) {
            result = decide(CloseDecisionView.continueEditing);
          }
      }
    }
    return false;
  } on Exception {
    if (!cancelled.isCompleted) decide(CloseDecisionView.continueEditing);
    return false;
  } finally {
    unawaited(subscription.cancel());
  }
}

DialogRoute<CloseDecisionView> closeConfirmationRoute(
  BuildContext context, {
  required CloseScopeView scope,
  required bool canSave,
}) {
  final window = scope == CloseScopeView.window;
  final discard = window ? '放弃并关闭' : '放弃并退出';
  return confirmationRoute<CloseDecisionView>(
    context,
    cancelled: CloseDecisionView.continueEditing,
    builder: (choose) => KConfirmation(
      key: const Key('close-confirmation'),
      title: switch ((window, canSave)) {
        (true, true) => '关闭窗口前保存修改？',
        (true, false) => '放弃修改并关闭窗口？',
        (false, true) => '退出应用前保存修改？',
        (false, false) => '放弃修改并退出应用？',
      },
      detail: canSave ? '放弃后，未保存的修改将丢失。' : '未保存的修改将丢失。',
      cancel: '继续编辑',
      onCancel: () => choose(CloseDecisionView.continueEditing),
      action: canSave ? (window ? '保存并关闭' : '保存并退出') : discard,
      onAction: () =>
          choose(canSave ? CloseDecisionView.save : CloseDecisionView.discard),
      danger: !canSave,
      alternative: canSave
          ? (label: discard, onPressed: () => choose(CloseDecisionView.discard))
          : null,
    ),
  );
}
