import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/vault_settings_dialog.dart';

import 'editing_test.dart' show prepare;
import 'preferences_test.dart' show native;
import 'vault_settings_ui_test.dart'
    show SettingsCore, nativeSettings, click, finish;

class PreacceptConflictCore extends SettingsCore {
  PreacceptConflictCore() {
    reloadExpectedDiscards = 0;
  }

  bool savedReceipt = false;
  bool externalConflict = true;
  bool needsRecovery = false;
  int discardInspections = 0;
  final attempts = <String>[];
  @override
  Future<Object?> handle(MethodCall call) async {
    if (call.method == 'syntheticPrepareRecoveryDiscard') {
      discardInspections++;
      if (savedReceipt) return super.handle(call);
      throw PlatformException(code: 'core_11', message: '没有恢复记录');
    }
    if (call.method == 'editingState') {
      final value = await super.handle(call) as Map;
      return {...value, 'needsRecovery': needsRecovery};
    }
    if (call.method == 'mutate') {
      attempts.add(expectedSource);
      if (externalConflict) {
        mutations++;
        throw PlatformException(code: 'core_10', message: '文件已改变');
      }
    }
    return super.handle(call);
  }
}

Future<void> conflict(
  WidgetTester tester,
  PreacceptConflictCore core, {
  bool history = false,
}) async {
  await prepare(tester, core);
  await nativeSettings(tester);
  await tester.enterText(
    find.byKey(const Key('vault-settings-name')),
    'Kept settings intent',
  );
  if (history) {
    await tester.enterText(find.byKey(const Key('history-size')), '2');
    await click(tester, find.byType(CheckboxListTile));
  }
  await click(tester, find.widgetWithText(FilledButton, '保存'));
  expect(find.byKey(const Key('settings-preaccept-conflict')), findsOneWidget);
  expect(core.saves, 0);
}

