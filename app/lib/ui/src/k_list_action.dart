part of 'k_action.dart';

/// 可选择的导航或内容行。压按、键盘焦点与其他动作按钮一致。
class KListAction extends StatelessWidget {
  const KListAction({
    super.key,
    required this.label,
    required this.child,
    required this.onPressed,
    this.selected = false,
    this.focusNode,
  });

  final String label;
  final Widget child;
  final VoidCallback onPressed;
  final bool selected;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    return Semantics(
      selected: selected,
      child: _KPressable(
        semanticLabel: label,
        focusNode: focusNode,
        onPressed: onPressed,
        builder: (_, hovered, pressed, ring) => _surface(
          ui: ui,
          fill: selected ? ui.colors.primaryContainer : Colors.transparent,
          foreground: ui.colors.onSurface,
          hovered: hovered,
          pressed: pressed,
          focusRing: ring,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: ui.actionExtent),
            child: ExcludeSemantics(child: child),
          ),
        ),
      ),
    );
  }
}
