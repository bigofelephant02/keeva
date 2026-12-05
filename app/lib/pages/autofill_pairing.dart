part of 'app_shell.dart';

/// The main window presents one Rust pairing request. Rust decides whether its
/// request ID still identifies the client awaiting authorization.
class _PairingConfirmation {
  _PairingConfirmation(this.shell);
  final AppShellState shell;
  AutofillPairingView? _pending;
  DialogRoute<bool>? _route;
  String? _displayedRequestId;
  bool _queued = false;

  void refresh(AutofillPairingView? pending) {
    _pending = pending;
    schedule();
  }

  void schedule() {
    if (_queued || (_pending == null && _route == null)) return;
    _queued = true;
    // The main window can receive pairing requests while rendering is paused.
    scheduleMicrotask(() {
      _queued = false;
      if (shell.mounted) unawaited(_present());
    });
  }

  Future<void> _present() async {
    final pending = _pending;
    final route = _route;
    if (route != null) {
      if (pending?.id != _displayedRequestId && route.isActive) {
        route.navigator?.removeRoute(route);
      }
      return;
    }
    if (pending == null || !shell.canRequestClose) return;
    final context = shell.context;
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
      if (choice != null && shell.mounted) {
        await shell.widget.host.run(
          autofillDecidePairing(id: pending.id, approved: choice),
        );
      }
    } finally {
      _route = null;
      _displayedRequestId = null;
      if (shell.mounted) refresh(autofillView().pairing);
    }
  }

  void dispose() {
    _pending = null;
    final route = _route;
    if (route != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (route.isActive) route.navigator?.removeRoute(route);
      });
    }
  }
}
