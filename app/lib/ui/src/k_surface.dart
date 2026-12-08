import 'dart:math' as math;
import 'dart:ui' as drawing;

import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import '../glyphs.dart';
import 'k_action.dart';
import 'k_chrome.dart';
import 'k_context.dart';

enum _CanvasKind { access, settings, workspace }

/// CSS 以物理像素确定渐变角度。矩形宽高变化时，方向保持不变。
class KSurfaceGradient extends LinearGradient {
  const KSurfaceGradient(this.degrees, {required super.colors, super.stops});
  final double degrees;

  @override
  drawing.Shader createShader(Rect rect, {TextDirection? textDirection}) {
    final radians = degrees * math.pi / 180;
    final direction = Offset(math.sin(radians), -math.cos(radians));
    final extent =
        direction.dx.abs() * rect.width + direction.dy.abs() * rect.height;
    final half = direction * (extent / 2);
    return drawing.Gradient.linear(
      rect.center - half,
      rect.center + half,
      colors,
      stops,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is KSurfaceGradient && other.degrees == degrees && super == other;

  @override
  int get hashCode => Object.hash(super.hashCode, degrees);
}

/// 统一设计稿中的窗口背景。切换材质时保留子树与输入焦点。
class KAmbientCanvas extends StatelessWidget {
  const KAmbientCanvas({super.key, required this.child})
    : _kind = _CanvasKind.access;
  const KAmbientCanvas.settings({super.key, required this.child})
    : _kind = _CanvasKind.settings;
  const KAmbientCanvas.workspace({super.key, required this.child})
    : _kind = _CanvasKind.workspace;
  final _CanvasKind _kind;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    return CustomPaint(
      painter: _AmbientPainter(ui.colors, ui.liquidTone, _kind, ui.liquid),
      child: Padding(
        padding: EdgeInsets.only(bottom: bottomInset),
        child: MediaQuery.removeViewInsets(
          context: context,
          removeBottom: bottomInset > 0,
          child: child,
        ),
      ),
    );
  }
}

class _AmbientPainter extends CustomPainter {
  const _AmbientPainter(this.colors, this.tone, this.kind, this.liquid);
  final _CanvasKind kind;
  final bool liquid;
  final KColors colors;
  final KLiquidTone tone;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final bounds = Offset.zero & size;
    final base = Paint();
    switch (kind) {
      case _CanvasKind.settings:
        base.color = Color.lerp(
          colors.container,
          colors.surface,
          KStateOpacity.settingsCanvasSurface,
        )!;
      case _CanvasKind.workspace when liquid:
        base.shader = KSurfaceGradient(
          KLiquid.workspaceCanvasAngle,
          colors: [colors.surface, colors.container],
        ).createShader(bounds);
      case _CanvasKind.workspace || _CanvasKind.access:
        base.color = liquid ? colors.containerHigh : colors.container;
    }
    canvas.drawRect(bounds, base);
    if (!liquid) return;
    canvas.save();
    canvas.clipRect(bounds);
    canvas.scale(size.width, size.height);

    // 按 H5 的窗口比例绘制椭圆。第一层主色最后绘制。
    void ellipse(Offset center, Size radii, Color color, double stop) {
      canvas.save();
      canvas.translate(center.dx, center.dy);
      canvas.scale(radii.width * stop, radii.height * stop);
      final paint = Paint()
        ..shader = drawing.Gradient.radial(Offset.zero, 1, [
          color,
          color.withValues(alpha: 0),
        ]);
      canvas.drawCircle(Offset.zero, 1, paint);
      canvas.restore();
    }

    // CSS 默认的 farthest-corner 椭圆穿过距离中心最远的角。
    void wash(double x, double y, double stop, Color color) {
      final radii = Size(
        math.max(x, 1 - x) * math.sqrt2,
        math.max(y, 1 - y) * math.sqrt2,
      );
      ellipse(Offset(x, y), radii, color, stop);
    }

