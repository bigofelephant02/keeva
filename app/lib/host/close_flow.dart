import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../pages/draft_save_feedback.dart';
import '../src/rust/api/close.dart';
import '../src/rust/api/session_views.dart';
import '../src/rust/api/ui.dart';
import '../src/rust/api/workspace_save.dart';
import '../theme/theme.dart';
import '../ui/ui.dart';
import 'effect_host.dart';

Future<bool> handleCloseRequest(
  EffectHost host,
  GlobalKey<NavigatorState> navigator,
  String id,
  CloseScopeView scope, {
  required bool Function() canRequestClose,
  required bool Function() hasUnsubmittedInput,
  bool Function({required String requestId})? isRequestActive,
  Future<void> Function()? onBeforePrompt,
}) => _CloseFlowRunner(
  host: host,
  resolveNavigator: () => navigator.currentState,
  id: id,
  scope: scope,
  canRequestClose: canRequestClose,
  hasUnsubmittedInput: hasUnsubmittedInput,
  isRequestActive: isRequestActive ?? closeRequestActive,
  onBeforePrompt: onBeforePrompt,
).run();

Future<bool> handleCloseRequestWithNavigator(
  EffectHost host,
  NavigatorState? nav,
  String id,
  CloseScopeView scope, {
  required bool Function() canRequestClose,
  required bool Function() hasUnsubmittedInput,
  bool Function({required String requestId})? isRequestActive,
  Future<void> Function()? onBeforePrompt,
}) => _CloseFlowRunner(
  host: host,
  resolveNavigator: () => nav,
  id: id,
  scope: scope,
  canRequestClose: canRequestClose,
  hasUnsubmittedInput: hasUnsubmittedInput,
  isRequestActive: isRequestActive ?? closeRequestActive,
  onBeforePrompt: onBeforePrompt,
).run();

class _CloseFlowRunner {
  _CloseFlowRunner({
    required this.host,
    required this.resolveNavigator,
    required this.id,
    required this.scope,
    required this.canRequestClose,
    required this.hasUnsubmittedInput,
    required this.isRequestActive,
    this.onBeforePrompt,
  });

  final EffectHost host;
  final NavigatorState? Function() resolveNavigator;
  final String id;
  final CloseScopeView scope;
  final bool Function() canRequestClose;
  final bool Function() hasUnsubmittedInput;
  final bool Function({required String requestId}) isRequestActive;
  final Future<void> Function()? onBeforePrompt;
  bool _promptActivated = false;

  Future<void>? _activateBeforePrompt() {
    if (_promptActivated) return null;
    _promptActivated = true;
    return onBeforePrompt?.call();
  }

  KModalRoute<CloseDecisionView>? _dialog;
  KModalRoute<void>? _savingDialog;
  Completer<void>? _waiter;
  int _wakeSeq = 0;
  int _requestSeq = 0;
  bool _cancelledByCore = false;
  bool _settled = false;
  String? _lastSaveError;

  NavigatorState? _liveNav() {
    final current = resolveNavigator();
    return current != null && current.mounted ? current : null;
  }

  bool _isRequestActiveSafe(String requestId) {
    try {
      return isRequestActive(requestId: requestId);
    } on Object {
      return false;
    }
  }

  void _wake() {
    _wakeSeq++;
    final pending = _waiter;
    _waiter = null;
    if (pending != null && !pending.isCompleted) {
      pending.complete();
    }
  }

  void _onHostChanged() {
    if (_settled || _cancelledByCore) return;
    if (_isRequestActiveSafe(id)) {
      _wake();
      return;
    }
    _cancelledByCore = true;
    final activeDialog = _dialog;
    _dialog = null;
    removeRouteSafely(activeDialog);
    final activeSaving = _savingDialog;
    _savingDialog = null;
    removeRouteSafely(activeSaving);
    _wake();
  }

  CloseReplyView _request() {
    _requestSeq = _wakeSeq;
    return requestClose(
      requestId: id,
      scope: scope,
      unsubmitted: hasUnsubmittedInput(),
    );
  }

