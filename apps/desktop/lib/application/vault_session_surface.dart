import 'package:flutter/material.dart';

import '../adaptive_page_surface.dart';
import '../entry_theme.dart';
import '../keelune_theme.dart';

/// Shared window surface for the access and unlocked workspace phases.
class VaultSessionSurface extends StatelessWidget {
  const VaultSessionSurface({
    super.key,
    required this.unlocked,
    required this.child,
    this.appBar,
  });

  final bool unlocked;
  final Widget child;
  final PreferredSizeWidget? appBar;

  @override
  Widget build(BuildContext context) {
    final theme = unlocked
        ? KeepluneTheme.workspace(context)
        : entryTheme(context);
    return Theme(
      data: theme,
      child: AdaptivePageSurface(
        color: theme.colorScheme.surface,
        appBar: appBar,
        child: child,
      ),
    );
  }
}
