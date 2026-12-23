// pubspec 无 svg 包，用最小 SVG path 解析 + CustomPainter 绘制，不加依赖。

import 'package:material_ui/material_ui.dart';

import '../theme/theme.dart';

part 'glyphs.g.dart';

sealed class _Fill {
  const _Fill();
  void drawFill(Canvas canvas, Paint paint, Color color, Rect bounds);
  void drawOutline(Canvas canvas, Paint paint, Color color);
}

/// SVG 组的不透明度在所有子路径合成后应用。
class _FillGroup extends _Fill {
  const _FillGroup(this.opacity, this.children);
  final double opacity;
  final List<_Fill> children;

  @override
  void drawFill(Canvas canvas, Paint paint, Color color, Rect bounds) {
    canvas.saveLayer(bounds, Paint()..color = Color.fromRGBO(0, 0, 0, opacity));
    for (final child in children) {
      child.drawFill(canvas, paint, color, bounds);
    }
    canvas.restore();
  }

  @override
  void drawOutline(Canvas canvas, Paint paint, Color color) {
    for (final child in children) {
      child.drawOutline(canvas, paint, color);
    }
  }
}

sealed class _Shape extends _Fill {
  const _Shape({this.width, this.opacity = 1});
  final double? width;
  final double opacity;
  Path path();

  @override
  void drawFill(Canvas canvas, Paint paint, Color color, Rect bounds) {
    paint.color = color.withValues(alpha: color.a * opacity);
    canvas.drawPath(path(), paint);
  }

  @override
  void drawOutline(Canvas canvas, Paint paint, Color color) {
    paint.color = color.withValues(alpha: color.a * opacity);
    canvas.drawPath(path(), paint);
  }
}

class _P extends _Shape {
  const _P(this.d, {super.width, super.opacity, this.evenOdd = false});
  final bool evenOdd;
  final String d;
  static final _cache = <String, Path>{};

  @override
  Path path() => _cache.putIfAbsent(
    '${evenOdd ? 'e' : 'n'}$d',
    () =>
        parseSvgPath(d)
          ..fillType = evenOdd ? PathFillType.evenOdd : PathFillType.nonZero,
  );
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
    Theme.of(context).extension<KeevaTokens>()?.iconPack ?? KIconPack.mingcute;

class GlyphIcon extends StatelessWidget {
  const GlyphIcon(
    this.glyph, {
    super.key,
    this.size,
    this.color,
    this.filled = false,
  });
  final Glyph glyph;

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
          _fixedGlyphs[glyph] ?? _packGlyphs[_themePack(context)]![glyph]!,
          color ??
              theme.color ??
              Theme.of(context).colorScheme.onSurfaceVariant,
          filled: filled,
          outlineWhenUnfilled: glyph == Glyph.star,
        ),
      ),
    );
  }
}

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
  _GlyphPainter(
    this.def,
    this.color, {
    this.filled = false,
    this.outlineWhenUnfilled = false,
  });
  final _GlyphDef def;
  final Color color;
  final bool filled;
  final bool outlineWhenUnfilled;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    canvas.scale(size.width / def.viewBox, size.height / def.viewBox);
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final fill = Paint();
    final bounds = Rect.fromLTWH(0, 0, def.viewBox, def.viewBox);
    for (final s in def.stroke) {
      final path = s.path();
      stroke.color = color.withValues(alpha: color.a * s.opacity);
      if (filled) canvas.drawPath(path, fill..color = stroke.color);
      stroke.strokeWidth =
          s.width ?? (filled ? KIconSize.fallbackStroke : KIconSize.stroke);
      canvas.drawPath(path, stroke);
    }
    final drawAsOutline =
        outlineWhenUnfilled &&
        !filled &&
        def.stroke.isEmpty &&
        def.fill.isNotEmpty;
    if (drawAsOutline) {
      stroke.strokeWidth = KIconSize.stroke * (def.viewBox / KIconSize.md);
      for (final shape in def.fill) {
        shape.drawOutline(canvas, stroke, color);
      }
      return;
    }
    for (final shape in def.fill) {
      shape.drawFill(canvas, fill, color, bounds);
    }
  }

  @override
  bool shouldRepaint(_GlyphPainter old) =>
      old.def != def ||
      old.color != color ||
      old.filled != filled ||
      old.outlineWhenUnfilled != outlineWhenUnfilled;
}

final _token = RegExp(
  r'[MmLlHhVvAaZzCcSsQqTt]|[-+]?(?:\d*\.\d+|\d+\.?)(?:[eE][-+]?\d+)?',
);
final _isCmd = RegExp(r'^[A-Za-z]$');

/// 解析支持的 SVG path 子集：M L H V A C S Q T Z（含相对形式）。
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
