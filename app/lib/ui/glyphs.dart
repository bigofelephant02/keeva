// 按统一 H5 的原始视窗绘制四套图标和条目图形。
// pubspec 无 svg 包，用最小 SVG path 解析 + CustomPainter 绘制，不加依赖。

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../theme/theme.dart';

part 'glyphs.g.dart';

sealed class _Fill {
  const _Fill();
  void drawFill(Canvas canvas, Paint paint, Color color);
}

/// SVG 组的不透明度在所有子路径合成后应用。
class _FillGroup extends _Fill {
  const _FillGroup(this.opacity, this.children);
  final double opacity;
  final List<_Fill> children;

  @override
  void drawFill(Canvas canvas, Paint paint, Color color) {
    canvas.saveLayer(null, Paint()..color = Color.fromRGBO(0, 0, 0, opacity));
    for (final child in children) {
      child.drawFill(canvas, paint, color);
    }
    canvas.restore();
  }
}

sealed class _Shape extends _Fill {
  const _Shape({this.width, this.opacity = 1});
  final double? width;
  final double opacity;
  Path path();

  @override
  void drawFill(Canvas canvas, Paint paint, Color color) {
    paint.color = color.withValues(alpha: color.a * opacity);
    canvas.drawPath(path(), paint);
  }
}

class _P extends _Shape {
  const _P(this.d, {super.width, super.opacity, this.evenOdd = false});
  final bool evenOdd;
  final String d;
  @override
  Path path() =>
      parseSvgPath(d)
        ..fillType = evenOdd ? PathFillType.evenOdd : PathFillType.nonZero;
}

class _C extends _Shape {
  const _C(this.cx, this.cy, this.r, {super.width, super.opacity});
  final double cx, cy, r;
  @override
  Path path() =>
      Path()..addOval(Rect.fromCircle(center: Offset(cx, cy), radius: r));
}

class _R extends _Shape {
  const _R(this.x, this.y, this.w, this.h, this.rx, {super.opacity});
  final double x, y, w, h, rx;
  @override
  Path path() => Path()
    ..addRRect(
      RRect.fromRectAndRadius(Rect.fromLTWH(x, y, w, h), Radius.circular(rx)),
    );
}

typedef _GlyphDef = ({double viewBox, List<_Shape> stroke, List<_Fill> fill});

KIconPack _themePack(BuildContext context) =>
    Theme.of(context).extension<KeeluneTokens>()?.iconPack ??
    KIconPack.mingcute;

/// 按 H5 母图的描边和填充绘制，默认颜色取自 IconTheme。
class GlyphIcon extends StatelessWidget {
  const GlyphIcon(
    this.glyph, {
    super.key,
    this.size,
    this.color,
    this.filled = false,
    this.pack,
  });
  final Glyph glyph;
  final KIconPack? pack;

  /// 描边路径同时填充（H5 .favorite[aria-pressed=true] svg：fill + stroke-width 1.2）。
  final bool filled;
  final double? size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    final s = size ?? theme.size ?? KIconSize.fallback;
    return SizedBox.square(
      dimension: s,
      child: CustomPaint(
        painter: _GlyphPainter(
          _fixedGlyphs[glyph] ??
              _packGlyphs[pack ?? _themePack(context)]![glyph]!,
          color ??
              theme.color ??
              Theme.of(context).colorScheme.onSurfaceVariant,
          filled: filled,
        ),
      ),
    );
  }
}

/// 按所选图标包绘制对象身份。
class IdentityGlyphIcon extends StatelessWidget {
  const IdentityGlyphIcon(
    this.glyph, {
    super.key,
    this.size,
    this.color,
    this.pack,
  });
  final IdentityGlyph glyph;
  final KIconPack? pack;
  final double? size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    return SizedBox.square(
      dimension: size ?? theme.size ?? KIconSize.md,
      child: CustomPaint(
        painter: _GlyphPainter(
          _packGlyphs[pack ?? _themePack(context)]![glyph.glyph]!,
          color ?? theme.color ?? Theme.of(context).colorScheme.onSurface,
        ),
      ),
    );
  }
}

final _letterOrNumber = RegExp(r'[\p{L}\p{N}]\p{M}*', unicode: true);

/// 取标题里首个字母或数字及其组合音标；不取标点或表情。
String entryMonogram(String title) =>
    _letterOrNumber.firstMatch(title)?.group(0)?.toUpperCase() ?? '';

