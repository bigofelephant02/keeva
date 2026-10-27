import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/keelune_theme.dart';

void main() {
  test('high contrast raises secondary contrast and input border width', () {
    for (final brightness in [Brightness.light, Brightness.dark]) {
      final normal = KeepluneTheme.create(brightness);
      final high = KeepluneTheme.create(brightness, highContrast: true);
      expect(high.colorScheme.onSurfaceVariant,
          isNot(normal.colorScheme.onSurfaceVariant));
      expect(
        high.inputDecorationTheme.enabledBorder!.borderSide.width,
        greaterThan(normal.inputDecorationTheme.enabledBorder!.borderSide.width),
      );
      expect(high.colorScheme.outline, isNot(normal.colorScheme.outline));
    }
  });
}
