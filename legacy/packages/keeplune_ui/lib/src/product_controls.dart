import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/semantics.dart' show SemanticsRole;
import 'package:flutter/services.dart';

import 'tokens.dart';

part 'controls/actions.dart';
part 'controls/input.dart';
part 'controls/selection.dart';
part 'controls/overlays.dart';
part 'controls/content.dart';

// Compatibility-preserving controls for existing product forms. Material is
// an internal rendering primitive; callers consume Keelune roles and states.
KDesign _design(BuildContext context) {
  final theme = Theme.of(context);
  return theme.extension<KDesign>() ??
      KDesign(
        profile: KLayout.profileForWindow(context),
        brightness: theme.brightness,
        highContrast: MediaQuery.maybeOf(context)?.highContrast ?? false,
      );
}

Widget _surface(BuildContext context, Widget child) => Theme(
  data: _design(context).theme(platform: Theme.of(context).platform),
  child: child,
);

/// Tracks the input that requested focus, independently of Flutter's desktop
/// highlight mode, which treats mouse and keyboard input alike.
class KFocusVisibility extends StatefulWidget {
  const KFocusVisibility({super.key, required this.child});

  final Widget child;

  static bool keyboardOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_KFocusInput>()?.keyboard ??
      FocusManager.instance.highlightMode == FocusHighlightMode.traditional;

  @override
  State<KFocusVisibility> createState() => _KFocusVisibilityState();
}

class _KFocusVisibilityState extends State<KFocusVisibility> {
  bool _keyboard = true;

  void _pointer(PointerEvent event) {
    if (event is PointerDownEvent && _keyboard) {
      setState(() => _keyboard = false);
    }
  }

  bool _key(KeyEvent event) {
    if (event is KeyDownEvent && !_keyboard) {
      setState(() => _keyboard = true);
    }
    return false;
  }

  @override
  void initState() {
    super.initState();
    GestureBinding.instance.pointerRouter.addGlobalRoute(_pointer);
    HardwareKeyboard.instance.addHandler(_key);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_key);
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_pointer);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _KFocusInput(keyboard: _keyboard, child: widget.child);
}

class _KFocusInput extends InheritedWidget {
  const _KFocusInput({required this.keyboard, required super.child});

  final bool keyboard;

  @override
  bool updateShouldNotify(_KFocusInput oldWidget) =>
      keyboard != oldWidget.keyboard;
}

enum KActionFocus { outline, underline }

ButtonStyle kActionStyle(
  BuildContext context,
  String role,
  ButtonStyle? custom, {
  KActionFocus focusIndicator = KActionFocus.outline,
}) {
  final d = _design(context);
  final keyboardFocus = KFocusVisibility.keyboardOf(context);
  Set<WidgetState> visualStates(Set<WidgetState> states) =>
      !keyboardFocus && states.contains(WidgetState.focused)
          ? ({...states}..remove(WidgetState.focused))
          : states;
  WidgetStateProperty<T?>? withoutPointerFocus<T>(WidgetStateProperty<T?>? value) =>
      value == null ? null : WidgetStateProperty.resolveWith((states) => value.resolve(visualStates(states)));
  final filled = role == 'KPrimaryAction';
  final tonal = role == 'KSecondaryAction';
  final baseForeground = custom?.foregroundColor;
  final defaults = ButtonStyle(
    visualDensity: VisualDensity.standard,
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    minimumSize: WidgetStatePropertyAll(
      Size(role == 'KIconButton' ? d.metrics.target : 64, d.metrics.target),
    ),
    padding: WidgetStatePropertyAll(
      role == 'KIconButton' ? const EdgeInsets.all(8) : d.metrics.buttonPadding,
    ),
    textStyle: WidgetStatePropertyAll(d.typography.control),
    backgroundColor: WidgetStatePropertyAll(
      filled
          ? d.actionFill
          : tonal
          ? d.secondaryContainer
          : Colors.transparent,
    ),
    foregroundColor: WidgetStatePropertyAll(
      filled
          ? d.onAccent
          : tonal
          ? d.onSecondaryContainer
          : d.accent,
    ),
    shape: WidgetStatePropertyAll(
      RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(KRadius.control),
      ),
    ),
  );
  // ButtonStyle.merge fills null fields; caller values must be the receiver.
  final style = (custom ?? const ButtonStyle()).merge(defaults);
  return style.copyWith(
    elevation: const WidgetStatePropertyAll(0),
    shadowColor: const WidgetStatePropertyAll(Colors.transparent),
    surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
    splashFactory: NoSplash.splashFactory,
    backgroundColor: withoutPointerFocus(style.backgroundColor),
    textStyle: WidgetStateProperty.resolveWith((states) {
      final type = style.textStyle?.resolve(visualStates(states));
      if (focusIndicator == KActionFocus.underline &&
          keyboardFocus && states.contains(WidgetState.focused) &&
          !states.contains(WidgetState.disabled)) {
        return type?.copyWith(decoration: TextDecoration.underline);
      }
      return type;
    }),
    overlayColor: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.disabled)) return Colors.transparent;
      final requested = custom?.overlayColor?.resolve(visualStates(states));
      if (requested != null) return requested;
      final foreground = baseForeground?.resolve(visualStates(states)) ?? d.text;
      if (states.contains(WidgetState.pressed))
        return d.pressedOverlay(foreground);
      if (states.contains(WidgetState.hovered))
        return d.hoverOverlay(foreground);
      return Colors.transparent;
    }),
    foregroundColor: WidgetStateProperty.resolveWith((states) {
      var color =
          baseForeground?.resolve(visualStates(states)) ??
          (filled
              ? d.onAccent
              : tonal
              ? d.onSecondaryContainer
              : role == 'KIconButton'
              ? d.secondary
              : d.accent);
      if (states.contains(WidgetState.disabled)) return d.disabled;
      if (states.contains(WidgetState.pressed))
        color = color.withValues(alpha: .65);
      return color;
    }),
    side: WidgetStateProperty.resolveWith((states) {
      if (focusIndicator == KActionFocus.outline &&
          !states.contains(WidgetState.disabled) &&
          states.contains(WidgetState.focused) &&
          keyboardFocus) {
        return BorderSide(color: d.focus, width: KStroke.focus);
      }
      return custom?.side?.resolve(visualStates(states)) ?? BorderSide.none;
    }),
  );
}
