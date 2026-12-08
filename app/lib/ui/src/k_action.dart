import 'dart:async';
import 'dart:math' show max;

import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import '../glyphs.dart';
import 'k_context.dart';
import 'k_focus.dart';
import 'k_surface.dart';
import 'k_tooltip.dart';

part 'k_file_button.dart';
part 'k_menu.dart';
part 'k_choice.dart';
part 'k_list_action.dart';
part 'k_selection.dart';

/// 按钮种类。用枚举而不是字符串，打错会编译失败。
enum KButtonKind {
  primary,
  tonal,
  tealTonal,
  orangeTonal,
  secondary,
  neutral,
  quiet,
  danger,
  destructive,
  inverse,
}

/// 可按压表面：悬停、按下、键盘焦点与激活都在这里统一处理。
/// 不用 Material 按钮，MD3 的密度、点击区放大、水波纹都进不来。
class _KPressable extends StatefulWidget {
  const _KPressable({
    required this.onPressed,
    required this.builder,
    this.autofocus = false,
    this.preventRepeat = false,
    this.semanticLabel,
    this.selected,
    this.focusNode,
  });

  final VoidCallback? onPressed;
  final FocusNode? focusNode;
  final bool autofocus, preventRepeat;
  final String? semanticLabel;
  final bool? selected;

  /// (hovered, pressed, keyboardFocused)
  final Widget Function(BuildContext, bool, bool, bool) builder;

  @override
  State<_KPressable> createState() => _KPressableState();
}

class _KPressableState extends State<_KPressable> {
  FocusNode? _own;
  FocusNode get _focus => widget.focusNode ?? (_own ??= FocusNode());
  bool _hovered = false, _pressed = false, _focused = false;
  Timer? _repeatWindow;

  bool get _enabled => widget.onPressed != null;

  void _activate() {
    final action = widget.onPressed;
    if (action == null) return;
    if (widget.preventRepeat) {
      if (_repeatWindow != null) return;
      _repeatWindow = Timer(KDurations.repeatGuard, () => _repeatWindow = null);
    }
    action();
  }

  void _setPressed(bool v) {
    if (_pressed != v) setState(() => _pressed = v);
  }

  @override
  void didUpdateWidget(_KPressable old) {
    super.didUpdateWidget(old);
    if (!_enabled) {
      _hovered = false;
      _pressed = false;
    }
  }

  @override
  void dispose() {
    _repeatWindow?.cancel();
    _own?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final keyboard = KFocusVisibility.keyboardOf(context);
    return Semantics(
      button: true,
      enabled: _enabled,
      label: widget.semanticLabel,
      selected: widget.selected,
      child: FocusableActionDetector(
        focusNode: _focus,
        enabled: _enabled,
        autofocus: widget.autofocus,
        mouseCursor: _enabled
            ? SystemMouseCursors.click
            : SystemMouseCursors.basic,
        onFocusChange: (v) => setState(() => _focused = v),
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              _activate();
              return null;
            },
          ),
        },
        // 悬停与焦点高亮模式无关：直接看鼠标是否在控件上。
        child: MouseRegion(
          onEnter: (_) => setState(() => _hovered = _enabled),
          onExit: (_) => setState(() => _hovered = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: _enabled
                ? (_) {
                    _focus.requestFocus();
                    _setPressed(true);
                  }
                : null,
            onTapUp: _enabled ? (_) => _setPressed(false) : null,
            onTapCancel: _enabled ? () => _setPressed(false) : null,
            onTap: _enabled ? _activate : null,
            child: widget.builder(
              context,
              _hovered && _enabled,
              _pressed && _enabled,
              _focused && keyboard && _enabled,
            ),
          ),
        ),
      ),
    );
  }
}

LinearGradient _actionGradient(
  Color top,
  Color bottom, {
  bool slanted = false,
}) => KSurfaceGradient(
  slanted ? KLiquid.actionAngle : KLiquid.verticalAngle,
  colors: [top, bottom],
);