    if (kind == _CanvasKind.workspace) {
      wash(1, .09, .57, colors.rose.withValues(alpha: tone.orbRose));
      wash(.27, 1.05, .53, colors.teal.withValues(alpha: tone.orbTeal));
      wash(.01, .06, .43, colors.primary.withValues(alpha: tone.orbPrimary));
    } else if (kind == _CanvasKind.settings) {
      wash(.18, 1, .58, colors.tealC);
      wash(.92, .18, .52, colors.roseC);
      wash(.06, 0, .62, colors.primaryContainer);
    } else {
      ellipse(
        const Offset(.92, .83),
        const Size(.55, .66),
        colors.orange.withValues(alpha: tone.secondary),
        .75,
      );
      ellipse(
        const Offset(.42, .89),
        const Size(.68, .69),
        colors.rose.withValues(alpha: tone.secondary),
        .77,
      );
      ellipse(
        const Offset(.77, .34),
        const Size(.63, .70),
        colors.teal.withValues(alpha: tone.secondary),
        .80,
      );
      ellipse(
        const Offset(.22, .18),
        const Size(.69, .83),
        colors.primary.withValues(alpha: tone.ambient),
        .76,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_AmbientPainter oldDelegate) =>
      colors != oldDelegate.colors ||
      tone != oldDelegate.tone ||
      kind != oldDelegate.kind ||
      liquid != oldDelegate.liquid;
}

enum KGlassKind { card, menu, toast, dialog }

/// 材质只裁剪和模糊自身区域。内容组件负责内边距。
class KGlassSurface extends StatelessWidget {
  const KGlassSurface({
    super.key,
    required this.kind,
    this.borderRadius,
    required this.child,
  });
  final BorderRadiusGeometry? borderRadius;
  final KGlassKind kind;
  final Widget child;

  /// 设置侧栏的裁剪区域不随材质切换，保留导航焦点与滚动位置。
  static Widget sidebar(KUi ui, {required Widget child}) => ClipRect(
    child: _blurredFill(
      blur: KLiquid.navSheetBlur,
      enabled: ui.liquid,
      fill: ui.liquid
          ? ui.colors.surface.withValues(alpha: KStateOpacity.sidebarFill)
          : ui.colors.container,
      child: child,
    ),
  );

  static Widget workspaceSidebar(
    KUi ui, {
    required Widget child,
    bool drawer = false,
  }) {
    final radius = drawer
        ? const BorderRadius.horizontal(right: Radius.circular(KRadius.dialog))
        : BorderRadius.zero;
    final sheen = ui.workspaceSheen;
    return ClipRRect(
      borderRadius: radius,
      child: _blurredFill(
        enabled: ui.liquid,
        blur: KLiquid.sidebarBlur,
        fill: ui.liquid
            ? ui.colors.surface.withValues(alpha: ui.liquidTone.workspaceNav)
            : ui.colors.container,
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: ui.liquid
                ? KSurfaceGradient(
                    KLiquid.sidebarSheenAngle,
                    colors: [sheen, sheen.withValues(alpha: 0)],
                    stops: const [0, KLiquid.sidebarSheenStop],
                  )
                : null,
          ),
          child: child,
        ),
      ),
    );
  }

  static Widget workspaceList(KUi ui, {required Widget child}) => ColoredBox(
    color: ui.liquid
        ? ui.colors.surface.withValues(alpha: ui.liquidTone.workspaceList)
        : ui.colors.surface,
    child: child,
  );

  static Widget workspaceStage(KUi ui, {required Widget child}) => ColoredBox(
    color: ui.liquid
        ? ui.colors.surface.withValues(alpha: ui.liquidTone.workspaceStage)
        : ui.colors.container,
    child: child,
  );

