part of 'k_action.dart';

enum KButtonLayout { standard, form, compact, editorFooter, confirmation, fab }

/// 文字按钮。`form` 与输入框等高，`confirmation` 使用确认框的排版和热区。
class KButton extends StatelessWidget {
  const KButton(
    this.label, {
    super.key,
    this.onPressed,
    this.kind = KButtonKind.secondary,
    this.glyph,
    this.trailingGlyph,
    this.busy = false,
    this.layout = KButtonLayout.standard,
    this.textRole,
    this.invertOnHover = false,
    this.capsule = false,
    this.reserveLabel,
    this.autofocus = false,
    this.focusNode,
  });

  final String label;

  /// 给其他状态的较长文案留出空间。
  final String? reserveLabel;
  final VoidCallback? onPressed;
  final KButtonKind kind;
  final KTypeRole? textRole;
  final Glyph? glyph, trailingGlyph;
  final FocusNode? focusNode;
  final KButtonLayout layout;
  final bool busy, autofocus, invertOnHover, capsule;

  bool get _tinted =>
      kind == KButtonKind.tealTonal || kind == KButtonKind.orangeTonal;
  bool get _tonal => kind == KButtonKind.tonal || _tinted;
  bool get _softDanger =>
      kind == KButtonKind.danger &&
      (layout == KButtonLayout.confirmation || capsule);

  (Color fill, Color ink, BorderSide side) _buttonColors(
    KUi ui, {
    required bool disabled,
  }) {
    final c = ui.colors;
    return switch (kind) {
      KButtonKind.primary => (
        disabled ? c.containerHigh : c.primary,
        disabled ? ui.disabled : c.onPrimary,
        BorderSide.none,
      ),
      KButtonKind.tonal => (
        disabled ? c.containerHigh : c.primaryContainer,
        disabled ? ui.disabled : c.onPrimaryContainer,
        BorderSide.none,
      ),
      KButtonKind.tealTonal => (
        disabled ? c.containerHigh : c.tealC,
        disabled ? ui.disabled : c.onTealC,
        BorderSide.none,
      ),
      KButtonKind.orangeTonal => (
        disabled ? c.containerHigh : c.orangeC,
        disabled ? ui.disabled : c.onOrangeC,
        BorderSide.none,
      ),
      KButtonKind.secondary => (
        disabled ? c.containerHigh : c.surface,
        disabled ? ui.disabled : c.onSurface,
        BorderSide(color: c.outline),
      ),
      KButtonKind.neutral => (
        c.containerHigh,
        disabled ? ui.disabled : c.onSurface,
        BorderSide.none,
      ),
      KButtonKind.quiet => (
        c.surface.withValues(alpha: 0),
        disabled ? ui.disabled : c.primary,
        BorderSide.none,
      ),
      KButtonKind.danger when _softDanger => (
        disabled ? c.containerHigh : c.errorContainer,
        disabled ? ui.disabled : c.onErrorContainer,
        BorderSide(
          color: ui.liquid
              ? c.error.withValues(alpha: KStateOpacity.dangerRim)
              : c.outline,
        ),
      ),
      KButtonKind.danger => (
        c.surface.withValues(alpha: 0),
        disabled ? ui.disabled : c.error,
        BorderSide.none,
      ),
      KButtonKind.destructive => (
        disabled ? c.containerHigh : c.error,
        disabled ? ui.disabled : c.onError,
        BorderSide.none,
      ),
      KButtonKind.inverse => (
        c.inverse,
        disabled ? ui.disabled : c.onInverse,
        BorderSide(color: c.onInverse),
      ),
    };
  }

