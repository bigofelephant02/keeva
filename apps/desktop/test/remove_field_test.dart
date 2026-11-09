import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/main.dart';

import 'editing_test.dart' show SyntheticCore, prepare;

Future<void> removeCustom(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('edit-entry-workspace')));
  await tester.pumpAndSettle();
  await tester.ensureVisible(
    find.byKey(const Key('workspace-order-Synthetic custom')),
  );
  await tester.tap(find.byKey(const Key('workspace-order-Synthetic custom')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('workspace-remove-Synthetic custom')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('custom removal stays in the draft until explicitly saved', (
    tester,
  ) async {
    final core = SyntheticCore()..existingCustomField = true;
    await prepare(tester, core);
    expect(find.byTooltip('编辑字段'), findsNothing);
    expect(find.byTooltip('删除自定义字段'), findsNothing);
    await removeCustom(tester);
    expect(core.fieldEdits, 0);
    expect(core.saves, 0);
    expect(find.byKey(const Key('workspace-Synthetic custom')), findsNothing);
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pumpAndSettle();
    final removal = (jsonDecode(core.editedFields!) as List).single;
    expect(removal['name'], 'Synthetic custom');
    expect(removal['remove'], isTrue);
    expect(core.fieldEdits, 1);
    expect(core.saves, 1);
  });

  testWidgets('custom field removal can be undone before saving', (
    tester,
  ) async {
    final core = SyntheticCore()..existingCustomField = true;
    await prepare(tester, core);
    await removeCustom(tester);
    await tester.ensureVisible(
      find.byKey(const Key('workspace-restore-Synthetic custom')),
    );
    await tester.tap(
      find.byKey(const Key('workspace-restore-Synthetic custom')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('workspace-Synthetic custom')), findsOneWidget);
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pumpAndSettle();
    expect(core.fieldEdits, 0);
    expect(core.saves, 0);
  });

  testWidgets(
    'failed removal save retains draft and retries without another edit',
    (tester) async {
      final core = SyntheticCore()
        ..existingCustomField = true
        ..failSave = true;
      await prepare(tester, core);
      await removeCustom(tester);
      await tester.tap(find.byKey(const Key('workspace-save')));
      await tester.pumpAndSettle();
      expect(find.textContaining('尚未写入密码库'), findsOneWidget);
      expect(core.fieldEdits, 1);
      core.failSave = false;
      await tester.tap(find.byKey(const Key('workspace-save')));
      await tester.pumpAndSettle();
      expect(core.fieldEdits, 1);
      expect(core.saves, 2);
    },
  );

  testWidgets(
    'lock rejects a late custom removal result and closes the draft',
    (tester) async {
      final core = SyntheticCore()
        ..existingCustomField = true
        ..editCompletion = Completer<Object?>();
      await prepare(tester, core);
      await removeCustom(tester);
      await tester.tap(find.byKey(const Key('workspace-save')));
      await tester.pump();
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            coreChannel.name,
            const StandardMethodCodec().encodeMethodCall(
              const MethodCall('locked'),
            ),
            (_) {},
          );
      await tester.pumpAndSettle();
      core.editCompletion!.complete({'dirty': true, 'authorized': true});
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('workspace-save')), findsNothing);
      expect(core.saves, 0);
      expect(tester.takeException(), isNull);
    },
  );
}
