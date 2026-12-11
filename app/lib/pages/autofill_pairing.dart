import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../host/effect_host.dart';
import '../src/rust/api/autofill.dart';
import '../ui/ui.dart';

/// Presents one pending Rust pairing request via small callbacks and the Core
/// projection, without coupling to `AppShellState` internals.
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
  DialogRoute<bool>? _route;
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
        final nav = route.navigator;
        if (route.isActive && nav != null && nav.mounted) {
          nav.removeRoute(route);
        }
      }
      return;
    }
    if (pending == null || !_canPresent()) return;
    final context = _contextGetter();
    if (context == null || !context.mounted) return;
    final dialog = confirmationRoute<bool>(
      context,
      cancelled: false,
      builder: (close) => KConfirmation(
        title: '允许新的浏览器扩展连接？',
        detail: '仅在你刚在 Chrome 中点击 Keelune 扩展时允许。允许后，该客户端可在密码库解锁时请求自动填充。',
        cancel: '拒绝',
        onCancel: () => close(false),
        action: '允许',
        onAction: () => close(true),
      ),
    );
    _displayedRequestId = pending.id;
    _route = dialog;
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
          final ctx = _contextGetter();
          if (!_disposed && ctx != null && ctx.mounted) {
            KStatusToast.show(ctx, '未能处理浏览器授权请求。', tone: KToastTone.error);
          }
        }
      }
    } finally {
      if (identical(_route, dialog)) {
        _route = null;
        _displayedRequestId = null;
      }
      if (!_disposed && (_contextGetter()?.mounted ?? false)) {
        refresh(_readPending());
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
    if (route != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final nav = route.navigator;
        if (route.isActive && nav != null && nav.mounted) {
          nav.removeRoute(route);
        }
      });
    }
  }
}
