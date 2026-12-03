import 'package:material_ui/material_ui.dart';

import '../theme/theme.dart';
import 'ui.dart';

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
            style: ui
                .style(ui.type.fieldLabel, color: ui.colors.onSurfaceVariant)
                .copyWith(fontWeight: KTypeTokens.semibold),
          ),
        ),
        const SizedBox(height: KSpace.sm),
        child,
      ],
    );
  }
}

class SettingsRows extends StatelessWidget {
  const SettingsRows({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    return ClipRRect(
      borderRadius: BorderRadius.circular(KRadius.row),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: ui.liquid
              ? c.surface.withValues(alpha: KStateOpacity.settingsFill)
              : c.container,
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
              if (index != 0) Divider(height: KStroke.border, color: c.outline),
              child,
            ],
          ],
        ),
      ),
    );
  }
}
