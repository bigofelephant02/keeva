part of 'k_action.dart';

/// 可选择的导航或内容行。压按、键盘焦点与其他动作按钮一致。
class KListAction extends StatelessWidget {
  const KListAction({
    super.key,
    required this.label,
    required this.child,
    required this.onPressed,
    this.selected = false,
    this.cornerRadius,
    this.liquidSelection = false,
    this.focusNode,
  });

  final String label;
  final Widget child;
  final VoidCallback onPressed;
  final bool selected, liquidSelection;
  final double? cornerRadius;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final glass = liquidSelection && selected && ui.liquid;
    final contrast = MediaQuery.highContrastOf(context);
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
          cornerRadius: cornerRadius ?? KRadius.control,
          side: selected && liquidSelection && contrast
              ? BorderSide(color: c.primary)
              : BorderSide.none,
          gradient: glass
              ? KSurfaceGradient(
                  160,
                  colors: [
                    Color.lerp(c.primaryContainer, c.surface, .08)!,
                    Color.lerp(c.primaryContainer, c.primary, .16)!,
                  ],
                )
              : null,
          sheenColor: glass ? ui.workspaceRim : null,
          shadow: glass
              ? [
                  BoxShadow(
                    color: c.primary.withValues(alpha: .65),
                    offset: const Offset(0, 6),
                    blurRadius: 14,
                    spreadRadius: -10,
                  ),
                ]
              : null,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: ui.actionExtent),
            child: ExcludeSemantics(child: child),
          ),
        ),
      ),
    );
  }
}
