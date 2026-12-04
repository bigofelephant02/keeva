import 'package:material_ui/material_ui.dart';

import '../theme/theme.dart';
import 'ui.dart';

/// Focus the first available control after the detail pane rebuilds.
void restoreSettingsFocus(BuildContext context, List<FocusNode> targets) {
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!context.mounted || ModalRoute.isCurrentOf(context) == false) return;
    for (final target in targets) {
      if (target.parent != null && target.canRequestFocus) {
        target.requestFocus();
        return;
      }
    }
  });
}

class SettingsSection extends StatelessWidget {
  const SettingsSection({super.key, required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Text(
            title,
            style: ui.style(
              KTypeTokens.settingsSection,
              color: ui.colors.onSurfaceVariant,
            ),
          ),
        ),
        const SizedBox(height: KSpace.sm),
        child,
      ],
    );
  }
}

class SettingsRows extends StatelessWidget {
  const SettingsRows({
    super.key,
    required this.children,
    this.radius = KRadius.row,
  });

  final List<Widget> children;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: ui.liquid
              ? c.surface.withValues(alpha: KStateOpacity.settingsFill)
              : c.surface,
          border: ui.liquid
              ? Border(
                  top: BorderSide(
                    color: c.surface.withValues(
                      alpha: KStateOpacity.settingsRim,
                    ),
                  ),
                )
              : null,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (index, child) in children.indexed) ...[
              if (index != 0)
                Divider(
                  height: KStroke.border,
                  color: c.outline,
                  indent: KSpace.md,
                  endIndent: KSpace.md,
                ),
              child,
            ],
          ],
        ),
      ),
    );
  }
}
