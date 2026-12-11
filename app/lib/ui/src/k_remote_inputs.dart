import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import '../glyphs.dart';
import 'k_action.dart';
import 'k_context.dart';

/// Non-input read-only monospace bar with copy icon and optional helper text.
class KRemoteCopyBar extends StatelessWidget {
  const KRemoteCopyBar({
    super.key,
    required this.value,
    required this.onCopy,
    this.copyKey,
    this.copyLabel = '复制',
    this.helper,
  });

  final String value;
  final VoidCallback onCopy;
  final Key? copyKey;
  final String copyLabel;
  final String? helper;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsetsDirectional.fromSTEB(
            KSpace.md,
            KSpace.xs,
            KSpace.xs,
            KSpace.xs,
          ),
          decoration: BoxDecoration(
            color: ui.colors.containerHigh,
            borderRadius: BorderRadius.circular(KRadius.control),
          ),
          child: Row(
            spacing: KSpace.sm,
            children: [
              Expanded(
                child: Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: ui
                      .monospace(ui.type.caption)
                      .copyWith(color: ui.colors.onSurface),
                ),
              ),
              KIconAction(
                key: copyKey,
                glyph: Glyph.copy,
                label: copyLabel,
                onPressed: onCopy,
              ),
            ],
          ),
        ),
        if (helper case final text?) ...[
          const SizedBox(height: KSpace.xs),
          Text(
            text,
            style: ui.style(ui.type.caption, color: ui.colors.onSurfaceVariant),
          ),
        ],
      ],
    );
  }
}

/// Labelled field-style dropdown trigger for CreateVaultForm storage location.
class KCreateLocationField extends StatelessWidget {
  const KCreateLocationField({
    super.key,
    required this.label,
    required this.valueLabel,
    required this.leadingGlyph,
    this.leadingColor,
    this.open = false,
    this.enabled = true,
    this.onPressed,
    this.focusNode,
    this.triggerKey,
    this.labelKey,
  });

  final String label;
  final String valueLabel;
  final Glyph leadingGlyph;
  final Color? leadingColor;
  final bool open;
  final bool enabled;
  final VoidCallback? onPressed;
  final FocusNode? focusNode;
  final Key? triggerKey;
  final Key? labelKey;

  Widget _buildFieldContent(KUi ui) {
    final c = ui.colors;
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: ui.metrics.fieldPadH),
      child: Row(
        spacing: KSpace.sm,
        children: [
          GlyphIcon(
            leadingGlyph,
            size: ui.metrics.buttonIcon,
            color: enabled ? (leadingColor ?? c.onSurfaceVariant) : ui.disabled,
          ),
          Expanded(
            child: Text(
              valueLabel,
              key: labelKey,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: ui.style(
                ui.type.body,
                color: enabled ? c.onSurface : ui.disabled,
              ),
            ),
          ),
          RotatedBox(
            quarterTurns: open ? 2 : 0,
            child: GlyphIcon(
              Glyph.chevron,
              size: ui.metrics.buttonIcon,
              color: enabled ? c.onSurfaceVariant : ui.disabled,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final hc = MediaQuery.highContrastOf(context);
    final radius = ui.liquid ? KRadius.liquidField : KRadius.control;
    final restingFill = ui.liquid
        ? Color.lerp(c.container, c.surface, ui.liquidTone.input)!
        : c.container;
    final borderColor = open
        ? c.primary
        : (hc && enabled ? c.outlineStrong : c.outline);
    final borderWidth = open || (hc && enabled)
        ? KStroke.focus
        : KStroke.border;
    final content = _buildFieldContent(ui);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: ui.style(ui.type.fieldLabel, color: c.onSurfaceVariant),
        ),
        const SizedBox(height: KSpace.labelField),
        DecoratedBox(
          decoration: BoxDecoration(
            color: open
                ? c.surface
                : enabled
                ? restingFill
                : c.containerHigh,
            borderRadius: BorderRadius.circular(radius),
            border: Border.all(color: borderColor, width: borderWidth),
          ),
          child: enabled && onPressed != null
              ? KListAction(
                  key: triggerKey,
                  focusNode: focusNode,
                  label: '$label：$valueLabel',
                  minHeight: ui.fieldExtent,
                  cornerRadius: radius,
                  onPressed: onPressed!,
                  child: content,
                )
              : Semantics(
                  key: triggerKey,
                  enabled: false,
                  label: '$label：$valueLabel',
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minHeight: ui.fieldExtent),
                    child: Center(child: content),
                  ),
                ),
        ),
      ],
    );
  }
}
