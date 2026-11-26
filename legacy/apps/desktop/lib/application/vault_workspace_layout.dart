import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import '../platform/contracts.dart';
import 'action_registry.dart';
import 'entry_shortcuts.dart';
import 'window_navigation.dart';

/// The desktop layout baseline, evaluated against the available content width.
class VaultWorkspaceLayout {
  const VaultWorkspaceLayout(
    this.width, {
    this.sidebarWidth = 220,
    this.sidebarCollapsed = false,
  });

  static const sidebarRailWidth = 76.0;
  static const dividerWidth = 6.0;
  static const defaultListWidth = 368.0;
  static const minimumSidebarWidth = 180.0;
  static const maximumSidebarWidth = 360.0;
  static const minimumListWidth = 260.0;
  static const maximumListWidth = 480.0;
  static const minimumDetailWidth = 320.0;

  final double width, sidebarWidth;
  final bool sidebarCollapsed;

  double get threeColumnMinimum => math.max(
    KLayout.expanded,
    sidebarWidth + minimumListWidth + minimumDetailWidth + 2 * dividerWidth,
  );

  WorkspacePaneMode get mode => width >= threeColumnMinimum
      ? WorkspacePaneMode.wide
      : width >= KLayout.medium
      ? WorkspacePaneMode.medium
      : WorkspacePaneMode.narrow;

  bool get wide => mode == WorkspacePaneMode.wide;
  bool get medium => mode == WorkspacePaneMode.medium;
  bool get narrow => mode == WorkspacePaneMode.narrow;

  NavigationPane? returnFrom(
    WindowNavigation navigation, {
    bool editorOpen = false,
  }) => narrow && !editorOpen && navigation.pane != NavigationPane.entries
      ? navigation.pane
      : null;

  ({bool sidebar, bool entries, bool detail}) visiblePanes(
    WindowNavigation navigation, {
    required bool hasSelection,
    bool editorOpen = false,
  }) {
    final sidebar = editorOpen && !wide
        ? false
        : narrow
        ? navigation.pane == NavigationPane.groups
        : medium && hasSelection
        ? navigation.mediumSidebarRequested
        : navigation.sidebarVisible;
    return (
      sidebar: sidebar,
      entries:
          (!editorOpen || !narrow) &&
          (!narrow || navigation.pane == NavigationPane.entries),
      detail:
          editorOpen ||
          wide ||
          (medium && !sidebar) ||
          (narrow && navigation.pane == NavigationPane.detail),
    );
  }

  double get sidebarPaneWidth => narrow
      ? width
      : sidebarCollapsed
      ? sidebarRailWidth
      : sidebarWidth;

  double maxListWidth({required bool sidebarVisible}) =>
      (width -
              (sidebarVisible ? sidebarPaneWidth + dividerWidth : 0) -
              dividerWidth -
              minimumDetailWidth)
          .clamp(minimumListWidth, maximumListWidth)
          .toDouble();

  double listPaneWidth(double preferred, {required bool sidebarVisible}) {
    if (narrow) return width;
    if (medium && sidebarVisible && !sidebarCollapsed)
      return width - sidebarWidth - dividerWidth;
    return preferred
        .clamp(minimumListWidth, maxListWidth(sidebarVisible: sidebarVisible))
        .toDouble();
  }
}

typedef WorkspacePaneBuilder = Widget Function(
  BuildContext context,
  VaultWorkspaceLayout layout,
);

typedef WorkspaceNavigationPaneBuilder = Widget Function(
  BuildContext context,
  VaultWorkspaceLayout layout,
  VoidCallback? navigate,
);

/// Routes window, toolbar and keyboard navigation to the mounted workspace.
class WorkspaceNavigationCommands {
  final bodyKey = GlobalKey<VaultWorkspaceBodyState>();

  Map<AppCommand, CommandBinding> bindings({
    required WindowNavigationController Function() navigation,
    required bool Function() canFind,
    required bool Function() canToggleSidebar,
    required bool Function() hasSelection,
    required FocusNode searchFocus,
    required TextEditingController search,
  }) => {
    AppCommand.find: CommandBinding(
      enabled: canFind,
      execute: () {
        navigation().showContent(NavigationPane.entries);
        searchFocus.requestFocus();
        search.selection = TextSelection(
          baseOffset: 0,
          extentOffset: search.text.length,
        );
      },
    ),
    AppCommand.toggleSidebar: CommandBinding(
      enabled: canToggleSidebar,
      execute: () {
        final mode = bodyKey.currentState?.paneMode;
        if (mode == null) return;
        navigation().toggleSidebar(mode, hasSelection: hasSelection());
      },
    ),
  };
}

