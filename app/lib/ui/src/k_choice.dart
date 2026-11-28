part of 'k_action.dart';

/// 互斥选项。选中时使用配对色，键盘焦点单独绘制。
class KChoice extends StatelessWidget {
  const KChoice({
    super.key,
    required this.label,
    required this.selected,
    required this.onPressed,
    this.subtitle,
    this.preview,
  });

  final String label;
  final String? subtitle;
  final Widget? preview;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final fill = selected && preview == null ? c.primaryContainer : c.surface;
    final ink = selected && preview == null
        ? c.onPrimaryContainer
        : c.onSurface;
    final radioInk = !selected
        ? c.onSurfaceVariant
        : preview == null
        ? c.onPrimaryContainer
        : c.primary;
    final text = Text(label, style: ui.style(ui.type.control, color: ink));
    final content = Row(
      children: [
        Icon(
          selected ? Icons.radio_button_checked : Icons.radio_button_unchecked,
          size: ui.metrics.buttonIcon,
          color: radioInk,
        ),
        const SizedBox(width: KSpace.iconLabel),
        Expanded(child: text),
      ],
    );
    return Semantics(
      checked: selected,
      inMutuallyExclusiveGroup: true,
      child: _KPressable(
        onPressed: onPressed,
        semanticLabel: subtitle == null ? label : '$label，$subtitle',
        builder: (context, hovered, pressed, ring) => _surface(
          ui: ui,
          fill: fill,
          foreground: ink,
          hovered: hovered,
          pressed: pressed,
          focusRing: ring,
          side: BorderSide(color: selected ? c.primary : c.outline),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: ui.fieldExtent),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: KSpace.md,
                vertical: preview == null ? KSpace.sm : KSpace.md,
              ),
              child: ExcludeSemantics(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (preview != null) ...[
                      preview!,
                      const SizedBox(height: KSpace.md),
                    ],
                    content,
                    if (subtitle != null)
                      Padding(
                        padding: EdgeInsetsDirectional.only(
                          start: ui.metrics.buttonIcon + KSpace.iconLabel,
                        ),
                        child: Text(
                          subtitle!,
                          style: ui.style(
                            ui.type.caption,
                            color: c.onSurfaceVariant,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 分类入口支持普通行、图标栏、带短标签的触屏图标栏。
enum KNavigationItemLayout { row, icon, labeledIcon }

class KNavigationItem extends StatelessWidget {
  const KNavigationItem({
    super.key,
    required this.label,
    required this.icon,
    required this.iconFill,
    required this.iconInk,
    required this.onPressed,
    this.selected = false,
    this.layout = KNavigationItemLayout.row,
    this.shortLabel,
    this.subtitle,
    this.focusNode,
  });

  final String label;
  final IconData icon;
  final Color iconFill, iconInk;
  final VoidCallback onPressed;
  final bool selected;
  final KNavigationItemLayout layout;
  final String? shortLabel, subtitle;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final ink = selected ? c.onPrimaryContainer : c.onSurface;
    final mark = SizedBox.square(
      dimension: KIconSize.lg,
      child: DecoratedBox(
        decoration: BoxDecoration(shape: BoxShape.circle, color: iconFill),
        child: Icon(icon, size: ui.metrics.icon, color: iconInk),
      ),
    );
    final text = Text(
      layout == KNavigationItemLayout.labeledIcon ? shortLabel ?? label : label,
      textAlign: layout == KNavigationItemLayout.row ? null : TextAlign.center,
      style: ui
          .style(
            layout == KNavigationItemLayout.labeledIcon
                ? ui.type.caption
                : ui.type.navigation,
            color: ink,
          )
          .copyWith(fontWeight: FontWeight.w600),
    );
    final content = switch (layout) {
      KNavigationItemLayout.row => Row(
        children: [
          mark,
          const SizedBox(width: KSpace.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                text,
                if (subtitle != null)
                  Text(
                    subtitle!,
                    style: ui.style(
                      ui.type.rowSubtitle,
                      color: c.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
          if (subtitle != null) ...[
            const SizedBox(width: KSpace.sm),
            Icon(
              Icons.chevron_right,
              size: ui.metrics.buttonIcon,
              color: c.onSurfaceVariant,
            ),
          ],
        ],
      ),
      KNavigationItemLayout.icon => Center(child: mark),
      KNavigationItemLayout.labeledIcon => Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          mark,
          const SizedBox(height: KSpace.xs),
          text,
        ],
      ),
    };
    final tile = Semantics(
      selected: selected,
      child: _KPressable(
        onPressed: onPressed,
        focusNode: focusNode,
        semanticLabel: subtitle == null ? label : '$label，$subtitle',
        builder: (context, hovered, pressed, ring) => _surface(
          ui: ui,
          fill: selected ? c.primaryContainer : Colors.transparent,
          foreground: ink,
          hovered: hovered,
          pressed: pressed,
          focusRing: ring,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: subtitle == null ? ui.actionExtent : ui.metrics.row,
            ),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: switch (layout) {
                  KNavigationItemLayout.row => KSpace.sm,
                  KNavigationItemLayout.icon => KSpace.xs,
                  KNavigationItemLayout.labeledIcon => 0,
                },
                vertical: layout == KNavigationItemLayout.labeledIcon
                    ? KSpace.iconLabel
                    : KSpace.xs,
              ),
              child: Center(child: ExcludeSemantics(child: content)),
            ),
          ),
        ),
      ),
    );
    return layout == KNavigationItemLayout.icon
        ? KTooltip(message: label, excludeFromSemantics: true, child: tile)
        : tile;
  }
}

/// 设置选项行。空间不足时，选择控件落到下一行。
class KSelectRow<T extends Enum> extends StatefulWidget {
  const KSelectRow({
    super.key,
    required this.title,
    required this.value,
    required this.options,
    required this.onChanged,
    this.subtitle,
  });

  final String title;
  final String? subtitle;
  final T value;
  final Map<T, String> options;
  final ValueChanged<T> onChanged;

  @override
  State<KSelectRow<T>> createState() => _KSelectRowState<T>();
}

class _KSelectRowState<T extends Enum> extends State<KSelectRow<T>> {
  bool _open = false;
  final _triggerFocus = FocusNode();

  @override
  void dispose() {
    _triggerFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final title = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(widget.title, style: ui.style(ui.type.rowTitle)),
        if (widget.subtitle != null) ...[
          const SizedBox(height: KSpace.xs),
          Text(
            widget.subtitle!,
            style: ui.style(
              ui.type.rowSubtitle,
              color: ui.colors.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
    final valueLabel = widget.options[widget.value]!;
    final view = MediaQuery.of(context);
    final optionsHeight =
        (view.size.height - view.padding.vertical - KSpace.xxl).clamp(
          ui.fieldExtent,
          double.infinity,
        );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: ui.colors.container,
        borderRadius: BorderRadius.circular(KRadius.row),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: ui.metrics.row),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: KSpace.lg,
            vertical: KSpace.md,
          ),
          child: LayoutBuilder(
            builder: (context, constraints) => Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: KSpace.lg,
              runSpacing: KSpace.sm,
              children: [
                title,
                KMenuAnchor(
                  width: constraints.maxWidth.clamp(0.0, ui.metrics.menuWidth),
                  childFocusNode: _triggerFocus,
                  onOpen: () => setState(() => _open = true),
                  onClose: () => setState(() => _open = false),
                  menuChildren: [
                    ConstrainedBox(
                      constraints: BoxConstraints(maxHeight: optionsHeight),
                      child: SingleChildScrollView(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final option in widget.options.entries)
                              KMenuRow(
                                label: option.value,
                                selected: option.key == widget.value,
                                onPressed: () {
                                  _triggerFocus.requestFocus();
                                  widget.onChanged(option.key);
                                },
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                  builder: (context, controller) => KSelectionTrigger(
                    field: true,
                    focusNode: _triggerFocus,
                    open: _open,
                    label: valueLabel,
                    semanticLabel: '${widget.title}，$valueLabel',
                    onPressed: () {
                      if (controller.isOpen) {
                        controller.close();
                      } else {
                        controller.open();
                      }
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
