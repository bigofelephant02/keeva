part of 'k_action.dart';

class _SheetMenuController extends MenuController {
  _SheetMenuController({required this.onOpen, required this.onClose});

  final VoidCallback onOpen;
  final VoidCallback onClose;
  bool openState = false;

  @override
  bool get isOpen => openState;

  @override
  void open({Offset? position}) => onOpen();

  @override
  void close() => onClose();
}

class _InheritedSheetClose extends InheritedWidget {
  const _InheritedSheetClose({required this.close, required super.child});

  final VoidCallback close;

  static VoidCallback? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_InheritedSheetClose>()?.close;

  @override
  bool updateShouldNotify(_InheritedSheetClose oldWidget) =>
      close != oldWidget.close;
}

/// 下拉菜单浮层：底色、描边、圆角、内边距来自 token；超过 maxHeight 时在菜单内滚动。
/// 开启 [adaptiveSheet] 时在紧凑宽度下自动以底部面板呈现。
class KMenuAnchor extends StatefulWidget {
  const KMenuAnchor({
    super.key,
    required this.menuChildren,
    required this.builder,
    this.controller,
    this.childFocusNode,
    this.width,
    this.outerWidth,
    this.maxHeight,
    this.alignEnd = false,
    this.alignBeside = false,
    this.adaptiveSheet = false,
    this.sheetTitle,
    this.onOpen,
    this.onClose,
  }) : assert(width == null || outerWidth == null);

  final List<Widget> menuChildren;
  final Widget Function(BuildContext, MenuController) builder;
  final MenuController? controller;
  final FocusNode? childFocusNode;

  /// 旧调用方按内容宽度布局；固定菜单可直接给定含内边距的外宽。
  final double? width, outerWidth;
  final double? maxHeight;
  final bool alignEnd, alignBeside, adaptiveSheet;
  final String? sheetTitle;
  final VoidCallback? onOpen, onClose;

  @override
  State<KMenuAnchor> createState() => _KMenuAnchorState();
}

class _KMenuAnchorState extends State<KMenuAnchor> {
  VoidCallback? _closeSheet;
  late final _SheetMenuController _sheetController = _SheetMenuController(
    onOpen: _openSheet,
    onClose: () => _closeSheet?.call(),
  );

  Future<void> _openSheet() async {
    if (_sheetController.openState) return;
    setState(() => _sheetController.openState = true);
    widget.onOpen?.call();
    await showKBottomSheet<void>(
      context,
      title: widget.sheetTitle,
      builder: (_, close) {
        _closeSheet = close;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: widget.menuChildren,
        );
      },
    );
    _closeSheet = null;
    if (!mounted) return;
    setState(() => _sheetController.openState = false);
    widget.onClose?.call();
    widget.childFocusNode?.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < KBreakpoint.medium;
    if (widget.adaptiveSheet && compact && widget.controller == null) {
      return widget.builder(context, _sheetController);
    }
    final ui = KUi.of(context);
    const inset = KControlShared.menuInset;
    final menuWidth =
        widget.outerWidth ?? (widget.width ?? ui.metrics.menuWidth) + 2 * inset;
    return MenuAnchor(
      controller: widget.controller,
      clipBehavior: Clip.none,
      childFocusNode: widget.childFocusNode,
      onOpen: widget.onOpen,
      onClose: widget.onClose,
      alignmentOffset: widget.alignBeside
          ? const Offset(KSpace.sm, 0)
          : Offset(widget.alignEnd ? -menuWidth : 0, KSpace.xs),
      style: MenuStyle(
        alignment: widget.alignBeside
            ? AlignmentDirectional.topEnd
            : widget.alignEnd
            ? AlignmentDirectional.bottomEnd
            : null,
        backgroundColor: const WidgetStatePropertyAll(Colors.transparent),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        elevation: const WidgetStatePropertyAll(0),
        side: const WidgetStatePropertyAll(BorderSide.none),
        padding: const WidgetStatePropertyAll(EdgeInsets.zero),
        visualDensity: VisualDensity.standard,
        maximumSize: widget.maxHeight == null
            ? null
            : WidgetStatePropertyAll(Size(double.infinity, widget.maxHeight!)),
      ),
      menuChildren: [
        SizedBox(
          width: menuWidth,
          child: KGlassSurface(
            kind: KGlassKind.menu,
            child: Padding(
              padding: const EdgeInsets.all(inset),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: widget.menuChildren,
              ),
            ),
          ),
        ),
      ],
      builder: (context, controller, _) => widget.builder(context, controller),
    );
  }
}

