import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'editing_test.dart' show SyntheticCore, prepare, stageGroup;

Future<void> beginCopy(WidgetTester tester, SyntheticCore core) async {
  await stageGroup(tester, core);
  core.conflictSave = true;
  await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyO);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
  await tester.pumpAndSettle();
  await tester.tap(find.text('另存为新文件…'));
  await tester.pumpAndSettle();
}

void expectNoCompletion(SyntheticCore core) {
  expect(core.sessionCopyHideCalls, 0);
  expect(core.sessionCopyFinishCalls, 0);
  expect(core.sessionCopyOpenCalls, 0);
  expect(core.sessionCopyCreated, isFalse);
  expect(core.sessionCopyFinished, isFalse);
  expect(core.saves, 1);
  expect(core.mutations, 1);
  expect(core.expectedSource, 'synthetic-source');
}

void main() {
  testWidgets(
    'missing session copy after reconciliation needs another explicit create gesture',
    (tester) async {
      final core = SyntheticCore()
        ..uncertainSaveAs = true
        ..sessionCopyReconcileAbsent = true;
      await prepare(tester, core);
      await beginCopy(tester, core);
      expect(find.text('保存未完成'), findsOneWidget);
      expect(core.sessionCopyCreateRuns, 1);
      expect(core.sessionCopyReconcileRuns, 1);
      expectNoCompletion(core);
      expect(core.saveAsChecks, 0);
      expect(core.sessionCopyCreateRuns, 1);
      expect(core.sessionCopyReconcileRuns, 1);
      expect(find.text('重试保存'), findsOneWidget);
      expect(find.text('打开已保存副本'), findsNothing);
      expect(find.text('副本已保存，请解锁后继续使用。'), findsNothing);
      expectNoCompletion(core);
      // Waiting for another frame must not implicitly retry creation.
      await tester.pump(const Duration(seconds: 1));
      expect(core.sessionCopyCreateRuns, 1);
      expectNoCompletion(core);
      await tester.tap(find.text('重试保存'));
      await tester.pumpAndSettle();
      expect(core.sessionCopyCreateRuns, 2);
      expect(core.sessionCopyReconcileRuns, 2);
      expect(core.sessionCopyHideCalls, 1);
      expect(core.sessionCopyFinishCalls, 1);
      expect(core.sessionCopyOpenCalls, 1);
      expect(core.sessionCopyFinished, isTrue);
      expect(core.expectedSource, 'copied-source');
      expect(find.text('副本已保存，请解锁后继续使用。'), findsOneWidget);
      expect(core.saves, 1);
      expect(core.mutations, 1);
      expect(core.observedCopyRevisions.toSet().length, 1);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'cancelled regrant keeps failed automatic check without another read or create',
    (tester) async {
      final core = SyntheticCore()
        ..uncertainSaveAs = true
        ..sessionCopyCancelCheck = true;
      await prepare(tester, core);
      await beginCopy(tester, core);
      await tester.tap(find.text('重试保存'));
      await tester.pumpAndSettle();
      expect(core.saveAsChecks, 1);
      expect(core.sessionCopyCreateRuns, 1);
      expect(core.sessionCopyReconcileRuns, 1);
      expect(find.textContaining('保存暂时无法完成'), findsOneWidget);
      expect(find.text('重试保存'), findsOneWidget);
      expectNoCompletion(core);
      await tester.tap(find.text('取消另存'));
      await tester.pumpAndSettle();
      expect(core.sessionCopyCreateRuns, 1);
      expect(core.sessionCopyReconcileRuns, 1);
      expect(
        core.saveAsCancels,
        1,
        reason: 'closing the owned plan is cleanup, not a file mutation',
      );
      expectNoCompletion(core);
      expect(find.text('Synthetic title'), findsWidgets);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );
}
