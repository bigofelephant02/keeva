import 'dart:ui' as drawing;

import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import 'k_context.dart';

/// 打开与解锁页的窗口背景。
class KAmbientCanvas extends StatelessWidget {
  const KAmbientCanvas({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    if (!ui.liquid) return ColoredBox(color: ui.colors.container, child: child);
    return CustomPaint(
      painter: _AmbientPainter(ui.colors, ui.liquidTone),
      child: child,
    );
  }
}

class _AmbientPainter extends CustomPainter {
  const _AmbientPainter(this.colors, this.tone);
  final KColors colors;
  final KLiquidTone tone;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final bounds = Offset.zero & size;
    canvas.save();
    canvas.clipRect(bounds);
    canvas.drawRect(bounds, Paint()..color = colors.containerHigh);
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
    canvas.restore();
  }

  @override
  bool shouldRepaint(_AmbientPainter oldDelegate) =>
      colors != oldDelegate.colors || tone != oldDelegate.tone;
}

enum KGlassKind { card, menu, toast }

/// 材质只裁剪和模糊自身区域。内容组件负责内边距。
class KGlassSurface extends StatelessWidget {
  const KGlassSurface({super.key, required this.kind, required this.child});
  final KGlassKind kind;
  final Widget child;
  static const double _standardCardRadius = 24;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final base = kind == KGlassKind.toast ? c.inverse : c.surface;
    if (!ui.liquid) {
      final radius = BorderRadius.circular(switch (kind) {
        KGlassKind.card => _standardCardRadius,
        KGlassKind.menu => KRadius.popover,
        KGlassKind.toast => KRadius.notice,
      });
      return DecoratedBox(
        decoration: BoxDecoration(
          color: base,
          borderRadius: radius,
          border: kind == KGlassKind.toast
              ? null
              : Border.all(color: c.outline),
        ),
        child: ClipRRect(borderRadius: radius, child: child),
      );
    }

    final tone = ui.liquidTone;
    final (corner, blur, opacity, shadow) = switch (kind) {
      KGlassKind.card => (
        KRadius.authCard,
        KLiquid.cardBlur,
        tone.main,
        BoxShadow(
          color: c.primary.withValues(alpha: tone.cardShadowAlpha),
          offset: const Offset(0, 22),
          blurRadius: 52,
          spreadRadius: -26,
          blurStyle: BlurStyle.outer,
        ),
      ),
      KGlassKind.menu => (
        KRadius.liquidMenu,
        KLiquid.menuBlur,
        tone.menu,
        BoxShadow(
          color: c.onSurface.withValues(alpha: tone.menuShadowAlpha),
          offset: const Offset(0, 12),
          blurRadius: 30,
          spreadRadius: -8,
          blurStyle: BlurStyle.outer,
        ),
      ),
      KGlassKind.toast => (
        KRadius.pill,
        KLiquid.toastBlur,
        tone.toast,
        BoxShadow(
          color: c.onSurface.withValues(alpha: tone.toastShadowAlpha),
          offset: const Offset(0, 8),
          blurRadius: 22,
          spreadRadius: -9,
          blurStyle: BlurStyle.outer,
        ),
      ),
    };
    final radius = BorderRadius.circular(corner);
    final sheen = ui.liquidSheen;
    final clear = sheen.withValues(alpha: 0);
    return DecoratedBox(
      decoration: BoxDecoration(borderRadius: radius, boxShadow: [shadow]),
      child: ClipRRect(
        borderRadius: radius,
        child: BackdropFilter(
          filter: drawing.ImageFilter.blur(sigmaX: blur, sigmaY: blur),
          child: ColoredBox(
            color: base.withValues(alpha: opacity),
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: kind == KGlassKind.toast
                    ? null
                    : LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: kind == KGlassKind.card
                            ? [sheen, clear, clear, sheen]
                            : [sheen, clear],
                        stops: kind == KGlassKind.card
                            ? const [0, .34, .70, 1]
                            : const [0, .4],
                      ),
                borderRadius: radius,
                border: Border.all(
                  color: ui.liquidRim,
                  width: KLiquid.rimStroke,
                ),
              ),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}
