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
    this.trailingCheck = false,
  });

  final String label;
  final String? subtitle;
  final Widget? preview;
  final bool trailingCheck;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final preview = this.preview;
    final hasPreview = preview != null;
    final glass = ui.liquid && hasPreview;
    final fill = glass
        ? (selected
              ? Color.lerp(
                  c.surface,
                  c.primaryContainer,
                  KStateOpacity.choiceSelected,
                )!
              : c.surface.withValues(alpha: KStateOpacity.choiceFill))
        : selected
        ? c.primaryContainer
        : hasPreview
        ? c.container
        : c.surface;
    final ink = selected ? c.onPrimaryContainer : c.onSurface;
    final text = Text(
      label,
      style: ui.style(
        hasPreview ? KTypeTokens.settingsCardTitle : ui.type.control,
        color: ink,
      ),
    );
    final content = hasPreview
        ? Padding(
            padding: trailingCheck
                ? const EdgeInsetsDirectional.only(
                    end: KControlShared.previewCheck + KSpace.xs,
                  )
                : EdgeInsets.zero,
            child: text,
          )
        : Row(
            children: [
              _RadioMark(
                selected: selected,
                color: selected ? c.onPrimaryContainer : c.onSurfaceVariant,
              ),
              const SizedBox(width: KSpace.iconLabel),
              Expanded(child: text),
            ],
          );
    final body = ConstrainedBox(
      constraints: BoxConstraints(minHeight: ui.metrics.target),
      child: Padding(
        padding: hasPreview
            ? const EdgeInsets.all(KSpace.sm)
            : const EdgeInsets.symmetric(
                horizontal: KSpace.md,
                vertical: KSpace.sm,
              ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (preview != null) ...[
              preview,
              const SizedBox(height: KSpace.sm),
            ],
            content,
            if (subtitle != null)
              Padding(
                padding: hasPreview
                    ? EdgeInsets.zero
                    : const EdgeInsetsDirectional.only(
                        start: KControlShared.radioMark + KSpace.iconLabel,
                      ),
                child: Text(
                  subtitle!,
                  style: ui.style(ui.type.caption, color: c.onSurfaceVariant),
                ),
              ),
          ],
        ),
      ),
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
          sheen: glass,
          cornerRadius: hasPreview ? KRadius.row : KRadius.control,
          side: selected
              ? BorderSide(color: c.primary)
              : hasPreview
              ? BorderSide.none
              : BorderSide(color: c.outline),
          child: ExcludeSemantics(
            child: hasPreview
                ? Stack(
                    fit: StackFit.passthrough,
                    children: [
                      body,
                      if (selected)
                        PositionedDirectional(
                          top: trailingCheck
                              ? null
                              : KControlShared.previewCheckInset,
                          bottom: trailingCheck
                              ? KControlShared.previewCheckInset
                              : null,
                          end: KControlShared.previewCheckInset,
                          child: SizedBox.square(
                            dimension: KControlShared.previewCheck,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: c.primary,
                              ),
                              child: Center(
                                child: GlyphIcon(
                                  Glyph.check,
                                  size: KIconSize.sm,
                                  color: c.onPrimary,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  )
                : body,
          ),
        ),
      ),
    );
  }
}

class _RadioMark extends StatelessWidget {
  const _RadioMark({required this.selected, required this.color});

  final bool selected;
  final Color color;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: KControlShared.radioMark,
    child: DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: color, width: KStroke.progress),
      ),
      child: selected
          ? Padding(
              padding: const EdgeInsets.all(KSpace.xs),
              child: DecoratedBox(
                decoration: BoxDecoration(shape: BoxShape.circle, color: color),
              ),
            )
          : null,
    ),
  );
}

/// 分类入口：单栏点击后进入详情，双栏原地切换详情。
class KNavigationItem extends StatelessWidget {
  const KNavigationItem({
    super.key,
    required this.label,
    this.glyph,
    this.icon,
    this.actionGlyph,
    required this.iconFill,
    required this.iconInk,
    required this.onPressed,
    this.selected = false,
    this.drillIn = false,
    this.focusNode,
  }) : assert(
         (glyph != null && icon == null && actionGlyph == null) ||
             (glyph == null && (icon != null) != (actionGlyph != null)),
       );

