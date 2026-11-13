import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/keelune_theme.dart';
import 'package:keeplune/password_generator.dart';

void main() {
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
