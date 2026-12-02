part of 'k_action.dart';

/// 下拉菜单浮层：底色、描边、圆角、内边距来自 token；超过 maxHeight 时在菜单内滚动。
/// 只用 MenuAnchor 做定位与开关，外观全部由这里决定。
class KMenuAnchor extends StatelessWidget {
  const KMenuAnchor({
    super.key,
    required this.menuChildren,
    required this.builder,
    this.controller,
    this.childFocusNode,
    this.width,
    this.maxHeight,
    this.alignEnd = false,
    this.onOpen,
    this.onClose,
  });

  final List<Widget> menuChildren;
  final Widget Function(BuildContext, MenuController) builder;
  final MenuController? controller;
  final FocusNode? childFocusNode;
  final double? width, maxHeight;
  final bool alignEnd;
  final VoidCallback? onOpen, onClose;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final menuWidth = width ?? ui.metrics.menuWidth;
    return MenuAnchor(
      controller: controller,
      childFocusNode: childFocusNode,
      onOpen: onOpen,
      onClose: onClose,
      alignmentOffset: Offset(
        alignEnd ? -(menuWidth + 2 * KControlShared.menuInset) : 0,
        KSpace.xs,
      ),
      style: MenuStyle(
        alignment: alignEnd ? AlignmentDirectional.bottomEnd : null,
        backgroundColor: WidgetStatePropertyAll(c.surface),
        surfaceTintColor: const WidgetStatePropertyAll(Color(0x00000000)),
        elevation: const WidgetStatePropertyAll(0),
        shadowColor: const WidgetStatePropertyAll(Color(0x00000000)),
        side: WidgetStatePropertyAll(BorderSide(color: c.outline)),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(KRadius.popover),
          ),
        ),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.all(KControlShared.menuInset),
        ),
        visualDensity: VisualDensity.standard,
        maximumSize: maxHeight == null
            ? null
            : WidgetStatePropertyAll(Size(double.infinity, maxHeight!)),
      ),
      menuChildren: [
        SizedBox(
          width: menuWidth,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: menuChildren,
          ),
        ),
      ],
      builder: (context, controller, _) => builder(context, controller),
    );
  }
}

/// 菜单分组标题，右侧可带计数等说明。
class KMenuHeader extends StatelessWidget {
  const KMenuHeader({
    super.key,
    required this.title,
    this.trailing,
    this.trailingKey,
  });

  /// 右侧说明文字的 key，供页面测试定位。
  final Key? trailingKey;

  final String title;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        KControlShared.menuPadH,
        KSpace.xs,
        KControlShared.menuPadH,
        KSpace.sm,
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: ui
                  .style(ui.type.fieldLabel)
                  .copyWith(fontWeight: FontWeight.w600),
            ),
          ),
          if (trailing != null)
            Text(
              trailing!,
              key: trailingKey,
              style: ui.style(
                ui.type.caption,
                color: ui.colors.onSurfaceVariant,
              ),
            ),
        ],
      ),
    );
  }
}

/// 菜单行。点行执行 onPressed 并关闭菜单；尾部操作独立响应，不触发整行。
class KMenuRow extends StatelessWidget {
  const KMenuRow({
    super.key,
    required this.label,
    this.onPressed,
    this.selected = false,
    this.muted = false,
    this.leading,
    this.status,
    this.trailingAction,
    this.trailingActions = const [],
    this.focusNode,
    this.closeOnPressed = true,
    this.fill,
    this.settingsRow = false,
  });

  /// 多个尾部操作（如 ⓘ 与 ×）：并排贴右缘，命中区都等于行高。
  final List<Widget> trailingActions;

