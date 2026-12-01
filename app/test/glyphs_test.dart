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

  testWidgets('命令图与全部 G2 身份图均可绘制', (tester) async {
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
