import 'package:flutter/foundation.dart' show ChangeNotifier;
import 'package:flutter/widgets.dart' show AppLifecycleState, WidgetsBinding;

import '../src/rust/api/access.dart';
import '../src/rust/api/session_views.dart' show LockReasonView;

/// Schedules a foreground prompt only when Core offers an enabled quick unlock.
/// Presentation state survives unlock-page remounts and filters OS focus churn.
class AutoQuickUnlockController extends ChangeNotifier {
  AutoQuickUnlockController({
    required AccessPhase initialPhase,
    bool? armedInitially,
    AppLifecycleState? initialLifecycle,
    this.postBusyCooldown = const Duration(milliseconds: 800),
    DateTime Function()? clock,
  }) : _lastPhase = initialPhase,
       _armed = armedInitially ?? (initialPhase != AccessPhase.unlocked),
       _lifecycle =
           initialLifecycle ??
           WidgetsBinding.instance.lifecycleState ??
           AppLifecycleState.resumed,
       _now = clock ?? DateTime.now;

  AccessPhase _lastPhase;
  bool _armed;
  bool _awaitingResume = false;
  AppLifecycleState _lifecycle;
  final Duration postBusyCooldown;
  final DateTime Function() _now;
  DateTime? _suppressUntil;
  bool _disposed = false;

  bool _isSuppressed() =>
      _suppressUntil != null && _now().isBefore(_suppressUntil!);

  bool get _isBusyPhase =>
      _lastPhase == AccessPhase.unlocking || _lastPhase == AccessPhase.checking;

  void syncPhase(AccessPhase phase) {
    if (_disposed) return;
    if (_lastPhase == AccessPhase.unlocked && phase != AccessPhase.unlocked) {
      if (_lifecycle != AppLifecycleState.resumed) {
        _armed = true;
        _awaitingResume = false;
      } else {
        _armed = false;
      }
    } else if (_isBusyPhase && phase == AccessPhase.locked) {
      _armed = false;
      _suppressUntil = _now().add(postBusyCooldown);
    }
    if (phase == AccessPhase.unlocking || phase == AccessPhase.checking) {
      _armed = false;
    }
    if (phase == AccessPhase.unlocked) {
      _armed = false;
      _awaitingResume = false;
      _suppressUntil = null;
    }
    _lastPhase = phase;
  }

  void handleLocked(LockReasonView reason) {
    if (_disposed) return;
    if (reason == LockReasonView.manual) {
      _armed = false;
      _awaitingResume = false;
    } else if (_lifecycle != AppLifecycleState.resumed) {
      _armed = true;
      _awaitingResume = false;
    } else if (reason == LockReasonView.screenLocked ||
        reason == LockReasonView.sleep) {
      _armed = false;
      _awaitingResume = true;
    } else {
      _armed = false;
      _awaitingResume = false;
    }
  }

  void handleLifecycleState(
    AppLifecycleState state, {
    required bool pageUnobstructed,
  }) {
    if (_disposed) return;
    _lifecycle = state;
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      if (!_isBusyPhase &&
          !_isSuppressed() &&
          _lastPhase != AccessPhase.unlocked &&
          pageUnobstructed) {
        _armed = true;
        _awaitingResume = false;
      }
    } else if (state == AppLifecycleState.resumed) {
      if (_awaitingResume && !_isBusyPhase && !_isSuppressed()) {
        _awaitingResume = false;
        _armed = true;
      }
      if (_armed && !_isSuppressed()) notifyListeners();
    } else if (state == AppLifecycleState.detached) {
      _armed = false;
      _awaitingResume = false;
    }
  }

  void handleWindowActivated() {
    if (_disposed ||
        _isBusyPhase ||
        _isSuppressed() ||
        _lastPhase == AccessPhase.unlocked) {
      return;
    }
    _armed = true;
    _awaitingResume = false;
    notifyListeners();
  }

  void handleUserInput() {
    _armed = false;
    _awaitingResume = false;
  }

  String? consumeIfReady({
    required AccessView view,
    required bool introDone,
    required bool pageUnobstructed,
    required bool hasPasswordDraft,
  }) {
    if (_disposed || !_armed || _isSuppressed()) return null;
    if (_lifecycle != AppLifecycleState.resumed) return null;
    if (hasPasswordDraft || !pageUnobstructed) {
      _armed = false;
      return null;
    }
    if (!introDone || view.phase == AccessPhase.restoring) return null;
    if (view.phase != AccessPhase.locked) return null;
    final targetId = view.target?.id;
    if (targetId == null) {
      _armed = false;
      return null;
    }
    AccessAction? quick;
    for (final action in view.actions) {
      if (action.kind == AccessIntentKind.quickUnlock &&
          action.id == targetId) {
        quick = action;
        break;
      }
    }
    if (quick == null) {
      _armed = false;
      return null;
    }
    if (!quick.enabled) {
      if (view.biometric == null &&
          view.target?.unavailableReason == null &&
          view.recovery == null) {
        return null;
      }
      _armed = false;
      return null;
    }
    _armed = false;
    _suppressUntil = _now().add(postBusyCooldown);
    return targetId;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
