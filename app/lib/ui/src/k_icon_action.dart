part of 'k_action.dart';

/// 行内紧凑尺寸：菜单行用它告诉里面的图标按钮按行高取命中区，不把行撑高。
class _KCompactExtent extends InheritedWidget {
  const _KCompactExtent({required this.extent, required super.child});

  final double extent;

  static double? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_KCompactExtent>()?.extent;

  @override
  bool updateShouldNotify(_KCompactExtent old) => extent != old.extent;
}

enum KIconActionStyle {
  standard,
  round,
  generatorResult,
  frostedClose,
  liquidToolbar,
}

/// 图标按钮：命中区为输入方式的 target，提示文字同时作为读屏标签。
/// 在菜单行内时命中区等于菜单行高。
class KIconAction extends StatelessWidget {
  const KIconAction({
    super.key,
    required this.glyph,
    required this.label,
    this.style = KIconActionStyle.standard,
    this.onPressed,
    bool? selected,
    this.preventRepeat = false,
    this.focusNode,
    this.autofocus = false,
  }) : _selection = selected;

  final bool autofocus;

  final FocusNode? focusNode;
  final Glyph glyph;
  final String label;
  final VoidCallback? onPressed;

  /// 仅可选择的按钮向读屏提供选中和未选中状态。
  final bool? _selection;
  bool get selected => _selection == true;
  final KIconActionStyle style;

  /// 复制、打开网址这类一次性操作：250ms 内只执行一次。
  final bool preventRepeat;

  (Color ink, Color fill) _baseColors(KUi ui, {required bool starred}) {
    final c = ui.colors;
    final generator = glyph == Glyph.passwordGenerate;
    final toolbar = style == KIconActionStyle.liquidToolbar;
    final ink = onPressed == null
        ? ui.disabled
        : starred
        ? c.favorite
        : generator
        ? c.teal
        : selected
        ? c.onPrimaryContainer
        : c.onSurfaceVariant;
    final fill = starred
        ? c.favoriteContainer
        : selected
        ? c.primaryContainer
        : toolbar
        ? c.containerHigh
        : c.surface.withValues(alpha: 0);
    return (ink, fill);
  }

  ({LinearGradient? gradient, BorderSide side, List<BoxShadow>? shadow})
  _frostedChrome(
    KUi ui, {
    required bool frosted,
    required bool tinted,
    required bool highlight,
    required bool removing,
  }) {
    if (!frosted) {
      return (gradient: null, side: BorderSide.none, shadow: null);
    }
    final c = ui.colors;
    final gradient = !highlight && !removing
        ? _actionGradient(
            tinted
                ? Color.lerp(
                    c.surface,
                    c.primaryContainer,
                    KStateOpacity.toolbarTop,
                  )!
                : c.surface,
            tinted
                ? Color.lerp(
                    c.surface,
                    c.primaryContainer,
                    KStateOpacity.toolbarBottom,
                  )!
                : c.container,
          )
        : null;
    final side = BorderSide(
      color: Color.lerp(
        ui.workspaceRim,
        tinted ? c.primary : c.onSurface,
        tinted ? KStateOpacity.toolbarTintedRim : KStateOpacity.neutralRim,
      )!,
    );
    final shadow = [
      KShadow.iconButton.resolve(
        (tinted ? c.shadowTint : c.shadowNeutral).withValues(
          alpha: KStateOpacity.iconButtonShadow,
        ),
      ),
    ];
    return (gradient: gradient, side: side, shadow: shadow);
  }

