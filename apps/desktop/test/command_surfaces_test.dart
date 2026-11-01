import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:keeplune/entry_workspace.dart';

import 'confirmed_mutation_save_test.dart' show selectBatch;
import 'typed_entry_workspace_flow_test.dart' show UnconfirmedWorkspaceCore;
import 'editing_test.dart' show SyntheticCore, prepare;
import 'entry_selection_shortcut_test.dart' show menu;

void main() {
  testWidgets(
    'staged global mutation enables Save until exact pending revision is persisted',
    (tester) async {
      final core = SyntheticCore()..failSave = true;
      await selectBatch(tester, core);
      await tester.tap(find.byKey(const Key('batch-copy')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('保留并关闭'));
      await tester.pumpAndSettle();
      expect(core.dirty, true);
      expect(core.reportedInterface!['documentEdited'], true);
      expect(
        (core.reportedInterface!['commandAvailability']
            as Map)['saveRequested'],
        true,
      );
      expect(
        tester.widget<TextButton>(find.byKey(const Key('save'))).onPressed,
        isNotNull,
      );
      core.failSave = false;
      await menu(tester, core, 'saveRequested');
      expect(core.mutations, 1);
      expect(core.saves, 2);
      expect(core.dirty, false);
      expect(core.reportedInterface!['documentEdited'], false);
      expect(
        (core.reportedInterface!['commandAvailability']
            as Map)['saveRequested'],
        false,
      );
      expect(
        tester.widget<TextButton>(find.byKey(const Key('save'))).onPressed,
        isNull,
      );
    },
  );
  testWidgets(
    'unknown workspace acceptance revokes native Save instead of retrying the mutation',
    (tester) async {
      final core = UnconfirmedWorkspaceCore();
      await prepare(tester, core);
      await tester.tap(find.byKey(const Key('edit-entry-workspace')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('workspace-Title')),
        'Synthetic uncertain draft',
      );
      await tester.pumpAndSettle();
      expect(core.reportedInterface!['documentEdited'], true);
      await tester.tap(find.byKey(const Key('workspace-save')));
      await tester.pumpAndSettle();
      expect(
        (core.reportedInterface!['commandAvailability']
            as Map)['saveRequested'],
        false,
      );
      await menu(tester, core, 'saveRequested');
      expect(core.attempts, 1);
      expect(core.saves, 0);
    },
  );
  testWidgets('locked authentication does not advertise lock', (tester) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    await menu(tester, core, 'lockRequested');
    expect(core.reportedInterface!['documentEdited'], false);
    expect(
      (core.reportedInterface!['commandAvailability'] as Map)['lockRequested'],
      false,
    );
  });
  testWidgets(
    'native command snapshot revokes unknown mutations but preserves emergency lock',
    (tester) async {
      final core = SyntheticCore()..mutationCompletion = Completer<Object?>();
      await prepare(tester, core);
      Map availability() =>
          core.reportedInterface!['commandAvailability'] as Map;
      expect(availability().length, 17);
      expect(availability(), isNot(contains('authorizeEditingRequested')));
      expect(find.text('允许编辑'), findsNothing);
      expect(find.text('重新授权'), findsNothing);
      expect(availability()['saveRequested'], false);
      for (final key in [
        'newEntryRequested',
        'saveAsRequested',
        'findRequested',
        'lockRequested',
      ])
        expect(availability()[key], true);
      await tester.tap(find.byKey(const Key('new-group')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('new-name')),
        'Synthetic group',
      );
      await tester.tap(find.byKey(const Key('apply-create')));
      await tester.pump();
      core.mutationCompletion!.complete(null);
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      for (final key in [
        'saveRequested',
        'newEntryRequested',
        'saveAsRequested',
      ])
        expect(availability()[key], false);
      expect(availability()['lockRequested'], true);
      await menu(tester, core, 'saveRequested');
      expect(core.saves, 0);
      await menu(tester, core, 'lockRequested');
      expect(find.byKey(const Key('unlock')), findsOneWidget);
      expect(availability()['findRequested'], false);
      expect(availability()['newEntryRequested'], false);
    },
  );
  testWidgets(
    'readonly snapshot disables writes; native find navigates narrow inspector back to list',
    (tester) async {
      final core = SyntheticCore()..readOnly = true;
      await prepare(tester, core);
      final availability =
          core.reportedInterface!['commandAvailability'] as Map;
      for (final key in [
        'saveRequested',
        'newEntryRequested',
        'saveAsRequested',
      ])
        expect(availability[key], false);
      expect(availability['findRequested'], true);
      tester.view.physicalSize = const Size(700, 760);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('detail-to-list')), findsOneWidget);
      await menu(tester, core, 'findRequested');
      expect(find.byKey(const Key('filter')), findsOneWidget);
      expect(find.byKey(const Key('detail-to-list')), findsNothing);
      await menu(tester, core, 'saveRequested');
      expect(core.saves, 0);
    },
  );
  testWidgets(
    'recycle-bin menu preserves visible rename but disables it through registry qualification',
    (tester) async {
      final core = SyntheticCore();
      core.groupItems.add({
        'id': 'bin',
        'parent': 'root',
        'name': 'Synthetic bin',
        'depth': 1,
        'entries': 0,
        'recycle_bin': true,
        'recycled': true,
      });
      await prepare(tester, core);
      await tester.tap(find.byKey(const ValueKey('group-bin')));
      await tester.pumpAndSettle();
      final popup = find.descendant(
        of: find.byKey(const ValueKey('group-bin')),
        matching: find.byType(PopupMenuButton<String>),
      );
      final button = tester.widget<PopupMenuButton<String>>(popup);
      final items = button
          .itemBuilder(tester.element(popup))
          .whereType<PopupMenuItem<String>>()
          .toList();
      expect(items.map((item) => item.value), ['rename', 'empty_recycle_bin']);
      expect(
        items.singleWhere((item) => item.value == 'rename').enabled,
        false,
      );
      expect(
        items.singleWhere((item) => item.value == 'empty_recycle_bin').enabled,
        true,
      );
      expect(core.mutations, 0);
    },
  );
  testWidgets(
    'clean save shares wide and compact availability; workspace blocks utility commands',
    (tester) async {
      final core = SyntheticCore();
      await prepare(tester, core);
      final wide = tester.widget<TextButton>(find.byKey(const Key('save')));
      expect(wide.onPressed, isNull);
      expect(
        (core.reportedInterface!['commandAvailability']
            as Map)['saveRequested'],
        false,
      );

      tester.view.physicalSize = const Size(700, 760);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('compact-actions')));
      await tester.pumpAndSettle();
      final save = tester.widget<PopupMenuItem<String>>(
        find.widgetWithText(PopupMenuItem<String>, '保存'),
      );
      expect(save.enabled, false);
      await tester.tapAt(const Offset(10, 500));
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(1120, 760);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('edit-entry-workspace')));
      await tester.pumpAndSettle();
      // A modal workspace disables the same commands advertised to the menu.
      expect(find.byType(EntryWorkspace), findsOneWidget);
      final availability =
          core.reportedInterface!['commandAvailability'] as Map;
      expect(availability['saveRequested'], true);
      for (final key in [
        'newEntryRequested',
        'saveAsRequested',
        'findRequested',
        'helpRequested',
        'recoveryRequested',
      ])
        expect(availability[key], false);
      expect(availability['lockRequested'], true);
      await menu(tester, core, 'helpRequested');
      expect(find.text('使用 Keeplune'), findsNothing);
      await menu(tester, core, 'recoveryRequested');
      expect(find.text('恢复未保存的修改'), findsNothing);
      expect(core.mutations, 0);
    },
  );
  testWidgets(
    'native help command is routed once and rejects a second modal dispatch',
    (tester) async {
      await prepare(tester, SyntheticCore());
      final core = SyntheticCore();
      // menu dispatch does not depend on the synthetic stamp for non-entry commands.
      await menu(tester, core, 'helpRequested');
      expect(find.text('使用 Keeplune'), findsOneWidget);
      await menu(tester, core, 'helpRequested');
      expect(find.text('使用 Keeplune'), findsOneWidget);
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
    },
  );
}