  static Widget fieldCard(
    KUi ui, {
    required Widget child,
    bool compact = false,
  }) {
    final radius = BorderRadius.circular(
      ui.liquid
          ? (compact ? KRadius.liquidCardCompact : KRadius.liquidCard)
          : KRadius.row,
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        color: ui.liquid
            ? ui.colors.surface.withValues(alpha: ui.liquidTone.workspaceCard)
            : ui.colors.surface,
        boxShadow: ui.liquid
            ? [
                KShadow.fieldCard.resolve(
                  ui.colors.primary.withValues(
                    alpha: KStateOpacity.fieldCardShadow,
                  ),
                ),
              ]
            : null,
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            borderRadius: radius,
            border: Border.all(
              color: ui.liquid ? ui.workspaceRim : ui.colors.outline,
            ),
          ),
          child: Stack(
            alignment: Alignment.topLeft,
            fit: StackFit.passthrough,
            children: [
              child,
              if (ui.liquid)
                Positioned(
                  top: KStroke.border,
                  left: 0,
                  right: 0,
                  height: KStroke.border,
                  child: IgnorePointer(
                    child: ColoredBox(color: ui.workspaceSheen),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  static Widget _blurredFill({
    required double blur,
    required Color fill,
    required Widget child,
    bool enabled = true,
  }) => BackdropFilter(
    enabled: enabled,
    filter: drawing.ImageFilter.blur(sigmaX: blur, sigmaY: blur),
    child: ColoredBox(color: fill, child: child),
  );

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final toast = kind == KGlassKind.toast;
    final solidContrast = toast && MediaQuery.highContrastOf(context);
    if (!ui.liquid || solidContrast) {
      final radius =
          borderRadius ??
          BorderRadius.circular(switch (kind) {
            KGlassKind.card => KRadius.standardCard,
            KGlassKind.menu => KRadius.popover,
            KGlassKind.toast => KRadius.notice,
            KGlassKind.dialog => KRadius.dialog,
          });
      return DecoratedBox(
        decoration: BoxDecoration(
          color: c.surface,
          boxShadow: kind == KGlassKind.dialog
              ? [
                  KShadow.dialog.resolve(
                    c.onSurface.withValues(alpha: KStateOpacity.dialogShadow),
                  ),
                ]
              : toast && !solidContrast
              ? [
                  KShadow.toast.resolve(
                    c.onSurface.withValues(alpha: KStateOpacity.toastShadow),
                  ),
                ]
              : null,
          borderRadius: radius,
          border: Border.all(
            color: solidContrast ? c.outlineStrong : c.outline,
            width: solidContrast ? KStroke.progress : KStroke.border,
          ),
        ),
        child: ClipRRect(
          borderRadius: radius,
          child: Stack(
            alignment: Alignment.topLeft,
            fit: StackFit.passthrough,
            children: [child],
          ),
        ),
      );
    }

    final tone = ui.liquidTone;
    final (corner, blur, opacity, shadow) = switch (kind) {
      KGlassKind.card => (
        KRadius.authCard,
        KLiquid.cardBlur,
        tone.main,
        KShadow.liquidCard.resolve(
          c.primary.withValues(alpha: tone.cardShadowAlpha),
        ),
      ),
      KGlassKind.menu => (
        KRadius.liquidMenu,
        KLiquid.menuBlur,
        tone.menu,
        KShadow.liquidMenu.resolve(
          c.onSurface.withValues(alpha: tone.menuShadowAlpha),
        ),
      ),
      KGlassKind.dialog => (
        KRadius.liquidDialog,
        KLiquid.dialogBlur,
        tone.dialog,
        KShadow.liquidDialog.resolve(
          c.onSurface.withValues(alpha: KStateOpacity.liquidDialogShadow),
        ),
      ),
      KGlassKind.toast => (
        KRadius.pill,
        KLiquid.toastBlur,
        tone.toast,
        KShadow.liquidToast.resolve(
          c.onSurface.withValues(alpha: tone.toastShadowAlpha),
        ),
      ),
    };
    final radius = borderRadius ?? BorderRadius.circular(corner);
    final workspaceFinish = toast || kind == KGlassKind.dialog;
    final sheen = workspaceFinish ? ui.workspaceSheen : ui.liquidSheen;
    final clear = sheen.withValues(alpha: 0);
    return DecoratedBox(
      decoration: BoxDecoration(borderRadius: radius, boxShadow: [shadow]),
      child: ClipRRect(
        borderRadius: radius,
        child: Stack(
          alignment: Alignment.topLeft,
          fit: StackFit.passthrough,
          children: [
            Positioned.fill(
              child: _blurredFill(
                blur: blur,
                fill: c.surface.withValues(alpha: opacity),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: workspaceFinish
                        ? KSurfaceGradient(
                            KLiquid.panelSheenAngle,
                            colors: [sheen, clear],
                            stops: const [0, KLiquid.panelSheenStop],
                          )
                        : LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: kind == KGlassKind.card
                                ? [sheen, clear, clear, sheen]
                                : [sheen, clear],
                            stops: kind == KGlassKind.card
                                ? const [
                                    0,
                                    KLiquid.cardSheenStart,
                                    KLiquid.cardSheenEnd,
                                    1,
                                  ]
                                : const [0, KLiquid.surfaceSheenStop],
                          ),
                    borderRadius: radius,
                    border: Border.all(
                      color: kind == KGlassKind.menu
                          ? c.outline
                          : workspaceFinish
                          ? ui.workspaceRim
                          : ui.liquidRim,
                      width: KLiquid.rimStroke,
                    ),
                  ),
                  child: const SizedBox.expand(),
                ),
              ),
            ),
            child,
          ],
        ),
      ),
    );
  }
}

/// 工作区与弹窗共用的遮罩。裁剪只覆盖遮罩所在的视口。
class KModalScrim extends StatelessWidget {
  const KModalScrim({
    super.key,
    this.onDismiss,
    this.dismissible = true,
    this.semanticsLabel,
  });

