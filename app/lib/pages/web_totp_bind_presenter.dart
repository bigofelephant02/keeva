import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../host/effect_host.dart';
import '../src/rust/api/autofill.dart';
import '../src/rust/api/session_views.dart';
import '../ui/ui.dart';
import 'web_totp_bind.dart';

/// Presents one pending Rust web TOTP bind via small callbacks and the Core
/// projection, without depending on `AppShellState` internals.
class WebTotpBindPresenter {
  WebTotpBindPresenter({
    required this._host,
    required this._contextGetter,
    required this._canPresent,
    WebTotpBindView? Function()? readBind,
  }) : _readBind = readBind ?? defaultRead;

  final EffectHost _host;
  final BuildContext? Function() _contextGetter;
  final bool Function() _canPresent;
  final WebTotpBindView? Function() _readBind;

  DialogRoute<void>? _route;
  String? _displayedId;
  bool _queued = false;
  bool _disposed = false;

  static WebTotpBindView? defaultRead() {
    try {
      return autofillWebTotpBindView();
    } on OpenErrorView {
      return null;
    }
  }

  void schedule() {
    if (_disposed || _queued || (_route == null && _readBind() == null)) return;
    _queued = true;
    scheduleMicrotask(() {
      _queued = false;
      if (_disposed) return;
      final context = _contextGetter();
      if (context != null && context.mounted) unawaited(_present());
    });
  }

  void _removeRouteSafely(DialogRoute<void>? route) {
    if (route == null || !route.isActive) return;
    final nav = route.navigator;
    if (nav != null && nav.mounted) nav.removeRoute(route);
  }

  Future<void> _present() async {
    if (_disposed) return;
    final view = _readBind();
    final route = _route;
    if (route != null) {
      if (view?.bindId != _displayedId) _removeRouteSafely(route);
      return;
    }
    if (view == null || !_canPresent()) return;
    final context = _contextGetter();
    if (context == null || !context.mounted) return;
    final dialog = _buildDialogRoute(context, view);
    final id = view.bindId;
    _displayedId = id;
    _route = dialog;
    try {
      await Navigator.of(context).push(dialog);
    } finally {
      if (identical(_route, dialog)) {
        _route = null;
        _displayedId = null;
      }
      if (!_disposed &&
          (_contextGetter()?.mounted ?? false) &&
          _readBind()?.bindId != id) {
        schedule();
      }
    }
  }

  DialogRoute<void> _buildDialogRoute(
    BuildContext context,
    WebTotpBindView view,
  ) => DialogRoute<void>(
    context: context,
    themes: InheritedTheme.capture(
      from: context,
      to: Navigator.of(context, rootNavigator: true).context,
    ),
    useSafeArea: false,
    barrierColor: Colors.transparent,
    barrierDismissible: false,
    traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
    builder: (routeContext) => Stack(
      fit: StackFit.expand,
      children: [
        const KModalScrim(dismissible: false),
        WebTotpBindDialog(
          initial: view,
          host: _host,
          readBind: _readBind,
          onClose: () {
            if (routeContext.mounted) Navigator.of(routeContext).pop();
          },
        ),
      ],
    ),
  );

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    final route = _route;
    _route = null;
    _displayedId = null;
    if (route != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _removeRouteSafely(route);
      });
    }
  }
}
