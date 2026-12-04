import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/theme/theme.dart';
import 'package:keelune/ui/glyphs.dart';
import 'package:keelune/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

Widget _host(Widget child, TargetPlatform platform) => MaterialApp(
  theme: keeluneTheme(
    brightness: Brightness.light,
    surfaceMaterial: KSurfaceMaterial.standard,
  ).copyWith(platform: platform),
  home: Scaffold(body: Center(child: child)),
);

Finder _face(Finder button) => find.descendant(
  of: button,
  matching: find.byKey(const Key('k-action-surface')),
);

void main() {
  for (final platform in [TargetPlatform.macOS, TargetPlatform.iOS]) {
    testWidgets('$platform 的小按钮保留完整热区', (t) async {
      var activations = 0;
      await t.pumpWidget(
        _host(
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final style in [
                KIconActionStyle.generatorResult,
                KIconActionStyle.frostedClose,
              ])
                KIconAction(
                  key: ValueKey(style),
                  label: style.name,
                  glyph: Glyph.close,
                  style: style,
                  onPressed: () => activations++,
                ),
              KButton(
                '新建',
                layout: KButtonLayout.compact,
                onPressed: () => activations++,
              ),
              KFileButton(
                label: '合成.key',
                actionLabel: '更换合成文件',
                identityGlyph: IdentityGlyph.lock,
                onPressed: () => activations++,
              ),
            ],
          ),
          platform,
        ),
      );
      final file = find.byType(KFileButton);
      final ui = KUi.of(t.element(file));
      final target = ui.metrics.target;
      for (final style in [
        KIconActionStyle.generatorResult,
        KIconActionStyle.frostedClose,
      ]) {
        final button = find.byKey(ValueKey(style));
        expect(t.getSize(button), Size.square(target));
        final face = _face(button);
        if (ui.touch) {
          expect(t.getSize(face), Size.square(target));
        } else {
          expect(t.getSize(face).width, lessThan(target));
        }
        expect(t.getCenter(face), t.getCenter(button));
        await t.tapAt(t.getTopLeft(button) + const Offset(1, 1));
      }
      final compact = find.byType(KButton);
      expect(t.getSize(compact).height, target);
      expect(t.getSize(_face(compact)).height, lessThan(target));
      await t.tapAt(t.getTopLeft(compact) + const Offset(1, 1));
      expect(activations, 3);
      expect(t.getSize(file).height, target);
      expect(
        t.getTopLeft(find.byType(IdentityGlyphIcon)).dx - t.getTopLeft(file).dx,
        KControlShared.fileButtonPadH,
      );
      final fileFace =
          t.widget<DecoratedBox>(_face(file)).decoration as BoxDecoration;
      expect(fileFace.borderRadius, BorderRadius.circular(KRadius.control));
    });
  }

  testWidgets('关闭按钮悬停时使用表面前景色', (t) async {
    await t.pumpWidget(
      _host(
        KIconAction(
          label: '关闭',
          glyph: Glyph.close,
          style: KIconActionStyle.frostedClose,
          onPressed: () {},
        ),
        TargetPlatform.macOS,
      ),
    );
    final button = find.byType(KIconAction);
    final colors = KUi.of(t.element(button)).colors;
    expect(
      t.widget<GlyphIcon>(find.byType(GlyphIcon)).color,
      colors.onSurfaceVariant,
    );
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(t.getCenter(button));
    await t.pump();
    expect(t.widget<GlyphIcon>(find.byType(GlyphIcon)).color, colors.onSurface);
  });

  testWidgets('换行按钮在文字上下保留内边距', (t) async {
    const label = '保存并关闭\n合成条目';
    await t.pumpWidget(
      _host(
        KButton(label, layout: KButtonLayout.confirmation, onPressed: () {}),
        TargetPlatform.macOS,
      ),
    );
    final text = t.getRect(find.text(label));
    final button = find.byType(KButton);
    final bounds = t.getRect(button);
    final ui = KUi.of(t.element(button));
    expect(text.top - bounds.top, greaterThanOrEqualTo(ui.metrics.buttonPadV));
    expect(
      bounds.bottom - text.bottom,
      greaterThanOrEqualTo(ui.metrics.buttonPadV),
    );
    expect(text.left - bounds.left, greaterThanOrEqualTo(KSpace.lg));
    final face =
        t.widget<DecoratedBox>(_face(button)).decoration as BoxDecoration;
    expect(face.borderRadius, BorderRadius.circular(KRadius.pill));
  });
}
