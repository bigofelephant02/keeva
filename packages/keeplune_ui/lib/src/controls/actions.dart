part of '../product_controls.dart';

class KTextAction extends TextButton {
  const KTextAction({super.key, required super.onPressed, super.onLongPress, super.onHover, super.onFocusChange, super.style, super.focusNode, super.autofocus, super.clipBehavior, super.statesController, super.isSemanticButton, required super.child});
  factory KTextAction.icon({Key? key, required VoidCallback? onPressed, VoidCallback? onLongPress,
    ButtonStyle? style, FocusNode? focusNode, bool autofocus = false,
    Clip clipBehavior = Clip.antiAlias, WidgetStatesController? statesController,
    required Widget icon, required Widget label, IconAlignment iconAlignment = IconAlignment.start}) => KTextAction(
      key: key, onPressed: onPressed, onLongPress: onLongPress, style: style,
      focusNode: focusNode, autofocus: autofocus, clipBehavior: clipBehavior, statesController: statesController,
      child: Row(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center,
        children: iconAlignment == IconAlignment.start
          ? [icon, const SizedBox(width: 6), Flexible(child: label)]
          : [Flexible(child: label), const SizedBox(width: 6), icon]));
  @override Widget build(BuildContext context) => _surface(context, TextButton(
    onPressed: onPressed,
    onLongPress: onLongPress,
    onHover: onHover,
    onFocusChange: onFocusChange,
    style: kActionStyle(context, 'KTextAction', style),
    focusNode: focusNode,
    autofocus: autofocus,
    clipBehavior: Clip.antiAlias,
    statesController: statesController,
    isSemanticButton: isSemanticButton,
    child: child!,
  ));
}

class KPrimaryAction extends FilledButton {
  const KPrimaryAction({super.key, required super.onPressed, super.onLongPress, super.onHover, super.onFocusChange, super.style, super.focusNode, super.autofocus, super.clipBehavior, super.statesController, required super.child});
  factory KPrimaryAction.icon({Key? key, required VoidCallback? onPressed, VoidCallback? onLongPress,
    ButtonStyle? style, FocusNode? focusNode, bool autofocus = false,
    Clip clipBehavior = Clip.antiAlias, WidgetStatesController? statesController,
    required Widget icon, required Widget label, IconAlignment iconAlignment = IconAlignment.start}) => KPrimaryAction(
      key: key, onPressed: onPressed, onLongPress: onLongPress, style: style,
      focusNode: focusNode, autofocus: autofocus, clipBehavior: clipBehavior, statesController: statesController,
      child: Row(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center,
        children: iconAlignment == IconAlignment.start
          ? [icon, const SizedBox(width: 6), Flexible(child: label)]
          : [Flexible(child: label), const SizedBox(width: 6), icon]));
  @override Widget build(BuildContext context) => _surface(context, FilledButton(
    onPressed: onPressed,
    onLongPress: onLongPress,
    onHover: onHover,
    onFocusChange: onFocusChange,
    style: kActionStyle(context, 'KPrimaryAction', style),
    focusNode: focusNode,
    autofocus: autofocus,
    clipBehavior: Clip.antiAlias,
    statesController: statesController,
    child: child!,
  ));
}

class KSecondaryAction extends OutlinedButton {
  const KSecondaryAction({super.key, required super.onPressed, super.onLongPress, super.onHover, super.onFocusChange, super.style, super.focusNode, super.autofocus, super.clipBehavior, super.statesController, required super.child});
  factory KSecondaryAction.icon({Key? key, required VoidCallback? onPressed, VoidCallback? onLongPress,
    ButtonStyle? style, FocusNode? focusNode, bool autofocus = false,
    Clip clipBehavior = Clip.antiAlias, WidgetStatesController? statesController,
    required Widget icon, required Widget label, IconAlignment iconAlignment = IconAlignment.start}) => KSecondaryAction(
      key: key, onPressed: onPressed, onLongPress: onLongPress, style: style,
      focusNode: focusNode, autofocus: autofocus, clipBehavior: clipBehavior, statesController: statesController,
      child: Row(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center,
        children: iconAlignment == IconAlignment.start
          ? [icon, const SizedBox(width: 6), Flexible(child: label)]
          : [Flexible(child: label), const SizedBox(width: 6), icon]));
  @override Widget build(BuildContext context) => _surface(context, OutlinedButton(
    onPressed: onPressed,
    onLongPress: onLongPress,
    onHover: onHover,
    onFocusChange: onFocusChange,
    style: kActionStyle(context, 'KSecondaryAction', style),
    focusNode: focusNode,
    autofocus: autofocus,
    clipBehavior: Clip.antiAlias,
    statesController: statesController,
    child: child!,
  ));
}

