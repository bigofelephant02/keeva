import 'dart:async';

import 'package:flutter/foundation.dart' show VoidCallback;

import '../platform/platform_channel.dart';
import '../src/rust/api/close.dart';
import 'effect_host.dart';

String _wireScope(CloseScopeView scope) => switch (scope) {
  CloseScopeView.window => 'window',
  CloseScopeView.process => 'process',
  CloseScopeView.secondaryWindow => 'secondaryWindow',
};

/// Coordinates multi-window close and termination steps driven by Rust.
class CloseCoordinator {
  CloseCoordinator({
    required this.platform,
    this.host,
    CloseCoordinationStepView Function({
      required CloseCoordinationKindView kind,
      required List<String> openSecondaryIds,
    })?
    begin,
    CloseCoordinationStepView Function({
      required String requestId,
      required bool approved,
    })?
    advance,
    CloseCoordinationStepView Function({required String requestId})? timeout,
    bool Function({required String requestId})? isRequestActive,
  }) : _begin = begin ?? beginCloseCoordination,
       _advance = advance ?? advanceCloseCoordination,
       _timeout = timeout ?? timeoutCloseCoordination,
       _isRequestActive = isRequestActive ?? closeRequestActive {
    host?.addDisposer(dispose);
  }

  final PlatformChannel platform;
  final EffectHost? host;
  final CloseCoordinationStepView Function({
    required CloseCoordinationKindView kind,
    required List<String> openSecondaryIds,
  })
  _begin;
  final CloseCoordinationStepView Function({
    required String requestId,
    required bool approved,
  })
  _advance;
  final CloseCoordinationStepView Function({required String requestId})
  _timeout;
  final bool Function({required String requestId}) _isRequestActive;

  bool _active = false;
  bool _disposed = false;
  List<String>? _queuedSecondaryIds;
  Timer? _activeTimer;
  VoidCallback? _cancelPendingStep;

  bool get hasActiveTimer => _activeTimer?.isActive ?? false;

  Future<void> coordinate(String kind, List<String> secondaryWindowIds) async {
    if (_disposed) return;
    final kindView = switch (kind) {
      'window' => CloseCoordinationKindView.window,
      'termination' => CloseCoordinationKindView.termination,
      _ => null,
    };
    if (kindView == null) return;

    if (_active) {
      if (kindView == CloseCoordinationKindView.termination) {
        _queuedSecondaryIds = List<String>.of(secondaryWindowIds);
      }
      _beginSafe(kind: kindView, openSecondaryIds: secondaryWindowIds);
      return;
    }

    _active = true;
    try {
      final step = _beginSafe(
        kind: kindView,
        openSecondaryIds: secondaryWindowIds,
      );
      await _runLoop(step);
    } finally {
      _active = false;
      _queuedSecondaryIds = null;
    }
  }

  Future<void> _runLoop(CloseCoordinationStepView initial) async {
    var step = initial;
    while (!_disposed) {
      switch (step) {
        case CloseCoordinationStepView_PromptWindow(
          :final requestId,
          :final windowId,
          :final scope,
          :final timeoutMs,
        ):
          step = await _promptStep(
            requestId: requestId,
            windowId: windowId,
            scope: scope,
            timeoutMs: timeoutMs,
          );
        case CloseCoordinationStepView_HideAndPromptNext(
          :final hideWindowId,
          :final requestId,
          :final nextWindowId,
          :final scope,
          :final timeoutMs,
        ):
          step = await _hideAndPromptNext(
            hideWindowId: hideWindowId,
            requestId: requestId,
            nextWindowId: nextWindowId,
            scope: scope,
            timeoutMs: timeoutMs,
          );
        case CloseCoordinationStepView_CommitTerminate(:final closeWindowIds):
          _queuedSecondaryIds = null;
          await _completeTerminationSafe(closeWindowIds);
          return;
        case CloseCoordinationStepView_AbortTerminate(:final restoreWindowIds):
          _queuedSecondaryIds = null;
          await _restoreSecondaryWindowsSafe(restoreWindowIds);
          return;
        case CloseCoordinationStepView_StartQueuedTermination():
          final queued = _queuedSecondaryIds ?? const <String>[];
          _queuedSecondaryIds = null;
          step = _beginSafe(
            kind: CloseCoordinationKindView.termination,
            openSecondaryIds: queued,
          );
        case CloseCoordinationStepView_NoOp():
          _queuedSecondaryIds = null;
          return;
      }
    }
  }

  Future<CloseCoordinationStepView> _hideAndPromptNext({
    required String hideWindowId,
    required String requestId,
    required String nextWindowId,
    required CloseScopeView scope,
    required BigInt timeoutMs,
  }) async {
    try {
      await platform.hideSecondaryWindow(windowId: hideWindowId);
    } on Object {
      return _advanceSafe(requestId: requestId, approved: false);
    }
    if (_disposed) return const CloseCoordinationStepView.noOp();
    return _promptStep(
      requestId: requestId,
      windowId: nextWindowId,
      scope: scope,
      timeoutMs: timeoutMs,
    );
  }

