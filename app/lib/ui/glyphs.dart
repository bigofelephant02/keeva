// H5 dashboard-view 的线性图标（glyphs，24 视窗）与条目实心图形（entryArt，32 视窗）。
// pubspec 无 svg 包，用最小 SVG path 解析 + CustomPainter 绘制，不加依赖。

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

sealed class _Shape {
  const _Shape();
  Path path();
}

class _P extends _Shape {
  const _P(this.d);
  final String d;
  @override
  Path path() => parseSvgPath(d);
}

class _C extends _Shape {
  const _C(this.cx, this.cy, this.r);
  final double cx, cy, r;
  @override
  Path path() =>
      Path()..addOval(Rect.fromCircle(center: Offset(cx, cy), radius: r));
}

class _R extends _Shape {
  const _R(this.x, this.y, this.w, this.h, this.rx);
  final double x, y, w, h, rx;
  @override
  Path path() => Path()
    ..addRRect(
      RRect.fromRectAndRadius(Rect.fromLTWH(x, y, w, h), Radius.circular(rx)),
    );
}

/// 线性图标名（与 H5 glyphs 键对应）。
enum Glyph {
  vault,
  star,
  tag,
  folder,
  folderAdd,
  lock,
  sidebar,
  search,
  sort,
  plus,
  copy,
  openWebsite,
  eye,
  removeCircle,
  trash,
  more,
  back,
  empty,
  undo,
  redo,
  passwordGenerate,
  check,
  close,
  chevron,
  info,
  identity,
  globe,
  note,
  timer,
  paperclip,
}

typedef _GlyphDef = ({List<_Shape> stroke, List<_Shape> fill});