void main() {
  testWidgets(
    'preaccept conflict cancel keeps form and never saves old source',
    (tester) async {
      final core = PreacceptConflictCore();
      await conflict(tester, core);
      await click(tester, find.widgetWithText(TextButton, '取消').last);
      expect(find.byType(VaultSettingsDialog), findsOneWidget);
      expect(find.text('Kept settings intent'), findsOneWidget);
      expect(core.mutations, 1);
      expect(core.saves, 0);
      await finish(tester);
    },
  );

  testWidgets(
    'reload first requires explicit discard of unaccepted form input',
    (tester) async {
      final core = PreacceptConflictCore();
      await conflict(tester, core);
      await click(tester, find.widgetWithText(TextButton, '重新载入'));
      await click(tester, find.text('继续编辑'));
      expect(find.text('Kept settings intent'), findsOneWidget);
      expect(core.reloads, 0);
      await click(tester, find.widgetWithText(FilledButton, '保存'));
      await click(tester, find.widgetWithText(TextButton, '重新载入'));
      core.needsRecovery =
          true; // Conflict without an accepted dirty candidate.
      await click(tester, find.text('放弃并重新载入'));
      expect(core.reloads, 1);
      expect(core.discards, 0);
      expect(core.discardInspections, 1);
      expect(core.saves, 0);
      expect(find.byType(VaultSettingsDialog), findsNothing);
      await finish(tester);
    },
  );

  testWidgets(
    'preaccept reload archives exact prior saved receipt before reload',
    (tester) async {
      final core = PreacceptConflictCore()
        ..savedReceipt = true
        ..reloadExpectedDiscards = 1
        ..notifyRevocation = true;
      await conflict(tester, core);
      await click(tester, find.widgetWithText(TextButton, '重新载入'));
      await click(tester, find.text('放弃并重新载入'));
      expect(core.discardInspections, 1);
      expect(core.discards, 1);
      expect(core.reloads, 1);
      expect(core.saves, 0);
      await finish(tester);
    },
  );

  for (final failure in [false, true]) {
    testWidgets(
      'copy ${failure ? 'failure' : 'panel cancel'} keeps unaccepted form',
      (tester) async {
        final core = PreacceptConflictCore()..cancelSaveAsPanel = !failure;
        if (failure) core.sessionCopyPrepareCompletion = Completer<void>();
        await conflict(tester, core);
        await click(tester, find.text('另存副本后继续'));
        if (failure) {
          core.sessionCopyPrepareCompletion!.completeError(
            PlatformException(code: 'file_access', message: '无法写入'),
          );
          await tester.pumpAndSettle();
        }
        expect(find.byType(VaultSettingsDialog), findsOneWidget);
        expect(find.text('Kept settings intent'), findsOneWidget);
        expect(core.saves, 0);
        expect(core.attempts, ['synthetic-source']);
        await finish(tester);
      },
    );
  }

  testWidgets(
    'copy restores only form intent after exact selection unlock and reconfirms history',
    (tester) async {
      final core = PreacceptConflictCore();
      await conflict(tester, core, history: true);
      await click(tester, find.text('另存副本后继续'));
      expect(find.byType(VaultSettingsDialog), findsNothing);
      expect(core.expectedSource, 'copied-source');
      core.externalConflict = false;
      core.historyRevision = 7;
      core.settings['revision'] = 7;
      await tester.enterText(
        find.byKey(const Key('password')),
        'synthetic-only',
      );
      await tester.tap(find.byKey(const Key('unlock')));
      await tester.pumpAndSettle();
      expect(find.byType(VaultSettingsDialog), findsOneWidget);
      expect(find.text('Kept settings intent'), findsOneWidget);
      expect(
        tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
        isFalse,
      );
      await click(tester, find.widgetWithText(FilledButton, '保存'));
      expect(find.text('请先确认历史版本可能被永久删除'), findsOneWidget);
      expect(core.attempts.length, 1);
      await click(tester, find.byType(CheckboxListTile));
      await click(tester, find.widgetWithText(FilledButton, '保存'));
      expect(core.attempts, ['synthetic-source', 'copied-source']);
      expect(core.lastMutation!['revision'], 7);
      expect(core.lastMutation!['name'], 'Kept settings intent');
      expect(core.saves, 1);
      await finish(tester);
    },
  );

  testWidgets('manual lock clears pending copied form intent', (tester) async {
    final core = PreacceptConflictCore();
    await conflict(tester, core);
    await click(tester, find.text('另存副本后继续'));
    await native('locked');
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('password')), 'synthetic-only');
    await tester.tap(find.byKey(const Key('unlock')));
    await tester.pumpAndSettle();
    expect(find.byType(VaultSettingsDialog), findsNothing);
    expect(core.attempts.length, 1);
    await finish(tester);
  });

  for (final changed in ['dirty', 'revision']) {
    testWidgets(
      'preaccept reload refuses $changed changes without discarding another candidate',
      (tester) async {
        final core = PreacceptConflictCore();
        await conflict(tester, core);
        await click(tester, find.widgetWithText(TextButton, '重新载入'));
        if (changed == 'dirty') {
          core.dirty = true;
        } else {
          core.historyRevision = 2;
        }
        await click(tester, find.text('放弃并重新载入'));
        expect(find.byType(VaultSettingsDialog), findsOneWidget);
        expect(find.text('Kept settings intent'), findsOneWidget);
        expect(find.text('密码库中出现了其他未保存的修改，请先处理这些修改。设置输入已保留。'), findsOneWidget);
        expect(core.reloads, 0);
        expect(core.discards, 0);
        expect(core.discardInspections, 0);
        expect(core.saves, 0);
        await finish(tester);
      },
    );
  }

  testWidgets(
    'cancelled open panel preserves the copied selection settings intent',
    (tester) async {
      final core = PreacceptConflictCore();
      await conflict(tester, core);
      await click(tester, find.text('另存副本后继续'));
      expect(core.expectedSource, 'copied-source');
      core.openCompletion = Completer<Object?>()..complete(null);
      await native('openRequested');
      await tester.pumpAndSettle();
      expect(find.byType(VaultSettingsDialog), findsNothing);
      expect(core.expectedSource, 'copied-source');
      core.externalConflict = false;
      await tester.enterText(
        find.byKey(const Key('password')),
        'synthetic-only',
      );
      await tester.tap(find.byKey(const Key('unlock')));
      await tester.pumpAndSettle();
      expect(find.byType(VaultSettingsDialog), findsOneWidget);
      expect(find.text('Kept settings intent'), findsOneWidget);
      expect(core.attempts.length, 1);
      expect(core.saves, 0);
      await finish(tester);
    },
  );

  testWidgets(
    'copy resume does not overwrite settings the original form never changed',
    (tester) async {
      final core = PreacceptConflictCore();
      await conflict(tester, core);
      await click(tester, find.text('另存副本后继续'));
      core.externalConflict = false;
      core.historyRevision = 13;
      core.settings.addAll({
        'revision': 13,
        'history_max_items': 99,
        'history_max_size': -1,
        'recycle_bin_enabled': false,
      });
      await tester.enterText(
        find.byKey(const Key('password')),
        'synthetic-only',
      );
      await tester.tap(find.byKey(const Key('unlock')));
      await tester.pumpAndSettle();
      expect(find.text('Kept settings intent'), findsOneWidget);
      await click(tester, find.widgetWithText(FilledButton, '保存'));
      expect(core.lastMutation, {
        'kind': 'edit_metadata',
        'revision': 13,
        'name': 'Kept settings intent',
      });
      expect(core.saves, 1);
      await finish(tester);
    },
  );

  testWidgets(
    'lock closes nested conflict and leaves no settings route behind',
    (tester) async {
      final core = PreacceptConflictCore();
      await conflict(tester, core);
      await click(tester, find.widgetWithText(TextButton, '重新载入'));
      await native('locked');
      await tester.pumpAndSettle();
      expect(find.byType(VaultSettingsDialog), findsNothing);
      expect(find.byKey(const Key('settings-reload-confirm')), findsNothing);
      expect(core.reloads, 0);
      expect(core.saves, 0);
      expect(tester.takeException(), isNull);
      await finish(tester);
    },
  );

  testWidgets(
    'late copy result cannot bind form intent to unrelated selected source',
    (tester) async {
      final core = PreacceptConflictCore()
        ..saveAsCompletion = Completer<Object?>();
      await conflict(tester, core);
      await click(tester, find.text('另存副本后继续'));
      core.expectedSource = 'unrelated-source';
      await native('sourceChanging', 'unrelated-source');
      await tester.pumpAndSettle();
      core.saveAsCompletion!.complete({
        'name': 'copy.kdbx',
        'selection': 'copied-source',
        'savedAs': true,
      });
      await tester.pumpAndSettle();
      expect(find.byType(VaultSettingsDialog), findsNothing);
      expect(find.text('副本已保存，请解锁后继续使用。'), findsNothing);
      expect(core.attempts.length, 1);
      expect(core.saves, 0);
      await finish(tester);
    },
  );
}