/// 单选菜单。触发器和选项共用焦点管理，方向键只移动选项焦点；紧凑宽度下自动改用底部面板。
class KOptionMenu<T extends Object> extends StatefulWidget {
  const KOptionMenu({
    super.key,
    required this.value,
    required this.options,
    required this.onChanged,
    required this.builder,
    this.focusNode,
    this.optionKey,
    this.optionLeading,
    this.footer,
    this.alignBeside = false,
    this.width,
    this.outerWidth,
    this.maxHeight,
    this.alignEnd = false,
    this.leadingCheck = false,
    this.selectedStatus,
    this.openOnArrow = false,
    this.sheetTitle,
  });

  final FocusNode? focusNode;
  final Key? Function(T)? optionKey;
  final Widget Function(T)? optionLeading;
  final Widget? footer;
  final bool alignBeside;
  final T value;
  final Map<T, String> options;
  final ValueChanged<T> onChanged;
  final Widget Function(BuildContext, MenuController, FocusNode) builder;
  final double? width, outerWidth, maxHeight;
  final bool alignEnd, leadingCheck, openOnArrow;
  final Widget? selectedStatus;
  final String? sheetTitle;

  @override
  State<KOptionMenu<T>> createState() => _KOptionMenuState<T>();
}

class _KOptionMenuState<T extends Object> extends State<KOptionMenu<T>> {
  final _controller = MenuController();
  VoidCallback? _closeSheet;
  late final _SheetMenuController _sheetController = _SheetMenuController(
    onOpen: _openSheet,
    onClose: () => _closeSheet?.call(),
  );
  FocusNode? _ownedTrigger;
  FocusNode get _trigger => widget.focusNode ?? (_ownedTrigger ??= FocusNode());
  final _rows = <T, FocusNode>{};

