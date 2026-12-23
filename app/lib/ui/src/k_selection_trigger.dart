part of 'k_action.dart';

enum KStatusTone { neutral, warning, error }

/// 状态色块（如「只读」「不可用」「回收站」）：tone 决定底色与文字色，圆角与内边距来自 token。
class KStatusChip extends StatelessWidget {
  const KStatusChip({
    super.key,
    required this.label,
    required this.tone,
    this.glyph,
    this.pill = false,
  });

  final String label;
  final KStatusTone tone;
  final Glyph? glyph;
  final bool pill;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final (bg, fg) = switch (tone) {
      KStatusTone.neutral => (c.neutralC, c.onNeutralC),
      KStatusTone.error => (c.roseC, c.onRoseC),
      KStatusTone.warning => (c.orangeC, c.onOrangeC),
    };
    final text = Text(label, style: ui.style(ui.type.caption, color: fg));
    return DecoratedBox(
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(pill ? KRadius.pill : KRadius.chip),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: KControlShared.chipPadH,
          vertical: KControlShared.chipPadV,
        ),
        child: glyph == null
            ? text
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  GlyphIcon(glyph!, size: KIconSize.sm, color: fg),
                  const SizedBox(width: KSpace.xs),
                  Flexible(child: text),
                ],
              ),
      ),
    );
  }
}

class KVaultBadge extends StatelessWidget {
  const KVaultBadge({
    super.key,
    required this.fill,
    required this.ink,
    this.glyph = IdentityGlyph.vault,
    this.compact = false,
  });

  final Color fill, ink;
  final IdentityGlyph glyph;
  final bool compact;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: compact
        ? KControlShared.vaultBadge
        : KControlShared.vaultBadgeLarge,
    child: DecoratedBox(
      decoration: BoxDecoration(shape: BoxShape.circle, color: fill),
      child: Center(
        child: IdentityGlyphIcon(
          glyph,
          size: compact
              ? KControlShared.vaultBadgeIcon
              : KControlShared.vaultBadgeIconLarge,
          color: ink,
        ),
      ),
    ),
  );
}

enum KSelectionTriggerStyle { picker, title, field, compactField }

/// 居中的下拉触发器。非字段触发器可在标签前显示图标徽标。
class KSelectionTrigger extends StatelessWidget {
  const KSelectionTrigger({
    super.key,
    required this.label,
    this.onPressed,
    this.open = false,
    this.muted = false,
    this.style = KSelectionTriggerStyle.picker,
    this.wrapLabel = false,
    this.fullWidth = false,
    this.semanticLabel,
    this.leadingGlyph,
    this.leadingTone,
    this.focusNode,
    this.labelKey,
    this.trailingBadge,
    this.tooltip,
  });

  final String label;
  final String? semanticLabel;
  final String? tooltip;
  final VoidCallback? onPressed;
  final KSelectionTriggerStyle style;
  final bool open, muted, wrapLabel, fullWidth;
  final IdentityGlyph? leadingGlyph;
  final KStatusTone? leadingTone;

  final Widget? trailingBadge;

  final FocusNode? focusNode;

  final Key? labelKey;

  (Color fill, Color ink) _badgeColors(KUi ui, bool liquidTrigger) {
    final c = ui.colors;
    return switch (leadingTone) {
      KStatusTone.neutral => (c.neutralC, c.onNeutralC),
      KStatusTone.error => (c.errorContainer, c.onErrorContainer),
      KStatusTone.warning => (c.orangeC, c.onOrangeC),
      null when liquidTrigger => (c.primary, c.onPrimary),
      null => (c.primaryContainer, c.onPrimaryContainer),
    };
  }

