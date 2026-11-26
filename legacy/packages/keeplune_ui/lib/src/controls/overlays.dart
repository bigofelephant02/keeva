part of '../product_controls.dart';

/// Share one controller across all menu targets in a window.
class KContextMenuController {
  bool _opening = false;

  Future<void> open(Offset position, Future<void> Function(Offset) show) async {
    if (_opening) return;
    _opening = true;
    try {
      await show(position);
    } finally {
      _opening = false;
    }
  }
}

class KContextMenuTarget extends StatelessWidget {
  const KContextMenuTarget({
    super.key,
    required this.controller,
    required this.onOpen,
    required this.child,
  });

  final KContextMenuController controller;
  final Future<void> Function(Offset) onOpen;
  final Widget child;

  @override
  Widget build(BuildContext context) => GestureDetector(
    onSecondaryTapDown: (details) =>
        unawaited(controller.open(details.globalPosition, onOpen)),
    child: child,
  );
}

Future<T?> showKContextMenu<T>({
  required BuildContext context,
  required Offset position,
  required List<PopupMenuEntry<T>> items,
}) async {
  if (items.isEmpty) return null;
  final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
  final point = overlay.globalToLocal(position);
  return showMenu<T>(
    context: context,
    position: RelativeRect.fromSize(point & Size.zero, overlay.size),
    items: items,
  );
}

class KMenu<T> extends PopupMenuButton<T> {
  const KMenu({super.key, this.trailingWidth, required super.itemBuilder, super.initialValue, super.onOpened, super.onSelected, super.onCanceled, super.tooltip, super.elevation, super.shadowColor, super.surfaceTintColor, super.padding, super.menuPadding, super.child, super.borderRadius, super.splashRadius, super.icon, super.iconSize, super.offset, super.enabled, super.shape, super.color, super.iconColor, super.enableFeedback, super.constraints, super.position, super.clipBehavior, super.useRootNavigator, super.popUpAnimationStyle, super.routeSettings, super.style, super.requestFocus});
  final double? trailingWidth;

  @override PopupMenuButtonState<T> createState() => _KMenuState<T>();
}
class _KMenuState<T> extends PopupMenuButtonState<T> {
  bool _trailingMenuOpen = false;

  Future<void> _showTrailingMenu(double width) async {
    if (_trailingMenuOpen) return;
    final items = widget.itemBuilder(context);
    if (items.isEmpty) return;
    final navigator = Navigator.of(context, rootNavigator: widget.useRootNavigator);
    final overlay = navigator.overlay!.context.findRenderObject()! as RenderBox;
    final trigger = context.findRenderObject()! as RenderBox;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    RelativeRect position() {
      final edge = rtl ? trigger.size.bottomLeft(Offset.zero) : trigger.size.bottomRight(Offset.zero);
      final corner = trigger.localToGlobal(edge, ancestor: overlay);
      final anchor = Rect.fromLTWH(rtl ? corner.dx : corner.dx - width, corner.dy + 4, width, 0);
      return RelativeRect.fromSize(anchor, overlay.size);
    }
    var lastPosition = position();
    setState(() => _trailingMenuOpen = true);
    T? selection;
    try {
      widget.onOpened?.call();
      selection = await showMenu<T>(
        context: context,
        positionBuilder: (_, _) {
          if (trigger.attached && overlay.attached) lastPosition = position();
          return lastPosition;
        },
        constraints: BoxConstraints.tightFor(width: width),
        menuPadding: widget.menuPadding,
        items: items,
        useRootNavigator: widget.useRootNavigator,
      );
    } finally {
      if (mounted) setState(() => _trailingMenuOpen = false);
    }
    if (!mounted) return;
    if (selection == null) {
      widget.onCanceled?.call();
    } else {
      widget.onSelected?.call(selection);
    }
  }

