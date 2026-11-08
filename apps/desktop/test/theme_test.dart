import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/keelune_theme.dart';
import 'package:keeplune/entry_theme.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

double contrastRatio(Color foreground, Color background) {
  final a = foreground.computeLuminance() + .05;
  final b = background.computeLuminance() + .05;
  return a > b ? a / b : b / a;
}

void main() {
  testWidgets('Linux uses desktop metrics with its own input platform', (tester) async {
    final mac = KeepluneTheme.create(
      Brightness.dark,
      platform: TargetPlatform.macOS,
      colorway: KColorway.slateDraft,
    );
    await tester.pumpWidget(MaterialApp(
      theme: KeepluneTheme.create(Brightness.dark, platform: TargetPlatform.linux),
      home: Builder(builder: (context) {
        final workspace = KeepluneTheme.workspace(context);
        expect(workspace.platform, TargetPlatform.linux);
        expect(workspace.colorScheme, mac.colorScheme);
        expect(workspace.extension<KDesign>()?.profile, KProfile.desktop);
        expect(entryTheme(context).platform, TargetPlatform.linux);
        return const SizedBox.shrink();
      }),
    ));
  });

  testWidgets('window and entry routes share the slate palette', (tester) async {
    for (final platform in [
      TargetPlatform.macOS,
      TargetPlatform.linux,
      TargetPlatform.android,
    ]) {
      for (final brightness in Brightness.values) {
        final theme = KeepluneTheme.create(brightness, platform: platform);
        await tester.pumpWidget(MaterialApp(
          theme: theme,
          darkTheme: theme,
          themeAnimationDuration: Duration.zero,
          themeMode: brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
          home: Builder(builder: (context) {
            expect(KDesign.of(context).colorway, KColorway.slateDraft);
            final entry = entryTheme(context);
            expect(entry.platform, platform);
            expect(entry.extension<KDesign>()?.colorway, KColorway.slateDraft);
            expect(entry.extension<KDesign>()?.selection,
                KeepluneTheme.workspace(context).extension<KDesign>()?.selection);
            return const SizedBox.shrink();
          }),
        ));
      }
    }
  });

  for (final colorway in [KColorway.indigo, KColorway.slateDraft]) {
    for (final brightness in Brightness.values) {
      test('${colorway.name} ${brightness.name} strengthens contrast', () {
        final normal = KeepluneTheme.create(brightness, colorway: colorway);
        final high = KeepluneTheme.create(
          brightness,
          colorway: colorway,
          highContrast: true,
        );
        for (final role in [
          (
            normal.colorScheme.onSurfaceVariant,
            high.colorScheme.onSurfaceVariant,
          ),
          (normal.colorScheme.outline, high.colorScheme.outline),
        ]) {
          expect(
            contrastRatio(role.$2, high.colorScheme.surface),
            greaterThan(contrastRatio(role.$1, normal.colorScheme.surface)),
          );
        }
        expect(
          high.inputDecorationTheme.enabledBorder!.borderSide.width,
          greaterThan(
            normal.inputDecorationTheme.enabledBorder!.borderSide.width,
          ),
        );
      });
    }
  }
}
