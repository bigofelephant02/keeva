import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import 'k_context.dart';
import 'k_tooltip.dart';

class KTotpRing extends StatelessWidget {
  const KTotpRing({
    super.key,
    required this.remainingSeconds,
    required this.period,
    required this.urgent,
    this.size = KControlShared.totpRing,
    this.onSelectedSurface = false,
  });

  final int remainingSeconds;
  final int period;
  final bool urgent;
  final double size;
  final bool onSelectedSurface;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final colors = ui.colors;
    final safePeriod = period > 0 ? period : 1;
    final clamped = remainingSeconds.clamp(0, safePeriod);
    final progress = clamped / safePeriod;
    final active = urgent
        ? (onSelectedSurface ? colors.onErrorContainer : colors.error)
        : (onSelectedSurface ? colors.onPrimaryContainer : colors.teal);
    final track = urgent
        ? (onSelectedSurface
              ? colors.onErrorContainer.withValues(
                  alpha: KStateOpacity.selectionRim,
                )
              : colors.error.withValues(alpha: KStateOpacity.selectionRim))
        : (onSelectedSurface
              ? colors.onPrimaryContainer.withValues(
                  alpha: KStateOpacity.selectionRim,
                )
              : colors.teal.withValues(alpha: KStateOpacity.selectionRim));
    final label = '剩余 $remainingSeconds 秒';
    return KTooltip(
      message: label,
      excludeFromSemantics: true,
      child: Semantics(
        label: label,
        child: SizedBox.square(
          dimension: size,
          child: CustomPaint(
            painter: _TotpRingPainter(
              progress: progress,
              activeColor: active,
              trackColor: track,
              strokeWidth: KStroke.focus,
            ),
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(KStroke.focus * 2),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    '$remainingSeconds',
                    maxLines: 1,
                    softWrap: false,
                    style: ui
                        .style(KTypeTokens.totpRingLabel, color: active)
                        .copyWith(
                          fontFeatures: const [FontFeature.tabularFigures()],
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

class _TotpRingPainter extends CustomPainter {
  const _TotpRingPainter({
    required this.progress,
    required this.activeColor,
    required this.trackColor,
    required this.strokeWidth,
  });

  final double progress;
  final Color activeColor;
  final Color trackColor;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = math.max(
      0.0,
      (math.min(size.width, size.height) - strokeWidth) / 2,
    );
    final rect = Rect.fromCircle(center: center, radius: radius);
    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;
    canvas.drawCircle(center, radius, trackPaint);
    if (progress <= 0) return;
    final arcPaint = Paint()
      ..color = activeColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect, -math.pi / 2, progress * 2 * math.pi, false, arcPaint);
  }

  @override
  bool shouldRepaint(covariant _TotpRingPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.activeColor != activeColor ||
      oldDelegate.trackColor != trackColor ||
      oldDelegate.strokeWidth != strokeWidth;
}
