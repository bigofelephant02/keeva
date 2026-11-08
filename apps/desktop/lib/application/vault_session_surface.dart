import 'package:flutter/material.dart';

import '../adaptive_page_surface.dart';
import '../entry_theme.dart';
import '../keelune_theme.dart';
import 'action_registry.dart';
import 'entry_shortcuts.dart';

/// Shared window surface for the access and unlocked workspace phases.
class VaultSessionSurface extends StatelessWidget {
  const VaultSessionSurface({
    super.key,
    required this.accessPage,
    required this.commands,
    required this.useMetaForShortcuts,
    this.workspaceHandlesShortcuts = false,
    this.moveEntries,
    this.dismiss,
    this.workspace,
    this.workspaceNotices = const [],
    this.appBar,
  });

  final WidgetBuilder accessPage;
  final ActionRegistry commands;
  final bool useMetaForShortcuts;
  final bool workspaceHandlesShortcuts;
  final ({bool Function() enabled, ValueChanged<int> move})? moveEntries;
  final ({bool Function() enabled, VoidCallback run})? dismiss;
  final Widget? workspace;
  final List<Widget> workspaceNotices;
  final PreferredSizeWidget? appBar;

  @override
  Widget build(BuildContext context) {
    final content = workspace;
    final theme = content != null
        ? KeepluneTheme.workspace(context)
        : entryTheme(context);
    final surface = Theme(
      data: theme,
      child: AdaptivePageSurface(
        color: theme.colorScheme.surface,
        appBar: appBar,
        child: content == null
            ? Builder(builder: accessPage)
            : Column(
                children: [
                  ...workspaceNotices,
                  Expanded(child: content),
                ],
              ),
      ),
    );
    if (content != null && workspaceHandlesShortcuts) return surface;
    return VaultPageShortcuts(
      commands: commands,
      useMeta: useMetaForShortcuts,
      moveEntries: moveEntries,
      dismiss: dismiss,
      child: surface,
    );
  }
}
