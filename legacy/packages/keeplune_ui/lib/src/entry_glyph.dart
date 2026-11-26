part of 'components.dart';

/// The shared entry artwork without a tile, for navigation and other compact
/// identity surfaces. Color inherits the surrounding icon state when omitted.
class KEntryGlyphIcon extends StatelessWidget {
  const KEntryGlyphIcon({
    super.key,
    required this.glyph,
    this.size,
    this.color,
    this.containerColor,
    this.passwordGenerator = false,
  });

  final KEntryGlyph glyph;
  final double? size;
  final Color? color, containerColor;
  final bool passwordGenerator;

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: size ?? theme.size ?? 24,
        child: CustomPaint(
          painter: _KEntryGlyphPainter(
            glyph,
            color ?? theme.color ?? KDesign.of(context).text,
            passwordGenerator,
            containerColor,
          ),
        ),
      ),
    );
  }
}

/// A single optical grid for the default entry artwork. The paths scale with
/// the tile; custom KDBX images continue to use their original pixels and color.
class _KEntryGlyphPainter extends CustomPainter {
  const _KEntryGlyphPainter(
    this.glyph,
    this.color,
    this.passwordGenerator,
    this.containerColor,
  );

  final KEntryGlyph glyph;
  final Color color;
  final Color? containerColor;
  final bool passwordGenerator;

  static final _generatorFrame = Path()
    ..moveTo(10, 9)
    ..lineTo(5, 9)
    ..quadraticBezierTo(3, 9, 3, 11)
    ..lineTo(3, 17)
    ..quadraticBezierTo(3, 19, 5, 19)
    ..lineTo(19, 19)
    ..quadraticBezierTo(21, 19, 21, 17)
    ..lineTo(21, 13);

  static final _generatorMarks = Path()
    ..moveTo(16.5, 3.5)
    ..quadraticBezierTo(16.5, 8.5, 21.5, 8.5)
    ..quadraticBezierTo(16.5, 8.5, 16.5, 13.5)
    ..quadraticBezierTo(16.5, 8.5, 11.5, 8.5)
    ..quadraticBezierTo(16.5, 8.5, 16.5, 3.5)
    ..close()
    ..addOval(Rect.fromCircle(center: const Offset(7.5, 15), radius: 1.25))
    ..addOval(Rect.fromCircle(center: const Offset(12, 15), radius: 1.25))
    ..addOval(Rect.fromCircle(center: const Offset(16.5, 15), radius: 1.25));

  static RRect _rounded(
    double x,
    double y,
    double w,
    double h,
    double radius,
  ) => RRect.fromRectAndRadius(
    Rect.fromLTWH(x, y, w, h),
    Radius.circular(radius),
  );

  void _paintTile(Canvas canvas, Color background) {
    final ink = Paint()..color = color;
    final cutout = Paint()..color = background;
    switch (glyph) {
      case KEntryGlyph.login:
        canvas.save();
        canvas.translate(9, 9);
        canvas.rotate(.646);
        canvas.drawRRect(_rounded(2, -1.7, 12.5, 3.6, 1.1), ink);
        canvas.drawRRect(_rounded(8, .5, 2, 3.2, .5), ink);
        canvas.drawRRect(_rounded(12, .5, 2, 3.2, .5), ink);
        canvas.drawCircle(Offset.zero, 6, ink);
        canvas.drawCircle(Offset.zero, 2.35, cutout);
        canvas.restore();
      case KEntryGlyph.card:
        canvas.drawRRect(_rounded(1.5, 4.5, 21, 15, 3.75), ink);
        canvas.drawRRect(_rounded(4.5, 8.25, 15, 1.8, .9), cutout);
        canvas.drawRRect(_rounded(5.25, 12.75, 5.25, 3.3, 1), cutout);
        canvas.drawRRect(_rounded(15.75, 14.25, 3, 1.8, .9), cutout);
      case KEntryGlyph.note:
        canvas.drawPath(
          Path()
            ..moveTo(6, 2)
            ..lineTo(15, 2)
            ..lineTo(20, 7)
            ..lineTo(20, 19)
            ..quadraticBezierTo(20, 22, 17, 22)
            ..lineTo(6, 22)
            ..quadraticBezierTo(3, 22, 3, 19)
            ..lineTo(3, 5)
            ..quadraticBezierTo(3, 2, 6, 2)
            ..close(),
          ink,
        );
        canvas.drawPath(
          Path()
            ..moveTo(15, 3.5)
            ..lineTo(19, 7.5)
            ..lineTo(16.5, 7.5)
            ..quadraticBezierTo(15, 7.5, 15, 6)
            ..close(),
          cutout,
        );
        canvas.drawRRect(_rounded(7, 10.5, 9.5, 2, 1), cutout);
        canvas.drawRRect(_rounded(7, 15, 6.5, 2, 1), cutout);
      case KEntryGlyph.identity:
        canvas.drawRRect(_rounded(1.5, 4.5, 21, 15.75, 3.75), ink);
        canvas.drawRRect(_rounded(9, 2.25, 6, 4.5, 1.5), ink);
        canvas.drawCircle(const Offset(7.5, 10.5), 2.25, cutout);
        canvas.drawRRect(_rounded(4, 13.5, 7, 3.5, 1.75), cutout);
        canvas.drawRRect(_rounded(13.5, 10, 6, 1.8, .9), cutout);
        canvas.drawRRect(_rounded(13.5, 14, 4.5, 1.8, .9), cutout);
      case KEntryGlyph.network:
        canvas.drawPath(
          Path()
            ..moveTo(1.7, 8)
            ..quadraticBezierTo(12, -.2, 22.3, 8)
            ..lineTo(20.3, 10.5)
            ..quadraticBezierTo(12, 4, 3.7, 10.5)
            ..close()
            ..moveTo(5.6, 12.5)
            ..quadraticBezierTo(12, 7.5, 18.4, 12.5)
            ..lineTo(16.3, 14.8)
            ..quadraticBezierTo(12, 11.5, 7.7, 14.8)
            ..close()
            ..moveTo(9.2, 17)
            ..quadraticBezierTo(12, 14.7, 14.8, 17)
            ..lineTo(12, 20.5)
            ..close(),
          ink,
        );
      case KEntryGlyph.server:
        canvas.drawRRect(_rounded(1.5, 3.75, 21, 16.5, 3.75), ink);
        canvas.drawPath(
          Path()
            ..moveTo(6.4, 8.6)
            ..lineTo(10.5, 12)
            ..lineTo(6.4, 15.4)
            ..lineTo(5.25, 13.9)
            ..lineTo(7.6, 12)
            ..lineTo(5.25, 10.1)
            ..close(),
          cutout,
        );
        canvas.drawRRect(_rounded(12, 13.5, 6, 1.8, .9), cutout);
      case KEntryGlyph.license:
      case KEntryGlyph.generic:
        _paintOutline(canvas, _paths[glyph]!);
    }
  }

