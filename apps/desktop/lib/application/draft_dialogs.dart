import 'package:flutter/material.dart';

/// Owns the modal route of an entry draft. Retiring the draft removes that
/// exact route even if another system or application dialog is above it.
class DraftDialogs {
  DialogRoute<Object?>? _route;

  Future<T?> show<T>(
    BuildContext context,
    WidgetBuilder builder, {
    bool barrierDismissible = false,
  }) async {
    if (_route != null) return null;
    final navigator = Navigator.of(context);
    final route = DialogRoute<T>(
      context: context,
      themes: InheritedTheme.capture(from: context, to: navigator.context),
      barrierDismissible: barrierDismissible,
      builder: builder,
    );
    _route = route;
    try {
      final result = await navigator.push(route);
      await route.completed;
      return result;
    } finally {
      if (identical(_route, route)) _route = null;
    }
  }

  void close({bool afterFrame = false}) {
    final route = _route;
    _route = null;
    if (route == null) return;

    void remove() {
      if (route.isActive) route.navigator?.removeRoute(route);
    }

    if (afterFrame) {
      WidgetsBinding.instance.addPostFrameCallback((_) => remove());
    } else {
      remove();
    }
  }
}
