import 'dart:async';
import 'dart:math' show max;

import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import '../glyphs.dart';
import 'k_context.dart';
import 'k_focus.dart';
import 'k_surface.dart';
import 'k_modal_route.dart';
import 'k_tooltip.dart';

part 'k_button.dart';
part 'k_icon_action.dart';
part 'k_file_button.dart';
part 'k_menu.dart';
part 'k_menu_rows.dart';
part 'k_selection_trigger.dart';
part 'k_choice.dart';
part 'k_list_action.dart';
part 'k_selection.dart';

enum KButtonKind {
  primary,
  tonal,
  tealTonal,
  orangeTonal,
  secondary,
  neutral,
  quiet,
  danger,
  destructive,
  inverse,
}

/// 可按压表面：悬停、按下、键盘焦点与激活都在这里统一处理。
/// 不用 Material 按钮，MD3 的密度、点击区放大、水波纹都进不来。
class _KPressable extends StatefulWidget {
  const _KPressable({
    required this.onPressed,
    required this.builder,
    this.autofocus = false,
    this.preventRepeat = false,
    this.semanticLabel,
    this.selected,
    this.focusNode,
  });

  final VoidCallback? onPressed;
  final FocusNode? focusNode;
  final bool autofocus, preventRepeat;
  final String? semanticLabel;
  final bool? selected;

  final Widget Function(
    BuildContext context,
    bool hovered,
    bool pressed,
    bool keyboardFocused,
  )
  builder;

  @override
  State<_KPressable> createState() => _KPressableState();
}

class _KPressableState extends State<_KPressable> {
  FocusNode? _own;
  FocusNode get _focus => widget.focusNode ?? (_own ??= FocusNode());
  bool _hovered = false, _pressed = false, _focused = false;
  Timer? _repeatWindow;

  bool get _enabled => widget.onPressed != null;

  void _activate() {
    final action = widget.onPressed;
    if (action == null) return;
    if (widget.preventRepeat) {
      if (_repeatWindow != null) return;
      _repeatWindow = Timer(KDurations.repeatGuard, () => _repeatWindow = null);
    }
    action();
  }

  void _setPressed(bool v) {
    if (_pressed != v) setState(() => _pressed = v);
  }

  @override
  void didUpdateWidget(_KPressable old) {
    super.didUpdateWidget(old);
    if (!_enabled) {
      _hovered = false;
      _pressed = false;
    }
  }

  @override
  void dispose() {
    _repeatWindow?.cancel();
    _own?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final keyboard = KFocusVisibility.keyboardOf(context);
    return Semantics(
      button: true,
      enabled: _enabled,
      label: widget.semanticLabel,
      selected: widget.selected,
      child: FocusableActionDetector(
        focusNode: _focus,
        enabled: _enabled,
        autofocus: widget.autofocus,
        mouseCursor: _enabled
            ? SystemMouseCursors.click
            : SystemMouseCursors.basic,
        onFocusChange: (v) => setState(() => _focused = v),
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              _activate();
              return null;
            },
          ),
        },
        // 悬停与焦点高亮模式无关：直接看鼠标是否在控件上。
        child: MouseRegion(
          onEnter: (_) => setState(() => _hovered = _enabled),
          onExit: (_) => setState(() => _hovered = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: _enabled
                ? (_) {
                    _focus.requestFocus();
                    _setPressed(true);
                  }
                : null,
            onTapUp: _enabled ? (_) => _setPressed(false) : null,
            onTapCancel: _enabled ? () => _setPressed(false) : null,
            onTap: _enabled ? _activate : null,
            child: widget.builder(
              context,
              _hovered && _enabled,
              _pressed && _enabled,
              _focused && keyboard && _enabled,
            ),
          ),
        ),
      ),
    );
  }
}

LinearGradient _actionGradient(
  Color top,
  Color bottom, {
  bool slanted = false,
}) => KSurfaceGradient(
  slanted ? KLiquid.actionAngle : KLiquid.verticalAngle,
  colors: [top, bottom],
);

LinearGradient? _stateGradient(
  LinearGradient? gradient,
  Color Function(Color) stateColor,
  bool active,
) {
  if (gradient == null || !active) return gradient;
  if (gradient is KSurfaceGradient) {
    return KSurfaceGradient(
      gradient.degrees,
      colors: gradient.colors.map(stateColor).toList(),
      stops: gradient.stops,
    );
  }
  return LinearGradient(
    begin: gradient.begin,
    end: gradient.end,
    colors: gradient.colors.map(stateColor).toList(),
    stops: gradient.stops,
    tileMode: gradient.tileMode,
    transform: gradient.transform,
  );
}

Widget _surface({
  required KUi ui,
  required Color fill,
  required Color foreground,
  required bool hovered,
  required bool pressed,
  required bool focusRing,
  BorderSide side = BorderSide.none,
  double cornerRadius = KRadius.control,
  bool sheen = false,
  Color? sheenColor,
  LinearGradient? gradient,
  List<BoxShadow>? shadow,
  required Widget child,
}) {
  final radius = BorderRadius.circular(cornerRadius);
  Color stateColor(Color color) =>
      ui.overlay(color, foreground, hovered: hovered, pressed: pressed);
  Widget box = DecoratedBox(
    key: const Key('k-action-surface'),
    decoration: BoxDecoration(
      color: stateColor(fill),
      gradient: _stateGradient(gradient, stateColor, hovered || pressed),
      borderRadius: radius,
      border: side == BorderSide.none ? null : Border.fromBorderSide(side),
      boxShadow: shadow,
    ),
    child: sheen || sheenColor != null
        ? DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              borderRadius: radius,
              border: Border(
                top: BorderSide(color: sheenColor ?? ui.liquidSheen),
              ),
            ),
            child: child,
          )
        : child,
  );
  if (focusRing) {
    box = DecoratedBox(
      key: const Key('k-focus-ring'),
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        borderRadius: radius,
        border: Border.all(
          color: fill == ui.colors.primary
              ? ui.colors.onPrimary
              : fill == ui.colors.error
              ? ui.colors.onError
              : ui.colors.primary,
          width: KStroke.focus,
        ),
      ),
      child: box,
    );
  }
  return box;
}
