import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import '../glyphs.dart';
import 'k_context.dart';

/// Unified empty, search-no-match, and load-error state presentation.
class KEmptyState extends StatelessWidget {
  const KEmptyState({
    super.key,
    required this.title,
    this.subtitle,
    this.icon,
    this.iconFill,
    this.iconColor,
    this.action,
  });

  final String title;
  final String? subtitle;
  final Widget? icon;
  final Color? iconFill;
  final Color? iconColor;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: KSpace.md,
        children: [
          Container(
            padding: const EdgeInsets.all(KSpace.md),
            decoration: BoxDecoration(
              color: iconFill ?? c.containerHigh,
              borderRadius: BorderRadius.circular(KRadius.entryDetail),
            ),
            child:
                icon ??
                GlyphIcon(
                  Glyph.empty,
                  color: iconColor ?? c.onSurfaceVariant,
                  size: KIconSize.lg,
                ),
          ),
          Text(
            title,
            textAlign: TextAlign.center,
            style: ui
                .style(ui.type.rowTitle, color: c.onSurface)
                .copyWith(fontWeight: KTypeTokens.semibold),
          ),
          if (subtitle case final text?)
            Text(
              text,
              textAlign: TextAlign.center,
              style: ui.style(ui.type.caption, color: c.onSurfaceVariant),
            ),
          ?action,
        ],
      ),
    );
  }
}
