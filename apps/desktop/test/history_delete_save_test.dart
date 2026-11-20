import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/history_dialog.dart';

import 'editing_test.dart' show prepare;
import 'history_restore_save_test.dart'
    show HistoryCore, openHistory, revealHistory, finish;
import 'synthetic_macos_host.dart' show sendSyntheticSystemLock;

Future<void> confirmDelete(WidgetTester tester, {bool settle = true}) async {
  await tester.tap(find.byKey(const Key('delete-history')));
  await tester.pumpAndSettle();
  await tester.tap(find.text('确认删除'));
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
}

void main() {
  test('backup status distinguishes rejected delete from staged persistence failure', () {
    final error = PlatformException(
      code: 'core_16',
      message: 'PRIVATE_DIAGNOSTIC',
    );
    expect(historyErrorMessage(error, deleting: true), contains('未删除历史版本'));
    expect(historyErrorMessage(error, deleting: false), contains('未恢复历史版本'));
    expect(
      historyErrorMessage(error, deleting: true, staged: true),
      contains('修改已保留'),
    );
    expect(historyErrorMessage(error, deleting: true), contains('备份位置的空间与权限'));
  });

  testWidgets(
    'deleting requires explicit confirmation and cancel changes nothing',
    (tester) async {
      final core = HistoryCore();
      await prepare(tester, core);
      await openHistory(tester);
      await tester.tap(find.byKey(const Key('delete-history')));
      await tester.pumpAndSettle();
      expect(find.textContaining('不影响当前条目或其他版本'), findsOneWidget);
      expect(core.mutations, 0);
      expect(core.saves, 0);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      expect(core.historyTotal, 2);
      await finish(tester);
    },
  );
  testWidgets(
    'selected original index is deleted and saved once without changing current entry',
    (tester) async {
      final core = HistoryCore();
      await prepare(tester, core);
      await openHistory(tester, index: 0);
      await confirmDelete(tester);
      expect(core.lastMutation, {
        'kind': 'delete_history',
        'id': 'synthetic-id',
        'index': 0,
        'revision': 0,
      });
      expect(core.mutations, 1);
      expect(core.saves, 1);
      expect(core.historyTotal, 1);
      expect(core.dirty, false);
      expect(find.byType(HistoryDialog), findsNothing);
      expect(find.text('Synthetic title'), findsWidgets);
      await finish(tester);
    },
  );
  testWidgets(
    'deletion immediately wipes revealed values while persistence is pending',
    (tester) async {
      final core = HistoryCore()..saveCompletion = Completer<Object?>();
      await prepare(tester, core);
      await openHistory(tester);
      final input = await revealHistory(tester);
      await confirmDelete(tester, settle: false);
      expect(input.text, isEmpty);
      expect(core.saves, 1);
      expect(find.byType(HistoryDialog), findsOneWidget);
      core.saveCompletion!.complete(null);
      await tester.pumpAndSettle();
      await finish(tester);
    },
  );
  testWidgets('failed disk save freezes history and retries only save', (
    tester,
  ) async {
    final core = HistoryCore()..failSave = true;
    await prepare(tester, core);
    await openHistory(tester, index: 0);
    await confirmDelete(tester);
    expect(core.historyTotal, 1);
    expect(core.mutations, 1);
    expect(core.saves, 1);
    expect(
      tester.widget<ListTile>(find.byKey(const ValueKey('history-1'))).onTap,
      isNull,
    );
    expect(
      tester
          .widget<FilledButton>(find.byKey(const Key('restore-history')))
          .onPressed,
      isNull,
    );
    expect(find.textContaining('重试保存不会再次删除'), findsOneWidget);
    core.failSave = false;
    await tester.tap(find.text('重试保存'));
    await tester.pumpAndSettle();
    expect(core.mutations, 1);
    expect(core.saves, 2);
    expect(core.historyTotal, 1);
    await finish(tester);
  });
  testWidgets(
    'closing a failed deletion keeps its candidate without claiming persisted',
    (tester) async {
      final core = HistoryCore()..failSave = true;
      await prepare(tester, core);
      await openHistory(tester);
      await confirmDelete(tester);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      expect(core.dirty, true);
      expect(core.saves, 1);
      expect(core.mutations, 1);
      await finish(tester);
    },
  );
  testWidgets(
    'history deletion automatically saves submitted changes before deleting',
    (tester) async {
      final core = HistoryCore();
      await prepare(tester, core);
      await openHistory(tester);
      core.dirty = true;
      await confirmDelete(tester);
      expect(core.mutations, 1);
      expect(core.saves, 2);
      expect(core.historyTotal, 1);
      expect(core.dirty, isFalse);
      await finish(tester);
    },
  );
  testWidgets(
    'mandatory backup failure is sanitized and leaves all history intact',
    (tester) async {
      final core = HistoryCore()..restoreError = 'backup';
      await prepare(tester, core);
      await openHistory(tester);
      await confirmDelete(tester);
      expect(core.saves, 0);
      expect(core.historyTotal, 2);
      expect(find.textContaining('无法创建安全备份'), findsOneWidget);
      expect(find.textContaining('PRIVATE_DIAGNOSTIC'), findsNothing);
      await finish(tester);
    },
  );
  testWidgets(
    'observed revision conflict never deletes a newly shifted index',
    (tester) async {
      final core = HistoryCore()..restoreError = 'core_10';
      await prepare(tester, core);
      await openHistory(tester, index: 0);
      await confirmDelete(tester);
      expect(core.historyTotal, 2);
      expect(core.saves, 0);
      expect(find.text('条目已改变，请刷新历史记录后重试'), findsOneWidget);
      await finish(tester);
    },
  );
  testWidgets('lock revokes a pending deletion before any disk save', (
    tester,
  ) async {
    final core = HistoryCore()..mutationCompletion = Completer<Object?>();
    await prepare(tester, core);
    await openHistory(tester);
    final input = await revealHistory(tester);
    await confirmDelete(tester, settle: false);
    await sendSyntheticSystemLock();
    await tester.pumpAndSettle();
    core.mutationCompletion!.complete({'dirty': true, 'authorized': true});
    await tester.pumpAndSettle();
    expect(input.text, isEmpty);
    expect(core.saves, 0);
    expect(find.byType(HistoryDialog), findsNothing);
    expect(find.byKey(const Key('password')), findsOneWidget);
    await finish(tester);
  });
  testWidgets('lock discards late disk save acknowledgement', (tester) async {
    final core = HistoryCore()..saveCompletion = Completer<Object?>();
    await prepare(tester, core);
    await openHistory(tester);
    await confirmDelete(tester, settle: false);
    await sendSyntheticSystemLock();
    await tester.pumpAndSettle();
    core.saveCompletion!.complete(null);
    await tester.pumpAndSettle();
    expect(core.mutations, 1);
    expect(core.saves, 1);
    expect(find.byType(HistoryDialog), findsNothing);
    expect(find.byKey(const Key('password')), findsOneWidget);
    await finish(tester);
  });
  testWidgets('read only history does not offer deletion', (tester) async {
    final core = HistoryCore()..readOnly = true;
    await prepare(tester, core);
    await openHistory(tester);
    expect(find.byKey(const Key('delete-history')), findsNothing);
    await finish(tester);
  });
  testWidgets('delete confirmation remains usable at 700x600 and double text', (
    tester,
  ) async {
    final core = HistoryCore();
    await prepare(tester, core);
    await openHistory(tester);
    tester.view.physicalSize = const Size(700, 600);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    expect(find.text('历史版本'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('delete-history')));
    await tester.tap(find.byKey(const Key('delete-history')));
    await tester.pumpAndSettle();
    expect(find.textContaining('不影响当前条目或其他版本'), findsOneWidget);
    expect(find.text('确认删除'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(core.mutations, 0);
    await finish(tester);
  });
}
