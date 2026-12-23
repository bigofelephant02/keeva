part of 'k_action.dart';

class _InheritedSheetClose extends InheritedWidget {
  const _InheritedSheetClose({required this.close, required super.child});

  final VoidCallback close;

  static VoidCallback? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_InheritedSheetClose>()?.close;

  @override
  bool updateShouldNotify(_InheritedSheetClose oldWidget) =>
      close != oldWidget.close;
}

class KMenuHeader extends StatelessWidget {
  const KMenuHeader({
    super.key,
    required this.title,
    this.trailing,
    this.trailingKey,
  });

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
                  .copyWith(fontWeight: KTypeTokens.medium),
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
    this.showSelectedCheck = true,
    this.leadingCheck = false,
    this.muted = false,
    this.destructive = false,
    this.leading,
    this.reserveLeading = false,
    this.status,
    this.trailingActions = const [],
    this.focusNode,
    this.closeOnPressed = true,
    this.settingsRow = false,
    this.minHeight,
  });

  /// 行与尾部按钮共同遵守的最小命中高度。
  final double? minHeight;

  /// 多个尾部操作（如 ⓘ 与 ×）：并排贴右缘，命中区都等于行高。
  final List<Widget> trailingActions;

  final String label;
  final VoidCallback? onPressed;
  final bool leadingCheck, reserveLeading;
  final bool selected,
      showSelectedCheck,
      muted,
      destructive,
      closeOnPressed,
      settingsRow;
  final Widget? leading, status;
  final FocusNode? focusNode;

  List<Widget> _buildLeading(KUi ui, Color ink) => [
    if (leadingCheck) ...[
      SizedBox.square(
        dimension: ui.metrics.buttonIcon,
        child: selected
            ? Center(
                child: GlyphIcon(Glyph.check, size: KIconSize.sm, color: ink),
              )
            : null,
      ),
      const SizedBox(width: KSpace.sm),
    ],
    if (leading != null || reserveLeading) ...[
      ConstrainedBox(
        constraints: BoxConstraints(
          minWidth: ui.metrics.buttonIcon,
          minHeight: ui.metrics.buttonIcon,
        ),
        child: leading == null
            ? null
            : IconTheme.merge(
                data: IconThemeData(color: ink, size: ui.metrics.buttonIcon),
                child: Center(child: leading!),
              ),
      ),
      const SizedBox(width: KControlShared.menuIconGap),
    ],
  ];

  List<Widget> _buildTrailing(KUi ui, double extent) {
    final c = ui.colors;
    return [
      if (status != null) ...[
        const SizedBox(width: KSpace.sm),
        DefaultTextStyle.merge(
          style: ui.style(
            ui.type.caption,
            color: selected ? c.onPrimaryContainer : c.onSurfaceVariant,
          ),
          child: status!,
        ),
      ],
      if (selected && !leadingCheck && showSelectedCheck) ...[
        const SizedBox(width: KSpace.sm),
        GlyphIcon(
          Glyph.check,
          size: ui.metrics.buttonIcon,
          color: c.onPrimaryContainer,
        ),
      ],
      if (trailingActions.isNotEmpty) ...[
        const SizedBox(width: KSpace.sm),
        _KCompactExtent(
          extent: extent,
          child: Row(mainAxisSize: MainAxisSize.min, children: trailingActions),
        ),
      ] else
        const SizedBox(width: KControlShared.menuPadH),
    ];
  }

  Widget _buildRowContent(KUi ui, Color ink, double extent) {
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: extent),
      child: Padding(
        padding: settingsRow
            ? const EdgeInsetsDirectional.only(start: KSpace.lg, end: KSpace.xs)
            : const EdgeInsetsDirectional.only(start: KControlShared.menuPadH),
        child: Row(
          children: [
            ..._buildLeading(ui, ink),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: ui
                    .style(
                      settingsRow ? ui.settingsRowTitle : ui.type.control,
                      color: ink,
                    )
                    .copyWith(
                      fontWeight: selected && !showSelectedCheck
                          ? KTypeTokens.medium
                          : null,
                    ),
              ),
            ),
            ..._buildTrailing(ui, extent),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final ink = onPressed == null || muted
        ? c.onSurfaceVariant
        : destructive
        ? c.error
        : selected
        ? c.onPrimaryContainer
        : c.onSurface;
    final fill = selected ? c.primaryContainer : c.surface.withValues(alpha: 0);
    final menu = MenuController.maybeOf(context);
    final sheetClose = _InheritedSheetClose.maybeOf(context);
    final extent = max(
      settingsRow ? ui.metrics.settingsRow : ui.metrics.menuRow,
      minHeight ?? 0.0,
    );
    final hasTrailingActions = trailingActions.isNotEmpty;
    final pressHandler = onPressed == null
        ? null
        : () {
            if (closeOnPressed) {
              if (menu != null) {
                menu.close();
              } else {
                sheetClose?.call();
              }
            }
            onPressed!();
          };
    if (!hasTrailingActions) {
      return _KPressable(
        focusNode: focusNode,
        selected: selected,
        onPressed: pressHandler,
        builder: (context, hovered, pressed, ring) => _surface(
          ui: ui,
          fill: destructive && (hovered || pressed) ? c.errorContainer : fill,
          foreground: ink,
          hovered: hovered && !destructive,
          pressed: pressed,
          focusRing: ring,
          cornerRadius: settingsRow ? KRadius.row : KRadius.tag,
          child: _buildRowContent(ui, ink, extent),
        ),
      );
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(
          settingsRow ? KRadius.row : KRadius.tag,
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: _KPressable(
              focusNode: focusNode,
              selected: selected,
              onPressed: pressHandler,
              builder: (context, hovered, pressed, ring) => _surface(
                ui: ui,
                fill: destructive && (hovered || pressed)
                    ? c.errorContainer
                    : Colors.transparent,
                foreground: ink,
                hovered: hovered && !destructive,
                pressed: pressed,
                focusRing: ring,
                cornerRadius: settingsRow ? KRadius.row : KRadius.tag,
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
                        ..._buildLeading(ui, ink),
                        Expanded(
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: ui
                                .style(
                                  settingsRow
                                      ? ui.settingsRowTitle
                                      : ui.type.control,
                                  color: ink,
                                )
                                .copyWith(
                                  fontWeight: selected && !showSelectedCheck
                                      ? KTypeTokens.medium
                                      : null,
                                ),
                          ),
                        ),
                        if (status != null) ...[
                          const SizedBox(width: KSpace.sm),
                          DefaultTextStyle.merge(
                            style: ui.style(
                              ui.type.caption,
                              color: selected
                                  ? c.onPrimaryContainer
                                  : c.onSurfaceVariant,
                            ),
                            child: status!,
                          ),
                        ],
                        if (selected && !leadingCheck && showSelectedCheck) ...[
                          const SizedBox(width: KSpace.sm),
                          GlyphIcon(
                            Glyph.check,
                            size: ui.metrics.buttonIcon,
                            color: c.onPrimaryContainer,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: KSpace.sm),
          _KCompactExtent(
            extent: extent,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: trailingActions,
            ),
          ),
        ],
      ),
    );
  }
}