  Future<void> _openSheet() async {
    if (_sheetController.openState) return;
    setState(() => _sheetController.openState = true);
    final keys = widget.options.keys.toList();
    await showKBottomSheet<void>(
      context,
      title: widget.sheetTitle,
      builder: (_, close) {
        _closeSheet = close;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final key in keys)
              Semantics(
                selected: key == widget.value,
                child: KMenuRow(
                  key: widget.optionKey?.call(key),
                  leading: widget.optionLeading?.call(key),
                  label: widget.options[key]!,
                  selected: key == widget.value,
                  leadingCheck: false,
                  status: key == widget.value ? widget.selectedStatus : null,
                  minHeight: KControlShared.sheetOptionHeight,
                  closeOnPressed: false,
                  onPressed: () {
                    close();
                    widget.onChanged(key);
                  },
                ),
              ),
            ?widget.footer,
          ],
        );
      },
    );
    _closeSheet = null;
    if (!mounted) return;
    setState(() => _sheetController.openState = false);
    _trigger.requestFocus();
  }

  @override
  void didUpdateWidget(KOptionMenu<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    for (final key in _rows.keys.toList()) {
      if (!widget.options.containsKey(key)) _rows.remove(key)!.dispose();
    }
  }

  @override
  void dispose() {
    _ownedTrigger?.dispose();
    for (final node in _rows.values) {
      node.dispose();
    }
    super.dispose();
  }

  void _focus(T value) {
    final node = _rows[value]!;
    node.requestFocus();
    if (node.context != null) Scrollable.ensureVisible(node.context!);
  }

  void _onOpen() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_controller.isOpen) return;
      final initial = widget.options.containsKey(widget.value)
          ? widget.value
          : widget.options.keys.firstOrNull;
      if (initial != null) _focus(initial);
    });
  }

  void _onClose() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _controller.isOpen) return;
      FocusManager.instance.applyFocusChangesIfNeeded();
      final focus = FocusManager.instance.primaryFocus;
      if (focus == null ||
          focus is FocusScopeNode ||
          _rows.containsValue(focus)) {
        _trigger.requestFocus();
      }
    });
  }

  void _close() {
    _controller.close();
    _trigger.requestFocus();
  }

  void _traverse({required bool forward}) {
    _close();
    if (forward) {
      _trigger.nextFocus();
    } else {
      _trigger.previousFocus();
    }
  }

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < KBreakpoint.medium;
    if (compact) {
      final trigger = widget.builder(context, _sheetController, _trigger);
      if (!widget.openOnArrow) return trigger;
      return CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.arrowUp): _openSheet,
          const SingleActivator(LogicalKeyboardKey.arrowDown): _openSheet,
        },
        child: trigger,
      );
    }
    final keys = widget.options.keys.toList();
    final traversal = {
      const SingleActivator(LogicalKeyboardKey.tab): () =>
          _traverse(forward: true),
      const SingleActivator(LogicalKeyboardKey.tab, shift: true): () =>
          _traverse(forward: false),
    };
    return KMenuAnchor(
      controller: _controller,
      childFocusNode: _trigger,
      onOpen: _onOpen,
      onClose: _onClose,
      alignBeside: widget.alignBeside,
      width: widget.width,
      outerWidth: widget.outerWidth,
      alignEnd: widget.alignEnd,
      maxHeight: widget.maxHeight,
      menuChildren: [
        for (var i = 0; i < keys.length; i++)
          CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
                  _focus(keys[(i - 1) % keys.length]),
              const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
                  _focus(keys[(i + 1) % keys.length]),
              const SingleActivator(LogicalKeyboardKey.home): () =>
                  _focus(keys.first),
              const SingleActivator(LogicalKeyboardKey.end): () =>
                  _focus(keys.last),
              const SingleActivator(LogicalKeyboardKey.escape): _close,
              ...traversal,
            },
            child: Semantics(
              selected: keys[i] == widget.value,
              child: KMenuRow(
                key: widget.optionKey?.call(keys[i]),
                leading: widget.optionLeading?.call(keys[i]),
                focusNode: _rows.putIfAbsent(keys[i], FocusNode.new),
                label: widget.options[keys[i]]!,
                selected: keys[i] == widget.value,
                leadingCheck: widget.leadingCheck,
                status: keys[i] == widget.value ? widget.selectedStatus : null,
                closeOnPressed: false,
                onPressed: () {
                  _close();
                  widget.onChanged(keys[i]);
                },
              ),
            ),
          ),
        ?widget.footer,
      ],
      builder: (context, menu) {
        final trigger = widget.builder(context, menu, _trigger);
        if (keys.isEmpty && menu.isOpen) {
          return CallbackShortcuts(bindings: traversal, child: trigger);
        }
        if (!widget.openOnArrow) return trigger;
        return CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.arrowUp): menu.open,
            const SingleActivator(LogicalKeyboardKey.arrowDown): menu.open,
          },
          child: trigger,
        );
      },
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
  final bool leadingCheck;
  final bool selected,
      showSelectedCheck,
      muted,
      destructive,
      closeOnPressed,
      settingsRow;
  final Widget? leading, status;
  final FocusNode? focusNode;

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
    return _KPressable(
      focusNode: focusNode,
      onPressed: onPressed == null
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
            },
      builder: (context, hovered, pressed, ring) => _surface(
        ui: ui,
        fill: destructive && (hovered || pressed) ? c.errorContainer : fill,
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
                if (leadingCheck) ...[
                  SizedBox.square(
                    dimension: ui.metrics.buttonIcon,
                    child: selected
                        ? Center(
                            child: GlyphIcon(
                              Glyph.check,
                              size: KIconSize.sm,
                              color: ink,
                            ),
                          )
                        : null,
                  ),
                  const SizedBox(width: KSpace.sm),
                ],
                if (leading != null) ...[
                  leading!,
                  const SizedBox(width: KControlShared.menuIconGap),
                ],
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: ui
                        .style(
                          settingsRow ? ui.type.rowTitle : ui.type.control,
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
                if (trailingActions.isNotEmpty) ...[
                  if (status != null ||
                      (selected && !leadingCheck && showSelectedCheck))
                    const SizedBox(width: KSpace.sm)
                  else
                    const SizedBox(width: KSpace.sm),
                  _KCompactExtent(
                    extent: extent,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: trailingActions,
                    ),
                  ),
                ] else
                  const SizedBox(width: KControlShared.menuPadH),
              ],
            ),
          ),
        ),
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
  late final DialogRoute<T> route;
  void closeSheet() {
    if (route.isCurrent) navigator.pop();
  }

  route = DialogRoute<T>(
    context: context,
    themes: InheritedTheme.capture(
      from: context,
      to: Navigator.of(context, rootNavigator: true).context,
    ),
    useSafeArea: false,
    barrierColor: Colors.transparent,
    barrierDismissible: dismissible,
    builder: (routeContext) => Stack(
      fit: StackFit.expand,
      children: [
        KModalScrim(
          dismissible: dismissible,
          onDismiss: dismissible ? closeSheet : null,
        ),
        CallbackShortcuts(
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
                  KSpace.lg,
                  KSpace.sm,
                  KSpace.lg,
                  KSpace.md,
                ),
            child: _InheritedSheetClose(
              close: closeSheet,
              child: builder(routeContext, closeSheet),
            ),
          ),
        ),
      ],
    ),
  );
  return navigator.push(route);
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