  Widget _wrapSurface(
    BuildContext context,
    KUi ui,
    Widget surface, {
    required bool glass,
    required bool pressed,
  }) {
    if (layout == KButtonLayout.compact ||
        layout == KButtonLayout.editorFooter) {
      surface = ConstrainedBox(
        constraints: BoxConstraints(minHeight: ui.metrics.target),
        child: Center(widthFactor: 1, heightFactor: 1, child: surface),
      );
    }
    if (!glass ||
        !(kind == KButtonKind.primary ||
            kind == KButtonKind.destructive ||
            _tonal) ||
        MediaQuery.disableAnimationsOf(context)) {
      return surface;
    }
    return AnimatedScale(
      scale: pressed ? KControlShared.pressScale : 1,
      duration: KDurations.press,
      curve: KCurves.press,
      child: surface,
    );
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final enabled = onPressed != null && !busy;
    final (fill, ink, side) = _buttonColors(
      ui,
      disabled: onPressed == null && !busy,
    );
    final pill =
        capsule ||
        layout == KButtonLayout.confirmation ||
        (ui.liquid &&
            kind != KButtonKind.quiet &&
            kind != KButtonKind.danger &&
            kind != KButtonKind.inverse);
    return _KPressable(
      onPressed: enabled ? onPressed : null,
      autofocus: autofocus,
      focusNode: focusNode,
      semanticLabel: busy ? '$label，正在处理' : null,
      builder: (context, hovered, pressed, ring) {
        final glass = ui.liquid && enabled;
        final inverted =
            glass && kind == KButtonKind.tonal && invertOnHover && hovered;
        final face = glass ? _liquidFace(ui, fill, inverted) : null;
        final surface = _surface(
          ui: ui,
          fill: inverted ? c.primary : fill,
          // 渐变已混入文字色。按压时使用容器前景色，保留文字对比度。
          foreground: switch (kind) {
            KButtonKind.primary when glass => c.onPrimaryContainer,
            KButtonKind.destructive when glass => c.onErrorContainer,
            _ => inverted ? c.onPrimary : ink,
          },
          hovered: hovered && !inverted,
          pressed: pressed,
          focusRing: ring,
          side: face?.border?.top ?? side,
          cornerRadius: pill
              ? KRadius.pill
              : _tinted
              ? KRadius.tag
              : KRadius.control,
          gradient: face?.gradient as LinearGradient?,
          sheenColor: face == null ? null : ui.workspaceSheen,
          shadow: face?.boxShadow,
          child: _body(context, ui, inverted ? c.onPrimary : ink),
        );
        return _wrapSurface(
          context,
          ui,
          surface,
          glass: glass,
          pressed: pressed,
        );
      },
    );
  }

  BoxDecoration _tonalLiquidFace(KUi ui, Color fill, bool inverted) {
    final c = ui.colors;
    final accent = switch (kind) {
      KButtonKind.tealTonal => c.teal,
      KButtonKind.orangeTonal => c.orange,
      _ => c.primary,
    };
    return BoxDecoration(
      gradient: inverted
          ? null
          : _actionGradient(
              invertOnHover
                  ? Color.lerp(fill, accent, KStateOpacity.tonalAccentTop)!
                  : Color.lerp(fill, c.highlight, ui.liquidTone.tonalTopAlpha)!,
              Color.lerp(
                fill,
                ui.dark ? c.surface : accent,
                invertOnHover && !ui.dark
                    ? KStateOpacity.tonalAccentBottom
                    : ui.liquidTone.tonalBottomAlpha,
              )!,
              slanted: true,
            ),
      border: Border.all(
        color: inverted
            ? c.primary
            : Color.lerp(ui.workspaceRim, accent, KStateOpacity.tonalRim)!,
      ),
      boxShadow: [
        KShadow.tonalButton.resolve(
          ui
              .buttonShadow(accent)
              .withValues(alpha: ui.liquidTone.tonalShadowAlpha),
        ),
      ],
    );
  }

  BoxDecoration? _liquidFace(KUi ui, Color fill, bool inverted) {
    final c = ui.colors;
    if (kind == KButtonKind.primary || kind == KButtonKind.destructive) {
      return BoxDecoration(
        gradient: _actionGradient(
          Color.lerp(fill, c.highlight, KStateOpacity.buttonTop)!,
          fill,
        ),
        boxShadow: [
          KShadow.button.resolve(
            ui
                .buttonShadow(fill)
                .withValues(alpha: ui.liquidTone.buttonShadowAlpha),
          ),
        ],
      );
    }
    if (_tonal) return _tonalLiquidFace(ui, fill, inverted);
    if (kind == KButtonKind.secondary || kind == KButtonKind.neutral) {
      return BoxDecoration(
        gradient: _actionGradient(
          c.surface.withValues(alpha: KStateOpacity.neutralTop),
          Color.lerp(c.surface, c.container, KStateOpacity.neutralBottom)!,
        ),
        border: Border.all(
          color: Color.lerp(
            ui.workspaceRim,
            c.onSurface,
            KStateOpacity.neutralRim,
          )!,
        ),
      );
    }
    if (_softDanger) {
      return BoxDecoration(
        gradient: _actionGradient(
          Color.lerp(fill, c.surface, KStateOpacity.subtleTop)!,
          fill,
          slanted: true,
        ),
      );
    }
    return null;
  }

