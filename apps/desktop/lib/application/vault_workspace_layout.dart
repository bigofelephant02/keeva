import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import 'action_registry.dart';
import 'window_navigation.dart';

/// The desktop layout baseline, evaluated against the available content width.
class VaultWorkspaceLayout {
  const VaultWorkspaceLayout(this.width, {this.sidebarWidth = 236});

  static const dividerWidth = 6.0;
  static const defaultListWidth = 312.0;
  static const minimumListWidth = 260.0;
  static const minimumDetailWidth = 320.0;

  final double width, sidebarWidth;

  double get threeColumnMinimum =>
      sidebarWidth + minimumListWidth + minimumDetailWidth + 2 * dividerWidth;

  WorkspacePaneMode get mode => width >= threeColumnMinimum
      ? WorkspacePaneMode.wide
      : width >= 820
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

  double get sidebarPaneWidth => narrow ? width : sidebarWidth;

  double maxListWidth({required bool sidebarVisible}) =>
      (width -
              (sidebarVisible ? sidebarWidth + dividerWidth : 0) -
              dividerWidth -
              minimumDetailWidth)
          .clamp(minimumListWidth, 480.0)
          .toDouble();

  double listPaneWidth(double preferred, {required bool sidebarVisible}) {
    if (narrow) return width;
    if (medium && sidebarVisible) return width - sidebarWidth - dividerWidth;
    return preferred
        .clamp(minimumListWidth, maxListWidth(sidebarVisible: sidebarVisible))
        .toDouble();
  }
}

typedef WorkspacePaneBuilder = Widget Function(
  BuildContext context,
  VaultWorkspaceLayout layout,
);

/// Builds the visible workspace from the current content constraints.
class VaultWorkspaceBody extends StatelessWidget {
  const VaultWorkspaceBody({
    super.key,
    required this.navigation,
    required this.hasSelection,
    required this.sidebar,
    required this.entries,
    required this.detail,
    this.editorOpen = false,
    this.sidebarWidth = 236,
    this.preferredListWidth = VaultWorkspaceLayout.defaultListWidth,
    this.toolbarTitle,
    this.toolbarCommands,
    this.onBack,
    this.sidebarDivider,
    this.detailDivider,
  });

  final WindowNavigation navigation;
  final bool hasSelection, editorOpen;
  final double sidebarWidth, preferredListWidth;
  final WorkspacePaneBuilder sidebar, entries, detail;
  final String? toolbarTitle;
  final ActionRegistry? toolbarCommands;
  final VoidCallback? onBack;
  final Widget? sidebarDivider;
  final Widget Function(double maximumWidth)? detailDivider;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final layout = VaultWorkspaceLayout(
        bounds.maxWidth,
        sidebarWidth: sidebarWidth,
      );
      final visible = layout.visiblePanes(
        navigation,
        hasSelection: hasSelection,
        editorOpen: editorOpen,
      );
      final panes = VaultWorkspacePanes(
        layout: layout,
        preferredListWidth: preferredListWidth,
        sidebar: visible.sidebar ? sidebar(context, layout) : null,
        entries: visible.entries ? entries(context, layout) : null,
        detail: visible.detail ? detail(context, layout) : null,
        sidebarDivider: sidebarDivider,
        detailDivider: visible.entries && visible.detail
            ? detailDivider?.call(
                layout.maxListWidth(sidebarVisible: visible.sidebar),
              )
            : null,
      );
      final returnFrom = layout.returnFrom(navigation, editorOpen: editorOpen);
      final back = onBack;
      final commands = toolbarCommands;
      final body = commands == null
          ? panes
          : Column(
              children: [
                VaultWorkspaceToolbar(
                  title: toolbarTitle ?? '密码库',
                  commands: commands,
                  returnFrom: returnFrom,
                  onBack: returnFrom == null ? null : back,
                ),
                Expanded(child: panes),
              ],
            );
      if (back == null) return body;
      // Keep the content mounted when a resize or editor transition changes
      // whether back belongs to the pane or the enclosing route.
      return CallbackShortcuts(
        bindings: {
          if (returnFrom != null)
            const SingleActivator(LogicalKeyboardKey.escape): back,
        },
        child: PopScope(
          canPop: returnFrom == null,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && returnFrom != null) back();
          },
          child: body,
        ),
      );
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
        SizedBox(key: const ValueKey(NavigationPane.groups), width: layout.sidebarPaneWidth, child: pane),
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
      if (detail case final pane?) Expanded(key: const ValueKey(NavigationPane.detail), child: pane),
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
    this.onBack,
  });

  final String title;
  final NavigationPane? returnFrom;
  final ActionRegistry commands;
  final VoidCallback? onBack;

  @override
  Size get preferredSize => const Size.fromHeight(48);

  @override
  Widget build(BuildContext context) => SizedBox(
    height: preferredSize.height,
    child: Column(
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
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
                KIconButton(
                  key: const Key('new-entry'),
                  tooltip: '新建条目',
                  icon: const Icon(Icons.add),
                  onPressed: commands.callback(AppCommand.newEntry),
                ),
                KIconButton(
                  key: const Key('lock'),
                  tooltip: '锁定密码库',
                  icon: const Icon(Icons.lock_outline),
                  onPressed: commands.callback(AppCommand.lock),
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