/// 表面与焦点描边。焦点用独立描边，不和选中色共用。
Widget _surface({
  required KUi ui,
  required Color fill,
  required Color foreground,
  required bool hovered,
  required bool pressed,
  required bool focusRing,
  BorderSide side = BorderSide.none,
  double cornerRadius = KRadius.control,
  bool sheen = false,
  Color? sheenColor,
  LinearGradient? gradient,
  List<BoxShadow>? shadow,
  required Widget child,
}) {
  final radius = BorderRadius.circular(cornerRadius);
  Color stateColor(Color color) =>
      ui.overlay(color, foreground, hovered: hovered, pressed: pressed);
  Widget box = DecoratedBox(
    key: const Key('k-action-surface'),
    decoration: BoxDecoration(
      color: stateColor(fill),
      gradient: gradient == null || (!hovered && !pressed)
          ? gradient
          : gradient is KSurfaceGradient
          ? KSurfaceGradient(
              gradient.degrees,
              colors: gradient.colors.map(stateColor).toList(),
              stops: gradient.stops,
            )
          : LinearGradient(
              begin: gradient.begin,
              end: gradient.end,
              colors: gradient.colors.map(stateColor).toList(),
              stops: gradient.stops,
              tileMode: gradient.tileMode,
              transform: gradient.transform,
            ),
      borderRadius: radius,
      border: side == BorderSide.none ? null : Border.fromBorderSide(side),
      boxShadow: shadow,
    ),
    child: sheen || sheenColor != null
        ? DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              borderRadius: radius,
              border: Border(
                top: BorderSide(color: sheenColor ?? ui.liquidSheen),
              ),
            ),
            child: child,
          )
        : child,
  );
  if (focusRing) {
    box = DecoratedBox(
      key: const Key('k-focus-ring'),
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        borderRadius: radius,
        border: Border.all(
          color: fill == ui.colors.primary
              ? ui.colors.onPrimary
              : ui.colors.primary,
          width: KStroke.focus,
        ),
      ),
      child: box,
    );
  }
  return box;
}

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

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final enabled = onPressed != null && !busy;
    final disabled = onPressed == null && !busy;
    final (Color fill, Color ink, BorderSide side) = switch (kind) {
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
      KButtonKind.danger when layout == KButtonLayout.confirmation => (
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
        final face = glass ? _liquidFace(ui, fill, ink, inverted) : null;
        Widget surface = _surface(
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
      },
    );
  }

  bool get _tinted =>
      kind == KButtonKind.tealTonal || kind == KButtonKind.orangeTonal;
  bool get _tonal => kind == KButtonKind.tonal || _tinted;

  BoxDecoration? _liquidFace(KUi ui, Color fill, Color ink, bool inverted) {
    final c = ui.colors;
    if (kind == KButtonKind.primary || kind == KButtonKind.destructive) {
      return BoxDecoration(
        gradient: _actionGradient(
          Color.lerp(fill, ink, KStateOpacity.buttonTop)!,
          fill,
        ),
        boxShadow: [
          KShadow.button.resolve(
            fill.withValues(alpha: ui.liquidTone.buttonShadowAlpha),
          ),
        ],
      );
    }
    if (_tonal) {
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
                    : Color.lerp(fill, c.surface, KStateOpacity.buttonTop)!,
                Color.lerp(
                  fill,
                  accent,
                  invertOnHover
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
            accent.withValues(alpha: ui.liquidTone.tonalShadowAlpha),
          ),
        ],
      );
    }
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
    if (kind == KButtonKind.danger && layout == KButtonLayout.confirmation) {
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

  Widget _body(BuildContext context, KUi ui, Color ink) {
    final m = ui.metrics;
    final confirmation = layout == KButtonLayout.confirmation;
    final role = confirmation
        ? ui.type.confirmAction
        : textRole ?? ui.type.control;
    final textStyle = ui
        .style(role, color: ink)
        .copyWith(fontWeight: confirmation ? role.weight : KTypeTokens.medium);
    final line = ui.line(role);
    final extent = switch (layout) {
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
    final padding = switch (layout) {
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
    final content = Row(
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
    return ConstrainedBox(
      constraints: BoxConstraints(
        minWidth: confirmation
            ? KConfirm.actionMinWidth
            : KControlShared.buttonMinWidth,
        minHeight: extent,
      ),
      child: Padding(
        padding: padding,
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

  /// 浮层打开时把焦点放在这个按钮上（如关闭按钮）。
  final bool autofocus;

  /// 外部焦点：关闭浮层后把焦点还给这个按钮。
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

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final starred = selected && glyph == Glyph.star;
    final generator = glyph == Glyph.passwordGenerate;
    final menu = glyph == Glyph.more || glyph == Glyph.sort;
    final ink = onPressed == null
        ? ui.disabled
        : starred
        ? c.favorite
        : generator
        ? c.teal
        : selected
        ? c.onPrimaryContainer
        : c.onSurfaceVariant;
    final toolbar = style == KIconActionStyle.liquidToolbar;
    final close = style == KIconActionStyle.frostedClose;
    final result = style == KIconActionStyle.generatorResult;
    final round = style == KIconActionStyle.round || result;
    final fill = starred
        ? c.favoriteContainer
        : selected
        ? c.primaryContainer
        : menu || toolbar
        ? c.containerHigh
        : c.surface.withValues(alpha: 0);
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
        builder: (context, hovered, pressed, ring) {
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
          final frosted = toolbar && ui.liquid && onPressed != null;
          final tinted = selected || glyph == Glyph.sort;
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
          final target = _KCompactExtent.of(context) ?? ui.metrics.target;
          final faceSize = switch (style) {
            KIconActionStyle.generatorResult when !ui.touch =>
              KControlShared.circleFace,
            KIconActionStyle.frostedClose when !ui.touch =>
              KIconSize.dialogClose,
            _ => target,
          };
          final iconSize = result
              ? KControlMetrics.pointer.buttonIcon
              : ui.metrics.icon;
          final face = _surface(
            ui: ui,
            fill: background,
            foreground: foreground,
            hovered: hovered && !highlight && !removing && !close,
            pressed: pressed,
            focusRing: ring,
            cornerRadius: round || close || toolbar
                ? KRadius.pill
                : KRadius.control,
            gradient: frosted && !highlight && !removing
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
                : null,
            side: frosted
                ? BorderSide(
                    color: Color.lerp(
                      ui.workspaceRim,
                      tinted ? c.primary : c.onSurface,
                      tinted
                          ? KStateOpacity.toolbarTintedRim
                          : KStateOpacity.neutralRim,
                    )!,
                  )
                : BorderSide.none,
            sheenColor: frosted ? ui.workspaceSheen : null,
            shadow: frosted
                ? [
                    KShadow.iconButton.resolve(
                      (tinted ? c.primary : c.onSurface).withValues(
                        alpha: KStateOpacity.iconButtonShadow,
                      ),
                    ),
                  ]
                : null,
            child: SizedBox.square(
              dimension: faceSize,
              child: Center(
                child: GlyphIcon(
                  glyph,
                  size: iconSize,
                  color: foreground,
                  filled: starred,
                ),
              ),
            ),
          );
          if (faceSize == target) return face;
          return SizedBox.square(
            dimension: target,
            child: Center(child: face),
          );
        },
      ),
    );
  }
}
