import 'dart:async' show unawaited;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/services.dart'
    show KeyEvent, KeyUpEvent, LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';

import '../host/effect_host.dart' show usesDesktopWindows;
import '../src/rust/api/access.dart';
import '../theme/theme.dart';
import '../ui/ui.dart';
import 'vault_info_panel.dart';
import 'vault_picker_content.dart';

/// Vault selector trigger, recent-vault popover/sheet menu, and vault info
/// overlay presenter.
class VaultPickerMenu extends StatefulWidget {
  const VaultPickerMenu({
    super.key,
    required this.target,
    required this.recent,
    required this.actions,
    required this.busy,
    required this.canOpen,
    required this.onSelectRecent,
    required this.onOpenSource,
    required this.onCreateVault,
    required this.onIntent,
    this.onBeforeOpenMenu,
    this.onFocusTargetAfterSelect,
    this.onOverlayOpenChanged,
  });

  final VaultSummary? target;
  final List<VaultSummary> recent;
  final List<AccessAction> actions;
  final bool busy;
  final bool canOpen;
  final ValueChanged<String> onSelectRecent;
  final VoidCallback onOpenSource;
  final VoidCallback onCreateVault;
  final ValueChanged<AccessIntent> onIntent;
  final VoidCallback? onBeforeOpenMenu;
  final VoidCallback? onFocusTargetAfterSelect;
  final ValueChanged<bool>? onOverlayOpenChanged;

  @override
  State<VaultPickerMenu> createState() => VaultPickerMenuState();
}

class VaultPickerMenuState extends State<VaultPickerMenu> {
  final _recentScroll = ScrollController();
  final _menu = MenuController();
  final _menuHeading = GlobalKey();
  final _sheetTick = ValueNotifier<int>(0);
  final _triggerFocus = FocusNode(debugLabel: 'vault-trigger');
  final Map<String, FocusNode> _infoFocus = {};
  final Map<String, FocusNode> _itemFocus = {};

  double _menuMax = KPopover.menuMax;
  OverlayEntry? _info;
  DialogRoute<void>? _infoDialogRoute;
  String? _infoRef;
  bool _focusTargetOnClose = false;
  bool _sheetOpen = false;

  String? get _selected => widget.target?.id;
  List<VaultSummary> get _recent => widget.recent;

  bool get hasOpenOverlay =>
      _info != null || _infoDialogRoute != null || _menu.isOpen || _sheetOpen;

  bool dismissTopOverlay() {
    if (_info != null || _infoDialogRoute != null) {
      _closeInfo(restoreFocus: true);
      return true;
    }
    if (_menu.isOpen) {
      _menu.close();
      return true;
    }
    return false;
  }

  void focusTrigger() => _triggerFocus.requestFocus();

  void _notifyOverlayState() {
    widget.onOverlayOpenChanged?.call(hasOpenOverlay);
  }

  bool _enabled(AccessIntentKind kind, [String? id]) {
    for (final action in widget.actions) {
      if (action.kind == kind && action.id == id) return action.enabled;
    }
    return false;
  }

