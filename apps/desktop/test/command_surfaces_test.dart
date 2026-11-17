import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:keeplune/entry_workspace.dart';
import 'package:keeplune/application/action_registry.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import 'typed_entry_workspace_flow_test.dart' show UnconfirmedWorkspaceCore;
import 'editing_test.dart' show SyntheticCore, prepare, stageGroup;
import 'entry_selection_shortcut_test.dart' show menu;

void main() {
  testWidgets(
    'a pending change saves before switching vaults without a Save menu',
    (tester) async {
      final core = SyntheticCore();
      await prepare(tester, core);
      await stageGroup(tester, core);
      expect(core.mutations, 1);
      expect(core.dirty, isTrue);
      expect(core.reportedInterface!['documentEdited'], isTrue);
      expect(core.reportedInterface!['commandAvailability'], isNot(contains('saveRequested')));
      await menu(tester, core, 'saveRequested');
      expect(core.saves, 0);
      await menu(tester, core, 'openRequested');
      expect(core.mutations, 1);
      expect(core.saves, 1);
      expect(core.opens, 2);
      expect(find.byKey(const Key('unlock')), findsOneWidget);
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
        core.reportedInterface!['commandAvailability'],
        isNot(contains('saveRequested')),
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
      expect(availability().containsKey('openRecentRequested'), isFalse);
      expect(availability(), isNot(contains('authorizeEditingRequested')));
      expect(find.text('允许编辑'), findsNothing);
      expect(find.text('重新授权'), findsNothing);
      expect(availability(), isNot(contains('saveRequested')));
      for (final key in [
        'newEntryRequested',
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
      await tester.pump();
      await tester.tap(find.byKey(const Key('apply-create')));
      await tester.pump();
      core.mutationCompletion!.complete(null);
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      for (final key in [
        'newEntryRequested',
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
        'newEntryRequested',
      ])
        expect(availability[key], false);
      expect(availability['findRequested'], true);
      tester.view.physicalSize = const Size(700, 760);
      await tester.pumpAndSettle();
      expect(find.byTooltip('返回'), findsOneWidget);
      await menu(tester, core, 'findRequested');
      expect(find.byKey(const Key('filter')), findsOneWidget);
      expect(find.byTooltip('返回'), findsNothing);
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
        matching: find.byType(KMenu<Object>),
      );
      final button = tester.widget<KMenu<Object>>(popup);
      final items = button
          .itemBuilder(tester.element(popup))
          .whereType<KMenuItem<Object>>()
          .toList();
      expect(items.map((item) => item.value), [
        isA<GroupEditorRequest>().having((request) => request.id, 'id', 'bin'),
        GroupOperation.emptyRecycleBin,
      ]);
      expect(items.first.enabled, false);
      expect(items.last.enabled, true);
      expect(core.mutations, 0);
    },
  );
  testWidgets(
    'removed app commands stay absent in both widths and during editing',
    (tester) async {
      final core = SyntheticCore();
      await prepare(tester, core);
      expect(find.byKey(const Key('save')), findsNothing);
      tester.view.physicalSize = const Size(700, 760);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('workspace-vault-actions')));
      await tester.pumpAndSettle();
      expect(find.text('设置…'), findsOneWidget);
      expect(find.text('保存'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(1120, 760);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('edit-entry-workspace')));
      await tester.pumpAndSettle();
      // A modal workspace disables the same commands advertised to the menu.
      expect(find.byType(EntryWorkspace), findsOneWidget);
      final availability =
          core.reportedInterface!['commandAvailability'] as Map;
      for (final retired in ['saveRequested', 'helpRequested', 'recoveryRequested']) {
        expect(availability, isNot(contains(retired)));
      }
      for (final key in [
        'newEntryRequested',
        'findRequested',
      ])
        expect(availability[key], false);
      expect(availability['lockRequested'], true);
      await menu(tester, core, 'helpRequested');
      expect(find.text('使用 Keelune'), findsNothing);
      await menu(tester, core, 'recoveryRequested');
      expect(find.text('恢复未保存的修改'), findsNothing);
      expect(core.mutations, 0);
    },
  );
}