  /// 未选中时的行底色（如库的散列色）；悬停、按下仍按统一规则叠加前景色。
  final Color? fill;
  final String label;
  final VoidCallback? onPressed;
  final bool selected, muted, closeOnPressed, settingsRow;
  final Widget? leading, status, trailingAction;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final ink = onPressed == null || muted
        ? c.onSurfaceVariant
        : selected
        ? c.onPrimaryContainer
        : c.onSurface;
    final fill = selected
        ? c.primaryContainer
        : this.fill ?? c.surface.withValues(alpha: 0);
    final menu = MenuController.maybeOf(context);
    final extent = settingsRow ? ui.metrics.settingsRow : ui.metrics.menuRow;
    return _KPressable(
      focusNode: focusNode,
      onPressed: onPressed == null
          ? null
          : () {
              if (closeOnPressed) menu?.close();
              onPressed!();
            },
      builder: (context, hovered, pressed, ring) => _surface(
        ui: ui,
        fill: fill,
        foreground: ink,
        hovered: hovered,
        pressed: pressed,
        focusRing: ring,
        cornerRadius: settingsRow ? KRadius.row : KRadius.control,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: extent),
          child: Padding(
            padding: settingsRow
                ? const EdgeInsetsDirectional.only(
                    start: KSpace.lg,
                    end: KSpace.xs,
                  )
                : const EdgeInsetsDirectional.only(
                    start: KControlShared.menuPadH,
                  ),
            child: Row(
              children: [
                if (leading != null) ...[
                  leading!,
                  const SizedBox(width: KControlShared.menuIconGap),
                ],
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: ui.style(
                      settingsRow ? ui.type.rowTitle : ui.type.control,
                      color: ink,
                    ),
                  ),
                ),
                if (status != null) ...[
                  const SizedBox(width: KSpace.sm),
                  status!,
                ],
                if (selected) ...[
                  const SizedBox(width: KSpace.sm),
                  GlyphIcon(
                    Glyph.check,
                    size: ui.metrics.buttonIcon,
                    color: c.onPrimaryContainer,
                  ),
                ],
                if (trailingAction != null || trailingActions.isNotEmpty)
                  _KCompactExtent(
                    extent: extent,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [?trailingAction, ...trailingActions],
                    ),
                  )
                else
                  const SizedBox(width: KControlShared.menuPadH),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

enum KStatusTone { warning, error }

/// 状态色块（如「只读」「不可用」）：tone 决定底色与文字色，圆角与内边距来自 token。
class KStatusChip extends StatelessWidget {
  const KStatusChip({super.key, required this.label, required this.tone});

  final String label;
  final KStatusTone tone;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final (bg, fg) = switch (tone) {
      KStatusTone.error => (c.roseC, c.onRoseC),
      KStatusTone.warning => (c.orangeC, c.onOrangeC),
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(KRadius.chip),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: KControlShared.chipPadH,
          vertical: KControlShared.chipPadV,
        ),
        child: Text(label, style: ui.style(ui.type.caption, color: fg)),
      ),
    );
  }
}

/// 居中的下拉触发器。非字段触发器可在标签前显示图标徽标。
class KSelectionTrigger extends StatelessWidget {
  const KSelectionTrigger({
    super.key,
    required this.label,
    this.onPressed,
    this.open = false,
    this.muted = false,
    this.field = false,
    this.wrapLabel = false,
    this.semanticLabel,
    this.leadingGlyph,
    this.leadingTone,
    this.focusNode,
    this.labelKey,
  });

  final String label;
  final String? semanticLabel;
  final VoidCallback? onPressed;
  final bool open, muted, field, wrapLabel;
  final IdentityGlyph? leadingGlyph;
  final KStatusTone? leadingTone;

  /// 关闭菜单后焦点回到触发器。
  final FocusNode? focusNode;

  /// 标签文字的 key，供页面测试定位当前值。
  final Key? labelKey;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final ink = muted
        ? ui.disabled
        : !field && open
        ? c.onPrimaryContainer
        : c.onSurface;
    final chevronInk = field || open || muted ? ink : c.onSurfaceVariant;
    final fill = field
        ? (open ? c.containerHigh : c.surface)
        : (open ? c.primaryContainer : c.containerHigh);
    final glyph = field ? null : leadingGlyph;
    final (badgeFill, badgeInk) = switch (leadingTone) {
      KStatusTone.error => (c.errorContainer, c.onErrorContainer),
      KStatusTone.warning => (c.orangeC, c.onOrangeC),
      null => (c.primaryContainer, c.onPrimaryContainer),
    };
    final padH = ui.metrics.buttonPadH;
    return Center(
      widthFactor: field ? 1 : null,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: wrapLabel ? double.infinity : KLayout.selectionTriggerMax,
        ),
        child: _KPressable(
          focusNode: focusNode,
          semanticLabel: semanticLabel,
          onPressed: onPressed,
          builder: (context, hovered, pressed, ring) => _surface(
            ui: ui,
            fill: fill,
            foreground: ink,
            hovered: hovered,
            pressed: pressed,
            focusRing: ring,
            side: field ? BorderSide(color: c.outlineStrong) : BorderSide.none,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: field ? ui.fieldExtent : ui.actionExtent,
              ),
              child: Padding(
                padding: field
                    ? EdgeInsets.symmetric(horizontal: padH)
                    : EdgeInsetsDirectional.fromSTEB(
                        glyph == null ? padH : KSpace.iconLabel,
                        KSpace.xs,
                        padH,
                        KSpace.xs,
                      ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (glyph != null) ...[
                      SizedBox.square(
                        dimension: KSpace.xl,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: badgeFill,
                            borderRadius: BorderRadius.circular(KRadius.chip),
                          ),
                          child: Center(
                            child: IdentityGlyphIcon(
                              glyph,
                              size: KIconSize.sm,
                              color: badgeInk,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: KSpace.sm),
                    ],
                    Flexible(
                      child: ExcludeSemantics(
                        excluding: semanticLabel != null,
                        child: Text(
                          label,
                          key: labelKey,
                          maxLines: field || wrapLabel ? null : 1,
                          overflow: field || wrapLabel
                              ? null
                              : TextOverflow.ellipsis,
                          textAlign: wrapLabel ? TextAlign.center : null,
                          style: ui.style(ui.type.control, color: ink),
                        ),
                      ),
                    ),
                    const SizedBox(width: KSpace.xs),
                    RotatedBox(
                      quarterTurns: open ? 2 : 0,
                      child: GlyphIcon(
                        Glyph.chevron,
                        size: ui.metrics.buttonIcon,
                        color: chevronInk,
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