class _GlyphPainter extends CustomPainter {
  _GlyphPainter(this.def, this.color, {this.filled = false});
  final _GlyphDef def;
  final Color color;
  final bool filled;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / def.viewBox, size.height / def.viewBox);
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final fill = Paint();
    for (final s in def.stroke) {
      final path = s.path();
      stroke.color = color.withValues(alpha: color.a * s.opacity);
      if (filled) canvas.drawPath(path, fill..color = stroke.color);
      stroke.strokeWidth =
          s.width ?? (filled ? KIconSize.fallbackStroke : KIconSize.stroke);
      canvas.drawPath(path, stroke);
    }
    for (final shape in def.fill) {
      shape.drawFill(canvas, fill, color);
    }
  }

  @override
  bool shouldRepaint(_GlyphPainter old) =>
      old.def != def || old.color != color || old.filled != filled;
}

// ---------- 条目实心图形（32 视窗） ----------

enum EntryArt { key, keyFile, card, note, identity, wifi, terminal }

typedef _ArtDef = ({
  Matrix4? transform,
  List<_Shape> solid,
  List<_Shape> cutout,
});

Matrix4 _translate(double x, double y) => Matrix4.translationValues(x, y, 0);

/// H5：translate(2 1) rotate(37 10 11)
Matrix4 _keyTransform() => _translate(2, 1)
  ..multiply(_translate(10, 11))
  ..multiply(Matrix4.rotationZ(37 * math.pi / 180))
  ..multiply(_translate(-10, -11));

final Map<EntryArt, _ArtDef> _art = {
  EntryArt.key: (
    transform: _keyTransform(),
    solid: const [
      _P(
        'M13 8.5h15.1a1.6 1.6 0 0 1 1.6 1.6v2.2a1.1 1.1 0 0 1-1.1 1.1H27v2.2a1.1 1.1 0 0 1-1.1 1.1h-2.3a1 1 0 0 1-1-1v-2.3H20v1.5a1 1 0 0 1-1 1h-2a1 1 0 0 1-1-1v-1.5h-3z',
      ),
      _C(10, 11, 8.3),
    ],
    cutout: const [_C(10, 11, 3.35)],
  ),
  EntryArt.keyFile: (
    transform: null,
    solid: const [
      _P('M8 2h11l9 9v15a4 4 0 0 1-4 4H8a4 4 0 0 1-4-4V6a4 4 0 0 1 4-4z'),
    ],
    cutout: const [_C(16, 15, 4), _R(14, 16, 4, 7, 1.4)],
  ),
  EntryArt.card: (
    transform: null,
    solid: const [_R(2, 6, 28, 20, 5)],
    cutout: const [
      _R(6, 11, 20, 2.4, 1.2),
      _R(7, 17, 7, 4.4, 1.4),
      _R(21, 19, 4, 2.4, 1.2),
    ],
  ),
  EntryArt.note: (
    transform: _translate(.75, 0),
    solid: const [
      _P('M8 3h12.2L27 9.8V25a4 4 0 0 1-4 4H8a4 4 0 0 1-4-4V7a4 4 0 0 1 4-4z'),
    ],
    cutout: const [
      _P('M20 4.5 25.5 10H22a2 2 0 0 1-2-2z'),
      _R(9, 14, 13, 2.6, 1.3),
      _R(9, 20, 9, 2.6, 1.3),
    ],
  ),
  EntryArt.identity: (
    transform: null,
    solid: const [_R(2, 6, 28, 21, 5), _R(12, 3, 8, 6, 2)],
    cutout: const [
      _C(10, 14, 3),
      _P('M5 22a5 5 0 0 1 10 0v1H5z'),
      _R(18, 13, 8, 2.5, 1.25),
      _R(18, 19, 6, 2.5, 1.25),
    ],
  ),
  EntryArt.wifi: (
    transform: _translate(0, 1),
    solid: const [
      _P('M2.2 9.5a21 21 0 0 1 27.6 0l-2.7 3.2a17 17 0 0 0-22.2 0z'),
      _P('M7.5 15.7a13 13 0 0 1 17 0l-2.7 3.1a9 9 0 0 0-11.6 0z'),
      _P('M12.3 21.4a5.5 5.5 0 0 1 7.4 0L16 26z'),
    ],
    cutout: const [],
  ),
  EntryArt.terminal: (
    transform: null,
    solid: const [_R(2, 5, 28, 22, 5)],
    cutout: const [
      _P('m8.5 11.5 5.5 4.5-5.5 4.5L7 18.5l3.1-2.5L7 13.5z'),
      _R(16, 18, 8, 2.5, 1.25),
    ],
  ),
};