/// Builds the visible workspace from the current content constraints.
class VaultWorkspaceBody extends StatefulWidget {
  const VaultWorkspaceBody({
    super.key,
    required this.navigation,
    required this.hasSelection,
    required this.sidebar,
    required this.entries,
    required this.detail,
    this.editorOpen = false,
    this.sidebarWidth = 220,
    this.preferredListWidth = VaultWorkspaceLayout.defaultListWidth,
    this.toolbarTitle,
    this.toolbarCommands,
    this.toolbarVaultInfo,
    this.showAppActions = false,
    this.notices = const [],
    this.onBack,
    this.onShowPane,
    this.onEditorBack,
    this.paneWidthStorage,
  });

  static Widget session({
    required GlobalKey<VaultWorkspaceBodyState> key,
    required WindowNavigation navigation,
    required WindowNavigationController navigationController,
    required bool hasSelection,
    required bool editorOpen,
    required String title,
    required ActionRegistry commands,
    required bool useMetaForShortcuts,
    required ({bool Function() enabled, ValueChanged<int> move}) moveEntries,
    ({bool Function() enabled, VoidCallback run})? dismiss,
    required WorkspaceNavigationPaneBuilder sidebar,
    required WorkspaceNavigationPaneBuilder entries,
    required FocusNode inspectorFocus,
    required WidgetBuilder inspector,
    WorkspacePaneWidthStorage? paneWidthStorage,
    Widget? toolbarVaultInfo,
    bool showToolbar = true,
    bool showAppActions = false,
    List<Widget> notices = const [],
    VoidCallback? onEditorBack,
  }) {
    void back() => navigationController.showPane(NavigationPane.entries);
    return VaultPageShortcuts(
      commands: commands,
      useMeta: useMetaForShortcuts,
      moveEntries: moveEntries,
      dismiss: dismiss,
      child: FocusScope(
        child: VaultWorkspaceBody(
          key: key,
          navigation: navigation,
          hasSelection: hasSelection,
          editorOpen: editorOpen,
          toolbarTitle: title,
          toolbarCommands: showToolbar ? commands : null,
          toolbarVaultInfo: toolbarVaultInfo,
          showAppActions: showAppActions,
          notices: notices,
          paneWidthStorage: paneWidthStorage,
          onBack: back,
          onShowPane: navigationController.showPane,
          onEditorBack: onEditorBack,
          sidebar: (context, layout) => sidebar(
            context,
            layout,
            layout.narrow && !showToolbar ? back : null,
          ),
          entries: (context, layout) => entries(
            context,
            layout,
            layout.narrow && !showToolbar
                ? () => navigationController.showPane(NavigationPane.groups)
                : null,
          ),
          detail: (context, layout) => Material(
            color: Theme.of(context).colorScheme.surface,
            child: Column(
              children: [
                if (layout.narrow && !showToolbar && !editorOpen)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: KTextAction.icon(
                      key: const Key('detail-to-list'),
                      onPressed: back,
                      icon: const Icon(Icons.arrow_back),
                      label: const Text('条目'),
                    ),
                  ),
                Expanded(
                  child: Focus(
                    focusNode: inspectorFocus,
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onTap: editorOpen ? null : inspectorFocus.requestFocus,
                      child: inspector(context),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  final WindowNavigation navigation;
  final bool hasSelection, editorOpen;
  final double sidebarWidth, preferredListWidth;
  final WorkspacePaneBuilder sidebar, entries, detail;
  final String? toolbarTitle;
  final ActionRegistry? toolbarCommands;
  final Widget? toolbarVaultInfo;
  final bool showAppActions;
  final List<Widget> notices;
  final VoidCallback? onBack, onEditorBack;
  final ValueChanged<NavigationPane>? onShowPane;
  final WorkspacePaneWidthStorage? paneWidthStorage;

  @override
  State<VaultWorkspaceBody> createState() => VaultWorkspaceBodyState();
}

class VaultWorkspaceBodyState extends State<VaultWorkspaceBody> {
  late double sidebarWidth = widget.sidebarWidth;
  late double listWidth = widget.preferredListWidth;
  int _resizeRevision = 0;
  String? _widthStorageError;

  WorkspacePaneMode? get paneMode {
    final width = context.size?.width;
    return width == null
        ? null
        : VaultWorkspaceLayout(width, sidebarWidth: sidebarWidth).mode;
  }

  @override
  void initState() {
    super.initState();
    unawaited(_restoreWidths());
  }

  Future<void> _restoreWidths() async {
    final revision = _resizeRevision;
    try {
      final widths = await widget.paneWidthStorage?.readPaneWidths();
      if (!mounted || revision != _resizeRevision || widths == null) return;
      setState(() {
        sidebarWidth = widths.sidebar
            .clamp(
              VaultWorkspaceLayout.minimumSidebarWidth,
              VaultWorkspaceLayout.maximumSidebarWidth,
            )
            .toDouble();
        listWidth = widths.entries
            .clamp(
              VaultWorkspaceLayout.minimumListWidth,
              VaultWorkspaceLayout.maximumListWidth,
            )
            .toDouble();
      });
    } on Exception {
      if (mounted && revision == _resizeRevision) {
        setState(() => _widthStorageError = '无法读取上次的窗口布局。');
      }
    }
  }

  Future<void> _persistWidths() async {
    final revision = _resizeRevision;
    try {
      await widget.paneWidthStorage?.writePaneWidths((
        sidebar: sidebarWidth,
        entries: listWidth,
      ));
      if (mounted &&
          revision == _resizeRevision &&
          _widthStorageError != null) {
        setState(() => _widthStorageError = null);
      }
    } on Exception {
      if (mounted && revision == _resizeRevision) {
        setState(() => _widthStorageError = '无法保存窗口布局，请重新调整宽度后重试。');
      }
    }
  }

  Widget _divider(String key, ValueChanged<double> resize) => _PaneResizeHandle(
    dragKey: Key(key),
    onResize: (delta) => setState(() {
      _resizeRevision++;
      resize(delta);
    }),
    onResizeEnd: () => unawaited(_persistWidths()),
  );

  Widget _navigationPane(Widget child) => ExcludeFocus(
    excluding: widget.editorOpen,
    child: IgnorePointer(ignoring: widget.editorOpen, child: child),
  );

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final availableLayout = VaultWorkspaceLayout(
        bounds.maxWidth,
        sidebarWidth: sidebarWidth,
      );
      final visible = availableLayout.visiblePanes(
        widget.navigation,
        hasSelection: widget.hasSelection,
        editorOpen: widget.editorOpen,
      );
      final layout = VaultWorkspaceLayout(
        bounds.maxWidth,
        sidebarWidth: sidebarWidth,
        sidebarCollapsed:
            !visible.sidebar &&
            (availableLayout.wide ||
                (availableLayout.medium && !widget.editorOpen)),
      );
      final sidebarShown = visible.sidebar || layout.sidebarCollapsed;
      final maxListWidth = layout.maxListWidth(sidebarVisible: sidebarShown);
      final panes = VaultWorkspacePanes(
        layout: layout,
        preferredListWidth: listWidth,
        sidebar: sidebarShown
            ? _navigationPane(widget.sidebar(context, layout))
            : null,
        entries: visible.entries
            ? _navigationPane(widget.entries(context, layout))
            : null,
        detail: visible.detail ? widget.detail(context, layout) : null,
        sidebarDivider: layout.sidebarCollapsed
            ? null
            : _divider('sidebar-divider', (delta) {
                sidebarWidth = (sidebarWidth + delta)
                    .clamp(
                      VaultWorkspaceLayout.minimumSidebarWidth,
                      VaultWorkspaceLayout.maximumSidebarWidth,
                    )
                    .toDouble();
              }),
        detailDivider: _divider('entry-detail-divider', (delta) {
          const minimum = VaultWorkspaceLayout.minimumListWidth;
          final current = listWidth.clamp(minimum, maxListWidth);
          listWidth = (current + delta).clamp(minimum, maxListWidth).toDouble();
        }),
      );
      final returnFrom = layout.returnFrom(
        widget.navigation,
        editorOpen: widget.editorOpen,
      );
      final back = widget.onBack;
      final routeBack = widget.editorOpen
          ? widget.onEditorBack
          : returnFrom == null
          ? null
          : back;
      final commands = widget.toolbarCommands;
      final showPane = widget.onShowPane;
      final compactNavigation =
          layout.narrow &&
          !widget.editorOpen &&
          widget.navigation.pane != NavigationPane.detail &&
          showPane != null &&
          commands != null;
      final content = Column(
        children: [
          if (commands != null && (layout.narrow || !sidebarShown))
            VaultWorkspaceToolbar(
              vaultInfo: widget.editorOpen || returnFrom != null
                  ? null
                  : widget.toolbarVaultInfo,
              title: widget.toolbarTitle ?? '密码库',
              commands: commands,
              showAppActions: widget.showAppActions,
              compact: layout.narrow,
              compactNavigation: compactNavigation,
              returnFrom: returnFrom,
              onBack: layout.narrow && widget.editorOpen
                  ? widget.onEditorBack
                  : returnFrom == null
                  ? null
                  : back,
            ),
          Expanded(child: panes),
          if (compactNavigation && MediaQuery.viewInsetsOf(context).bottom == 0)
            _CompactWorkspaceNavigation(
              pane: widget.navigation.pane,
              onShowPane: showPane,
              settings: commands.callback(AppCommand.settings),
              showSettings: widget.showAppActions,
            ),
        ],
      );
      final body = Stack(
        children: [
          Positioned.fill(child: content),
          if (widget.notices.isNotEmpty || _widthStorageError != null)
            Positioned(
              top: KSpace.sm,
              left: KSpace.md,
              right: KSpace.md,
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 480),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ...widget.notices,
                      if (_widthStorageError case final message?)
                        KNotice(
                          message,
                          kind: KNoticeKind.error,
                          action: KTextAction(
                            onPressed: () =>
                                setState(() => _widthStorageError = null),
                            child: const Text('关闭'),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      );
      if (back == null && widget.onEditorBack == null) return body;
      // Keep the content mounted when a resize or editor transition changes
      // whether back belongs to the pane or the enclosing route.
      return VaultBackAction(onBack: routeBack, child: body);
    },
  );
}

/// Shared placement of content panes. Hosts supply commands and optional
/// interactive dividers without changing the visual order.
class VaultWorkspacePanes extends StatelessWidget {
  const VaultWorkspacePanes({
    super.key,
    required this.layout,
    this.preferredListWidth = VaultWorkspaceLayout.defaultListWidth,
    this.sidebar,
    this.entries,
    this.detail,
    this.sidebarDivider,
    this.detailDivider,
  });

  final VaultWorkspaceLayout layout;
  final double preferredListWidth;
  final Widget? sidebar, entries, detail;
  final Widget? sidebarDivider, detailDivider;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      if (sidebar case final pane?)
        SizedBox(
          key: const ValueKey(NavigationPane.groups),
          width: layout.sidebarPaneWidth,
          child: pane,
        ),
      if (sidebar != null && entries != null)
        sidebarDivider ??
            const VerticalDivider(width: VaultWorkspaceLayout.dividerWidth),
      if (entries case final pane?)
        SizedBox(
          key: const ValueKey(NavigationPane.entries),
          width: layout.listPaneWidth(
            preferredListWidth,
            sidebarVisible: sidebar != null,
          ),
          child: pane,
        ),
      if (entries != null && detail != null)
        detailDivider ??
            const VerticalDivider(width: VaultWorkspaceLayout.dividerWidth),
      if (detail case final pane?)
        Expanded(key: const ValueKey(NavigationPane.detail), child: pane),
    ],
  );
}

class VaultWorkspaceToolbar extends StatelessWidget
    implements PreferredSizeWidget {
  const VaultWorkspaceToolbar({
    super.key,
    required this.title,
    required this.commands,
    this.returnFrom,
    this.vaultInfo,
    this.onBack,
    this.showAppActions = false,
    this.compact = false,
    this.compactNavigation = false,
  });

  final String title;
  final NavigationPane? returnFrom;
  final Widget? vaultInfo;
  final ActionRegistry commands;
  final VoidCallback? onBack;
  final bool showAppActions, compact, compactNavigation;

  @override
  Size get preferredSize => const Size.fromHeight(48);

  @override
  Widget build(BuildContext context) {
    final lock = commands.callback(AppCommand.lock);
    return SizedBox(
      height: preferredSize.height,
      child: Column(
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(
                children: [
                  if (compactNavigation && onBack == null)
                    Image.asset(
                      'branding/keeplune-mark.png',
                      width: 28,
                      height: 28,
                    )
                  else
                    KIconButton(
                      key: const Key('workspace-sidebar'),
                      tooltip: onBack == null ? '显示或隐藏侧边栏' : '返回',
                      icon: Icon(
                        onBack == null
                            ? Icons.view_sidebar_outlined
                            : Icons.arrow_back,
                      ),
                      onPressed:
                          onBack ?? commands.callback(AppCommand.toggleSidebar),
                    ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      switch (returnFrom) {
                        NavigationPane.groups => '密码库',
                        NavigationPane.detail => '条目',
                        _ => title,
                      },
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: KDesign.of(context).typography.section,
                    ),
                  ),
                  if (vaultInfo != null) vaultInfo!,
                  if (compact)
                    KIconButton(
                      key: const Key('new-entry'),
                      tooltip: '新建条目',
                      icon: const Icon(Icons.add),
                      onPressed: commands.callback(AppCommand.newEntry),
                    ),
                  Semantics(
                    container: true,
                    button: true,
                    label: '锁定密码库',
                    enabled: lock != null,
                    onTap: lock,
                    excludeSemantics: true,
                    child: KIconButton(
                      key: const Key('lock'),
                      tooltip: '锁定密码库',
                      icon: const Icon(Icons.lock_outline),
                      onPressed: lock,
                    ),
                  ),
                  if (showAppActions)
                    VaultAppActions(
                      commands: commands,
                      inWorkspace: true,
                      compact: compact,
                      showSettings: !compactNavigation,
                    ),
                ],
              ),
            ),
          ),
          const Divider(height: 1),
        ],
      ),
    );
  }
}

class _CompactWorkspaceNavigation extends StatelessWidget {
  const _CompactWorkspaceNavigation({
    required this.pane,
    required this.onShowPane,
    required this.settings,
    required this.showSettings,
  });

  final NavigationPane pane;
  final ValueChanged<NavigationPane> onShowPane;
  final VoidCallback? settings;
  final bool showSettings;

  @override
  Widget build(BuildContext context) {
    final design = KDesign.of(context);
    Widget destination(
      String label,
      IconData icon,
      VoidCallback? run,
      bool selected,
    ) => Expanded(
      child: Semantics(
        selected: selected,
        child: KButton(
          label,
          icon: icon,
          onPressed: run,
          kind: selected ? KButtonKind.accentTonal : KButtonKind.quiet,
        ),
      ),
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: design.navigation,
        border: Border(top: BorderSide(color: design.separator)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: KSpace.sm,
          vertical: KSpace.xs,
        ),
        child: Row(
          children: [
            destination(
              '密码库',
              Icons.lock_outline,
              () => onShowPane(NavigationPane.entries),
              pane == NavigationPane.entries,
            ),
            destination(
              '分组',
              Icons.folder_outlined,
              () => onShowPane(NavigationPane.groups),
              pane == NavigationPane.groups,
            ),
            if (showSettings)
              destination('设置', Icons.settings_outlined, settings, false),
          ],
        ),
      ),
    );
  }
}

/// In-window equivalents of the commands offered by the system app menu.
class VaultAppActions extends StatelessWidget {
  const VaultAppActions({
    super.key,
    required this.commands,
    this.inWorkspace = false,
    this.showSettings = true,
    this.compact = false,
  });

  final ActionRegistry commands;
  final bool inWorkspace, compact, showSettings;

  @override
  Widget build(BuildContext context) {
    final settingsInMenu = inWorkspace && compact;
    final actions = {
      for (final (command, label) in [
        if (showSettings && settingsInMenu) (AppCommand.settings, '设置…'),
        if (inWorkspace) ...[
          (AppCommand.open, '打开密码库…'),
          (AppCommand.newVault, '新建密码库…'),
          (AppCommand.vaultSettings, '当前密码库设置…'),
        ],
      ])
        if (commands.bindings.containsKey(command)) command: label,
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showSettings &&
            !settingsInMenu &&
            commands.bindings.containsKey(AppCommand.settings))
          KIconButton(
            tooltip: '设置',
            icon: const Icon(Icons.settings_outlined),
            onPressed: commands.callback(AppCommand.settings),
          ),
        if (actions.isNotEmpty)
          KMenu<AppCommand>(
            key: const Key('workspace-vault-actions'),
            tooltip: '更多操作',
            icon: const Icon(Icons.more_horiz),
            enabled: actions.keys.any(commands.isEnabled),
            itemBuilder: (_) => [
              for (final action in actions.entries)
                KMenuItem(
                  value: action.key,
                  enabled: commands.isEnabled(action.key),
                  child: Text(action.value),
                ),
            ],
            onSelected: (command) => unawaited(commands.invoke(command)),
          ),
      ],
    );
  }
}

class _PaneResizeHandle extends StatelessWidget {
  const _PaneResizeHandle({
    required this.dragKey,
    required this.onResize,
    required this.onResizeEnd,
  });

  final Key dragKey;
  final ValueChanged<double> onResize;
  final VoidCallback onResizeEnd;

  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: SystemMouseCursors.resizeColumn,
    child: GestureDetector(
      key: dragKey,
      behavior: HitTestBehavior.opaque,
      onHorizontalDragUpdate: (details) => onResize(details.delta.dx),
      onHorizontalDragEnd: (_) => onResizeEnd(),
      child: const VerticalDivider(width: VaultWorkspaceLayout.dividerWidth),
    ),
  );
}
