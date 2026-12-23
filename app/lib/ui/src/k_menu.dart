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
    final nestedModal = KGlassSurface.isNestedBlur(context);
    if (widget.adaptiveSheet &&
        compact &&
        !nestedModal &&
        widget.controller == null) {
      return widget.builder(context, _sheetController);
    }
    final ui = KUi.of(context);
    const inset = KControlShared.menuInset;
    final menuWidth =
        widget.outerWidth ?? (widget.width ?? ui.metrics.menuWidth) + 2 * inset;
    final innerRows = Padding(
      padding: const EdgeInsets.all(inset),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: widget.menuChildren,
      ),
    );
    return MenuAnchor(
      controller: widget.controller,
      clipBehavior: Clip.none,
      childFocusNode: widget.childFocusNode,
      onOpen: widget.onOpen,
      onClose: widget.onClose,
      alignmentOffset: widget.alignBeside
          ? const Offset(KSpace.sm, 0)
          : Offset(widget.alignEnd ? -menuWidth : 0, KSpace.sm),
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
      ),
      menuChildren: [
        SizedBox(
          width: menuWidth,
          child: KGlassSurface(
            kind: KGlassKind.menu,
            child: widget.maxHeight == null
                ? innerRows
                : ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: widget.maxHeight!),
                    child: SingleChildScrollView(
                      primary: false,
                      child: innerRows,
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

  Widget _buildCompactTrigger(BuildContext context) {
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

  Widget _buildOptionRow(
    int index,
    List<T> keys,
    Map<ShortcutActivator, VoidCallback> traversal,
  ) {
    final key = keys[index];
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
            _focus(keys[(index - 1) % keys.length]),
        const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
            _focus(keys[(index + 1) % keys.length]),
        const SingleActivator(LogicalKeyboardKey.home): () =>
            _focus(keys.first),
        const SingleActivator(LogicalKeyboardKey.end): () => _focus(keys.last),
        const SingleActivator(LogicalKeyboardKey.escape): _close,
        ...traversal,
      },
      child: Semantics(
        selected: key == widget.value,
        child: KMenuRow(
          key: widget.optionKey?.call(key),
          leading: widget.optionLeading?.call(key),
          focusNode: _rows.putIfAbsent(key, FocusNode.new),
          label: widget.options[key]!,
          selected: key == widget.value,
          leadingCheck: widget.leadingCheck,
          status: key == widget.value ? widget.selectedStatus : null,
          closeOnPressed: false,
          onPressed: () {
            _close();
            widget.onChanged(key);
          },
        ),
      ),
    );
  }

  Widget _buildDesktopTrigger(
    BuildContext context,
    MenuController menu,
    List<T> keys,
    Map<ShortcutActivator, VoidCallback> traversal,
  ) {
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
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.sizeOf(context).width < KBreakpoint.medium &&
        !KGlassSurface.isNestedBlur(context)) {
      return _buildCompactTrigger(context);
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
          _buildOptionRow(i, keys, traversal),
        ?widget.footer,
      ],
      builder: (context, menu) =>
          _buildDesktopTrigger(context, menu, keys, traversal),
    );
  }
}
