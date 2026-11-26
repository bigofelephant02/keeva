import 'package:material_ui/material_ui.dart';

/// Owns modal routes for one workflow, including prompts opened inside it.
class DraftDialogs {
  DraftDialogs({this.allowNested = false});

  final bool allowNested;
  final _routes = <DialogRoute<Object?>>[];

  bool get isOpen => _routes.isNotEmpty;

  bool owns(Route<dynamic>? route) => _routes.contains(route);

  Future<T?> show<T>(
    BuildContext context,
    WidgetBuilder builder, {
    bool barrierDismissible = false,
    Color barrierColor = Colors.black54,
  }) async {
    if (!allowNested && _routes.isNotEmpty) return null;
    final navigator = Navigator.of(context);
    final route = DialogRoute<T>(
      context: context,
      themes: InheritedTheme.capture(from: context, to: navigator.context),
      barrierDismissible: barrierDismissible,
      barrierColor: barrierColor,
      builder: builder,
    );
    _routes.add(route);
    try {
      final result = await navigator.push(route);
      await route.completed;
      return result;
    } finally {
      _routes.remove(route);
    }
  }

  void close({bool afterFrame = false}) {
    if (_routes.isEmpty) return;
    final retiring = _routes.reversed.toList();
    _routes.clear();

    void remove() {
      for (final route in retiring) {
        if (route.isActive) route.navigator?.removeRoute(route);
      }
    }

    if (afterFrame) {
      WidgetsBinding.instance.addPostFrameCallback((_) => remove());
    } else {
      remove();
    }
  }
}