/// 密码库选择器和最近库行共用的圆形身份徽标。
class KVaultBadge extends StatelessWidget {
  const KVaultBadge({
    super.key,
    required this.fill,
    required this.ink,
    this.glyph = IdentityGlyph.vault,
    this.compact = false,
  });

  final Color fill, ink;
  final IdentityGlyph glyph;
  final bool compact;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: compact
        ? KControlShared.vaultBadge
        : KControlShared.vaultBadgeLarge,
    child: DecoratedBox(
      decoration: BoxDecoration(shape: BoxShape.circle, color: fill),
      child: Center(
        child: IdentityGlyphIcon(
          glyph,
          size: compact
              ? KControlShared.vaultBadgeIcon
              : KControlShared.vaultBadgeIconLarge,
          color: ink,
        ),
      ),
    ),
  );
}

enum KSelectionTriggerStyle { picker, field, compactField }

/// 居中的下拉触发器。非字段触发器可在标签前显示图标徽标。
class KSelectionTrigger extends StatelessWidget {
  const KSelectionTrigger({
    super.key,
    required this.label,
    this.onPressed,
    this.open = false,
    this.muted = false,
    this.style = KSelectionTriggerStyle.picker,
    this.wrapLabel = false,
    this.fullWidth = false,
    this.semanticLabel,
    this.leadingGlyph,
    this.leadingTone,
    this.focusNode,
    this.labelKey,
    this.trailingBadge,
  });

  final String label;
  final String? semanticLabel;
  final VoidCallback? onPressed;
  final KSelectionTriggerStyle style;
  final bool open, muted, wrapLabel, fullWidth;
  final IdentityGlyph? leadingGlyph;
  final KStatusTone? leadingTone;

  /// 标签与箭头之间的轻量标记，例如远端来源。
  final Widget? trailingBadge;

  /// 关闭菜单后焦点回到触发器。
  final FocusNode? focusNode;

