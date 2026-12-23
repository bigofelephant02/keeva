import 'package:material_ui/material_ui.dart';

import '../theme/theme.dart';
import 'src/k_context.dart';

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
    final highContrast = MediaQuery.highContrastOf(context);
    final dividerInset = ui.touch ? KSpace.lg : KSpace.md;
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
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
              : Border.all(
                  color: highContrast ? c.outlineStrong : c.outline,
                  width: highContrast ? KStroke.progress : KStroke.border,
                ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (index, child) in children.indexed) ...[
              if (index != 0)
                Divider(
                  height: KStroke.border,
                  color: c.outline,
                  indent: dividerInset,
                  endIndent: dividerInset,
                ),
              child,
            ],
          ],
        ),
      ),
    );
  }
}

class SettingsActionRow extends StatelessWidget {
  const SettingsActionRow({
    super.key,
    required this.title,
    this.subtitle,
    this.actions = const [],
    this.compact,
    this.titleColor,
  });

  final String title;
  final String? subtitle;
  final List<Widget> actions;
  final bool? compact;
  final Color? titleColor;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final titleText = Text(
      title,
      style: ui.style(ui.settingsRowTitle, color: titleColor),
    );
    final label = subtitle == null
        ? titleText
        : Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: KSpace.xs,
            children: [
              titleText,
              Text(
                subtitle!,
                style: ui.style(
                  ui.type.caption,
                  color: ui.colors.onSurfaceVariant,
                ),
              ),
            ],
          );
    final Widget body;
    if (actions.isEmpty) {
      body = Align(alignment: AlignmentDirectional.centerStart, child: label);
    } else {
      final wrappedActions = Wrap(
        spacing: KSpace.sm,
        runSpacing: KSpace.sm,
        children: actions,
      );
      body = LayoutBuilder(
        builder: (context, constraints) {
          final stackCompact =
              compact ?? (constraints.maxWidth < KBreakpoint.medium);
          if (stackCompact) {
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisAlignment: MainAxisAlignment.center,
              spacing: KSpace.sm,
              children: [label, wrappedActions],
            );
          }
          return Row(
            spacing: KSpace.md,
            children: [
              Expanded(child: label),
              Flexible(child: wrappedActions),
            ],
          );
        },
      );
    }
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: ui.metrics.settingsRow),
      child: Padding(padding: ui.settingsRowPadding, child: body),
    );
  }
}