/// 移动端底部抽屉弹窗：复用 [KDialogShell] 紧凑布局与模糊遮罩，自动避让手势条与软键盘。
Future<T?> showKBottomSheet<T>(
  BuildContext context, {
  String? title,
  String? semanticLabel,
  bool showClose = false,
  bool dismissible = true,
  double maxHeight = double.infinity,
  EdgeInsetsGeometry? bodyPadding,
  required Widget Function(BuildContext context, VoidCallback close) builder,
}) {
  final navigator = Navigator.of(context);
  late final KModalRoute<T> route;
  void closeSheet() {
    if (route.isCurrent) navigator.pop();
  }

  route = KModalRoute<T>(
    context: context,
    barrierDismissible: dismissible,
    barrierLabel: semanticLabel ?? title,
    sheetTransition: true,
    builder: (routeContext) => CallbackShortcuts(
      bindings: {
        if (dismissible)
          const SingleActivator(LogicalKeyboardKey.escape): closeSheet,
      },
      child: KDialogShell(
        title: title,
        semanticLabel: semanticLabel ?? title,
        showClose: showClose,
        onClose: closeSheet,
        compact: true,
        maxHeight: maxHeight,
        bodyPadding:
            bodyPadding ??
            const EdgeInsets.fromLTRB(
              KSpace.lg - KControlShared.menuPadH,
              KSpace.sm,
              KSpace.lg - KControlShared.menuPadH,
              KSpace.md,
            ),
        child: _InheritedSheetClose(
          close: closeSheet,
          child: Builder(
            builder: (sheetContext) => builder(sheetContext, closeSheet),
          ),
        ),
      ),
    ),
  );
  return navigator.push(route);
}
