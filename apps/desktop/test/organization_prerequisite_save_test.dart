import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/main.dart';

import 'editing_test.dart' show SyntheticCore, openEntryAction, prepare;

Future<void> setup(WidgetTester tester, SyntheticCore core, String task) async {
  if (task == 'batch') {
    core.created.addAll([
      {'id': 'batch-one', 'title': 'Batch one', 'username': 'u1'},
      {'id': 'batch-two', 'title': 'Batch two', 'username': 'u2'},
    ]);
  }
  await prepare(tester, core);
  if (task == 'batch') {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.tap(find.byKey(const Key('entry-0')));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pumpAndSettle();
  }
}

Future<void> invokeCommand(WidgetTester tester, String task) async {
  if (task == 'batch') {
    await tester.tap(find.byKey(const Key('batch-copy')));
    return;
  }
  await openEntryAction(tester, task == 'move' ? '移动到…' : '移入回收站');
}

Finder confirmation(String task) =>
    find.byKey(Key(task == 'move' ? 'apply-move' : 'confirm-recycle'));

Future<void> finish(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pumpAndSettle();
}

void main() {
  for (final task in ['move', 'recycle', 'batch']) {
    testWidgets('$task finishes submitted save before the new operation', (
      tester,
    ) async {
      final core = SyntheticCore();
      await setup(tester, core, task);
      core.dirty = true;
      await invokeCommand(tester, task);
      await tester.pumpAndSettle();
      if (task != 'batch') {
        expect(core.saves, 1);
        expect(core.mutations, 0);
        if (task == 'move') {
          await tester.tap(find.byKey(const ValueKey('move-target-root')));
          await tester.pumpAndSettle();
        }
        await tester.tap(confirmation(task));
        await tester.pumpAndSettle();
      }
      expect(core.saves, 2);
      expect(core.mutations, 1);
      expect(core.dirty, isFalse);
      await finish(tester);
    });

    testWidgets(
      '$task failed prerequisite preserves content and permits retry',
      (tester) async {
        final core = SyntheticCore();
        await setup(tester, core, task);
        core
          ..dirty = true
          ..failSave = true;
        await invokeCommand(tester, task);
        await tester.pumpAndSettle();
        expect(core.saves, 1);
        expect(core.mutations, 0);
        expect(core.dirty, isTrue);
        expect(find.byType(AlertDialog), findsNothing);
        core.failSave = false;
        await invokeCommand(tester, task);
        await tester.pumpAndSettle();
        expect(core.saves, task == 'batch' ? 3 : 2);
        expect(core.mutations, task == 'batch' ? 1 : 0);
        if (task != 'batch') expect(confirmation(task), findsOneWidget);
        await finish(tester);
      },
    );

    testWidgets('$task lock during prerequisite cancels the new operation', (
      tester,
    ) async {
      final core = SyntheticCore();
      await setup(tester, core, task);
      core
        ..dirty = true
        ..saveCompletion = Completer<Object?>();
      await invokeCommand(tester, task);
      await tester.pumpAndSettle();
      expect(core.saves, 1);
      expect(core.mutations, 0);
      expect(find.byType(AlertDialog), findsNothing);
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            coreChannel.name,
            const StandardMethodCodec().encodeMethodCall(
              const MethodCall('locked'),
            ),
            (_) {},
          );
      await tester.pumpAndSettle();
      core.saveCompletion!.complete(null);
      await tester.pumpAndSettle();
      expect(core.mutations, 0);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byKey(const Key('unlock')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await finish(tester);
    });
  }
}
