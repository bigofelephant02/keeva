part of 'components.dart';

/// The shared entry artwork without a tile, for navigation and other compact
/// identity surfaces. Color inherits the surrounding icon state when omitted.
class KEntryGlyphIcon extends StatelessWidget {
  const KEntryGlyphIcon({
    super.key,
    required this.glyph,
    this.size,
    this.color,
    this.withPlus = false,
  });

  final KEntryGlyph glyph;
  final double? size;
  final Color? color;
  final bool withPlus;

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
            withPlus,
          ),
        ),
      ),
    );
  }
}

/// A single optical grid for the default entry artwork. The paths scale with
/// the tile; custom KDBX images continue to use their original pixels and color.
class _KEntryGlyphPainter extends CustomPainter {
  const _KEntryGlyphPainter(this.glyph, this.color, this.withPlus);

  final KEntryGlyph glyph;
  final Color color;
  final bool withPlus;

  static final _keyPlus = Path()
    ..addOval(const Rect.fromLTWH(3.5, 5.5, 7, 7))
    ..moveTo(9.6, 11.5)
    ..lineTo(16.6, 18.5)
    ..moveTo(13.6, 15.5)
    ..lineTo(15.6, 13.5)
    ..moveTo(15.6, 17.5)
    ..lineTo(17.6, 15.5)
    ..moveTo(18, 3)
    ..lineTo(18, 9)
    ..moveTo(15, 6)
    ..lineTo(21, 6);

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
    canvas.drawPath(
      withPlus ? _keyPlus : _paths[glyph]!,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..isAntiAlias = true,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_KEntryGlyphPainter oldDelegate) =>
      oldDelegate.glyph != glyph ||
      oldDelegate.color != color ||
      oldDelegate.withPlus != withPlus;
}
