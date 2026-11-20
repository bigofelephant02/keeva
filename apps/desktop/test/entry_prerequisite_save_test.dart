import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import 'editing_test.dart' show openEntryAction, prepare;
import 'history_restore_save_test.dart'
    show HistoryCore, openHistory, confirmRestore, finish;
import 'history_delete_save_test.dart' show confirmDelete;
import 'synthetic_macos_host.dart' show sendSyntheticSystemLock;

bool workspace(String task) => task == 'edit' || task == 'create';

Future<void> ready(WidgetTester tester, HistoryCore core, String task) async {
  await prepare(tester, core);
  if (task.startsWith('history')) {
    await openHistory(tester);
  } else if (task.startsWith('attachment')) {
    await openEntryAction(tester, '附件…');
  }
}

Future<void> trigger(
  WidgetTester tester,
  String task, {
  bool settle = true,
}) async {
  switch (task) {
    case 'edit':
      await tester.tap(find.byKey(const Key('edit-entry-workspace')));
    case 'create':
      await tester.tap(find.byKey(const Key('new-entry')));
      if (settle) {
        await tester.pumpAndSettle();
        final template = find.byKey(const Key('entry-template-login'));
        if (template.evaluate().isNotEmpty) await tester.tap(template);
      }
    case 'history-restore':
      await confirmRestore(tester, settle: settle);
    case 'history-delete':
      await confirmDelete(tester, settle: settle);
    case 'attachment-add':
      await tester.tap(find.byKey(const Key('add-attachment')));
    case 'attachment-delete':
      await tester.tap(find.byTooltip('删除附件').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认删除'));
  }
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
}

void main() {
  for (final task in [
    'edit',
    'create',
    'attachment-add',
    'attachment-delete',
    'history-restore',
    'history-delete',
  ]) {
    testWidgets('$task automatically finishes previously submitted save', (
      tester,
    ) async {
      final core = HistoryCore();
      await ready(tester, core, task);
      core.dirty = true;
      await trigger(tester, task);
      expect(core.saves, workspace(task) ? 1 : 2);
      expect(core.dirty, isFalse);
      if (workspace(task)) {
        expect(find.byKey(const Key('workspace-save')), findsOneWidget);
        expect(core.mutations, 0);
      } else if (task == 'attachment-add') {
        expect(core.attachmentAdds, 1);
      } else {
        expect(core.mutations, 1);
      }
      await finish(tester);
    });

    testWidgets(
      '$task failed prerequisite retains content and prevents the next mutation',
      (tester) async {
        final core = HistoryCore();
        await ready(tester, core, task);
        core
          ..dirty = true
          ..failSave = true;
        await trigger(tester, task);
        expect(core.saves, 1);
        expect(core.dirty, isTrue);
        expect(core.mutations, 0);
        expect(core.attachmentAdds, 0);
        expect(core.stagedAttachmentSequence, 0);
        expect(find.byKey(const Key('workspace-save')), findsNothing);
        core.failSave = false;
        if (task == 'history-restore' ||
            task == 'history-delete' ||
            task == 'attachment-delete') {
          await tester.tap(
            find.text(task == 'history-restore' ? '确认恢复' : '确认删除'),
          );
          await tester.pumpAndSettle();
        } else {
          if (task == 'create') {
            await tester.tap(find.descendant(
              of: find.byKey(const Key('error')),
              matching: find.byWidgetPredicate(
                (widget) => widget is KIconButton && widget.tooltip == '关闭',
              ),
            ));
            await tester.pumpAndSettle();
          }
          await trigger(tester, task);
        }
        expect(core.saves, workspace(task) ? 2 : 3);
        expect(core.dirty, isFalse);
        if (workspace(task)) {
          expect(find.byKey(const Key('workspace-save')), findsOneWidget);
          expect(core.mutations, 0);
        } else if (task == 'attachment-add') {
          expect(core.attachmentAdds, 1);
          expect(core.stagedAttachmentSequence, 1);
        } else {
          expect(core.mutations, 1);
        }
        await finish(tester);
      },
    );

    testWidgets(
      '$task lock during prerequisite rejects the late continuation',
      (tester) async {
        final core = HistoryCore();
        await ready(tester, core, task);
        core
          ..dirty = true
          ..saveCompletion = Completer<Object?>();
        await trigger(tester, task, settle: false);
        expect(core.saves, 1);
        await sendSyntheticSystemLock();
        await tester.pumpAndSettle();
        core.saveCompletion!.complete(null);
        await tester.pumpAndSettle();
        expect(core.mutations, 0);
        expect(core.attachmentAdds, 0);
        expect(core.stagedAttachmentSequence, 0);
        expect(find.byKey(const Key('workspace-save')), findsNothing);
        expect(find.byKey(const Key('unlock')), findsOneWidget);
        expect(tester.takeException(), isNull);
        await finish(tester);
      },
    );
    if (!workspace(task)) {
      testWidgets(
        '$task refuses a changed observed revision before save or mutation',
        (tester) async {
          final core = HistoryCore();
          await ready(tester, core, task);
          core
            ..dirty = true
            ..historyRevision = 1;
          await trigger(tester, task);
          expect(core.saves, 0);
          expect(core.mutations, 0);
          expect(core.attachmentAdds, 0);
          expect(core.stagedAttachmentSequence, 0);
          expect(core.dirty, isTrue);
          expect(find.textContaining('条目已改变'), findsOneWidget);
          await finish(tester);
        },
      );
    }
  }
}
