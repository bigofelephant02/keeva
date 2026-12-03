// 浮动提示共享组件的布局关系测试（docs/dev/testing.md「设计规范检查」）。

import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/theme/theme.dart';
import 'package:keelune/ui/glyphs.dart';
import 'package:keelune/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

Widget _host({
  TargetPlatform platform = TargetPlatform.macOS,
  VoidCallback? undo,
  Duration? clearAfter,
  double textScale = 1,
  Brightness brightness = Brightness.light,
  KSurfaceMaterial material = KSurfaceMaterial.liquid,
  bool contrast = false,
}) => MaterialApp(
  theme: keeluneTheme(
    brightness: brightness,
    surfaceMaterial: material,
    highContrast: contrast,
  ).copyWith(platform: platform),
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(
      textScaler: TextScaler.linear(textScale),
      highContrast: contrast,
    ),
    child: child!,
  ),
  home: Scaffold(
    body: Builder(
      builder: (context) => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextButton(
              key: const Key('a'),
              onPressed: () => KStatusToast.show(
                context,
                '第一条',
                clearAfter: clearAfter,
                action: undo == null ? null : (label: '撤销', onPressed: undo),
              ),
              child: const Text('a'),
            ),
            TextButton(
              key: const Key('b'),
              onPressed: () => KStatusToast.show(
                context,
                '第二条，很长很长很长很长很长很长很长很长很长很长很长很长很长很长很长很长很长很长',
              ),
              child: const Text('b'),
            ),
          ],
        ),
      ),
    ),
  ),
);

