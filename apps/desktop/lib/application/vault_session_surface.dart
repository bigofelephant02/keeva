import 'package:flutter/material.dart';

import '../adaptive_page_surface.dart';
import '../entry_theme.dart';
import '../keelune_theme.dart';

/// Shared window surface for the access and unlocked workspace phases.
class VaultSessionSurface extends StatelessWidget {
  const VaultSessionSurface({
    super.key,
    required this.accessPage,
    this.workspace,
    this.workspaceNotices = const [],
    this.appBar,
  });

  final WidgetBuilder accessPage;
  final Widget? workspace;
  final List<Widget> workspaceNotices;
  final PreferredSizeWidget? appBar;

  @override
  Widget build(BuildContext context) {
    final content = workspace;
    final theme = content != null
        ? KeepluneTheme.workspace(context)
        : entryTheme(context);
    return Theme(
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
  }
}