  final VoidCallback? onDismiss;
  final bool dismissible;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    return ClipRect(
      child: BackdropFilter(
        enabled: ui.liquid,
        filter: drawing.ImageFilter.blur(
          sigmaX: KLiquid.backdropBlur,
          sigmaY: KLiquid.backdropBlur,
        ),
        child: ModalBarrier(
          dismissible: dismissible,
          onDismiss: onDismiss,
          color: ui.colors.scrim,
          semanticsLabel: semanticsLabel,
        ),
      ),
    );
  }
}

/// 独立弹窗和底部抽屉共用标题、焦点范围、可滚动正文与底部操作。
class KDialogShell extends StatelessWidget {
  const KDialogShell({
    super.key,
    this.title,
    this.subtitle,
    this.semanticLabel,
    this.leading,
    this.trailing,
    this.onClose,
    this.closeKey,
    this.closeLabel = '关闭',
    this.focusClose = false,
    this.showClose = true,
    this.compact,
    this.maxWidth = KLayout.dialogMax,
    this.maxHeight = double.infinity,
    this.scrollable = true,
    this.expandBody = false,
    this.headerDivider = false,
    this.footer,
    this.footerDivider = false,
    this.bodyPadding,
    required this.child,
  });

  final String? title, semanticLabel;
  final Widget? subtitle, leading, trailing, footer;
  final VoidCallback? onClose;
  final Key? closeKey;
  final String closeLabel;
  final bool headerDivider, footerDivider;
  final bool? compact;
  final bool focusClose, showClose, scrollable, expandBody;
  final double maxWidth, maxHeight;
  final EdgeInsetsGeometry? bodyPadding;
  final Widget child;