  ({Color background, Color foreground, bool highlight, bool removing})
  _faceAppearance(
    KUi ui,
    Color ink,
    Color fill, {
    required bool hovered,
    required bool pressed,
    required bool ring,
  }) {
    final c = ui.colors;
    final result = style == KIconActionStyle.generatorResult;
    final close = style == KIconActionStyle.frostedClose;
    final round = style == KIconActionStyle.round || result;
    final removing =
        (glyph == Glyph.removeCircle || glyph == Glyph.removeItem) &&
        onPressed != null &&
        (hovered || pressed);
    final active = hovered || pressed || ring;
    final highlight =
        !removing &&
        active &&
        (result || (round && ui.liquid) || glyph == Glyph.generateAction);
    final foreground = removing
        ? c.onRoseC
        : close && active
        ? c.onSurface
        : highlight
        ? c.primary
        : ink;
    final background = removing
        ? c.roseC
        : highlight
        ? c.primaryContainer.withValues(
            alpha: result || ui.liquid ? KStateOpacity.iconHighlight : 1,
          )
        : close
        ? c.containerHigh.withValues(
            alpha: active || !ui.liquid ? 1 : KStateOpacity.iconClose,
          )
        : fill;
    return (
      background: background,
      foreground: foreground,
      highlight: highlight,
      removing: removing,
    );
  }

  Widget _buildFace(
    BuildContext context,
    KUi ui,
    Color ink,
    Color fill, {
    required bool starred,
    required bool hovered,
    required bool pressed,
    required bool ring,
  }) {
    final result = style == KIconActionStyle.generatorResult;
    final close = style == KIconActionStyle.frostedClose;
    final toolbar = style == KIconActionStyle.liquidToolbar;
    final round = style == KIconActionStyle.round || result;
    final appearance = _faceAppearance(
      ui,
      ink,
      fill,
      hovered: hovered,
      pressed: pressed,
      ring: ring,
    );
    final frosted = toolbar && ui.liquid && onPressed != null;
    final tinted = selected || glyph == Glyph.sort;
    final target = _KCompactExtent.of(context) ?? ui.metrics.target;
    final faceSize = switch (style) {
      KIconActionStyle.generatorResult when !ui.touch =>
        KControlShared.circleFace,
      KIconActionStyle.frostedClose when !ui.touch => KIconSize.dialogClose,
      _ => target,
    };
    final iconSize = result
        ? KControlMetrics.pointer.buttonIcon
        : ui.metrics.icon;
    final chrome = _frostedChrome(
      ui,
      frosted: frosted,
      tinted: tinted,
      highlight: appearance.highlight,
      removing: appearance.removing,
    );
    final opticalBack =
        glyph == Glyph.back && KPageHeader.isOpticalLeading(ui.context);
    final compensate = (target - iconSize) / 2;
    final paintedGlyph = GlyphIcon(
      glyph,
      size: iconSize,
      color: appearance.foreground,
      filled: starred,
    );
    final face = _surface(
      ui: ui,
      fill: appearance.background,
      foreground: appearance.foreground,
      hovered:
          hovered && !appearance.highlight && !appearance.removing && !close,
      pressed: pressed,
      focusRing: ring,
      cornerRadius: round || close || toolbar ? KRadius.pill : KRadius.control,
      gradient: chrome.gradient,
      side: chrome.side,
      sheenColor: frosted ? ui.workspaceSheen : null,
      shadow: chrome.shadow,
      child: SizedBox.square(
        dimension: faceSize,
        child: Center(
          child: opticalBack
              ? Transform.translate(
                  offset: Offset(-compensate, 0),
                  child: paintedGlyph,
                )
              : paintedGlyph,
        ),
      ),
    );
    if (faceSize == target) return face;
    return SizedBox.square(
      dimension: target,
      child: Center(child: face),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final starred = selected && glyph == Glyph.star;
    final (ink, fill) = _baseColors(ui, starred: starred);
    return KTooltip(
      message: label,
      excludeFromSemantics: true,
      child: _KPressable(
        focusNode: focusNode,
        autofocus: autofocus,
        onPressed: onPressed,
        preventRepeat: preventRepeat,
        semanticLabel: label,
        selected: _selection,
        builder: (context, hovered, pressed, ring) => _buildFace(
          context,
          ui,
          ink,
          fill,
          starred: starred,
          hovered: hovered,
          pressed: pressed,
          ring: ring,
        ),
      ),
    );
  }
}