  Future<CloseCoordinationStepView> _promptStep({
    required String requestId,
    required String windowId,
    required CloseScopeView scope,
    required BigInt timeoutMs,
  }) {
    final completer = Completer<CloseCoordinationStepView>();
    var settled = false;
    Timer? timer;

    bool claimSettle() {
      if (settled) return false;
      settled = true;
      timer?.cancel();
      if (identical(_activeTimer, timer)) _activeTimer = null;
      _cancelPendingStep = null;
      return true;
    }

    void complete(CloseCoordinationStepView next) {
      if (!completer.isCompleted) completer.complete(next);
    }

    late void Function(Duration delay) armTimer;
    armTimer = (Duration delay) {
      if (settled || _disposed) return;
      timer?.cancel();
      late final Timer current;
      current = Timer(delay, () {
        unawaited(
          _onTimerExpired(
            current: current,
            requestId: requestId,
            isSettled: () => settled || _disposed,
            rearm: () => armTimer(const Duration(milliseconds: 50)),
            claimSettle: claimSettle,
            complete: complete,
          ),
        );
      });
      timer = current;
      _activeTimer = current;
    };

    _cancelPendingStep = () {
      if (claimSettle()) complete(const CloseCoordinationStepView.noOp());
    };
    final ms = timeoutMs.toInt();
    armTimer(Duration(milliseconds: ms < 0 ? 0 : ms));
    unawaited(
      _invokePrompt(
        requestId: requestId,
        windowId: windowId,
        scope: scope,
      ).then((approved) {
        if (!settled && !_disposed && claimSettle()) {
          complete(_advanceSafe(requestId: requestId, approved: approved));
        }
      }),
    );
    return completer.future;
  }

  Future<void> _onTimerExpired({
    required Timer current,
    required String requestId,
    required bool Function() isSettled,
    required void Function() rearm,
    required bool Function() claimSettle,
    required void Function(CloseCoordinationStepView) complete,
  }) async {
    if (isSettled() || !identical(_activeTimer, current)) return;
    final next = _timeoutSafe(requestId: requestId);
    if (next is CloseCoordinationStepView_NoOp &&
        _isRequestActiveSafe(requestId)) {
      rearm();
      return;
    }
    if (!claimSettle()) return;
    await _notifyChangedSafe();
    complete(_disposed ? const CloseCoordinationStepView.noOp() : next);
  }

  Future<bool> _invokePrompt({
    required String requestId,
    required String windowId,
    required CloseScopeView scope,
  }) async {
    try {
      return await platform.promptWindowClose(
        requestId: requestId,
        windowId: windowId,
        scope: _wireScope(scope),
      );
    } on Object {
      return false;
    }
  }

  bool _isRequestActiveSafe(String requestId) {
    try {
      return _isRequestActive(requestId: requestId);
    } on Object {
      return false;
    }
  }

  Future<void> _notifyChangedSafe() async {
    try {
      await host?.notifyChanged();
    } on Object {
      // Peer/local change notification failures must not stall recovery.
    }
  }

  CloseCoordinationStepView _beginSafe({
    required CloseCoordinationKindView kind,
    required List<String> openSecondaryIds,
  }) {
    try {
      return _begin(kind: kind, openSecondaryIds: openSecondaryIds);
    } on Object {
      return const CloseCoordinationStepView.noOp();
    }
  }

  CloseCoordinationStepView _advanceSafe({
    required String requestId,
    required bool approved,
  }) {
    try {
      return _advance(requestId: requestId, approved: approved);
    } on Object {
      return const CloseCoordinationStepView.noOp();
    }
  }

  CloseCoordinationStepView _timeoutSafe({required String requestId}) {
    try {
      return _timeout(requestId: requestId);
    } on Object {
      return const CloseCoordinationStepView.noOp();
    }
  }

  Future<void> _completeTerminationSafe(List<String> closeWindowIds) async {
    try {
      await platform.completeTermination(closeWindowIds: closeWindowIds);
    } on Object {
      // Never throw from method-channel termination completion.
    }
  }

  Future<void> _restoreSecondaryWindowsSafe(
    List<String> restoreWindowIds,
  ) async {
    try {
      await platform.restoreSecondaryWindows(windowIds: restoreWindowIds);
    } on Object {
      // Never throw from method-channel window restoration.
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _queuedSecondaryIds = null;
    _activeTimer?.cancel();
    _activeTimer = null;
    final cancel = _cancelPendingStep;
    _cancelPendingStep = null;
    cancel?.call();
  }
}