  // Use the same controlled trigger as every other action. PopupMenuButton's
  // legacy internal IconButton ignores ButtonStyle and paints a circular hover.
  @override
  Widget build(BuildContext context) {
    final width = (widget as KMenu<T>).trailingWidth;
    final VoidCallback? onPressed = !widget.enabled
        ? null
        : width == null
        ? showButtonMenu
        : () => unawaited(_showTrailingMenu(width));
    if (widget.child == null) {
      return KIconButton(
        onPressed: onPressed,
        tooltip: widget.tooltip,
        isSelected: _trailingMenuOpen,
        icon: widget.icon ?? const Icon(Icons.more_vert),
        iconSize: widget.iconSize,
        color: widget.iconColor,
        padding: widget.padding,
        style: widget.style,
      );
    }
    final trigger = KTextAction(
      onPressed: onPressed,
      style: widget.style,
      child: widget.child!,
    );
    return widget.tooltip == null
        ? trigger
        : KTooltip(message: widget.tooltip!, child: trigger);
  }
}

class KAlertDialog extends AlertDialog {
  const KAlertDialog({super.key, super.icon, super.iconPadding, super.iconColor, super.title, super.titlePadding, super.titleTextStyle, super.content, super.contentPadding, super.contentTextStyle, super.actions, super.actionsPadding, super.actionsAlignment, super.actionsOverflowAlignment, super.actionsOverflowDirection, super.actionsOverflowButtonSpacing, super.buttonPadding, super.backgroundColor, super.elevation, super.shadowColor, super.surfaceTintColor, super.semanticLabel, super.insetPadding, super.clipBehavior, super.shape, super.alignment, super.constraints, super.scrollable});
  @override Widget build(BuildContext context) => _surface(context, AlertDialog(
    icon: icon,
    iconPadding: iconPadding,
    iconColor: iconColor,
    title: title,
    titlePadding: titlePadding,
    titleTextStyle: titleTextStyle ?? _design(context).typography.dialogTitle.copyWith(color: _design(context).text),
    content: content,
    contentPadding: contentPadding,
    contentTextStyle: contentTextStyle ?? _design(context).typography.body.copyWith(color: _design(context).secondary),
    actions: actions,
    actionsPadding: actionsPadding,
    actionsAlignment: actionsAlignment,
    actionsOverflowAlignment: actionsOverflowAlignment,
    actionsOverflowDirection: actionsOverflowDirection,
    actionsOverflowButtonSpacing: actionsOverflowButtonSpacing,
    buttonPadding: buttonPadding,
    backgroundColor: _design(context).elevated,
    elevation: elevation,
    shadowColor: shadowColor,
    surfaceTintColor: Colors.transparent,
    semanticLabel: semanticLabel,
    insetPadding: insetPadding,
    clipBehavior: Clip.antiAlias,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(KRadius.dialog)),
    alignment: alignment,
    constraints: constraints ?? const BoxConstraints(maxWidth: KLayout.dialogMax),
    scrollable: scrollable,
  ));
}

/// A single, in-place status surface for feedback that changes over time.
class KStatusToast extends StatelessWidget {
  const KStatusToast({super.key, required this.message, this.detail});

  final String message;
  final String? detail;

