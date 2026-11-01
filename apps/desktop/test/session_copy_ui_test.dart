import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'editing_test.dart' show SyntheticCore, prepare;

Future<void> beginCopy(WidgetTester tester) async {
  await tester.tap(find.byTooltip('密码库操作'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('另存为…'));
  await tester.pumpAndSettle();
}

void expectNoCompletion(SyntheticCore core) {
  expect(core.sessionCopyHideCalls, 0);
  expect(core.sessionCopyFinishCalls, 0);
  expect(core.sessionCopyOpenCalls, 0);
  expect(core.sessionCopyCreated, isFalse);
  expect(core.sessionCopyFinished, isFalse);
  expect(core.saves + core.mutations, 0);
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
      await beginCopy(tester);
      expect(find.text('检查另存结果'), findsOneWidget);
      expect(core.sessionCopyCreateRuns, 1);
      expect(core.sessionCopyReconcileRuns, 0);
      expectNoCompletion(core);
      await tester.tap(find.text('检查保存结果'));
      await tester.pumpAndSettle();
      expect(core.saveAsChecks, 1);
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
      expect(core.sessionCopyReconcileRuns, 1);
      expect(core.sessionCopyHideCalls, 1);
      expect(core.sessionCopyFinishCalls, 1);
      expect(core.sessionCopyOpenCalls, 1);
      expect(core.sessionCopyFinished, isTrue);
      expect(core.expectedSource, 'copied-source');
      expect(find.text('副本已保存，请解锁后继续使用。'), findsOneWidget);
      expect(core.saves + core.mutations, 0);
      expect(core.observedCopyRevisions.toSet().length, 1);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'cancelled copy check picker does not reconcile or create a second candidate',
    (tester) async {
      final core = SyntheticCore()
        ..uncertainSaveAs = true
        ..sessionCopyReconcileAbsent = true
        ..sessionCopyCancelCheck = true;
      await prepare(tester, core);
      await beginCopy(tester);
      await tester.tap(find.text('检查保存结果'));
      await tester.pumpAndSettle();
      expect(core.saveAsChecks, 1);
      expect(core.sessionCopyCreateRuns, 1);
      expect(core.sessionCopyReconcileRuns, 0);
      expect(find.textContaining('尚未检查保存结果'), findsOneWidget);
      expect(find.text('重试保存'), findsNothing);
      expectNoCompletion(core);
      await tester.tap(find.text('取消另存'));
      await tester.pumpAndSettle();
      expect(core.sessionCopyCreateRuns, 1);
      expect(core.sessionCopyReconcileRuns, 0);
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