class KIconButton extends IconButton {
  const KIconButton({super.key, this.preventRepeat = false, super.iconSize, super.visualDensity, super.padding, super.alignment, super.splashRadius, super.color, super.focusColor, super.hoverColor, super.highlightColor, super.splashColor, super.disabledColor, required super.onPressed, super.onHover, super.onLongPress, super.mouseCursor, super.focusNode, super.autofocus, super.tooltip, super.enableFeedback, super.constraints, super.style, super.isSelected, super.selectedIcon, super.statesController, required super.icon});
  /// Use for independent one-shot actions such as copy and opening a link.
  final bool preventRepeat;

  @override Widget build(BuildContext context) => preventRepeat
      ? _SinglePressAction(onPressed: onPressed, builder: _buildControl)
      : _buildControl(context, onPressed);

  Widget _buildControl(BuildContext context, VoidCallback? press) {
    final d = _design(context);
    final base = ButtonStyle(
      minimumSize: WidgetStatePropertyAll(Size(constraints?.minWidth ?? d.metrics.target, constraints?.minHeight ?? d.metrics.target)),
      padding: WidgetStatePropertyAll(padding ?? const EdgeInsets.all(8)),
      foregroundColor: color == null ? null : WidgetStatePropertyAll(color),
      backgroundColor: isSelected == true ? WidgetStatePropertyAll(d.selection) : null,
      enableFeedback: enableFeedback,
    ).merge(style);
    final iconWidget = isSelected == true ? (selectedIcon ?? icon) : icon;
    final glyph = IconTheme.merge(
      data: IconThemeData(size: iconSize ?? d.metrics.icon),
      child: iconWidget,
    );
    final label = tooltip;
    final iconHasLabel = iconWidget is Icon && iconWidget.semanticLabel != null;
    final control = TextButton(
      onPressed: press,
      focusNode: focusNode,
      autofocus: autofocus,
      clipBehavior: Clip.antiAlias,
      style: kActionStyle(context, 'KIconButton', base),
      child: label == null || iconHasLabel
          ? glyph
          : Semantics(label: label, child: glyph),
    );
    return _surface(
      context,
      label == null
          ? control
          : KTooltip(
              message: label,
              excludeFromSemantics: true,
              child: control,
            ),
    );
  }
}

class _SinglePressAction extends StatefulWidget {
  const _SinglePressAction({required this.onPressed, required this.builder});

  final VoidCallback? onPressed;
  final Widget Function(BuildContext, VoidCallback?) builder;

  @override
  State<_SinglePressAction> createState() => _SinglePressActionState();
}

class _SinglePressActionState extends State<_SinglePressAction> {
  Timer? _repeatWindow;

  void _press() {
    final action = widget.onPressed;
    if (action == null || _repeatWindow != null) return;
    _repeatWindow = Timer(const Duration(milliseconds: 250), () {
      _repeatWindow = null;
    });
    action();
  }

  @override
  void dispose() {
    _repeatWindow?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      widget.builder(context, widget.onPressed == null ? null : _press);
}

class KSelectionTrigger extends StatelessWidget {
  const KSelectionTrigger({super.key, required this.child, this.onPressed, this.maxWidth = 256});
  final Widget child;
  final VoidCallback? onPressed;
  final double maxWidth;
  @override Widget build(BuildContext context) {
    final d = _design(context);
    return Center(child: ConstrainedBox(constraints: BoxConstraints(maxWidth: maxWidth),
      child: KTextAction(onPressed: onPressed,
        style: ButtonStyle(foregroundColor: WidgetStatePropertyAll(d.secondary),
          padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 12, vertical: 8))),
        child: child)));
  }
}