/// 条目实心图形：实心用前景色，挖空用槽位底色（H5 .art-cutout）。
class EntryArtIcon extends StatelessWidget {
  const EntryArtIcon(
    this.art, {
    super.key,
    required this.size,
    required this.color,
    required this.cutout,
  });
  final EntryArt art;
  final double size;
  final Color color;
  final Color cutout;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: CustomPaint(painter: _ArtPainter(_art[art]!, color, cutout)),
  );
}

class _ArtPainter extends CustomPainter {
  _ArtPainter(this.def, this.color, this.cutout);
  final _ArtDef def;
  final Color color;
  final Color cutout;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 32, size.height / 32);
    if (def.transform case final t?) canvas.transform(t.storage);
    final solid = Paint()..color = color;
    for (final s in def.solid) {
      canvas.drawPath(s.path(), solid);
    }
    final hole = Paint()..color = cutout;
    for (final s in def.cutout) {
      canvas.drawPath(s.path(), hole);
    }
  }

  @override
  bool shouldRepaint(_ArtPainter old) =>
      old.def != def || old.color != color || old.cutout != cutout;
}

// ---------- 最小 SVG path 解析 ----------

final _token = RegExp(
  r'[MmLlHhVvAaZzCcSsQqTt]|[-+]?(?:\d*\.\d+|\d+\.?)(?:[eE][-+]?\d+)?',
);
final _isCmd = RegExp(r'^[A-Za-z]$');

/// 解析 H5 用到的 SVG path 子集：M L H V A C S Q T Z（含相对形式）。
Path parseSvgPath(String d) {
  final tokens = _token.allMatches(d).map((m) => m.group(0)!).toList();
  final path = Path();
  var i = 0;
  var cmd = '';
  var cur = Offset.zero;
  var start = Offset.zero;
  Offset? cubicCtrl, quadCtrl;
  double n() => double.parse(tokens[i++]);
  bool flag() {
    // SVG permits adjacent flags and coordinates, e.g. “0110” for “0 1 10”.
    final token = tokens[i];
    final value = token[0];
    if (value != '0' && value != '1') {
      throw FormatException('圆弧标志必须为 0 或 1', d);
    }
    if (token.length == 1) {
      i++;
    } else {
      tokens[i] = token.substring(1);
    }
    return value == '1';
  }

  while (i < tokens.length) {
    if (_isCmd.hasMatch(tokens[i])) cmd = tokens[i++];
    final rel = cmd == cmd.toLowerCase();
    final base = rel ? cur : Offset.zero;
    final op = cmd.toUpperCase();
    if (op != 'C' && op != 'S') cubicCtrl = null;
    if (op != 'Q' && op != 'T') quadCtrl = null;
    switch (op) {
      case 'M':
        cur = base + Offset(n(), n());
        start = cur;
        path.moveTo(cur.dx, cur.dy);
        cmd = rel ? 'l' : 'L';
      case 'L':
        cur = base + Offset(n(), n());
        path.lineTo(cur.dx, cur.dy);
      case 'H':
        cur = Offset((rel ? cur.dx : 0) + n(), cur.dy);
        path.lineTo(cur.dx, cur.dy);
      case 'V':
        cur = Offset(cur.dx, (rel ? cur.dy : 0) + n());
        path.lineTo(cur.dx, cur.dy);
      case 'A':
        final rx = n(), ry = n(), rot = n();
        final large = flag(), sweep = flag();
        cur = base + Offset(n(), n());
        path.arcToPoint(
          cur,
          radius: Radius.elliptical(rx, ry),
          rotation: rot,
          largeArc: large,
          clockwise: sweep,
        );
      case 'C':
        final c1 = base + Offset(n(), n());
        final c2 = base + Offset(n(), n());
        cur = base + Offset(n(), n());
        path.cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, cur.dx, cur.dy);
        cubicCtrl = c2;
      case 'S':
        final c1 = cubicCtrl == null ? cur : cur * 2 - cubicCtrl;
        final c2 = base + Offset(n(), n());
        cur = base + Offset(n(), n());
        path.cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, cur.dx, cur.dy);
        cubicCtrl = c2;
      case 'Q':
        final c = base + Offset(n(), n());
        cur = base + Offset(n(), n());
        path.quadraticBezierTo(c.dx, c.dy, cur.dx, cur.dy);
        quadCtrl = c;
      case 'T':
        final c = quadCtrl == null ? cur : cur * 2 - quadCtrl;
        cur = base + Offset(n(), n());
        path.quadraticBezierTo(c.dx, c.dy, cur.dx, cur.dy);
        quadCtrl = c;
      case 'Z':
        path.close();
        cur = start;
      default:
        throw FormatException('不支持的 SVG 命令：$cmd', d);
    }
  }
  return path;
}
