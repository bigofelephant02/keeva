part of '../product_controls.dart';

class KTextAction extends TextButton {
  const KTextAction({super.key, required super.onPressed, this.focusIndicator = KActionFocus.outline, super.onLongPress, super.onHover, super.onFocusChange, ButtonStyle? style, super.focusNode, super.autofocus, super.clipBehavior, super.statesController, super.isSemanticButton, required super.child}) : _customStyle = style;
  final ButtonStyle? _customStyle;
  final KActionFocus focusIndicator;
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
  // ButtonStyleButton owns the State that builds the actual Material surface.
  // Route custom styling through that State's theme hook so raw widget.style
  // cannot bypass Keelune's disabled, pressed and keyboard-focus rules.
  @override ButtonStyle themeStyleOf(BuildContext context) =>
      kActionStyle(context, 'KTextAction', _customStyle, focusIndicator: focusIndicator)
          .merge(super.themeStyleOf(context));
}

/// Shared treatment for a compact action on a paired tonal surface.
ButtonStyle kTonalActionStyle(BuildContext context, Color fill, Color ink, {Color? border}) {
  final design = KDesign.of(context);
  return ButtonStyle(
    minimumSize: WidgetStatePropertyAll(Size(0, design.profile.touch ? 44 : 34)),
    padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 10)),
    textStyle: WidgetStatePropertyAll(design.typography.control.copyWith(fontWeight: FontWeight.w600)),
    foregroundColor: WidgetStateProperty.resolveWith((states) =>
      states.contains(WidgetState.disabled) ? design.disabled : ink),
    backgroundColor: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.disabled)) return design.navigation;
      if (states.contains(WidgetState.pressed)) return Color.lerp(fill, ink, .14);
      if (states.contains(WidgetState.hovered)) return Color.lerp(fill, ink, .08);
      return fill;
    }),
    side: border == null ? null : WidgetStateProperty.resolveWith((states) =>
      BorderSide(color: states.contains(WidgetState.focused) ? design.focus : border)),
  );
}

class KPrimaryAction extends FilledButton {
  const KPrimaryAction({super.key, required super.onPressed, super.onLongPress, super.onHover, super.onFocusChange, ButtonStyle? style, super.focusNode, super.autofocus, super.clipBehavior, super.statesController, required super.child}) : _customStyle = style;
  final ButtonStyle? _customStyle;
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
  @override ButtonStyle themeStyleOf(BuildContext context) =>
      kActionStyle(context, 'KPrimaryAction', _customStyle)
          .merge(super.themeStyleOf(context));
}

class KSecondaryAction extends OutlinedButton {
  const KSecondaryAction({super.key, required super.onPressed, super.onLongPress, super.onHover, super.onFocusChange, ButtonStyle? style, super.focusNode, super.autofocus, super.clipBehavior, super.statesController, required super.child}) : _customStyle = style;
  final ButtonStyle? _customStyle;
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
  @override ButtonStyle themeStyleOf(BuildContext context) =>
      kActionStyle(context, 'KSecondaryAction', _customStyle)
          .merge(super.themeStyleOf(context));
}

/// Small field actions share the same optical size and state treatment.
ButtonStyle kFieldIconStyle(
  BuildContext context, {
  bool generator = false,
  bool destructive = false,
  bool expanded = false,
}) {
  final d = _design(context);
  final size = Size.square(d.profile.touch ? 44 : 32);
  final palette = d.palette;
  return ButtonStyle(
    minimumSize: WidgetStatePropertyAll(size),
    fixedSize: WidgetStatePropertyAll(size),
    padding: const WidgetStatePropertyAll(EdgeInsets.zero),
    overlayColor: const WidgetStatePropertyAll(Colors.transparent),
    foregroundColor: WidgetStateProperty.resolveWith((states) {
      if (generator) return palette[KColorRole.onWorkspaceMint];
      if (destructive && states.contains(WidgetState.hovered)) return d.danger;
      return d.secondary;
    }),
    backgroundColor: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.disabled)) return Colors.transparent;
      final hovered = states.contains(WidgetState.hovered);
      if (generator && (hovered || expanded)) return palette[KColorRole.workspaceMint];
      if (destructive && hovered) return palette[KColorRole.dangerContainer];
      if (hovered || expanded || states.contains(WidgetState.focused)) {
        return palette[KColorRole.workspaceVaultIdentity];
      }
      return Colors.transparent;
    }),
  );
}

class KIconButton extends IconButton {
  const KIconButton({
    super.key,
    this.preventRepeat = false,
    super.iconSize,
    super.visualDensity,
    super.padding,
    super.alignment,
    super.splashRadius,
    super.color,
    super.focusColor,
    super.hoverColor,
    super.highlightColor,
    super.splashColor,
    super.disabledColor,
    required super.onPressed,
    super.onHover,
    super.onLongPress,
    super.mouseCursor,
    super.focusNode,
    super.autofocus,
    super.tooltip,
    super.enableFeedback,
    super.constraints,
    super.style,
    super.isSelected,
    super.selectedIcon,
    super.statesController,
    required super.icon,
  });

  /// Use for independent one-shot actions such as copy and opening a link.
  final bool preventRepeat;

  @override
  Widget build(BuildContext context) => preventRepeat
      ? _SinglePressAction(onPressed: onPressed, builder: _buildControl)
      : _buildControl(context, onPressed);

  Widget _buildControl(BuildContext context, VoidCallback? press) {
    final d = _design(context);
    final defaults = ButtonStyle(
      minimumSize: WidgetStatePropertyAll(
        Size(
          constraints?.minWidth ?? d.metrics.target,
          constraints?.minHeight ?? d.metrics.target,
        ),
      ),
      padding: WidgetStatePropertyAll(padding ?? const EdgeInsets.all(8)),
      foregroundColor: color == null ? null : WidgetStatePropertyAll(color),
      backgroundColor: isSelected == true
          ? WidgetStatePropertyAll(d.selection)
          : null,
      enableFeedback: enableFeedback,
      visualDensity: visualDensity,
      alignment: alignment,
      mouseCursor: mouseCursor == null
          ? null
          : WidgetStatePropertyAll(mouseCursor!),
    );
    final base = (style ?? const ButtonStyle()).merge(defaults);
    final iconWidget = isSelected == true ? (selectedIcon ?? icon) : icon;
    final glyph = IconTheme.merge(
      data: IconThemeData(size: iconSize ?? d.metrics.icon),
      child: iconWidget,
    );
    final label = tooltip;
    final iconHasLabel = iconWidget is Icon && iconWidget.semanticLabel != null;
    final control = TextButton(
      onPressed: press,
      onLongPress: onLongPress,
      onHover: onHover,
      focusNode: focusNode,
      autofocus: autofocus,
      statesController: statesController,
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