  final String label;
  final IdentityGlyph? glyph;
  final IconData? icon;
  final Glyph? actionGlyph;
  final Color iconFill, iconInk;
  final VoidCallback? onPressed;
  final bool selected, drillIn;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final ink = selected ? c.onPrimaryContainer : c.onSurface;
    final pointerSidebar = !drillIn && !ui.touch;
    final itemPadding = switch ((drillIn, ui.touch)) {
      (true, _) => const EdgeInsets.symmetric(
        horizontal: KSpace.md,
        vertical: KSpace.sm,
      ),
      (false, true) => const EdgeInsets.symmetric(
        horizontal: KSpace.sm,
        vertical: KSpace.xs,
      ),
      (false, false) => const EdgeInsets.symmetric(
        horizontal: KSpace.rowGap,
        vertical: KSpace.iconLabel,
      ),
    };
    final mark = SizedBox.square(
      dimension: KIconSize.lg,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: iconFill,
          borderRadius: BorderRadius.circular(KRadius.navigationMark),
        ),
        child: Center(
          child: glyph != null
              ? IdentityGlyphIcon(glyph!, size: ui.metrics.icon, color: iconInk)
              : actionGlyph != null
              ? GlyphIcon(actionGlyph!, size: ui.metrics.icon, color: iconInk)
              : Icon(icon, size: ui.metrics.icon, color: iconInk),
        ),
      ),
    );
    final content = Row(
      children: [
        mark,
        SizedBox(width: pointerSidebar ? KSpace.rowGap : KSpace.md),
        Expanded(
          child: Text(
            label,
            style: ui
                .style(
                  pointerSidebar
                      ? KTypeTokens.settingsCategory
                      : ui.type.navigation,
                  color: ink,
                )
                .copyWith(fontWeight: KTypeTokens.semibold),
          ),
        ),
        if (drillIn) ...[
          const SizedBox(width: KSpace.sm),
          RotatedBox(
            quarterTurns: 3,
            child: GlyphIcon(
              Glyph.chevron,
              size: ui.metrics.buttonIcon,
              color: c.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
    return Semantics(
      selected: selected,
      child: _KPressable(
        onPressed: onPressed,
        focusNode: focusNode,
        semanticLabel: label,
        builder: (context, hovered, pressed, ring) => _surface(
          ui: ui,
          fill: selected ? c.primaryContainer : Colors.transparent,
          foreground: ink,
          hovered: hovered,
          pressed: pressed,
          focusRing: ring,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: drillIn
                  ? KControlMetrics.touch.settingsRow
                  : max(KLayout.settingsCategoryMinHeight, ui.actionExtent),
            ),
            child: Padding(
              padding: itemPadding,
              child: Center(child: ExcludeSemantics(child: content)),
            ),
          ),
        ),
      ),
    );
  }
}

/// 设置选项行。空间不足时，选择控件落到下一行。
class KSelectRow<T extends Object> extends StatefulWidget {
  const KSelectRow({
    super.key,
    required this.title,
    required this.value,
    required this.options,
    required this.onChanged,
    this.subtitle,
    this.fill,
    this.compact = false,
    this.padding,
  });

  final Color? fill;
  final bool compact;
  final EdgeInsetsGeometry? padding;
  final String title;
  final String? subtitle;
  final T value;
  final Map<T, String> options;
  final ValueChanged<T> onChanged;

  @override
  State<KSelectRow<T>> createState() => _KSelectRowState<T>();
}

class _KSelectRowState<T extends Object> extends State<KSelectRow<T>> {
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
        color: widget.fill ?? ui.colors.container,
        borderRadius: BorderRadius.circular(KRadius.row),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: widget.compact
              ? ui.metrics.target
              : ui.metrics.settingsRow,
        ),
        child: Padding(
          padding:
              widget.padding ??
              (widget.compact ? EdgeInsets.zero : ui.settingsRowPadding),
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
                        primary: false,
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
                    field: !widget.compact,
                    compact: widget.compact,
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