void main() {
  for (final platform in [TargetPlatform.iOS, TargetPlatform.macOS]) {
    testWidgets('浮动提示跟随平台安全区，显示和消失都保持表单位置 $platform', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(390, 844);
      t.view.padding = const FakeViewPadding(top: 44);
      t.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(t.view.reset);
      await t.pumpWidget(_host(platform: platform));
      final trigger = find.byKey(const Key('a'));
      final before = t.getRect(trigger);
      await t.tap(trigger);
      await t.pumpAndSettle();
      final toast = t.getRect(find.byKey(const Key('k-toast')));
      expect(t.getRect(trigger), before);
      expect(toast.bottom, closeTo(844 - 300 - KSpace.lg, 1));
      await t.pump(const Duration(seconds: 6));
      await t.pumpAndSettle();
      expect(find.byType(KStatusToast), findsNothing);
      expect(t.getRect(trigger), before);
    });
  }

  testWidgets('有撤销的通知可以点击一次并单独收起', (t) async {
    var calls = 0;
    await t.pumpWidget(_host(undo: () => calls++));
    await t.tap(find.byKey(const Key('a')));
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 6));
    final button = t.widget<KButton>(find.byType(KButton));
    expect(button.kind, KButtonKind.tonal);
    expect(button.capsule, isTrue);
    await t.tap(find.text('撤销'));
    await t.pumpAndSettle();
    expect(calls, 1);
    expect(find.byType(KStatusToast), findsNothing);
  });

  testWidgets('浮动提示：限宽、新一条替换旧一条、图标与首行文字居中对齐', (t) async {
    t.view.physicalSize = const Size(1200, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(_host());
    await t.tap(find.byKey(const Key('a')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('b')));
    await t.pumpAndSettle();
    expect(find.byType(KStatusToast), findsOneWidget, reason: '只显示最新一条');
    expect(find.text('第一条'), findsNothing);
    final box = t.getRect(find.byKey(const Key('k-toast')));
    expect(box.width, lessThanOrEqualTo(KLayout.toastMax));
    final icon = t.getRect(find.byKey(const Key('k-toast-icon')));
    final text = t.getRect(find.byKey(const Key('k-toast-text')));
    expect(icon.left - box.left, KControlShared.toastPadH);
    expect(text.left - icon.right, KControlShared.toastGap);
    expect(
      icon.center.dy,
      closeTo(text.top + KTypeScale.pointer.control.line / 2, 1),
    );
  });

  testWidgets('倒计时按期限更新，替换和到期均停止计时', (t) async {
    await t.pumpWidget(_host(clearAfter: const Duration(milliseconds: 2500)));
    final a = find.byKey(const Key('a'));
    final countdown = find.byKey(const Key('k-toast-countdown'));
    await t.tap(a);
    await t.pump();
    expect(t.widget<Text>(countdown).data, '3 秒后清除');
    expect(
      t.widget<Text>(countdown).style!.fontFeatures,
      contains(const FontFeature.tabularFigures()),
    );
    await t.pump(const Duration(milliseconds: 500));
    expect(t.widget<Text>(countdown).data, '2 秒后清除');
    await t.pump(const Duration(seconds: 1));
    expect(t.widget<Text>(countdown).data, '1 秒后清除');
    await t.pump(const Duration(seconds: 1));
    expect(countdown, findsNothing);
    expect(find.byType(KStatusToast), findsOneWidget);
    await t.tap(a);
    await t.pump();
    expect(countdown, findsOneWidget);
    await t.tap(find.byKey(const Key('b')));
    await t.pump();
    expect(countdown, findsNothing);
    await t.pump(KDurations.toast);
    expect(find.byType(KStatusToast), findsNothing);
  });

  testWidgets('无操作提示允许点击后面的内容', (t) async {
    var calls = 0;
    await t.pumpWidget(
      MaterialApp(
        theme: keeluneTheme(brightness: Brightness.light),
        home: Builder(
          builder: (context) => GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              calls++;
              KStatusToast.show(context, '已复制');
            },
            child: const SizedBox.expand(),
          ),
        ),
      ),
    );
    await t.tapAt(const Offset(30, 30));
    await t.pump();
    await t.tapAt(t.getCenter(find.byType(KStatusToast)));
    await t.pump();
    expect(calls, 2);
    await t.pump(KDurations.toast);
  });

  for (final brightness in Brightness.values) {
    testWidgets('语义徽标和提示表面跟随 $brightness 主题', (t) async {
      for (final (material, contrast) in [
        (KSurfaceMaterial.standard, false),
        (KSurfaceMaterial.liquid, false),
        (KSurfaceMaterial.liquid, true),
      ]) {
        await t.pumpWidget(
          _host(brightness: brightness, material: material, contrast: contrast),
        );
        await t.pumpAndSettle();
        final context = t.element(find.byKey(const Key('a')));
        final c = KeeluneTokens.of(context).colors;
        for (final (tone, glyph, fill, ink) in [
          (
            KToastTone.info,
            Glyph.info,
            c.primaryContainer,
            contrast ? c.onPrimaryContainer : c.primary,
          ),
          (
            KToastTone.success,
            Glyph.check,
            c.tealC,
            contrast ? c.onTealC : c.teal,
          ),
          (
            KToastTone.error,
            Glyph.info,
            c.errorContainer,
            contrast ? c.onErrorContainer : c.error,
          ),
        ]) {
          KStatusToast.show(context, '通知', tone: tone);
          await t.pump();
          final badge = find.byKey(const Key('k-toast-icon'));
          final badgeDecoration =
              t.widget<Container>(badge).decoration! as BoxDecoration;
          expect(badgeDecoration.shape, BoxShape.circle);
          expect(badgeDecoration.color, fill);
          final icon = t.widget<GlyphIcon>(
            find.descendant(of: badge, matching: find.byType(GlyphIcon)),
          );
          expect((icon.glyph, icon.color), (glyph, ink));
          expect(
            t.widget<Text>(find.byKey(const Key('k-toast-text'))).style!.color,
            c.onSurface,
          );
          final toast = find.byType(KStatusToast);
          expect(
            find.descendant(of: toast, matching: find.byType(BackdropFilter)),
            material == KSurfaceMaterial.liquid && !contrast
                ? findsOneWidget
                : findsNothing,
          );
          if (contrast || material == KSurfaceMaterial.standard) {
            final box =
                t
                        .widget<DecoratedBox>(
                          find
                              .descendant(
                                of: toast,
                                matching: find.byType(DecoratedBox),
                              )
                              .first,
                        )
                        .decoration
                    as BoxDecoration;
            expect(box.color, c.surface);
            expect(
              (box.border! as Border).top.color,
              contrast ? c.outlineStrong : c.outline,
            );
            if (contrast) expect(box.boxShadow, isNull);
          }
        }
        KStatusToast.dismiss(context);
        await t.pump();
      }
    });
  }

  testWidgets('长字段和倒计时在窄窗口放大后保持可见', (t) async {
    t.view.physicalSize = const Size(320, 560);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(_host(textScale: 1.3));
    final context = t.element(find.byKey(const Key('a')));
    KStatusToast.show(
      context,
      '已复制历史版本 · 「为合成测试设置的很长很长很长很长很长的字段名称」',
      tone: KToastTone.success,
      clearAfter: const Duration(seconds: 30),
    );
    await t.pump();
    final box = t.getRect(find.byType(KStatusToast));
    final text = t.getRect(find.byKey(const Key('k-toast-text')));
    final countdown = t.getRect(find.byKey(const Key('k-toast-countdown')));
    expect(text.bottom, lessThanOrEqualTo(countdown.top));
    expect(box.contains(text.bottomRight), isTrue);
    expect(box.contains(countdown.bottomRight), isTrue);
    expect(t.takeException(), isNull);
    await t.pump(KDurations.toast);
  });

  testWidgets('浮动提示：窄窗口两侧留边，不贴边', (t) async {
    t.view.physicalSize = const Size(360, 700);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(_host());
    await t.tap(find.byKey(const Key('b')));
    await t.pumpAndSettle();
    final box = t.getRect(find.byKey(const Key('k-toast')));
    expect(box.left, greaterThanOrEqualTo(KSpace.lg));
    expect(360 - box.right, greaterThanOrEqualTo(KSpace.lg));
  });
}
