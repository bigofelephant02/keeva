import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/ui/glyphs.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('登录首字取首个字母或数字，保留组合音标', () {
    for (final (title, initial) in [
      ('Atlas', 'A'),
      ('云端邮箱', '云'),
      ('1Password', '1'),
      (' 🚀-a\u0301', 'A\u0301'),
      ('---', ''),
      ('', ''),
    ]) {
      expect(entryMonogram(title), initial);
    }
  });

  test('圆弧标志仅占一位，可与坐标相邻', () {
    final compact = parseSvgPath('M2 3A4 5 30 0110 8a3 4 0 10.5-2');
    final spaced = parseSvgPath('M2 3A4 5 30 0 1 10 8a3 4 0 1 0 .5 -2');
    final a = compact.computeMetrics().single;
    final b = spaced.computeMetrics().single;
    expect(a.length, b.length);
    for (final fraction in [0.25, 0.5, 0.75, 1.0]) {
      expect(
        a.getTangentForOffset(a.length * fraction)!.position,
        b.getTangentForOffset(b.length * fraction)!.position,
      );
    }
  });

  test('平滑二次曲线只反射相邻的二次控制点', () {
    final smooth = parseSvgPath(
      'M0 0 Q1 2 4 0 t4 0 T12 0 C13 3 14 3 16 0 t4 0',
    );
    final explicit = parseSvgPath(
      'M0 0 Q1 2 4 0 Q7 -2 8 0 Q9 2 12 0 C13 3 14 3 16 0 Q16 0 20 0',
    );
    final a = smooth.computeMetrics().single,
        b = explicit.computeMetrics().single;
    expect(a.length, closeTo(b.length, 0.001));
    for (final fraction in [0.25, 0.5, 0.75]) {
      expect(
        a.getTangentForOffset(a.length * fraction)!.position,
        b.getTangentForOffset(b.length * fraction)!.position,
      );
    }
  });

  testWidgets('显示命令保留线宽，密码身份图保留锁孔', (tester) async {
    const ink = Color(0x809B331C);
    const eye = GlyphIcon(Glyph.eye, color: ink);
    const lock = IdentityGlyphIcon(IdentityGlyph.lock, color: ink);
    await tester.pumpWidget(
      const MaterialApp(home: Row(children: [eye, lock])),
    );
    expect(
      find.byWidget(eye),
      paints..path(style: PaintingStyle.stroke, strokeWidth: 1.5, color: ink),
    );
    expect(
      find.byWidget(lock),
      paints..path(
        style: PaintingStyle.fill,
        color: ink,
        includes: [const Offset(5, 16)],
        excludes: [const Offset(12, 14)],
      ),
    );
  });

  testWidgets('全部动作图和身份图均可绘制', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Wrap(
          children: [
            for (final glyph in Glyph.values) GlyphIcon(glyph),
            for (final glyph in IdentityGlyph.values) IdentityGlyphIcon(glyph),
          ],
        ),
      ),
    );
    expect(
      find.byType(IdentityGlyphIcon),
      findsNWidgets(IdentityGlyph.values.length),
    );
    expect(tester.takeException(), isNull);
  });
}