  @override
  void didUpdateWidget(VaultPickerMenu oldWidget) {
    super.didUpdateWidget(oldWidget);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _sheetTick.value++;
    });
  }

  FocusNode _itemNode(String key) =>
      _itemFocus.putIfAbsent(key, () => FocusNode(debugLabel: key));

  List<FocusNode> get _menuOrder => [
    for (final v in _recent) _itemNode('recent-${v.id}'),
    _itemNode('open'),
    _itemNode('create-menu'),
  ];

  KeyEventResult _menuKey(FocusNode _, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    final keys = {
      LogicalKeyboardKey.arrowDown,
      LogicalKeyboardKey.arrowUp,
      LogicalKeyboardKey.home,
      LogicalKeyboardKey.end,
    };
    if (!keys.contains(k)) return KeyEventResult.ignored;
    final order = _menuOrder.where((n) => n.canRequestFocus).toList();
    if (order.isEmpty) return KeyEventResult.ignored;
    final i = order.indexWhere((n) => n.hasFocus);
    final next = k == LogicalKeyboardKey.home
        ? 0
        : k == LogicalKeyboardKey.end
        ? order.length - 1
        : (i + (k == LogicalKeyboardKey.arrowDown ? 1 : -1) + order.length) %
              order.length;
    order[next].requestFocus();
    return KeyEventResult.handled;
  }

  void _menuClosed() {
    if (mounted) setState(() {});
    _closeInfo();
    _notifyOverlayState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_focusTargetOnClose) {
        _focusTargetOnClose = false;
        widget.onFocusTargetAfterSelect?.call();
      } else {
        _triggerFocus.requestFocus();
      }
    });
  }

  void _focusCurrentItem() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_menu.isOpen) return;
      final ref = _selected;
      final node = ref != null && _recent.any((v) => v.id == ref)
          ? _itemNode('recent-$ref')
          : _menuOrder.first;
      node.requestFocus();
    });
  }

  FocusNode _infoNode(String ref) =>
      _infoFocus.putIfAbsent(ref, () => FocusNode(debugLabel: 'info-$ref'));

  void _scheduleSafeDialogRouteRemoval(DialogRoute<void>? route) {
    if (route == null || !route.isActive) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final nav = route.navigator;
      if (route.isActive && nav != null && nav.mounted) {
        nav.removeRoute(route);
      }
    });
  }

  void _removeInfoOverlay() {
    final entry = _info;
    _info = null;
    if (entry != null && entry.mounted) {
      entry.remove();
    }
    final route = _infoDialogRoute;
    _infoDialogRoute = null;
    _scheduleSafeDialogRouteRemoval(route);
  }

  void _closeInfo({bool restoreFocus = false}) {
    _removeInfoOverlay();
    final ref = _infoRef;
    if (ref == null) return;
    if (mounted) setState(() => _infoRef = null);
    _notifyOverlayState();
    if (restoreFocus) _infoFocus[ref]?.requestFocus();
  }

  VaultInfoPanel _buildInfoPanel(
    VaultSummary v, {
    required Rect anchor,
    double? beside,
    required VoidCallback onClose,
    VoidCallback? onAfterAction,
  }) => VaultInfoPanel(
    vault: v,
    anchor: anchor,
    beside: beside,
    groupId: _menu,
    showReveal: usesDesktopWindows(defaultTargetPlatform),
    forgetKey: Key('forget-${v.id}'),
    onForget: _enabled(AccessIntentKind.forgetRecent, v.id)
        ? () {
            onClose();
            widget.onIntent(
              AccessIntent(kind: AccessIntentKind.forgetRecent, id: v.id),
            );
          }
        : null,
    onReveal: _enabled(AccessIntentKind.revealRecent, v.id)
        ? () {
            onClose();
            onAfterAction?.call();
            widget.onIntent(
              AccessIntent(kind: AccessIntentKind.revealRecent, id: v.id),
            );
          }
        : null,
    onClose: onClose,
  );

  void _toggleInfo(BuildContext anchor, VaultSummary v) {
    if (_infoRef == v.id) return _closeInfo(restoreFocus: true);
    _closeInfo();
    final box = anchor.findRenderObject()! as RenderBox;
    final rect = box.localToGlobal(Offset.zero) & box.size;
    final heading =
        _menuHeading.currentContext?.findRenderObject() as RenderBox?;
    final menuRight = heading == null
        ? null
        : heading.localToGlobal(Offset(heading.size.width, 0)).dx +
              KControlShared.menuInset;
    _info = OverlayEntry(
      builder: (_) => _buildInfoPanel(
        v,
        anchor: rect,
        beside: menuRight,
        onClose: () => _closeInfo(restoreFocus: true),
      ),
    );
    Overlay.of(context).insert(_info!);
    setState(() => _infoRef = v.id);
    _notifyOverlayState();
  }

  void _choose(String id) {
    _focusTargetOnClose = true;
    widget.onSelectRecent(id);
  }

  Future<void> _openVaultSheet(BuildContext context) async {
    widget.onBeforeOpenMenu?.call();
    final ui = KUi.of(context);
    final view = MediaQuery.of(context);
    final sheetMax = view.size.height - view.padding.vertical - KSpace.md;
    final maxSheetList = (sheetMax - vaultMenuChromeHeight(ui) - KSpace.xl)
        .clamp(KPopover.listMin, KPopover.menuMax);
    _sheetOpen = true;
    _notifyOverlayState();
    try {
      await showKBottomSheet<void>(
        context,
        semanticLabel: '最近打开的密码库',
        maxHeight: sheetMax,
        bodyPadding: const EdgeInsets.fromLTRB(
          KSpace.sheetEdgeInset,
          0,
          KSpace.sheetEdgeInset,
          KSpace.sm,
        ),
        builder: (sheetContext, close) => ValueListenableBuilder<int>(
          valueListenable: _sheetTick,
          builder: (_, _, _) => Semantics(
            container: true,
            explicitChildNodes: true,
            label: '最近打开的密码库',
            child: _vaultMenuContent(
              ui,
              maxListHeight: maxSheetList,
              useMenuHeadingKey: false,
              onSelectVault: (id) {
                close();
                _choose(id);
              },
              onOpenFile: () {
                close();
                widget.onOpenSource();
              },
              onCreateVault: () {
                close();
                widget.onCreateVault();
              },
              onInfo: (_, v) =>
                  unawaited(_openInfoSheetDialog(sheetContext, close, v)),
            ),
          ),
        ),
      );
    } finally {
      _sheetOpen = false;
    }
    if (!mounted) return;
    _menuClosed();
  }

  Future<void> _openInfoSheetDialog(
    BuildContext sheetContext,
    VoidCallback closeMenu,
    VaultSummary v,
  ) async {
    if (_infoDialogRoute != null || !sheetContext.mounted) return;
    final route = DialogRoute<void>(
      context: sheetContext,
      themes: InheritedTheme.capture(
        from: sheetContext,
        to: Navigator.of(sheetContext, rootNavigator: true).context,
      ),
      useSafeArea: false,
      barrierColor: Colors.transparent,
      builder: (dialogContext) => _buildInfoPanel(
        v,
        anchor: Rect.zero,
        onClose: () => Navigator.of(dialogContext).pop(),
        onAfterAction: closeMenu,
      ),
    );
    _infoDialogRoute = route;
    _notifyOverlayState();
    try {
      await Navigator.of(sheetContext).push(route);
    } finally {
      if (identical(_infoDialogRoute, route)) {
        _infoDialogRoute = null;
        if (mounted) _notifyOverlayState();
      }
    }
  }

  Widget _vaultMenuContent(
    KUi ui, {
    required double maxListHeight,
    required bool useMenuHeadingKey,
    required ValueChanged<String> onSelectVault,
    required VoidCallback onOpenFile,
    required VoidCallback onCreateVault,
    required void Function(BuildContext anchor, VaultSummary v) onInfo,
  }) => VaultPickerMenuContent(
    recent: _recent,
    selectedId: _selected,
    infoRef: _infoRef,
    actions: widget.actions,
    busy: widget.busy,
    canOpen: widget.canOpen,
    maxListHeight: maxListHeight,
    recentScroll: _recentScroll,
    menuHeadingKey: useMenuHeadingKey ? _menuHeading : null,
    itemFocusNode: _itemNode,
    infoFocusNode: _infoNode,
    onSelectVault: onSelectVault,
    onOpenFile: onOpenFile,
    onCreateVault: onCreateVault,
    onInfo: onInfo,
  );

  Widget _vaultMenuAnchor(
    BuildContext context,
    VaultSummary? current,
    double width,
  ) {
    final ui = KUi.of(context);
    return KMenuAnchor(
      controller: _menu,
      onOpen: () {
        setState(() {});
        _notifyOverlayState();
        _focusCurrentItem();
      },
      onClose: _menuClosed,
      width: width - 2 * KControlShared.menuInset,
      maxHeight: _menuMax,
      menuChildren: [
        Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onKeyEvent: _menuKey,
          child: Semantics(
            container: true,
            explicitChildNodes: true,
            label: '最近打开的密码库',
            child: _vaultMenuContent(
              ui,
              maxListHeight: (_menuMax - vaultMenuChromeHeight(ui)).clamp(
                KPopover.listMin,
                KPopover.menuMax,
              ),
              useMenuHeadingKey: true,
              onSelectVault: _choose,
              onOpenFile: widget.onOpenSource,
              onCreateVault: widget.onCreateVault,
              onInfo: _toggleInfo,
            ),
          ),
        ),
      ],
      builder: (context, controller) => VaultPickerTrigger(
        current: current,
        focusNode: _triggerFocus,
        open: controller.isOpen,
        busy: widget.busy,
        onPressed: () {
          if (controller.isOpen) return controller.close();
          final view = MediaQueryData.fromView(View.of(context));
          final space =
              view.size.height -
              view.viewInsets.bottom -
              view.padding.vertical -
              2 * KSpace.lg;
          widget.onBeforeOpenMenu?.call();
          setState(
            () => _menuMax = space.clamp(KPopover.menuMin, KPopover.menuMax),
          );
          controller.open();
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final current = widget.target;
    final compact = MediaQuery.sizeOf(context).width < KBreakpoint.medium;
    if (compact) {
      return VaultPickerTrigger(
        current: current,
        focusNode: _triggerFocus,
        open: false,
        busy: widget.busy,
        onPressed: () => _openVaultSheet(context),
      );
    }
    return LayoutBuilder(
      builder: (context, box) => _vaultMenuAnchor(
        context,
        current,
        box.maxWidth.isFinite ? box.maxWidth : KLayout.authMax,
      ),
    );
  }

  @override
  void dispose() {
    _recentScroll.dispose();
    _sheetTick.dispose();
    _removeInfoOverlay();
    _triggerFocus.dispose();
    for (final f in _itemFocus.values) {
      f.dispose();
    }
    for (final f in _infoFocus.values) {
      f.dispose();
    }
    super.dispose();
  }
}
