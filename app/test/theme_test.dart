import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/theme/theme.dart';
import 'package:material_ui/material_ui.dart';

double _contrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  final hi = la > lb ? la : lb, lo = la > lb ? lb : la;
  return (hi + .05) / (lo + .05);
}

void main() {
  test('Apple 平台用系统字体，其他平台用鸿蒙字体', () {
    for (final p in TargetPlatform.values) {
      final apple = p == TargetPlatform.macOS || p == TargetPlatform.iOS;
      expect(
        platformFontFamily(p),
        apple ? isNull : kHarmonyFontFamily,
        reason: p.name,
      );
    }
  });

  test('字体族用到全部文字样式，含按钮', () {
    final theme = keeluneTheme(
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

  const variants = {
    'light': (Brightness.light, false, KColors.light),
    'dark': (Brightness.dark, false, KColors.dark),
    'hc-light': (Brightness.light, true, KColors.highContrastLight),
    'hc-dark': (Brightness.dark, true, KColors.highContrastDark),
  };

  for (final MapEntry(key: name, value: (brightness, hc, colors))
      in variants.entries) {
    group(name, () {
      final theme = keeluneTheme(brightness: brightness, highContrast: hc);

      test('颜色角色取自生成的 token', () {
        expect(theme.colorScheme.primary, colors.primary);
        expect(theme.colorScheme.surface, colors.surface);
        expect(theme.colorScheme.onSurface, colors.onSurface);
        expect(theme.colorScheme.primaryContainer, colors.primaryContainer);
        expect(theme.scaffoldBackgroundColor, colors.container);
        expect(theme.extension<KeeluneTokens>()!.colors, same(colors));
      });

      test('文字对比度不低于 WCAG AA', () {
        final c = colors;
        final pairs = {
          'onSurface/surface': (c.onSurface, c.surface),
          'onSurfaceVariant/container': (c.onSurfaceVariant, c.container),
          'onPrimary/primary': (c.onPrimary, c.primary),
          'onPrimaryContainer/primaryContainer': (
            c.onPrimaryContainer,
            c.primaryContainer,
          ),
          'error/surface': (c.error, c.surface),
          'onTealC/tealC': (c.onTealC, c.tealC),
          'onRoseC/roseC': (c.onRoseC, c.roseC),
          'onOrangeC/orangeC': (c.onOrangeC, c.orangeC),
        };
        for (final MapEntry(key: label, value: (fg, bg)) in pairs.entries) {
          expect(_contrast(fg, bg), greaterThanOrEqualTo(4.5), reason: label);
        }
      });
    });
  }

  test('字号、字重、圆角只用刻度值', () {
    final theme = keeluneTheme(brightness: Brightness.light);
    final sizes = {
      KH5Type.caption,
      KH5Type.secondary,
      KH5Type.body,
      KH5Type.subtitle,
      KH5Type.title,
      KH5Type.display,
    };
    final weights = {KH5Type.regular, KH5Type.medium, KH5Type.semibold};
    final t = theme.textTheme;
    for (final style in [
      t.displaySmall,
      t.headlineSmall,
      t.titleMedium,
      t.titleSmall,
      t.bodyLarge,
      t.bodyMedium,
      t.bodySmall,
      t.labelLarge,
      t.labelMedium,
      t.labelSmall,
    ]) {
      expect(sizes, contains(style!.fontSize));
      expect(weights, contains(style.fontWeight));
    }
  });
}