  /// 标签文字的 key，供页面测试定位当前值。
  final Key? labelKey;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final fieldStyle = style != KSelectionTriggerStyle.picker;
    final liquidTrigger = !fieldStyle && ui.liquid;
    final side = fieldStyle
        ? BorderSide(color: ui.liquid ? ui.workspaceRim : c.outlineStrong)
        : liquidTrigger
        ? BorderSide(
            color: c.outline.withValues(alpha: KStateOpacity.tonalFill),
          )
        : BorderSide.none;
    final glyph = fieldStyle ? null : leadingGlyph;
    final (badgeFill, badgeInk) = switch (leadingTone) {
      KStatusTone.error => (c.errorContainer, c.onErrorContainer),
      KStatusTone.warning => (c.orangeC, c.onOrangeC),
      null when liquidTrigger => (c.primary, c.onPrimary),
      null => (c.primaryContainer, c.onPrimaryContainer),
    };
    final padH = ui.metrics.buttonPadH;
    return Center(
      widthFactor: fieldStyle ? 1 : null,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minWidth: fullWidth ? double.infinity : 0,
          maxWidth: fullWidth ? double.infinity : KLayout.selectionTriggerMax,
        ),
        child: _KPressable(
          focusNode: focusNode,
          semanticLabel: semanticLabel,
          onPressed: onPressed,
          builder: (context, hovered, pressed, ring) {
            final tinted = !fieldStyle && (open || (liquidTrigger && hovered));
            final ink = muted
                ? ui.disabled
                : tinted
                ? c.onPrimaryContainer
                : c.onSurface;
            final chevronInk = fieldStyle || tinted || muted
                ? ink
                : c.onSurfaceVariant;
            final fill = switch ((fieldStyle, tinted, liquidTrigger)) {
              (true, _, _) => open ? c.containerHigh : c.surface,
              (_, true, _) => c.primaryContainer,
              (_, _, true) => c.surface.withValues(
                alpha: ui.liquidTone.trigger,
              ),
              _ => c.containerHigh,
            };
            final surface = _surface(
              ui: ui,
              fill: fill,
              foreground: ink,
              hovered: hovered && !liquidTrigger,
              pressed: pressed,
              focusRing: ring,
              cornerRadius: liquidTrigger
                  ? KRadius.pill
                  : fieldStyle && ui.liquid
                  ? KRadius.liquidField
                  : KRadius.control,
              side: side,
              sheen: liquidTrigger,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: switch (style) {
                    KSelectionTriggerStyle.picker => ui.actionExtent,
                    KSelectionTriggerStyle.field => ui.fieldExtent,
                    KSelectionTriggerStyle.compactField =>
                      KControlShared.selectFace,
                  },
                ),
                child: Padding(
                  padding: fieldStyle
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
                        KVaultBadge(
                          compact: true,
                          glyph: glyph,
                          fill: badgeFill,
                          ink: badgeInk,
                        ),
                        const SizedBox(width: KSpace.sm),
                      ],
                      Flexible(
                        fit: fullWidth ? FlexFit.tight : FlexFit.loose,
                        child: ExcludeSemantics(
                          excluding: semanticLabel != null,
                          child: Text(
                            label,
                            key: labelKey,
                            maxLines: fieldStyle || wrapLabel ? null : 1,
                            overflow: fieldStyle || wrapLabel
                                ? null
                                : TextOverflow.ellipsis,
                            textAlign: wrapLabel ? TextAlign.center : null,
                            style: ui
                                .style(ui.type.control, color: ink)
                                .copyWith(fontWeight: KTypeTokens.medium),
                          ),
                        ),
                      ),
                      if (trailingBadge != null) ...[
                        const SizedBox(width: KSpace.xs),
                        trailingBadge!,
                      ],
                      const SizedBox(width: KSpace.sm),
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
            );
            if (style != KSelectionTriggerStyle.compactField) return surface;
            return ConstrainedBox(
              constraints: BoxConstraints(minHeight: ui.metrics.target),
              child: Center(widthFactor: 1, heightFactor: 1, child: surface),
            );
          },
        ),
      ),
    );
  }
}