  double _bodyExtent(KUi ui, double line) {
    final m = ui.metrics;
    return switch (layout) {
      KButtonLayout.standard => ui.actionExtent,
      KButtonLayout.form => ui.fieldExtent,
      KButtonLayout.compact => KControlShared.tonalFace,
      KButtonLayout.editorFooter => m.editorFooterHeight,
      KButtonLayout.confirmation => max(
        ui.touch ? KConfirm.touchActionHeight : m.target,
        line + 2 * m.buttonPadV,
      ),
      KButtonLayout.fab => max(
        KControlShared.fabHeight,
        line + 2 * m.buttonPadV,
      ),
    };
  }

  EdgeInsets _bodyPadding(KUi ui) {
    final m = ui.metrics;
    return switch (layout) {
      KButtonLayout.editorFooter => const EdgeInsets.symmetric(
        horizontal: KSpace.editorFooterButtonInset,
      ),
      KButtonLayout.fab => const EdgeInsets.symmetric(
        horizontal: KSpace.lg,
        vertical: KSpace.sm,
      ),
      KButtonLayout.compact => EdgeInsets.symmetric(
        horizontal: m.buttonPadH,
        vertical: KSpace.xs,
      ),
      KButtonLayout.confirmation => EdgeInsets.symmetric(
        horizontal: KSpace.lg,
        vertical: m.buttonPadV,
      ),
      KButtonLayout.standard || KButtonLayout.form => EdgeInsets.symmetric(
        horizontal: m.buttonPadH,
        vertical: m.buttonPadV,
      ),
    };
  }

  Widget _buildLabelContent(
    KUi ui,
    Color ink,
    TextStyle textStyle,
    double line,
  ) {
    final m = ui.metrics;
    final labelText = Text(
      label,
      style: textStyle,
      textAlign: TextAlign.center,
    );
    final actionLabel = switch (reserveLabel) {
      final reserved? when reserved != label => Stack(
        alignment: Alignment.center,
        children: [
          ExcludeSemantics(
            child: Opacity(
              opacity: 0,
              child: Text(
                reserved,
                style: textStyle,
                textAlign: TextAlign.center,
              ),
            ),
          ),
          labelText,
        ],
      ),
      _ => labelText,
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (glyph case final glyph?) ...[
          SizedBox(
            width: m.buttonIcon,
            height: line,
            child: Center(
              child: GlyphIcon(glyph, size: m.buttonIcon, color: ink),
            ),
          ),
          const SizedBox(width: KSpace.iconLabel),
        ],
        Flexible(child: actionLabel),
        if (trailingGlyph case final glyph?) ...[
          const SizedBox(width: KSpace.iconLabel),
          GlyphIcon(glyph, size: m.buttonIcon, color: ink),
        ],
      ],
    );
  }

  Widget _body(BuildContext context, KUi ui, Color ink) {
    final confirmation = layout == KButtonLayout.confirmation;
    final role = confirmation
        ? ui.type.confirmAction
        : textRole ?? ui.type.control;
    final textStyle = ui
        .style(role, color: ink)
        .copyWith(fontWeight: confirmation ? role.weight : KTypeTokens.medium);
    final line = ui.line(role);
    final content = _buildLabelContent(ui, ink, textStyle, line);
    return ConstrainedBox(
      constraints: BoxConstraints(
        minWidth: confirmation
            ? KConfirm.actionMinWidth
            : KControlShared.buttonMinWidth,
        minHeight: _bodyExtent(ui, line),
      ),
      child: Padding(
        padding: _bodyPadding(ui),
        child: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: Stack(
            alignment: Alignment.center,
            children: [
              // 忙碌时保留原文字的尺寸，按钮不变形。
              Visibility(
                visible: !busy,
                maintainSize: true,
                maintainAnimation: true,
                maintainState: true,
                child: content,
              ),
              if (busy) KSpinner(color: ink),
            ],
          ),
        ),
      ),
    );
  }
}

/// 共享环形进度指示器：尺寸与线宽来自设计 token，尊重减少动态效果设置。
class KSpinner extends StatelessWidget {
  const KSpinner({super.key, this.color, this.size});

  final Color? color;
  final double? size;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: size ?? ui.metrics.buttonIcon,
        child: CircularProgressIndicator(
          strokeWidth: KStroke.progress,
          // 减少动态效果时静止为 3/4 圆环。
          value: MediaQuery.disableAnimationsOf(context)
              ? KControlShared.reducedMotionSpinner
              : null,
          color: color ?? ui.colors.primary,
        ),
      ),
    );
  }
}