  CloseReplyView _decide(CloseDecisionView decision) {
    _requestSeq = _wakeSeq;
    return decideClose(requestId: id, decision: decision);
  }

  Future<bool> run() async {
    if (!canRequestClose()) return false;
    final eventSubscription = host.events.listen((event) {
      if (event case EventView_CloseSaveSettled(:final requestId)
          when requestId == id) {
        _wake();
      }
    });
    final changeSubscription = host.changes.listen((_) => _onHostChanged());
    try {
      var result = _request();
      while (!_cancelledByCore) {
        switch (result) {
          case CloseReplyView_Allow(:final result):
            _settled = true;
            await host.run(result);
            return true;
          case CloseReplyView_Cancel():
            return false;
          case CloseReplyView_Confirm(:final canSave):
            result = await _confirm(canSave);
          case CloseReplyView_StartSave(result: final commandResult):
            result = await _startSave(commandResult);
          case CloseReplyView_WaitForSave():
            result = await _waitForSave();
        }
      }
      return false;
    } on Object {
      if (!_settled && !_cancelledByCore && _isRequestActiveSafe(id)) {
        _decide(CloseDecisionView.continueEditing);
      }
      return false;
    } finally {
      _waiter = null;
      final activeDialog = _dialog;
      _dialog = null;
      removeRouteSafely(activeDialog);
      final activeSaving = _savingDialog;
      _savingDialog = null;
      removeRouteSafely(activeSaving);
      unawaited(eventSubscription.cancel());
      unawaited(changeSubscription.cancel());
    }
  }

  Future<CloseReplyView> _confirm(bool canSave) async {
    if (_cancelledByCore || !_isRequestActiveSafe(id)) {
      _cancelledByCore = true;
      return const CloseReplyView.cancel();
    }
    if (_activateBeforePrompt() case final activation?) {
      try {
        await activation;
      } on Object {
        // Window activation failure must not abort the close confirmation prompt.
      }
    }
    if (_cancelledByCore || !_isRequestActiveSafe(id)) {
      _cancelledByCore = true;
      return const CloseReplyView.cancel();
    }
    final nav = _liveNav();
    final context = nav?.overlay?.context;
    if (nav == null || context == null || !context.mounted) {
      _decide(CloseDecisionView.continueEditing);
      return const CloseReplyView.cancel();
    }
    final route = closeConfirmationRoute(
      context,
      scope: scope,
      canSave: canSave,
      error: _lastSaveError,
    );
    _dialog = route;
    final choice = await nav.push(route);
    if (identical(_dialog, route)) _dialog = null;
    if (_cancelledByCore || !_isRequestActiveSafe(id)) {
      _cancelledByCore = true;
      return const CloseReplyView.cancel();
    }
    return _decide(
      canRequestClose() && choice != null
          ? choice
          : CloseDecisionView.continueEditing,
    );
  }

  Future<CloseReplyView> _startSave(CommandResultView commandResult) async {
    if (_activateBeforePrompt() case final activation?) {
      try {
        await activation;
      } on Object {
        // Window activation failure must not abort the close confirmation prompt.
      }
    }
    final events = await _withCloseSavingDialog(
      _liveNav(),
      () => host.run(commandResult),
      onRouteCreated: (route) => _savingDialog = route,
      onRouteCleared: (route) {
        if (identical(_savingDialog, route)) _savingDialog = null;
      },
    );
    _lastSaveError = null;
    if (_cancelledByCore || !_isRequestActiveSafe(id)) {
      _cancelledByCore = true;
      return const CloseReplyView.cancel();
    }
    for (final event in events) {
      if (event case EventView_Save(event: SaveEventView_Failed(:final issue))
          when !draftSaveIssueBlocksSave(issue: issue)) {
        _lastSaveError = draftSaveIssueText(issue);
      }
    }
    final next = _request();
    if (next is! CloseReplyView_Confirm && _lastSaveError != null) {
      final overlay = _liveNav()?.overlay;
      if (overlay != null && overlay.mounted) {
        KStatusToast.showIn(overlay, _lastSaveError!, tone: KToastTone.error);
      }
      _lastSaveError = null;
    }
    return next;
  }

