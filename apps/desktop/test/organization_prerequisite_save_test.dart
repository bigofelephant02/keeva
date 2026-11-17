import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'editing_test.dart' show SyntheticCore, openEntryAction, prepare;
import 'synthetic_macos_host.dart';

Future<void> invokeCommand(WidgetTester tester, String task) async {
  await openEntryAction(tester, task == 'move' ? '移动到…' : '移入回收站');
}

Finder confirmation(String task) =>
    find.byKey(Key(task == 'move' ? 'apply-move' : 'confirm-recycle'));

Future<void> finish(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pumpAndSettle();
}

void main() {
  for (final task in ['move', 'recycle']) {
    testWidgets('$task finishes submitted save before the new operation', (
      tester,
    ) async {
      final core = SyntheticCore();
      await prepare(tester, core);
      core.dirty = true;
      await invokeCommand(tester, task);
      await tester.pumpAndSettle();
      if (task == 'move') {
        expect(core.saves, 1);
        expect(core.mutations, 0);
        await tester.tap(find.byKey(const ValueKey('move-target-root')));
        await tester.pumpAndSettle();
        await tester.tap(confirmation(task));
        await tester.pumpAndSettle();
      } else {
        expect(confirmation(task), findsNothing);
        expect(core.entryRecycled, isTrue);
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
        await prepare(tester, core);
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
        if (task == 'move') {
          expect(core.saves, 2);
          expect(core.mutations, 0);
          expect(confirmation(task), findsOneWidget);
        } else {
          expect(core.saves, 3);
          expect(core.mutations, 1);
          expect(core.entryRecycled, isTrue);
          expect(confirmation(task), findsNothing);
        }
        await finish(tester);
      },
    );

    testWidgets('$task lock during prerequisite cancels the new operation', (
      tester,
    ) async {
      final core = SyntheticCore();
      await prepare(tester, core);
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