  @override
  Widget build(BuildContext context) {
    final design = _design(context);
    final style = design.typography.body.copyWith(color: design.surface);
    return IgnorePointer(
      child: Align(
        alignment: Alignment.bottomCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: design.text,
              borderRadius: BorderRadius.circular(KRadius.notice),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Wrap(
                spacing: 14,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(message, style: style, maxLines: 2, overflow: TextOverflow.ellipsis),
                  if (detail case final value?) Text(value, style: style),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class KToast extends SnackBar {
  const KToast({super.key, required super.content, super.backgroundColor, super.elevation, super.margin, super.padding, super.width, super.shape, super.hitTestBehavior, super.behavior, super.action, super.actionOverflowThreshold, super.showCloseIcon, super.closeIconColor, super.duration, super.animation, super.onVisible, super.dismissDirection, super.clipBehavior});
  @override State<SnackBar> createState() => _KToastState();
}
class _KToastState extends State<SnackBar> {
  @override Widget build(BuildContext context) => _surface(context, SnackBar(
    content: widget.content,
    backgroundColor: widget.backgroundColor ?? _design(context).text,
    elevation: 0,
    margin: widget.margin,
    padding: widget.padding,
    width: widget.width,
    shape: widget.shape ?? RoundedRectangleBorder(borderRadius: BorderRadius.circular(KRadius.notice)),
    hitTestBehavior: widget.hitTestBehavior,
    behavior: widget.behavior ?? SnackBarBehavior.floating,
    action: widget.action,
    actionOverflowThreshold: widget.actionOverflowThreshold,
    showCloseIcon: widget.showCloseIcon,
    closeIconColor: widget.closeIconColor,
    duration: widget.duration,
    animation: widget.animation,
    onVisible: widget.onVisible,
    dismissDirection: widget.dismissDirection,
    clipBehavior: widget.clipBehavior,
  ));
}

class KDialog extends Dialog {
  const KDialog({super.key, super.backgroundColor, super.elevation, super.shadowColor, super.surfaceTintColor, super.insetAnimationDuration, super.insetAnimationCurve, super.insetPadding, super.clipBehavior, super.shape, super.alignment, super.child, super.semanticsRole, super.constraints});
  @override Widget build(BuildContext context) => _surface(context, Dialog(
    backgroundColor: backgroundColor ?? _design(context).elevated,
    elevation: elevation,
    shadowColor: shadowColor,
    surfaceTintColor: Colors.transparent,
    insetAnimationDuration: insetAnimationDuration,
    insetAnimationCurve: insetAnimationCurve,
    insetPadding: insetPadding,
    clipBehavior: Clip.antiAlias,
    shape: shape ?? RoundedRectangleBorder(borderRadius: BorderRadius.circular(KRadius.dialog)),
    alignment: alignment,
    child: child,
    semanticsRole: semanticsRole,
    constraints: constraints ?? const BoxConstraints(maxWidth: KLayout.dialogMax),
  ));
}

Future<T?> showKSheet<T>({required BuildContext context, required WidgetBuilder builder,
  bool useSafeArea = true, bool isScrollControlled = true, Color? backgroundColor, ShapeBorder? shape}) {
  final d = _design(context);
  return showModalBottomSheet<T>(context: context, useSafeArea: useSafeArea,
    isScrollControlled: isScrollControlled, backgroundColor: backgroundColor ?? d.elevated,
    shape: shape ?? const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
    builder: (context) => _surface(context, builder(context)));
}
class KTooltip extends StatelessWidget {
  const KTooltip({
    super.key,
    required this.message,
    required this.child,
    this.triggerMode,
    this.excludeFromSemantics = false,
  });
  final String message;
  final Widget child;
  final TooltipTriggerMode? triggerMode;
  final bool excludeFromSemantics;
  @override Widget build(BuildContext context) {
    final d = _design(context);
    return Tooltip(message: message, waitDuration: KMotion.tooltip, triggerMode: triggerMode,
      excludeFromSemantics: excludeFromSemantics,
      textStyle: d.typography.caption.copyWith(color: d.surface),
      decoration: BoxDecoration(color: d.text, borderRadius: BorderRadius.circular(6)), child: child);
  }
}

class KMenuItem<T> extends PopupMenuItem<T> {
  const KMenuItem({super.key, super.value, super.onTap, super.enabled,
    super.height, super.padding, super.textStyle, super.labelTextStyle, super.mouseCursor, required super.child});
}
class KCheckedMenuItem<T> extends CheckedPopupMenuItem<T> {
  const KCheckedMenuItem({super.key, super.value, super.checked, super.enabled,
    super.height, super.padding = const EdgeInsets.symmetric(horizontal: 10),
    super.mouseCursor, required super.child});

  @override
  PopupMenuItemState<T, CheckedPopupMenuItem<T>> createState() =>
      _KCheckedMenuItemState<T>();
}

class _KCheckedMenuItemState<T>
    extends PopupMenuItemState<T, CheckedPopupMenuItem<T>> {
  @override
  Widget buildChild() => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      children: [
        SizedBox.square(
          dimension: 16,
          child: widget.checked ? const Icon(Icons.done, size: 16) : null,
        ),
        const SizedBox(width: 8),
        Expanded(child: widget.child ?? const SizedBox.shrink()),
      ],
    ),
  );

  @override
  Widget buildSemantics({required Widget child}) => Semantics(
    role: SemanticsRole.menuItemCheckbox,
    enabled: widget.enabled,
    checked: widget.checked,
    button: true,
    child: child,
  );
}
class KMenuDivider extends PopupMenuDivider {
  const KMenuDivider({super.key, super.height});
}
