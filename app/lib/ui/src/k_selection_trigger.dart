part of 'k_action.dart';

enum KStatusTone { warning, error }

/// 状态色块（如「只读」「不可用」）：tone 决定底色与文字色，圆角与内边距来自 token。
class KStatusChip extends StatelessWidget {
  const KStatusChip({super.key, required this.label, required this.tone});

  final String label;
  final KStatusTone tone;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final (bg, fg) = switch (tone) {
      KStatusTone.error => (c.roseC, c.onRoseC),
      KStatusTone.warning => (c.orangeC, c.onOrangeC),
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(KRadius.chip),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: KControlShared.chipPadH,
          vertical: KControlShared.chipPadV,
        ),
        child: Text(label, style: ui.style(ui.type.caption, color: fg)),
      ),
    );
  }
}

/// 密码库选择器和最近库行共用的圆形身份徽标。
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

enum KSelectionTriggerStyle { picker, field, compactField }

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
  });

  final String label;
  final String? semanticLabel;
  final VoidCallback? onPressed;
  final KSelectionTriggerStyle style;
  final bool open, muted, wrapLabel, fullWidth;
  final IdentityGlyph? leadingGlyph;
  final KStatusTone? leadingTone;

  /// 标签与箭头之间的轻量标记，例如远端来源。
  final Widget? trailingBadge;

  /// 关闭菜单后焦点回到触发器。
  final FocusNode? focusNode;

  /// 标签文字的 key，供页面测试定位当前值。
  final Key? labelKey;

  (Color fill, Color ink) _badgeColors(KUi ui, bool liquidTrigger) {
    final c = ui.colors;
    return switch (leadingTone) {
      KStatusTone.error => (c.errorContainer, c.onErrorContainer),
      KStatusTone.warning => (c.orangeC, c.onOrangeC),
      null when liquidTrigger => (c.primary, c.onPrimary),
      null => (c.primaryContainer, c.onPrimaryContainer),
    };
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
          KSelectionTriggerStyle.picker => ui.actionExtent,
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
    required bool fieldStyle,
    required bool liquidTrigger,
    required BorderSide side,
    required IdentityGlyph? glyph,
    required Color badgeFill,
    required Color badgeInk,
  }) {
    final c = ui.colors;
    final tinted = !fieldStyle && (open || (liquidTrigger && hovered));
    final ink = muted
        ? ui.disabled
        : tinted
        ? c.onPrimaryContainer
        : c.onSurface;
    final chevronInk = fieldStyle || tinted || muted ? ink : c.onSurfaceVariant;
    final fill = switch ((fieldStyle, tinted, liquidTrigger)) {
      (true, _, _) => open ? c.containerHigh : c.surface,
      (_, true, _) => c.primaryContainer,
      (_, _, true) => (ui.dark ? c.containerHigh : c.surface).withValues(
        alpha: ui.liquidTone.trigger,
      ),
      _ => c.containerHigh,
    };
    final surface = _surface(
      ui: ui,
      fill: fill,
      foreground: ink,
      hovered: hovered && !liquidTrigger,
      pressed: pressed,
      focusRing: ring,
      cornerRadius: liquidTrigger
          ? KRadius.pill
          : fieldStyle && ui.liquid
          ? KRadius.liquidField
          : KRadius.control,
      side: side,
      sheen: liquidTrigger,
      child: _buildContent(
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
    final fieldStyle = style != KSelectionTriggerStyle.picker;
    final liquidTrigger = !fieldStyle && ui.liquid;
    final side = fieldStyle
        ? BorderSide(color: ui.liquid ? ui.workspaceRim : c.outlineStrong)
        : liquidTrigger
        ? BorderSide(
            color: c.outline.withValues(alpha: KStateOpacity.tonalFill),
          )
        : BorderSide.none;
    final glyph = fieldStyle ? null : leadingGlyph;
    final (badgeFill, badgeInk) = _badgeColors(ui, liquidTrigger);
    return Center(
      widthFactor: fieldStyle ? 1 : null,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minWidth: fullWidth ? double.infinity : 0,
          maxWidth: fullWidth ? double.infinity : KLayout.selectionTriggerMax,
        ),
        child: _KPressable(
          focusNode: focusNode,
          semanticLabel: semanticLabel,
          onPressed: onPressed,
          builder: (_, hovered, pressed, ring) => _buildTriggerSurface(
            ui,
            hovered: hovered,
            pressed: pressed,
            ring: ring,
            fieldStyle: fieldStyle,
            liquidTrigger: liquidTrigger,
            side: side,
            glyph: glyph,
            badgeFill: badgeFill,
            badgeInk: badgeInk,
          ),
        ),
      ),
    );
  }
}