  Widget _header(KUi ui, bool isCompact) {
    final row = Row(
      spacing: KSpace.sm,
      children: [
        ?leading,
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (title != null)
                Text(title!, style: ui.style(KTypeTokens.dialogTitle)),
              ?subtitle,
            ],
          ),
        ),
        ?trailing,
        if (showClose)
          KIconAction(
            key: closeKey,
            label: closeLabel,
            glyph: Glyph.close,
            style: isCompact
                ? KIconActionStyle.liquidToolbar
                : KIconActionStyle.frostedClose,
            autofocus: focusClose,
            onPressed: onClose,
          ),
      ],
    );
    if (!headerDivider) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(KSpace.lg, KSpace.md, KSpace.lg, 0),
        child: row,
      );
    }
    return Container(
      padding: const EdgeInsets.fromLTRB(
        KSpace.lg,
        KSpace.md,
        KSpace.lg,
        KSpace.md,
      ),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: ui.colors.outline, width: KStroke.border),
        ),
      ),
      child: row,
    );
  }

  Widget _contents(
    BuildContext context,
    BoxConstraints constraints,
    bool isCompact,
  ) {
    final ui = KUi.of(context);
    final hasHeader =
        title != null ||
        subtitle != null ||
        leading != null ||
        trailing != null ||
        showClose;
    final body = Padding(
      padding: bodyPadding ?? const EdgeInsets.all(KSpace.lg),
      child: child,
    );
    final panelFooter = footer == null
        ? null
        : Container(
            decoration: footerDivider
                ? BoxDecoration(
                    border: Border(top: BorderSide(color: ui.colors.outline)),
                  )
                : null,
            padding: const EdgeInsets.fromLTRB(
              KSpace.lg,
              KSpace.md,
              KSpace.lg,
              KSpace.lg,
            ),
            child: footer,
          );
    final topChrome = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (isCompact)
          Padding(
            padding: const EdgeInsets.only(top: KSpace.sm),
            child: Center(
              child: Container(
                width: KControlShared.sheetHandle,
                height: KSpace.xs,
                decoration: BoxDecoration(
                  color: ui.colors.outline,
                  borderRadius: BorderRadius.circular(KRadius.pill),
                ),
              ),
            ),
          ),
        if (hasHeader) _header(ui, isCompact),
      ],
    );
    final heading = <Widget>[
      if (isCompact && onClose != null)
        GestureDetector(
          behavior: HitTestBehavior.translucent,
          onVerticalDragEnd: (details) {
            if ((details.primaryVelocity ?? 0) > 0) onClose!();
          },
          child: topChrome,
        )
      else if (isCompact || hasHeader)
        topChrome,
    ];
    // 极矮视口容不下固定操作区时，整张短表单仍可滚动。
    final controlsHeight =
        (hasHeader ? ui.actionExtent + KSpace.md : 0.0) +
        (panelFooter == null ? 0.0 : ui.actionExtent + KSpace.md + KSpace.lg) +
        (isCompact ? KSpace.sm + KSpace.xs : 0.0);
    if (scrollable && constraints.maxHeight < controlsHeight + ui.fieldExtent) {
      return SingleChildScrollView(
        primary: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [...heading, body, ?panelFooter],
        ),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ...heading,
        Flexible(
          fit: expandBody ? FlexFit.tight : FlexFit.loose,
          child: scrollable
              ? SingleChildScrollView(primary: false, child: body)
              : body,
        ),
        ?panelFooter,
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final isCompact =
        compact ?? (MediaQuery.sizeOf(context).width < KBreakpoint.medium);
    final radius = Radius.circular(
      isCompact
          ? (ui.liquid ? KRadius.liquidSheet : KRadius.sheet)
          : (ui.liquid ? KRadius.liquidDialog : KRadius.dialog),
    );
    final edge = isCompact ? 0.0 : KSpace.lg;
    final sheetMaxWidth = isCompact ? double.infinity : maxWidth;
    final chrome = KWindowChrome.paddingOf(context);
    final inset = MediaQuery.viewInsetsOf(context).bottom;
    final routeLabel = semanticLabel ?? title;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        edge + (isCompact ? 0.0 : chrome.left),
        isCompact
            ? math.max(KSpace.md, chrome.top + KSpace.sm)
            : edge + chrome.top,
        edge + (isCompact ? 0.0 : chrome.right),
        edge + (isCompact ? inset : math.max(inset, chrome.bottom)),
      ),
      child: Align(
        alignment: isCompact ? Alignment.bottomCenter : Alignment.center,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: sheetMaxWidth,
            maxHeight: maxHeight,
          ),
          child: KGlassSurface(
            kind: KGlassKind.dialog,
            borderRadius: isCompact
                ? BorderRadius.vertical(top: radius)
                : BorderRadius.all(radius),
            child: Material(
              type: MaterialType.transparency,
              child: SafeArea(
                top: false,
                left: isCompact,
                right: isCompact,
                bottom: isCompact,
                child: Semantics(
                  scopesRoute: true,
                  namesRoute: routeLabel != null,
                  explicitChildNodes: true,
                  label: routeLabel,
                  child: FocusScope(
                    autofocus: true,
                    child: LayoutBuilder(
                      builder: (context, constraints) =>
                          _contents(context, constraints, isCompact),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