const Map<Glyph, _GlyphDef> _glyphs = {
  Glyph.vault: (
    stroke: [_R(3.5, 4.5, 17, 15, 3), _C(11.5, 12, 3), _P('M17.5 9.5v5')],
    fill: [],
  ),
  Glyph.star: (
    stroke: [
      _P(
        'm12 2.8 2.9 5.9 6.5 1-4.7 4.6 1.1 6.5-5.8-3.1-5.8 3.1 1.1-6.5-4.7-4.6 6.5-1z',
      ),
    ],
    fill: [],
  ),
  Glyph.tag: (
    stroke: [
      _P(
        'M3 4a1 1 0 0 1 1-1h6l10.4 10.4a1.4 1.4 0 0 1 0 2l-5 5a1.4 1.4 0 0 1-2 0L3 10zM7.5 7.5h.01',
      ),
    ],
    fill: [],
  ),
  Glyph.folder: (
    stroke: [
      _P(
        'M2.75 7a2 2 0 0 1 2-2H10l2 2h7.25a2 2 0 0 1 2 2v8.5a2 2 0 0 1-2 2H4.75a2 2 0 0 1-2-2z',
      ),
    ],
    fill: [],
  ),
  Glyph.folderAdd: (
    stroke: [
      _P(
        'M12 19H5a2 2 0 0 1-2-2V7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v2m-3 2v8m-4-4h8',
      ),
    ],
    fill: [],
  ),
  Glyph.lock: (
    stroke: [_R(5, 10, 14, 11, 2), _P('M8 10V7a4 4 0 0 1 8 0v3')],
    fill: [],
  ),
  Glyph.sidebar: (stroke: [_R(3, 5, 18, 14, 2.5), _P('M9 5v14')], fill: []),
  Glyph.search: (stroke: [_C(10.5, 10.5, 6), _P('m15 15 5 5')], fill: []),
  Glyph.sort: (
    stroke: [_P('M4 7h16M4 12h16M4 17h16M9 4v6m6-1v6m-5-1v6')],
    fill: [],
  ),
  Glyph.plus: (stroke: [_P('M12 5v14M5 12h14')], fill: []),
  Glyph.copy: (stroke: [_R(8, 7, 11, 14, 2), _P('M15 7V3H4v14h4')], fill: []),
  Glyph.openWebsite: (
    stroke: [_P('M11 5H5v14h14v-6m-5-8h5v5m0-5-8 8')],
    fill: [],
  ),
  Glyph.eye: (
    stroke: [_P('M2.5 12a11 11 0 0 1 19 0 11 11 0 0 1-19 0Z'), _C(12, 12, 3.2)],
    fill: [],
  ),
  Glyph.removeCircle: (stroke: [_C(12, 12, 8.75), _P('M8.5 12h7')], fill: []),
  Glyph.trash: (
    stroke: [_P('M4 7h16M9 7V4h6v3m3 0-1 13H7L6 7m4 4v5m4-5v5')],
    fill: [],
  ),
  Glyph.more: (
    stroke: [_C(5, 12, .8), _C(12, 12, .8), _C(19, 12, .8)],
    fill: [],
  ),
  Glyph.back: (stroke: [_P('m14 5-7 7 7 7')], fill: []),
  Glyph.empty: (stroke: [_P('M4 4h16v16H4zM4 14h5l1 2h4l1-2h5')], fill: []),
  Glyph.undo: (stroke: [_P('M9 7 4 12l5 5M4 12h9a5 5 0 0 1 5 5')], fill: []),
  Glyph.redo: (stroke: [_P('m15 7 5 5-5 5m5-5h-9a5 5 0 0 0-5 5')], fill: []),
  Glyph.passwordGenerate: (
    stroke: [_P('M10 9H5a2 2 0 0 0-2 2v6a2 2 0 0 0 2 2h14a2 2 0 0 0 2-2v-4')],
    fill: [
      _P('M16.5 3.5a5 5 0 0 0 5 5 5 5 0 0 0-5 5 5 5 0 0 0-5-5 5 5 0 0 0 5-5Z'),
      _C(7.5, 15, 1.25),
      _C(12, 15, 1.25),
      _C(16.5, 15, 1.25),
    ],
  ),
  Glyph.check: (stroke: [_P('m5 12 4 4L19 6')], fill: []),
  Glyph.close: (stroke: [_P('m6 6 12 12M18 6 6 18')], fill: []),
  Glyph.chevron: (stroke: [_P('m6 9 6 6 6-6')], fill: []),
  // 以下取自 H5 其他节（#icon-info 与 Object.assign(glyphs, …)）。
  Glyph.info: (stroke: [_C(12, 12, 9), _P('M12 11v5m0-8h.01')], fill: []),
  Glyph.globe: (
    stroke: [
      _C(12, 12, 8.5),
      _P('M3.5 12h17M12 3.5a13 13 0 0 1 0 17 13 13 0 0 1 0-17Z'),
    ],
    fill: [],
  ),
  Glyph.note: (
    stroke: [
      _P(
        'M5 4a1 1 0 0 1 1-1h8l5 5v12a1 1 0 0 1-1 1H6a1 1 0 0 1-1-1zM14 3v5h5M8.5 12h7m-7 4h7',
      ),
    ],
    fill: [],
  ),
  Glyph.timer: (
    stroke: [_C(12, 13, 8), _P('M9 2h6m-3 6v5l3 2m4-9 2-2')],
    fill: [],
  ),
  Glyph.paperclip: (
    stroke: [
      _P('m9 14 6.7-6.7a2 2 0 0 1 2.8 2.8l-8.1 8.1a4 4 0 0 1-5.7-5.7l9.2-9.2'),
    ],
    fill: [],
  ),
  Glyph.identity: (
    stroke: [
      _R(3, 5, 18, 14, 2),
      _C(8.5, 10, 2),
      _P('M5.5 16a3 3 0 0 1 6 0m3-6h4m-4 4h4'),
    ],
    fill: [],
  ),
};

/// 线性图标：描边 1.75（--k-icon-stroke），圆角端点；颜色默认取 IconTheme。
class GlyphIcon extends StatelessWidget {
  const GlyphIcon(
    this.glyph, {
    super.key,
    this.size,
    this.color,
    this.filled = false,
  });
  final Glyph glyph;

