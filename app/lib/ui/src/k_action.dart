import 'dart:async';
import 'dart:math' show max;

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
    this.focusNode,
  });

  final VoidCallback? onPressed;
  final FocusNode? focusNode;
  final bool autofocus, preventRepeat;
  final String? semanticLabel;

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
  List<BoxShadow>? shadow,
  required Widget child,
}) {
  final radius = BorderRadius.circular(cornerRadius);
  Widget box = DecoratedBox(
    key: const Key('k-action-surface'),
    decoration: BoxDecoration(
      color: ui.overlay(fill, foreground, hovered: hovered, pressed: pressed),
      borderRadius: radius,
      border: side == BorderSide.none ? null : Border.fromBorderSide(side),
      boxShadow: shadow,
    ),
    child: sheen
        ? DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              borderRadius: radius,
              border: Border(top: BorderSide(color: ui.liquidSheen)),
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

/// 文字按钮。`form` 与输入框等高，`confirmation` 使用确认框的排版和热区。
class KButton extends StatelessWidget {
  const KButton(
    this.label, {
    super.key,
    this.onPressed,
    this.kind = KButtonKind.secondary,
    this.icon,
    this.glyph,
    this.trailingGlyph,
    this.busy = false,
    this.form = false,
    this.confirmation = false,
    this.reserveLabel,
    this.autofocus = false,
    this.focusNode,
  }) : assert(icon == null || glyph == null);

  final String label;

  /// 给其他状态的较长文案留出空间。
  final String? reserveLabel;
  final VoidCallback? onPressed;
  final KButtonKind kind;
  final IconData? icon;
  final Glyph? glyph, trailingGlyph;
  final FocusNode? focusNode;
  final bool busy, form, confirmation, autofocus;

  static const _tonalOpacity = .78;
  static const _shadowOffset = Offset(0, 8);
  static const _shadowBlur = 19.0;
  static const _shadowSpread = -10.0;
  static const _pressedScale = .985;
  static const _pressDuration = Duration(milliseconds: 140);

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final m = ui.metrics;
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
    final tinted =
        kind == KButtonKind.tealTonal || kind == KButtonKind.orangeTonal;
    final role = confirmation ? ui.type.confirmAction : ui.type.control;
    final textStyle = ui
        .style(role, color: ink)
        .copyWith(
          fontWeight: tinted || (!confirmation && kind == KButtonKind.primary)
              ? FontWeight.w500
              : null,
        );
    final line = ui.line(role);
    final extent = confirmation
        ? max(
            ui.touch ? KConfirm.touchActionHeight : m.target,
            line + 2 * m.buttonPadV,
          )
        : ui.actionExtent;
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
        if (icon != null || glyph != null) ...[
          SizedBox(
            width: m.buttonIcon,
            height: line,
            child: Center(
              child: glyph == null
                  ? Icon(icon, size: m.buttonIcon, color: ink)
                  : GlyphIcon(glyph!, size: m.buttonIcon, color: ink),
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
    final buttonBody = ConstrainedBox(
      constraints: BoxConstraints(
        minWidth: confirmation
            ? KConfirm.actionMinWidth
            : KControlShared.buttonMinWidth,
        minHeight: form ? ui.fieldExtent : extent,
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: m.buttonPadH),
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
              if (busy)
                ExcludeSemantics(
                  child: SizedBox.square(
                    dimension: m.buttonIcon,
                    child: CircularProgressIndicator(
                      strokeWidth: KStroke.progress,
                      // 减少动态效果时静止为 3/4 圆环。
                      value: MediaQuery.disableAnimationsOf(context)
                          ? .75
                          : null,
                      color: ink,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    final liquidPrimary = ui.liquid && enabled && kind == KButtonKind.primary;
    final liquidTonal = ui.liquid && enabled && kind == KButtonKind.tonal;
    final capsule =
        ui.liquid &&
        (confirmation ||
            switch (kind) {
              KButtonKind.quiet ||
              KButtonKind.danger ||
              KButtonKind.inverse => false,
              _ => true,
            });
    return _KPressable(
      onPressed: enabled ? onPressed : null,
      autofocus: autofocus,
      focusNode: focusNode,
      semanticLabel: busy ? '$label，正在处理' : null,
      builder: (context, hovered, pressed, ring) {
        final tonalAtRest = liquidTonal && !hovered && !pressed;
        final surface = _surface(
          ui: ui,
          fill: tonalAtRest ? fill.withValues(alpha: _tonalOpacity) : fill,
          foreground: ink,
          hovered: hovered,
          pressed: pressed,
          focusRing: ring,
          side: side,
          cornerRadius: capsule
              ? KRadius.pill
              : tinted
              ? KRadius.tag
              : KRadius.control,
          sheen: liquidPrimary || tonalAtRest,
          shadow: liquidPrimary
              ? [
                  BoxShadow(
                    color: c.primary.withValues(
                      alpha: ui.liquidTone.buttonShadowAlpha,
                    ),
                    offset: _shadowOffset,
                    blurRadius: _shadowBlur,
                    spreadRadius: _shadowSpread,
                  ),
                ]
              : null,
          child: buttonBody,
        );
        if (!liquidPrimary || MediaQuery.disableAnimationsOf(context)) {
          return surface;
        }
        return AnimatedScale(
          scale: pressed ? _pressedScale : 1,
          duration: _pressDuration,
          curve: const Cubic(.2, 1.5, .4, 1),
          child: surface,
        );
      },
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

/// 图标按钮：命中区为输入方式的 target，提示文字同时作为读屏标签。
/// 在菜单行内时命中区等于菜单行高。
class KIconAction extends StatelessWidget {
  const KIconAction({
    super.key,
    this.icon,
    this.glyph,
    required this.label,
    this.onPressed,
    this.selected = false,
    this.preventRepeat = false,
    this.focusNode,
    this.autofocus = false,
  }) : assert((icon == null) != (glyph == null));

  /// 浮层打开时把焦点放在这个按钮上（如关闭按钮）。
  final bool autofocus;

  /// 外部焦点：关闭浮层后把焦点还给这个按钮。
  final FocusNode? focusNode;
  final IconData? icon;
  final Glyph? glyph;
  final String label;
  final VoidCallback? onPressed;
  final bool selected;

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
    final fill = starred
        ? c.favoriteContainer
        : selected
        ? c.primaryContainer
        : menu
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
        builder: (context, hovered, pressed, ring) {
          final removing =
              (glyph == Glyph.removeCircle || glyph == Glyph.removeItem) &&
              onPressed != null &&
              (hovered || pressed);
          final foreground = removing ? c.onRoseC : ink;
          return _surface(
            ui: ui,
            fill: removing ? c.roseC : fill,
            foreground: foreground,
            hovered: hovered,
            pressed: pressed,
            focusRing: ring,
            child: SizedBox.square(
              dimension: _KCompactExtent.of(context) ?? ui.metrics.target,
              child: Center(
                child: glyph == null
                    ? Icon(icon, size: ui.metrics.icon, color: foreground)
                    : GlyphIcon(
                        glyph!,
                        size: ui.metrics.icon,
                        color: foreground,
                        filled: starred,
                      ),
              ),
            ),
          );
        },
      ),
    );
  }
}
