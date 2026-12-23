import 'dart:math' as math;
import 'dart:ui' as drawing;

import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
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

class _KAmbientViewInsets extends InheritedWidget {
  const _KAmbientViewInsets({required this.bottom, required super.child});

  final double bottom;

  @override
  bool updateShouldNotify(_KAmbientViewInsets oldWidget) =>
      bottom != oldWidget.bottom;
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

  static double viewInsetsBottomOf(BuildContext context) {
    final inherited = context
        .dependOnInheritedWidgetOfExactType<_KAmbientViewInsets>();
    if (inherited != null) return inherited.bottom;
    return MediaQuery.viewInsetsOf(context).bottom;
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    return Stack(
      fit: StackFit.passthrough,
      children: [
        Positioned.fill(
          child: RepaintBoundary(
            child: CustomPaint(
              painter: _AmbientPainter(
                ui.colors,
                ui.liquidTone,
                _kind,
                ui.liquid,
                ui.dark,
              ),
            ),
          ),
        ),
        Padding(
          padding: EdgeInsets.only(bottom: bottomInset),
          child: _KAmbientViewInsets(
            bottom: bottomInset,
            child: MediaQuery.removeViewInsets(
              context: context,
              removeBottom: bottomInset > 0,
              child: child,
            ),
          ),
        ),
      ],
    );
  }
}

class _AmbientPainter extends CustomPainter {
  const _AmbientPainter(
    this.colors,
    this.tone,
    this.kind,
    this.liquid,
    this.dark,
  );
  final _CanvasKind kind;
  final bool liquid, dark;
  final KColors colors;
  final KLiquidTone tone;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final bounds = Offset.zero & size;
    _paintBase(canvas, bounds);
    if (!liquid) return;
    canvas.save();
    canvas.clipRect(bounds);
    canvas.scale(size.width, size.height);
    _paintOrbs(canvas);
    canvas.restore();
  }

  void _paintBase(Canvas canvas, Rect bounds) {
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
          colors: dark
              ? [colors.container, colors.canvasBase]
              : [colors.surface, colors.container],
        ).createShader(bounds);
      case _CanvasKind.workspace || _CanvasKind.access:
        base.color = liquid ? colors.canvasBase : colors.container;
    }
    canvas.drawRect(bounds, base);
  }

  void _paintOrbs(Canvas canvas) {
    if (kind == _CanvasKind.workspace) {
      _drawWash(
        canvas,
        1,
        .09,
        .57,
        colors.orb3.withValues(alpha: tone.orbRose),
      );
      _drawWash(
        canvas,
        .27,
        1.05,
        .53,
        colors.orb2.withValues(alpha: tone.orbTeal),
      );
      _drawWash(
        canvas,
        .01,
        .06,
        .43,
        colors.orb1.withValues(alpha: tone.orbPrimary),
      );
    } else if (kind == _CanvasKind.settings) {
      _drawWash(
        canvas,
        .18,
        1,
        .58,
        dark ? colors.orb2.withValues(alpha: tone.orbTeal) : colors.tealC,
      );
      _drawWash(
        canvas,
        .92,
        .18,
        .52,
        dark ? colors.orb3.withValues(alpha: tone.orbRose) : colors.roseC,
      );
      _drawWash(
        canvas,
        .06,
        0,
        .62,
        dark
            ? colors.orb1.withValues(alpha: tone.orbPrimary)
            : colors.primaryContainer,
      );
    } else {
      _drawEllipse(
        canvas,
        .92,
        .83,
        .55,
        .66,
        colors.orb4.withValues(alpha: tone.secondary),
        .75,
      );
      _drawEllipse(
        canvas,
        .42,
        .89,
        .68,
        .69,
        colors.orb3.withValues(alpha: tone.secondary),
        .77,
      );
      _drawEllipse(
        canvas,
        .77,
        .34,
        .63,
        .70,
        colors.orb2.withValues(alpha: tone.secondary),
        .80,
      );
      _drawEllipse(
        canvas,
        .22,
        .18,
        .69,
        .83,
        colors.orb1.withValues(alpha: tone.ambient),
        .76,
      );
    }
  }

  // CSS 默认的 farthest-corner 椭圆穿过距离中心最远的角。
  void _drawWash(Canvas canvas, double x, double y, double stop, Color color) {
    final rx = math.max(x, 1 - x) * math.sqrt2;
    final ry = math.max(y, 1 - y) * math.sqrt2;
    _drawEllipse(canvas, x, y, rx, ry, color, stop);
  }

  void _drawEllipse(
    Canvas canvas,
    double cx,
    double cy,
    double rx,
    double ry,
    Color color,
    double stop,
  ) {
    canvas.save();
    canvas.translate(cx, cy);
    canvas.scale(rx * stop, ry * stop);
    final paint = Paint()
      ..shader = drawing.Gradient.radial(Offset.zero, 1, [
        color,
        color.withValues(alpha: 0),
      ]);
    canvas.drawCircle(Offset.zero, 1, paint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_AmbientPainter oldDelegate) =>
      colors != oldDelegate.colors ||
      tone != oldDelegate.tone ||
      kind != oldDelegate.kind ||
      liquid != oldDelegate.liquid ||
      dark != oldDelegate.dark;
}
