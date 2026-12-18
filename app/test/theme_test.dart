import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/theme/theme.dart';
import 'package:keeva/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

double _contrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  final hi = la > lb ? la : lb, lo = la > lb ? lb : la;
  return (hi + .05) / (lo + .05);
}

void main() {
  test('Apple 平台用系统字体，其他平台用随包西文 MiSansLatin 与中文回退 MiSans10k', () {
    for (final p in TargetPlatform.values) {
      final apple = p == TargetPlatform.macOS || p == TargetPlatform.iOS;
      expect(
        platformFontFamily(p),
        apple ? isNull : kBundledLatinFontFamily,
        reason: p.name,
      );
      final fallback = platformFontFallback(p);
      expect(fallback, apple ? isNull : isNotEmpty, reason: p.name);
      if (!apple) {
        expect(fallback!.first, kBundledFontFamily, reason: p.name);
      }
    }
  });

  test('字体族用到全部文字样式，含按钮', () {
    final theme = keevaTheme(
      brightness: Brightness.light,
      highContrast: false,
      fontFamily: 'F',
      fontFamilyFallback: const ['G'],
    );
    final styles = {
      'bodyMedium': theme.textTheme.bodyMedium,
      'labelLarge': theme.textTheme.labelLarge,
      'filledButton': theme.filledButtonTheme.style!.textStyle!.resolve({}),
      'textButton': theme.textButtonTheme.style!.textStyle!.resolve({}),
    };
    for (final MapEntry(key: name, value: s) in styles.entries) {
      expect(s!.fontFamily, 'F', reason: name);
      expect(s.fontFamilyFallback, ['G'], reason: name);
    }
  });

  test('默认使用液态材质和 MingCute 身份图标', () {
    final tokens = keevaTheme(brightness: Brightness.light)
        .extension<KeevaTokens>()!;
    expect(tokens.surfaceMaterial, KSurfaceMaterial.liquid);
    expect(tokens.iconPack, KIconPack.mingcute);
    final changed = tokens.copyWith(
      surfaceMaterial: KSurfaceMaterial.standard,
      iconPack: KIconPack.solar,
    );
    expect(changed.colors, same(tokens.colors));
    expect(changed.surfaceMaterial, KSurfaceMaterial.standard);
    expect(changed.iconPack, KIconPack.solar);
  });

  testWidgets('液态表面只在圆角裁剪内模糊，标准材质与增强对比使用实色', (tester) async {
    for (final brightness in Brightness.values) {
      for (final (material, highContrast) in [
        (KSurfaceMaterial.liquid, false),
        (KSurfaceMaterial.standard, false),
        (KSurfaceMaterial.liquid, true),
      ]) {
        final liquid = material == KSurfaceMaterial.liquid && !highContrast;
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: MediaQuery(
              data: MediaQueryData(highContrast: highContrast),
              child: Theme(
                data: keevaTheme(
                  brightness: brightness,
                  highContrast: highContrast,
                  surfaceMaterial: material,
                  iconPack: KIconPack.phosphor,
                ),
                child: KAmbientCanvas(
                  child: Column(
                    children: [
                      for (final kind in KGlassKind.values)
                        KGlassSurface(
                          kind: kind,
                          child: const SizedBox(width: 100, height: 44),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        final ui = KUi.of(tester.element(find.byType(KAmbientCanvas)));
        expect(ui.liquid, liquid);
        expect(ui.iconPack, KIconPack.phosphor);
        expect(
          ui.liquidTone,
          brightness == Brightness.light ? KLiquidTone.light : KLiquidTone.dark,
        );
        for (final kind in KGlassKind.values) {
          final surface = find.byWidgetPredicate(
            (w) => w is KGlassSurface && w.kind == kind,
          );
          final clip = find.descendant(
            of: surface,
            matching: find.byType(ClipRRect),
          );
          expect(clip, findsOneWidget);
          expect(
            find.descendant(of: clip, matching: find.byType(BackdropFilter)),
            liquid ? findsOneWidget : findsNothing,
          );
          final base = ui.colors.surface;
          if (liquid) {
            final fill = tester.widget<ColoredBox>(
              find.descendant(of: clip, matching: find.byType(ColoredBox)),
            );
            final alpha = switch (kind) {
              KGlassKind.card => ui.liquidTone.main,
              KGlassKind.menu => ui.liquidTone.menu,
              KGlassKind.toast => ui.liquidTone.toast,
              KGlassKind.dialog => ui.liquidTone.dialog,
            };
            expect(fill.color, ui.colors.glassSurface.withValues(alpha: alpha));
          } else {
            final fill = tester.widget<DecoratedBox>(
              find.descendant(of: surface, matching: find.byType(DecoratedBox)),
            );
            final decoration = fill.decoration as BoxDecoration;
            expect(decoration.color, base);
            if (kind == KGlassKind.toast) {
              expect(
                decoration.border,
                Border.all(
                  color: highContrast
                      ? ui.colors.outlineStrong
                      : ui.colors.outline,
                  width: highContrast ? KStroke.progress : KStroke.border,
                ),
              );
            }
          }
        }
      }
    }
  });

  const variants = {
    'ocean-light': (Brightness.light, KColorStyle.ocean, false, KColors.light),
    'ocean-dark': (Brightness.dark, KColorStyle.ocean, false, KColors.dark),
    'violet-light': (
      Brightness.light,
      KColorStyle.violet,
      false,
      KColors.violetLight,
    ),
    'violet-dark': (
      Brightness.dark,
      KColorStyle.violet,
      false,
      KColors.violetDark,
    ),
    'emerald-light': (
      Brightness.light,
      KColorStyle.emerald,
      false,
      KColors.emeraldLight,
    ),
    'emerald-dark': (
      Brightness.dark,
      KColorStyle.emerald,
      false,
      KColors.emeraldDark,
    ),
    'terracotta-light': (
      Brightness.light,
      KColorStyle.terracotta,
      false,
      KColors.terracottaLight,
    ),
    'terracotta-dark': (
      Brightness.dark,
      KColorStyle.terracotta,
      false,
      KColors.terracottaDark,
    ),
    'amber-light': (
      Brightness.light,
      KColorStyle.amber,
      false,
      KColors.amberLight,
    ),
    'amber-dark': (
      Brightness.dark,
      KColorStyle.amber,
      false,
      KColors.amberDark,
    ),
    'berry-light': (
      Brightness.light,
      KColorStyle.berry,
      false,
      KColors.berryLight,
    ),
    'berry-dark': (
      Brightness.dark,
      KColorStyle.berry,
      false,
      KColors.berryDark,
    ),
    'hc-light': (
      Brightness.light,
      KColorStyle.ocean,
      true,
      KColors.highContrastLight,
    ),
    'hc-dark': (
      Brightness.dark,
      KColorStyle.ocean,
      true,
      KColors.highContrastDark,
    ),
  };

  for (final MapEntry(key: name, value: (brightness, style, hc, colors))
      in variants.entries) {
    group(name, () {
      final theme = keevaTheme(
        brightness: brightness,
        highContrast: hc,
        style: style,
      );

      if (brightness == Brightness.dark && !hc) {
        test('深色玻璃投影沉底且文字保持 AA 对比', () {
          expect(colors.shadowTint.computeLuminance(), lessThan(0.05));
          expect(colors.shadowNeutral.computeLuminance(), lessThan(0.05));
          for (final background in [colors.glassSurface, colors.glassInput]) {
            for (final foreground in [
              colors.onSurface,
              colors.onSurfaceVariant,
            ]) {
              expect(
                _contrast(foreground, background),
                greaterThanOrEqualTo(4.5),
              );
            }
          }
          if (const [
            KColorStyle.terracotta,
            KColorStyle.amber,
            KColorStyle.berry,
          ].contains(style)) {
            expect(
              colors.workspaceHighlight.r,
              greaterThan(colors.workspaceHighlight.b),
            );
          }
        });

        testWidgets('深色液态主按钮顶光不倒反', (tester) async {
          for (final (label, kind, invertOnHover) in [
            ('解锁', KButtonKind.primary, false),
            ('新建', KButtonKind.tonal, true),
          ]) {
            await tester.pumpWidget(
              MaterialApp(
                theme: theme,
                home: Scaffold(
                  body: Center(
                    child: KButton(
                      label,
                      kind: kind,
                      invertOnHover: invertOnHover,
                      onPressed: () {},
                    ),
                  ),
                ),
              ),
            );
            final face = tester.widget<DecoratedBox>(
              find.byKey(const Key('k-action-surface')),
            );
            final decoration = face.decoration as BoxDecoration;
            final gradient = decoration.gradient! as LinearGradient;
            expect(
              gradient.colors.first.computeLuminance(),
              greaterThanOrEqualTo(gradient.colors.last.computeLuminance()),
              reason: label,
            );
            expect(
              decoration.boxShadow!.single.color.computeLuminance(),
              lessThan(0.05),
              reason: label,
            );
          }
        });
      }

      test('颜色角色取自生成的 token', () {
        expect(theme.colorScheme.primary, colors.primary);
        expect(theme.colorScheme.surface, colors.surface);
        expect(theme.colorScheme.onSurface, colors.onSurface);
        expect(theme.colorScheme.primaryContainer, colors.primaryContainer);
        expect(theme.scaffoldBackgroundColor, colors.container);
        expect(theme.extension<KeevaTokens>()!.colors, same(colors));
      });

      test('文字对比度不低于 WCAG AA', () {
        final c = colors;
        final pairs = {
          'onSurface/surface': (c.onSurface, c.surface),
          'onSurfaceVariant/surface': (c.onSurfaceVariant, c.surface),
          'onSurfaceVariant/container': (c.onSurfaceVariant, c.container),
          'onSurfaceVariant/containerHigh': (
            c.onSurfaceVariant,
            c.containerHigh,
          ),
          'onPrimary/primary': (c.onPrimary, c.primary),
          'onPrimary/pressed primary': (
            c.onPrimary,
            Color.alphaBlend(
              c.onPrimary.withValues(alpha: KStateOpacity.pressed),
              c.primary,
            ),
          ),
          'onPrimaryContainer/primaryContainer': (
            c.onPrimaryContainer,
            c.primaryContainer,
          ),
          'primary/container': (c.primary, c.container),
          'primary/containerHigh': (c.primary, c.containerHigh),
          'error/surface': (c.error, c.surface),
          'onError/error': (theme.colorScheme.onError, theme.colorScheme.error),
          'onErrorContainer/errorContainer': (
            c.onErrorContainer,
            c.errorContainer,
          ),
          'onInverse/inverse': (c.onInverse, c.inverse),
          'onBlueC/blueC': (c.onBlueC, c.blueC),
          'onTealC/tealC': (c.onTealC, c.tealC),
          'onRoseC/roseC': (c.onRoseC, c.roseC),
          'onOrangeC/orangeC': (c.onOrangeC, c.orangeC),
          'onNeutralC/neutralC': (c.onNeutralC, c.neutralC),
        };
        for (final MapEntry(key: label, value: (fg, bg)) in pairs.entries) {
          expect(_contrast(fg, bg), greaterThanOrEqualTo(4.5), reason: label);
        }
      });

      test('收藏图标和控件边界的对比度至少为 3:1', () {
        final c = colors;
        final pairs = {
          'favorite/surface': (c.favorite, c.surface),
          'favorite/primaryContainer': (c.favorite, c.primaryContainer),
          'favorite/favoriteContainer': (c.favorite, c.favoriteContainer),
          'outlineStrong/surface': (c.outlineStrong, c.surface),
          'outlineStrong/container': (c.outlineStrong, c.container),
        };
        for (final MapEntry(key: label, value: (fg, bg)) in pairs.entries) {
          expect(_contrast(fg, bg), greaterThanOrEqualTo(3), reason: label);
        }
      });
    });
  }

  test('系统增强对比配色与当前配色风格独立', () {
    for (final brightness in Brightness.values) {
      final colors = keevaColors(brightness: brightness, highContrast: true);
      for (final style in KColorStyle.values) {
        expect(
          keevaColors(brightness: brightness, highContrast: true, style: style),
          same(colors),
          reason: style.name,
        );
      }
      expect(colors.outlineStrong, colors.outline);
    }
  });

  test('默认排版和控件使用生成的设计令牌', () {
    final theme = keevaTheme(
      brightness: Brightness.light,
      platform: TargetPlatform.macOS,
    );
    const type = KTypeScale.pointer;
    final t = theme.textTheme;
    for (final (style, role) in [
      (t.displaySmall!, KTypeTokens.pageTitle),
      (t.headlineSmall!, KTypeTokens.dialogTitle),
      (t.titleMedium!, KTypeTokens.workspaceHeading),
      (t.titleSmall!, KTypeTokens.workspaceVaultTitle),
      (t.bodyLarge!, type.body),
      (t.bodyMedium!, type.body),
      (t.bodySmall!, type.caption),
      (t.labelLarge!, KTypeTokens.confirmSubject),
      (t.labelMedium!, type.control),
      (t.labelSmall!, type.fieldLabel),
    ]) {
      expect(style.fontSize, role.size);
      expect(style.fontWeight, role.weight);
      expect(style.height, role.line / role.size);
    }
    final input = theme.inputDecorationTheme;
    expect(
      (input.border! as OutlineInputBorder).borderRadius,
      BorderRadius.circular(KRadius.control),
    );
    expect(input.focusedBorder!.borderSide.width, KStroke.focus);
    final button = theme.filledButtonTheme.style!;
    expect(
      button.minimumSize!.resolve({})!.height,
      KControlMetrics.pointer.target,
    );
    expect(theme.iconTheme.size, KIconSize.md);
  });

  test('触屏平台使用 KTypeScale.touch 与触屏命中高度', () {
    final theme = keevaTheme(
      brightness: Brightness.light,
      platform: TargetPlatform.android,
    );
    const type = KTypeScale.touch;
    final t = theme.textTheme;
    expect(t.bodyMedium!.fontSize, type.body.size);
    expect(t.labelMedium!.fontSize, type.control.size);
    expect(t.labelSmall!.fontSize, type.fieldLabel.size);
    expect(
      theme.filledButtonTheme.style!.minimumSize!.resolve({})!.height,
      KControlMetrics.touch.target,
    );
  });

  testWidgets('KAmbientCanvas 背景层独立 RepaintBoundary，前台更新不触发背景重绘', (
    tester,
  ) async {
    final counter = ValueNotifier<int>(0);
    addTearDown(counter.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: keevaTheme(brightness: Brightness.light),
        home: Scaffold(
          body: KAmbientCanvas.workspace(
            child: Center(
              child: ValueListenableBuilder<int>(
                valueListenable: counter,
                builder: (_, v, _) => Text('tick $v'),
              ),
            ),
          ),
        ),
      ),
    );
    final renderPaint = tester.renderObject<RenderCustomPaint>(
      find
          .descendant(
            of: find.byType(KAmbientCanvas),
            matching: find.byType(CustomPaint),
          )
          .first,
    );
    final spy = _CountingCustomPainter(renderPaint.painter!);
    renderPaint.painter = spy;
    await tester.pump();
    spy.paints = 0;

    for (var i = 1; i <= 20; i++) {
      counter.value = i;
      await tester.pump();
    }
    expect(spy.paints, 0);
  });

  testWidgets('Android 窄屏 KInputSurface 选择工具栏不依赖 MaterialIcons 字体', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final controller = TextEditingController(text: 'hello world');
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: keevaTheme(
          brightness: Brightness.light,
          platform: TargetPlatform.android,
        ),
        home: Scaffold(
          body: Center(
            child: KInputSurface(
              key: const Key('android-toolbar-field'),
              controller: controller,
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byType(EditableText));
    await tester.pump();
    final field = tester.state<EditableTextState>(find.byType(EditableText));
    controller.selection = const TextSelection(baseOffset: 0, extentOffset: 5);
    await tester.pump();
    field.showToolbar();
    await tester.pumpAndSettle();

    final materialIcons = tester
        .widgetList<Text>(find.byType(Text))
        .where((w) => w.style?.fontFamily == 'MaterialIcons')
        .toList();
    expect(materialIcons, isEmpty);
    expect(find.byType(TextSelectionToolbarTextButton), findsWidgets);
  });
}

class _CountingCustomPainter extends CustomPainter {
  _CountingCustomPainter(this.inner);
  final CustomPainter inner;
  int paints = 0;

  @override
  void paint(Canvas canvas, Size size) {
    paints++;
    inner.paint(canvas, size);
  }

  @override
  bool shouldRepaint(_CountingCustomPainter oldDelegate) =>
      inner.shouldRepaint(oldDelegate.inner);
}
