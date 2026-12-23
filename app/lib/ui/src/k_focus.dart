import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// 记录最近一次输入来自键盘还是指针。Flutter 桌面的 highlightMode 不区分二者，
/// 所以焦点描边由这里决定：只有键盘操作后才显示。放在应用根部一次。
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
  static final _navigationKeys = <LogicalKeyboardKey>{
    LogicalKeyboardKey.tab,
    LogicalKeyboardKey.arrowUp,
    LogicalKeyboardKey.arrowDown,
    LogicalKeyboardKey.arrowLeft,
    LogicalKeyboardKey.arrowRight,
    LogicalKeyboardKey.home,
    LogicalKeyboardKey.end,
    LogicalKeyboardKey.pageUp,
    LogicalKeyboardKey.pageDown,
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.space,
    LogicalKeyboardKey.escape,
  };

  bool _keyboard = false;

  void _pointer(PointerEvent event) {
    if (event is PointerDownEvent && _keyboard) {
      setState(() => _keyboard = false);
    }
  }

  static final _textInputKeys = <LogicalKeyboardKey>{
    LogicalKeyboardKey.arrowUp,
    LogicalKeyboardKey.arrowDown,
    LogicalKeyboardKey.arrowLeft,
    LogicalKeyboardKey.arrowRight,
    LogicalKeyboardKey.home,
    LogicalKeyboardKey.end,
    LogicalKeyboardKey.pageUp,
    LogicalKeyboardKey.pageDown,
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.space,
  };

  bool _isEditingText() {
    final focusContext = FocusManager.instance.primaryFocus?.context;
    if (focusContext == null || !focusContext.mounted) return false;
    if (focusContext.widget is EditableText) return true;
    return focusContext.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  bool _key(KeyEvent event) {
    if (event is KeyDownEvent && !_keyboard) {
      final hardware = HardwareKeyboard.instance;
      final shortcut =
          hardware.isMetaPressed ||
          hardware.isControlPressed ||
          hardware.isAltPressed;
      if (!shortcut && _navigationKeys.contains(event.logicalKey)) {
        if (_textInputKeys.contains(event.logicalKey) && _isEditingText()) {
          return false;
        }
        setState(() => _keyboard = true);
      }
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