  Widget _buildTitleContent(
    KUi ui, {
    required Color ink,
    required Color chevronInk,
  }) {
    final chevronSize = ui.metrics.buttonIcon;
    final trailingWidth = trailingBadge != null
        ? KIconSize.sm + KSpace.xs + chevronSize
        : chevronSize;
    final dotColor = switch (leadingTone) {
      KStatusTone.neutral => ui.colors.onSurfaceVariant,
      KStatusTone.warning => ui.colors.orange,
      KStatusTone.error => ui.colors.error,
      null => null,
    };
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: ui.actionExtent),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: ui.metrics.buttonPadH,
          vertical: KSpace.xs,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: trailingWidth,
              child: dotColor == null
                  ? null
                  : Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: SizedBox.square(
                        dimension: KSpace.sm,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: dotColor,
                          ),
                        ),
                      ),
                    ),
            ),
            const SizedBox(width: KSpace.iconLabel),
            Flexible(
              child: ExcludeSemantics(
                excluding: semanticLabel != null,
                child: Text(
                  label,
                  key: labelKey,
                  maxLines: wrapLabel ? null : 1,
                  overflow: wrapLabel ? null : TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: ui.style(KTypeTokens.unlockTitle, color: ink),
                ),
              ),
            ),
            const SizedBox(width: KSpace.iconLabel),
            ConstrainedBox(
              constraints: BoxConstraints(minWidth: trailingWidth),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (trailingBadge != null) ...[
                    trailingBadge!,
                    const SizedBox(width: KSpace.xs),
                  ],
                  RotatedBox(
                    quarterTurns: open ? 2 : 0,
                    child: GlyphIcon(
                      Glyph.chevron,
                      size: chevronSize,
                      color: chevronInk,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildContent(
    KUi ui, {
    required bool fieldStyle,
    required IdentityGlyph? glyph,
    required Color badgeFill,
    required Color badgeInk,
    required Color ink,
    required Color chevronInk,
  }) {
    final padH = ui.metrics.buttonPadH;
    return ConstrainedBox(
      constraints: BoxConstraints(
        minHeight: switch (style) {
          KSelectionTriggerStyle.picker ||
          KSelectionTriggerStyle.title => ui.actionExtent,
          KSelectionTriggerStyle.field => ui.fieldExtent,
          KSelectionTriggerStyle.compactField => KControlShared.selectFace,
        },
      ),
      child: Padding(
        padding: fieldStyle
            ? EdgeInsets.symmetric(horizontal: padH)
            : EdgeInsetsDirectional.fromSTEB(
                glyph == null ? padH : KSpace.iconLabel,
                KSpace.xs,
                padH,
                KSpace.xs,
              ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (glyph != null) ...[
              KVaultBadge(
                compact: true,
                glyph: glyph,
                fill: badgeFill,
                ink: badgeInk,
              ),
              const SizedBox(width: KSpace.sm),
            ],
            Flexible(
              fit: fullWidth ? FlexFit.tight : FlexFit.loose,
              child: ExcludeSemantics(
                excluding: semanticLabel != null,
                child: Text(
                  label,
                  key: labelKey,
                  maxLines: fieldStyle || wrapLabel ? null : 1,
                  overflow: fieldStyle || wrapLabel
                      ? null
                      : TextOverflow.ellipsis,
                  textAlign: wrapLabel ? TextAlign.center : null,
                  style: ui
                      .style(ui.type.control, color: ink)
                      .copyWith(fontWeight: KTypeTokens.medium),
                ),
              ),
            ),
            if (trailingBadge != null) ...[
              const SizedBox(width: KSpace.xs),
              trailingBadge!,
            ],
            const SizedBox(width: KSpace.sm),
            RotatedBox(
              quarterTurns: open ? 2 : 0,
              child: GlyphIcon(
                Glyph.chevron,
                size: ui.metrics.buttonIcon,
                color: chevronInk,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTriggerSurface(
    KUi ui, {
    required bool hovered,
    required bool pressed,
    required bool ring,
    required bool titleStyle,
    required bool fieldStyle,
    required bool liquidTrigger,
    required BorderSide side,
    required IdentityGlyph? glyph,
    required Color badgeFill,
    required Color badgeInk,
  }) {
    final c = ui.colors;
    final tinted = titleStyle
        ? open
        : !fieldStyle && (open || (liquidTrigger && hovered));
    final ink = muted
        ? ui.disabled
        : tinted
        ? c.onPrimaryContainer
        : c.onSurface;
    final chevronInk = fieldStyle || tinted || muted ? ink : c.onSurfaceVariant;
    final fill = titleStyle
        ? open
              ? c.primaryContainer
              : hovered
              ? c.hover
              : Colors.transparent
        : switch ((fieldStyle, tinted, liquidTrigger)) {
            (true, _, _) => open ? c.containerHigh : c.surface,
            (_, true, _) => c.primaryContainer,
            (_, _, true) => (ui.dark ? c.containerHigh : c.surface).withValues(
              alpha: ui.liquidTone.trigger,
            ),
            _ => c.containerHigh,
          };
    final effectiveSide = titleStyle
        ? (!open && hovered
              ? BorderSide(
                  color: c.outline.withValues(alpha: KStateOpacity.tonalFill),
                )
              : BorderSide.none)
        : side;
    final surface = _surface(
      ui: ui,
      fill: fill,
      foreground: ink,
      hovered: titleStyle ? false : hovered && !liquidTrigger,
      pressed: pressed,
      focusRing: ring,
      cornerRadius: titleStyle || liquidTrigger
          ? KRadius.pill
          : fieldStyle && ui.liquid
          ? KRadius.liquidField
          : KRadius.control,
      side: effectiveSide,
      sheen: titleStyle ? false : liquidTrigger,
      child: titleStyle
          ? _buildTitleContent(ui, ink: ink, chevronInk: chevronInk)
          : _buildContent(
              ui,
              fieldStyle: fieldStyle,
              glyph: glyph,
              badgeFill: badgeFill,
              badgeInk: badgeInk,
              ink: ink,
              chevronInk: chevronInk,
            ),
    );
    if (style != KSelectionTriggerStyle.compactField) return surface;
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: ui.metrics.target),
      child: Center(widthFactor: 1, heightFactor: 1, child: surface),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final titleStyle = style == KSelectionTriggerStyle.title;
    final fieldStyle =
        style == KSelectionTriggerStyle.field ||
        style == KSelectionTriggerStyle.compactField;
    final liquidTrigger = !fieldStyle && !titleStyle && ui.liquid;
    final side = fieldStyle
        ? BorderSide(color: ui.liquid ? c.outline : c.outlineStrong)
        : liquidTrigger
        ? BorderSide(
            color: c.outline.withValues(alpha: KStateOpacity.tonalFill),
          )
        : BorderSide.none;
    final glyph = (fieldStyle || titleStyle) ? null : leadingGlyph;
    final (badgeFill, badgeInk) = _badgeColors(ui, liquidTrigger);
    final pressable = _KPressable(
      focusNode: focusNode,
      semanticLabel: semanticLabel,
      onPressed: onPressed,
      builder: (_, hovered, pressed, ring) => _buildTriggerSurface(
        ui,
        hovered: hovered,
        pressed: pressed,
        ring: ring,
        titleStyle: titleStyle,
        fieldStyle: fieldStyle,
        liquidTrigger: liquidTrigger,
        side: side,
        glyph: glyph,
        badgeFill: badgeFill,
        badgeInk: badgeInk,
      ),
    );
    final tip = tooltip;
    return Center(
      widthFactor: fieldStyle ? 1 : null,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minWidth: fullWidth ? double.infinity : 0,
          maxWidth: fullWidth || titleStyle
              ? double.infinity
              : KLayout.selectionTriggerMax,
        ),
        child: tip != null && tip.isNotEmpty
            ? KTooltip(
                message: tip,
                excludeFromSemantics: true,
                child: pressable,
              )
            : pressable,
      ),
    );
  }
}
