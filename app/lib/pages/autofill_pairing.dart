import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../host/effect_host.dart';
import '../src/rust/api/autofill.dart';
import '../ui/ui.dart';

class PairingConfirmationPresenter {
  PairingConfirmationPresenter({
    required this._host,
    required this._contextGetter,
    required this._canPresent,
    required this._readPending,
  });

  final EffectHost _host;
  final BuildContext? Function() _contextGetter;
  final bool Function() _canPresent;
  final AutofillPairingView? Function() _readPending;

  AutofillPairingView? _pending;
  PopupRoute<bool>? _route;
  String? _displayedRequestId;
  bool _queued = false;
  bool _disposed = false;

  void refresh(AutofillPairingView? pending) {
    if (_disposed) return;
    _pending = pending;
    schedule();
  }

  void schedule() {
    if (_disposed || _queued || (_pending == null && _route == null)) return;
    _queued = true;
    // The main window can receive pairing requests while rendering is paused.
    scheduleMicrotask(() {
      _queued = false;
      if (_disposed) return;
      final context = _contextGetter();
      if (context != null && context.mounted) unawaited(_present());
    });
  }

  Future<void> _present() async {
    if (_disposed) return;
    final pending = _pending;
    final route = _route;
    if (route != null) {
      if (pending?.id != _displayedRequestId) {
        removeRouteSafely(route);
      }
      return;
    }
    if (pending == null || !_canPresent()) return;
    final context = _contextGetter();
    if (context == null || !context.mounted) return;
    final shortId = pending.id.length <= 8
        ? pending.id
        : pending.id.substring(0, 8);
    final dialog = confirmationRoute<bool>(
      context,
      cancelled: false,
      builder: (close) => KConfirmation(
        title: '允许新的 Chrome 扩展连接？',
        subject: '扩展标识：$shortId',
        detail: '仅在你刚点击 Chrome 扩展时允许，允许后可在解锁时自动填充',
        cancel: '拒绝',
        onCancel: () => close(false),
        action: '允许',
        onAction: () => close(true),
      ),
    );
    _displayedRequestId = pending.id;
    _route = dialog;
    var failed = false;
    try {
      final choice = await Navigator.of(context).push(dialog);
      if (choice != null &&
          !_disposed &&
          (_contextGetter()?.mounted ?? false)) {
        try {
          await _host.run(
            autofillDecidePairing(id: pending.id, approved: choice),
          );
        } on Object {
          failed = true;
          final ctx = _contextGetter();
          if (!_disposed && ctx != null && ctx.mounted) {
            KStatusToast.show(
              ctx,
              '处理 Chrome 扩展授权失败，请重试',
              tone: KToastTone.error,
            );
          }
        }
      }
    } finally {
      if (identical(_route, dialog)) {
        _route = null;
        _displayedRequestId = null;
      }
      if (!_disposed && (_contextGetter()?.mounted ?? false)) {
        final next = _readPending();
        if (!failed || next?.id != pending.id) refresh(next);
      }
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _pending = null;
    final route = _route;
    _route = null;
    _displayedRequestId = null;
    scheduleSafeRouteRemoval(route);
  }
}