  Future<CloseReplyView> _waitForSave() async {
    if (_cancelledByCore || !_isRequestActiveSafe(id)) {
      _cancelledByCore = true;
      return const CloseReplyView.cancel();
    }
    if (_activateBeforePrompt() case final activation?) {
      try {
        await activation;
      } on Object {
        // Window activation failure must not abort the close confirmation prompt.
      }
    }
    if (_cancelledByCore || !_isRequestActiveSafe(id)) {
      _cancelledByCore = true;
      return const CloseReplyView.cancel();
    }
    if (_wakeSeq == _requestSeq) {
      final nextWake = Completer<void>();
      _waiter = nextWake;
      await _withCloseSavingDialog(
        _liveNav(),
        () => nextWake.future,
        onRouteCreated: (route) => _savingDialog = route,
        onRouteCleared: (route) {
          if (identical(_savingDialog, route)) _savingDialog = null;
        },
      );
      if (identical(_waiter, nextWake)) _waiter = null;
    }
    if (_cancelledByCore || !_isRequestActiveSafe(id)) {
      _cancelledByCore = true;
      return const CloseReplyView.cancel();
    }
    return _request();
  }
}

Future<T> _withCloseSavingDialog<T>(
  NavigatorState? nav,
  Future<T> Function() run, {
  void Function(KModalRoute<void>)? onRouteCreated,
  void Function(KModalRoute<void>)? onRouteCleared,
}) async {
  final activeNav = nav != null && nav.mounted ? nav : null;
  final context = activeNav?.overlay?.context;
  KModalRoute<void>? route;
  if (activeNav != null && context != null && context.mounted) {
    route = KModalRoute<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) {
        final ui = KUi.of(context);
        return PopScope<void>(
          canPop: false,
          child: KDialogShell(
            key: const Key('close-flow-saving'),
            title: '正在保存…',
            showClose: false,
            child: Row(
              spacing: KSpace.sm,
              children: [
                const KSpinner(key: Key('close-flow-saving-spinner')),
                Expanded(
                  child: Text(
                    '完成前请勿强制退出',
                    style: ui.style(
                      ui.type.caption,
                      color: ui.colors.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
    onRouteCreated?.call(route);
    unawaited(activeNav.push(route));
  }
  try {
    return await run();
  } finally {
    if (route != null) onRouteCleared?.call(route);
    removeRouteSafely(route);
  }
}

KModalRoute<CloseDecisionView> closeConfirmationRoute(
  BuildContext context, {
  required CloseScopeView scope,
  required bool canSave,
  String? error,
}) {
  final (title, action, discard) = switch ((scope, canSave)) {
    (CloseScopeView.window, true) => ('关闭窗口前保存修改？', '保存并关闭', '放弃并关闭'),
    (CloseScopeView.window, false) => ('放弃修改并关闭窗口？', '放弃并关闭', '放弃并关闭'),
    (CloseScopeView.secondaryWindow, true) => ('关闭前保存修改？', '保存并关闭', '放弃并关闭'),
    (CloseScopeView.secondaryWindow, false) => ('放弃修改并关闭？', '放弃并关闭', '放弃并关闭'),
    (CloseScopeView.process, true) => ('退出应用前保存修改？', '保存并退出', '放弃并退出'),
    (CloseScopeView.process, false) => ('放弃修改并退出应用？', '放弃并退出', '放弃并退出'),
  };
  final detail = canSave ? '可先保存修改，或直接放弃未保存的更改' : '当前无法保存，未保存的修改将丢失';
  return confirmationRoute<CloseDecisionView>(
    context,
    cancelled: CloseDecisionView.continueEditing,
    builder: (choose) => KConfirmation(
      key: const Key('close-confirmation'),
      title: title,
      detail: detail,
      error: error,
      cancel: '继续编辑',
      onCancel: () => choose(CloseDecisionView.continueEditing),
      action: action,
      onAction: () =>
          choose(canSave ? CloseDecisionView.save : CloseDecisionView.discard),
      danger: !canSave,
      alternative: canSave
          ? (label: discard, onPressed: () => choose(CloseDecisionView.discard))
          : null,
    ),
  );
}