  void _paintOutline(Canvas canvas, Path path) {
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  static final _paths = <KEntryGlyph, Path>{
    KEntryGlyph.login: Path()
      ..addOval(const Rect.fromLTWH(3, 6, 8, 8))
      ..moveTo(10, 13)
      ..lineTo(20, 21)
      ..moveTo(16, 18)
      ..lineTo(18, 15)
      ..moveTo(13, 16)
      ..lineTo(15, 13),
    KEntryGlyph.card: Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(3, 5, 18, 14),
          const Radius.circular(3),
        ),
      )
      ..moveTo(3, 10)
      ..lineTo(21, 10)
      ..moveTo(6, 15)
      ..lineTo(10, 15),
    KEntryGlyph.identity: Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(3, 6, 18, 14),
          const Radius.circular(2),
        ),
      )
      ..addRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(9, 3, 6, 5),
          const Radius.circular(1.5),
        ),
      )
      ..addOval(const Rect.fromLTWH(6.5, 10.5, 3, 3))
      ..moveTo(5.5, 17)
      ..cubicTo(5.5, 14.5, 10.5, 14.5, 10.5, 17)
      ..moveTo(14, 12)
      ..lineTo(18, 12)
      ..moveTo(14, 16)
      ..lineTo(18, 16),
    KEntryGlyph.network: Path()
      ..moveTo(3, 8)
      ..cubicTo(8, 3.8, 16, 3.8, 21, 8)
      ..moveTo(6, 12)
      ..cubicTo(9.5, 9.2, 14.5, 9.2, 18, 12)
      ..moveTo(9, 16)
      ..cubicTo(10.7, 14.6, 13.3, 14.6, 15, 16)
      ..moveTo(12, 20)
      ..lineTo(12.01, 20),
    KEntryGlyph.server: Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(3, 5, 18, 14),
          const Radius.circular(2),
        ),
      )
      ..moveTo(7, 9)
      ..lineTo(10, 12)
      ..lineTo(7, 15)
      ..moveTo(13, 15)
      ..lineTo(17, 15),
    KEntryGlyph.note: Path()
      ..moveTo(6, 3)
      ..lineTo(15, 3)
      ..lineTo(19, 7)
      ..lineTo(19, 21)
      ..lineTo(6, 21)
      ..close()
      ..moveTo(14, 3)
      ..lineTo(14, 8)
      ..lineTo(19, 8)
      ..moveTo(9, 12)
      ..lineTo(16, 12)
      ..moveTo(9, 16)
      ..lineTo(16, 16),
    KEntryGlyph.license: Path()
      ..moveTo(5, 5)
      ..lineTo(19, 5)
      ..quadraticBezierTo(21, 5, 21, 7)
      ..lineTo(21, 9)
      ..cubicTo(17.5, 9, 17.5, 15, 21, 15)
      ..lineTo(21, 17)
      ..quadraticBezierTo(21, 19, 19, 19)
      ..lineTo(5, 19)
      ..quadraticBezierTo(3, 19, 3, 17)
      ..lineTo(3, 15)
      ..cubicTo(6.5, 15, 6.5, 9, 3, 9)
      ..lineTo(3, 7)
      ..quadraticBezierTo(3, 5, 5, 5)
      ..close()
      ..moveTo(12, 8)
      ..lineTo(12, 9)
      ..moveTo(12, 12)
      ..lineTo(12, 12.01)
      ..moveTo(12, 15)
      ..lineTo(12, 16),
    KEntryGlyph.generic: Path()
      ..moveTo(12, 3)
      ..lineTo(21, 8)
      ..lineTo(21, 17)
      ..lineTo(12, 22)
      ..lineTo(3, 17)
      ..lineTo(3, 8)
      ..close()
      ..moveTo(3, 8)
      ..lineTo(12, 13)
      ..lineTo(21, 8)
      ..moveTo(12, 13)
      ..lineTo(12, 22)
      ..moveTo(7.5, 5.5)
      ..lineTo(16.5, 10.5),
  };

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 24, size.height / 24);
    if (passwordGenerator) {
      _paintOutline(canvas, _generatorFrame);
      canvas.drawPath(_generatorMarks, Paint()..color = color);
    } else if (containerColor case final background?) {
      _paintTile(canvas, background);
    } else {
      _paintOutline(canvas, _paths[glyph]!);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_KEntryGlyphPainter oldDelegate) =>
      oldDelegate.glyph != glyph ||
      oldDelegate.color != color ||
      oldDelegate.passwordGenerator != passwordGenerator ||
      oldDelegate.containerColor != containerColor;
}
