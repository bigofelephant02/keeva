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
    this.minHeight,
    this.liquidSelection = false,
    this.focusNode,
  });

  final String label;
  final Widget child;
  final VoidCallback? onPressed;
  final bool selected, liquidSelection;
  final double? cornerRadius, minHeight;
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
                  KLiquid.selectedRowAngle,
                  colors: [
                    Color.lerp(
                      c.primaryContainer,
                      c.highlight,
                      KStateOpacity.selectedRowStart,
                    )!,
                    Color.lerp(
                      c.primaryContainer,
                      ui.dark ? c.surface : c.primary,
                      KStateOpacity.selectedRowEnd,
                    )!,
                  ],
                )
              : null,
          sheenColor: glass ? ui.workspaceRim : null,
          shadow: glass
              ? [
                  KShadow.selectedRow.resolve(
                    c.shadowTint.withValues(
                      alpha: ui.liquidTone.selectedRowShadowAlpha,
                    ),
                  ),
                ]
              : null,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: max(ui.metrics.target, minHeight ?? ui.actionExtent),
            ),
            child: Opacity(
              opacity: onPressed == null ? KStateOpacity.disabled : 1,
              child: ExcludeSemantics(child: child),
            ),
          ),
        ),
      ),
    );
  }
}
