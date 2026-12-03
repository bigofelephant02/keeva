part of 'app_shell.dart';

/// The main window presents one Rust pairing request. Rust decides whether its
/// reference can still approve the client that produced the displayed code.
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
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _queued = false;
      if (shell.mounted) unawaited(_present());
    });
    WidgetsBinding.instance.ensureVisualUpdate();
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
        title: '与 Chrome 扩展配对？',
        subject: '${pending.code.substring(0, 3)} ${pending.code.substring(3)}',
        subjectStyle: KUi.of(context)
            .monospace(KTypeTokens.pairingCode)
            .copyWith(
              fontFeatures: const [FontFeature.tabularFigures()],
              letterSpacing: KTypeTokens.pairingCodeSpacing,
            ),
        detail: '请核对扩展中显示的六位配对码。',
        cancel: '拒绝',
        onCancel: () => close(false),
        action: '确认配对',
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
