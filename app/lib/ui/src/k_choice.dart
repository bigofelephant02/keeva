part of 'k_action.dart';

/// 互斥选项。选中时使用配对色，键盘焦点单独绘制。
class KChoice extends StatelessWidget {
  const KChoice({
    super.key,
    required this.label,
    required this.selected,
    required this.onPressed,
    this.preview,
    this.trailingCheck = false,
  });

  final String label;
  final Widget? preview;
  final bool trailingCheck;
  final bool selected;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final enabled = onPressed != null;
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
    final ink = !enabled
        ? ui.disabled
        : selected
        ? c.onPrimaryContainer
        : c.onSurface;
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
          ],
        ),
      ),
    );
    return Semantics(
      checked: selected,
      inMutuallyExclusiveGroup: true,
      child: _KPressable(
        onPressed: onPressed,
        semanticLabel: label,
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
              ? BorderSide(color: enabled ? c.primary : ui.disabled)
              : hasPreview
              ? BorderSide.none
              : BorderSide(color: enabled ? c.outline : ui.disabled),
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
    this.subtitle,
    required this.glyph,
    required this.iconFill,
    required this.iconInk,
    required this.onPressed,
    this.selected = false,
    this.drillIn = false,
    this.focusNode,
  });

  final String label;
  final String? subtitle;
  final IdentityGlyph glyph;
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
          child: IdentityGlyphIcon(
            glyph,
            size: ui.metrics.icon,
            color: iconInk,
          ),
        ),
      ),
    );
    final content = Row(
      children: [
        mark,
        SizedBox(width: pointerSidebar ? KSpace.rowGap : KSpace.md),
        Expanded(
          child: subtitle == null
              ? Text(
                  label,
                  style: ui
                      .style(
                        pointerSidebar
                            ? KTypeTokens.settingsCategory
                            : drillIn
                            ? ui.settingsRowTitle
                            : ui.type.navigation,
                        color: ink,
                      )
                      .copyWith(
                        fontWeight: selected && pointerSidebar
                            ? KTypeTokens.medium
                            : null,
                      ),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      style: ui
                          .style(
                            pointerSidebar
                                ? KTypeTokens.settingsCategory
                                : drillIn
                                ? ui.settingsRowTitle
                                : ui.type.navigation,
                            color: ink,
                          )
                          .copyWith(
                            fontWeight: selected && pointerSidebar
                                ? KTypeTokens.medium
                                : null,
                          ),
                    ),
                    Text(
                      subtitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: ui.style(
                        ui.type.caption,
                        color: selected
                            ? c.onPrimaryContainer
                            : c.onSurfaceVariant,
                      ),
                    ),
                  ],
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

/// 设置选项行。宽屏弹出锚点菜单，窄屏从底部弹出 Bottom Sheet。
class KSelectRow<T extends Object> extends StatelessWidget {
  const KSelectRow({
    super.key,
    required this.title,
    required this.value,
    required this.options,
    required this.onChanged,
    this.fill,
    this.compact = false,
  });

  final Color? fill;
  final bool compact;
  final String title;
  final T value;
  final Map<T, String> options;
  final ValueChanged<T>? onChanged;

  Future<void> _openSheet(BuildContext context) async {
    final onChanged = this.onChanged;
    if (onChanged == null) return;
    await showKBottomSheet<void>(
      context,
      title: title,
      builder: (_, close) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final entry in options.entries)
            KMenuRow(
              label: entry.value,
              selected: entry.key == value,
              minHeight: KControlShared.sheetOptionHeight,
              closeOnPressed: false,
              onPressed: () {
                close();
                onChanged(entry.key);
              },
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final valueLabel = options[value] ?? '';
    final view = MediaQuery.of(context);
    final useSheet = view.size.width < KBreakpoint.medium;
    final optionsHeight =
        (view.size.height - view.padding.vertical - KSpace.xxl).clamp(
          ui.fieldExtent,
          double.infinity,
        );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: fill ?? ui.colors.container,
        borderRadius: BorderRadius.circular(KRadius.row),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: compact ? ui.metrics.target : ui.metrics.settingsRow,
        ),
        child: Padding(
          padding: compact ? EdgeInsets.zero : ui.settingsRowPadding,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final triggerStyle = (compact || useSheet)
                  ? KSelectionTriggerStyle.compactField
                  : KSelectionTriggerStyle.field;
              final enabled = onChanged != null;
              final control = useSheet
                  ? KSelectionTrigger(
                      style: triggerStyle,
                      label: valueLabel,
                      semanticLabel: '$title，$valueLabel',
                      muted: !enabled,
                      onPressed: enabled ? () => _openSheet(context) : null,
                    )
                  : KOptionMenu<T>(
                      width: constraints.maxWidth.clamp(
                        0.0,
                        ui.metrics.menuWidth,
                      ),
                      maxHeight: optionsHeight,
                      alignEnd: true,
                      value: value,
                      options: options,
                      onChanged: onChanged ?? (_) {},
                      openOnArrow: enabled,
                      builder: (context, controller, focus) =>
                          KSelectionTrigger(
                            style: triggerStyle,
                            focusNode: focus,
                            open: controller.isOpen,
                            label: valueLabel,
                            semanticLabel: '$title，$valueLabel',
                            muted: !enabled,
                            onPressed: enabled
                                ? () {
                                    if (controller.isOpen) {
                                      controller.close();
                                    } else {
                                      controller.open();
                                    }
                                  }
                                : null,
                          ),
                    );
              final label = Text(
                title,
                style: ui.style(
                  ui.settingsRowTitle,
                  color: enabled ? ui.colors.onSurface : ui.disabled,
                ),
              );
              if (!useSheet &&
                  constraints.maxWidth < ui.metrics.menuWidth + KSpace.xxl) {
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: KSpace.sm,
                  children: [
                    label,
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: control,
                    ),
                  ],
                );
              }
              return Row(
                spacing: KSpace.md,
                children: [
                  Expanded(child: label),
                  control,
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