  /// 描边路径同时填充（H5 .favorite[aria-pressed=true] svg：fill + stroke-width 1.2）。
  final bool filled;
  final double? size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    final s = size ?? theme.size ?? 20;
    return SizedBox.square(
      dimension: s,
      child: CustomPaint(
        painter: _GlyphPainter(
          _glyphs[glyph]!,
          color ?? theme.color ?? const Color(0xFF000000),
          filled: filled,
        ),
      ),
    );
  }
}

class _GlyphPainter extends CustomPainter {
  _GlyphPainter(this.def, this.color, {this.filled = false});
  final _GlyphDef def;
  final Color color;
  final bool filled;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24, size.height / 24);
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = filled ? 1.2 : 1.75
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = color;
    final fill = Paint()..color = color;
    for (final s in def.stroke) {
      if (filled) canvas.drawPath(s.path(), fill);
      canvas.drawPath(s.path(), stroke);
    }
    for (final s in def.fill) {
      canvas.drawPath(s.path(), fill);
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
  r'[MmLlHhVvAaZzCcSsQq]|[-+]?(?:\d*\.\d+|\d+\.?)(?:[eE][-+]?\d+)?',
);
final _isCmd = RegExp(r'^[A-Za-z]$');

/// 解析 H5 用到的 SVG path 子集：M L H V A C S Q Z（含相对形式）。
Path parseSvgPath(String d) {
  final tokens = _token.allMatches(d).map((m) => m.group(0)!).toList();
  final path = Path();
  var i = 0;
  var cmd = '';
  var cur = Offset.zero;
  var start = Offset.zero;
  Offset? lastCtrl;
  double n() => double.parse(tokens[i++]);
  while (i < tokens.length) {
    if (_isCmd.hasMatch(tokens[i])) cmd = tokens[i++];
    final rel = cmd == cmd.toLowerCase();
    final base = rel ? cur : Offset.zero;
    switch (cmd.toUpperCase()) {
      case 'M':
        cur = base + Offset(n(), n());
        start = cur;
        path.moveTo(cur.dx, cur.dy);
        cmd = rel ? 'l' : 'L';
        lastCtrl = null;
      case 'L':
        cur = base + Offset(n(), n());
        path.lineTo(cur.dx, cur.dy);
        lastCtrl = null;
      case 'H':
        cur = Offset((rel ? cur.dx : 0) + n(), cur.dy);
        path.lineTo(cur.dx, cur.dy);
        lastCtrl = null;
      case 'V':
        cur = Offset(cur.dx, (rel ? cur.dy : 0) + n());
        path.lineTo(cur.dx, cur.dy);
        lastCtrl = null;
      case 'A':
        final rx = n(), ry = n(), rot = n();
        final large = n() != 0, sweep = n() != 0;
        cur = base + Offset(n(), n());
        path.arcToPoint(
          cur,
          radius: Radius.elliptical(rx, ry),
          rotation: rot,
          largeArc: large,
          clockwise: sweep,
        );
        lastCtrl = null;
      case 'C':
        final c1 = base + Offset(n(), n());
        final c2 = base + Offset(n(), n());
        cur = base + Offset(n(), n());
        path.cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, cur.dx, cur.dy);
        lastCtrl = c2;
      case 'S':
        final c1 = lastCtrl == null ? cur : cur * 2 - lastCtrl;
        final c2 = base + Offset(n(), n());
        cur = base + Offset(n(), n());
        path.cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, cur.dx, cur.dy);
        lastCtrl = c2;
      case 'Q':
        final c = base + Offset(n(), n());
        cur = base + Offset(n(), n());
        path.quadraticBezierTo(c.dx, c.dy, cur.dx, cur.dy);
        lastCtrl = null;
      case 'Z':
        path.close();
        cur = start;
        lastCtrl = null;
      default:
        throw FormatException('不支持的 SVG 命令：$cmd', d);
    }
  }
  return path;
}
