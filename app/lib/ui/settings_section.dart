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
                .copyWith(fontWeight: FontWeight.w600),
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
    final c = KUi.of(context).colors;
    return ClipRRect(
      borderRadius: BorderRadius.circular(KRadius.row),
      child: ColoredBox(
        color: c.container,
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
