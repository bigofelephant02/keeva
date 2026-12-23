import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import '../glyphs.dart';
import 'k_action.dart';
import 'k_context.dart';

enum KNoticeTone { neutral, info, warning, error }

enum KNoticeDensity { compact, hero }

/// Shared in-page status notice, warning, recovery banner, or inline modal error.
class KNotice extends StatelessWidget {
  const KNotice({
    super.key,
    required this.tone,
    this.density = KNoticeDensity.compact,
    this.title,
    this.titleKey,
    required this.body,
    this.bodyKey,
    this.glyph,
    this.loading = false,
    this.actions = const [],
    this.liveRegion,
  });

  final KNoticeTone tone;
  final KNoticeDensity density;
  final String? title;
  final Key? titleKey;
  final String body;
  final Key? bodyKey;
  final Glyph? glyph;
  final bool loading;
  final List<Widget> actions;
  final bool? liveRegion;

  (Color fill, Color ink, Color accent, Glyph defaultGlyph) _palette(KUi ui) {
    final c = ui.colors;
    return switch (tone) {
      KNoticeTone.neutral => (
        c.container,
        c.onSurfaceVariant,
        c.onSurfaceVariant,
        Glyph.info,
      ),
      KNoticeTone.info => (
        c.primaryContainer,
        c.onPrimaryContainer,
        c.primary,
        Glyph.info,
      ),
      KNoticeTone.warning => (c.orangeC, c.onOrangeC, c.orange, Glyph.error),
      KNoticeTone.error => (
        c.errorContainer,
        c.onErrorContainer,
        c.error,
        Glyph.error,
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final (fill, ink, accent, defaultGlyph) = _palette(ui);
    final resolvedGlyph = glyph ?? defaultGlyph;
    final announce =
        liveRegion ??
        (tone == KNoticeTone.warning || tone == KNoticeTone.error || loading);
    if (density == KNoticeDensity.hero) {
      return _buildHero(
        context,
        ui,
        fill,
        ink,
        accent,
        resolvedGlyph,
        announce,
      );
    }
    return _buildCompact(
      context,
      ui,
      fill,
      ink,
      accent,
      resolvedGlyph,
      announce,
    );
  }

  Widget _buildHero(
    BuildContext context,
    KUi ui,
    Color fill,
    Color ink,
    Color accent,
    Glyph resolvedGlyph,
    bool announce,
  ) {
    final iconColor = tone == KNoticeTone.warning ? ink : accent;
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: KSpace.xs,
      children: [
        if (title case final heading?)
          Text(
            heading,
            key: titleKey,
            style: ui
                .style(ui.type.body, color: ink)
                .copyWith(fontWeight: KTypeTokens.semibold),
          ),
        Text(
          body,
          key: bodyKey,
          style: ui.style(ui.type.caption, color: ink),
        ),
      ],
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: fill,
        gradient: ui.liquid
            ? LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color.alphaBlend(ui.liquidSheen, fill), fill],
                stops: const [0, .55],
              )
            : null,
        border: ui.liquid
            ? Border(
                top: BorderSide(color: ui.liquidSheen, width: KStroke.border),
              )
            : null,
        borderRadius: BorderRadius.circular(KRadius.notice),
      ),
      child: Padding(
        padding: const EdgeInsets.all(KSpace.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: KSpace.sm,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                SizedBox.square(
                  dimension: KIconSize.entrySlot,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Color.lerp(fill, iconColor, KStateOpacity.pressed),
                      borderRadius: BorderRadius.circular(KRadius.tag),
                    ),
                    child: Center(
                      child: loading
                          ? KSpinner(color: iconColor)
                          : GlyphIcon(
                              resolvedGlyph,
                              size: KIconSize.md,
                              color: iconColor,
                            ),
                    ),
                  ),
                ),
                const SizedBox(width: KSpace.md),
                Expanded(
                  child: Semantics(liveRegion: announce, child: content),
                ),
              ],
            ),
            if (actions.isNotEmpty)
              Wrap(
                spacing: KSpace.sm,
                runSpacing: KSpace.sm,
                children: actions,
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildCompact(
    BuildContext context,
    KUi ui,
    Color fill,
    Color ink,
    Color accent,
    Glyph resolvedGlyph,
    bool announce,
  ) {
    final c = ui.colors;
    final highContrast = MediaQuery.highContrastOf(context);
    final borderColor = highContrast
        ? c.outlineStrong
        : tone == KNoticeTone.neutral
        ? c.outline
        : ink.withValues(alpha: KStateOpacity.selectionRim);
    final textStyle = actions.isNotEmpty
        ? ui.style(ui.type.control, color: ink)
        : ui.style(ui.type.caption, color: ink);
    final message = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: KSpace.xs,
      children: [
        if (title case final heading?)
          Text(
            heading,
            key: titleKey,
            style: ui
                .style(ui.type.control, color: ink)
                .copyWith(fontWeight: KTypeTokens.semibold),
          ),
        Text(body, key: bodyKey, style: textStyle),
      ],
    );
    return Semantics(
      liveRegion: announce,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: fill,
          borderRadius: BorderRadius.circular(KRadius.notice),
          border: Border.all(color: borderColor, width: KStroke.border),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: KSpace.md,
            vertical: KSpace.sm,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: KSpace.sm,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: KSpace.sm,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: KStroke.border),
                    child: loading
                        ? KSpinner(color: accent)
                        : GlyphIcon(
                            resolvedGlyph,
                            size: KIconSize.sm,
                            color: ink,
                          ),
                  ),
                  Expanded(child: message),
                ],
              ),
              if (actions.isNotEmpty)
                Wrap(
                  spacing: KSpace.sm,
                  runSpacing: KSpace.sm,
                  children: actions,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
