import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/keelune_theme.dart';
import 'package:keeplune/password_generator.dart';

void main() {
  testWidgets('length updates during drag and generates once after release', (
    tester,
  ) async {
    final generatedLengths = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: KeepluneTheme.create(Brightness.light),
        home: Scaffold(
          body: Center(
            child: PasswordGenerator(
              inline: true,
              showUseAction: false,
              copy: (_, isCurrent) async => isCurrent(),
              generate: (options) async {
                final length = options['length'] as int;
                generatedLengths.add(length);
                return GeneratedPassword('A' * length, 120);
              },
              onGenerated: (_) {},
              onBusyChanged: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(generatedLengths, [24]);
    final panel = find.byKey(const Key('generator-panel'));
    final candidate = find.byKey(const Key('generator-candidate-viewport'));
    final copy = find.byKey(const Key('copy-generated-password'));
    final refresh = find.byKey(const Key('generate-password'));
    final panelBounds = tester.getRect(panel);
    final candidateBounds = tester.getRect(candidate);
    final copyBounds = tester.getRect(copy);
    expect(copyBounds.size, tester.getSize(refresh));
    final slider = find.byType(Slider);
    final bounds = tester.getRect(slider);
    final drag = await tester.startGesture(
      bounds.centerLeft + const Offset(65, 0),
    );
    await drag.moveBy(const Offset(135, 0));
    await tester.pump(const Duration(milliseconds: 400));
    final draggedLength = tester.widget<Slider>(slider).value.toInt();
    expect(draggedLength, greaterThan(24));
    expect(find.text('$draggedLength 个字符'), findsOneWidget);
    expect(find.byKey(const Key('generated-preview')), findsNothing);
    expect(generatedLengths, [24]);
    await drag.up();
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    expect(generatedLengths, [24, draggedLength]);
    expect(tester.getRect(panel), panelBounds);
    expect(tester.getRect(candidate), candidateBounds);

    final focusDetector = tester.widget<FocusableActionDetector>(
      find.descendant(
        of: slider,
        matching: find.byType(FocusableActionDetector),
      ),
    );
    focusDetector.focusNode!.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    expect(generatedLengths, [24, draggedLength, draggedLength + 1]);

    await tester.tapAt(bounds.centerRight - const Offset(2, 0));
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    expect(generatedLengths.last, 128);
    expect(tester.getRect(panel), panelBounds);
    expect(tester.getRect(candidate), candidateBounds);
    await tester.tap(copy);
    await tester.pumpAndSettle();
    expect(find.text('已复制'), findsOneWidget);
    expect(tester.getRect(copy), copyBounds);
    expect(tester.getRect(panel), panelBounds);
    await tester.tap(find.text('字符排除'));
    await tester.pumpAndSettle();
    expect(tester.getRect(panel), panelBounds);
    expect(tester.getRect(copy), copyBounds);
  });

  testWidgets('generator remains usable with doubled text at compact width', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    String? used, copied;
    await tester.pumpWidget(
      MaterialApp(
        theme: KeepluneTheme.create(Brightness.light),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topRight,
            child: PasswordGenerator(
              generate: (_) async => const GeneratedPassword('synthetic', 120),
              onGenerated: (value) => used = value,
              copy: (value, isCurrent) async {
                copied = value;
                return true;
              },
              onBusyChanged: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('open-password-generator')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final rect = tester.getRect(find.byKey(const Key('generator-popover')));
    expect(rect.left, greaterThanOrEqualTo(0));
    expect(rect.right, lessThanOrEqualTo(360));
    await tester.tap(find.text('易记密码短语'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.byKey(const Key('generate-password')));
    await tester.tap(find.byKey(const Key('generate-password')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final copy = find.byKey(const Key('copy-generated-password'));
    await tester.ensureVisible(copy);
    await tester.tap(copy);
    await tester.pumpAndSettle();
    expect(copied, 'synthetic');
    expect(used, isNull);
    await tester.ensureVisible(find.byKey(const Key('use-generated-password')));
    await tester.tap(find.byKey(const Key('use-generated-password')));
    await tester.pumpAndSettle();
    expect(used, 'synthetic');
    expect(find.byKey(const Key('generator-popover')), findsNothing);
  });
}
