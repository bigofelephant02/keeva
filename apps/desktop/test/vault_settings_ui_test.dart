import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/main.dart';
import 'package:keeplune/vault_settings_dialog.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import 'editing_test.dart' show SyntheticCore, prepare, stageGroup;

class SettingsCore extends SyntheticCore {
  int settingsReads = 0;
  Completer<Object?>? settingsRead;
  final settings = <String, dynamic>{
    'epoch': 1,
    'revision': 0,
    'name': 'Synthetic Vault',
    'history_max_items': 10,
    'history_max_size': 6291456,
    'recycle_bin_enabled': true,
    'recycle_bin_group': 'synthetic-bin',
  };
  @override
  Future<Object?> handle(MethodCall call) async {
    if (call.method == 'syntheticVaultSettings') {
      settingsReads++;
      return settingsRead == null ? settings : settingsRead!.future;
    }
    return super.handle(call);
  }
}

Future<void> nativeSettings(WidgetTester tester, SyntheticCore core) async {
  unawaited(
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          coreChannel.name,
          const StandardMethodCodec().encodeMethodCall(
            MethodCall('vaultSettingsRequested', core.reportedInterface),
          ),
          (_) {},
        ),
  );
  await tester.pumpAndSettle();
}

Future<void> click(WidgetTester tester, Finder finder) async {
  await tester.pump();
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> finish(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'recycle automatically saves submitted changes before confirmation',
    (tester) async {
      final core = SettingsCore();
      await prepare(tester, core);
      core.dirty = true;
      await tester.tap(find.byTooltip('移入回收站'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('confirm-recycle')), findsOneWidget);
      expect(core.settingsReads, 3);
      expect(core.mutations, 0);
      expect(core.saves, 1);
      await finish(tester);
    },
  );

  testWidgets(
    'disabled recycle group deletion names the subtree and safely saves once',
    (tester) async {
      final core = SettingsCore();
      core.settings['recycle_bin_enabled'] = false;
      core.groupItems.add({
        'id': 'target',
        'parent': 'root',
        'name': 'Synthetic subtree',
        'depth': 1,
        'entries': 1,
      });
      await prepare(tester, core);
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('group-target')),
          matching: find.byTooltip('分组操作'),
        ),
      );
      await tester.pumpAndSettle();
      await click(tester, find.text('移入回收站'));
      expect(find.text('永久删除分组？'), findsOneWidget);
      expect(find.textContaining('此分组及其全部子分组'), findsOneWidget);
      await click(tester, find.byKey(const Key('confirm-recycle')));
      expect(core.lastMutation, {'kind': 'delete_group', 'id': 'target'});
      expect(core.mutations, 1);
      expect(core.saves, 1);
      await finish(tester);
    },
  );

  testWidgets(
    'disabled recycle batch confirmation submits one atomic delete and save',
    (tester) async {
      final core = SettingsCore();
      core.settings['recycle_bin_enabled'] = false;
      core.created.addAll([
        {'id': 'batch-one', 'title': 'Batch one', 'username': 'u1'},
        {'id': 'batch-two', 'title': 'Batch two', 'username': 'u2'},
      ]);
      await prepare(tester, core);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.tap(find.byKey(const Key('entry-0')));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();
      await click(tester, find.byKey(const Key('batch-recycle')));
      expect(find.text('永久删除 2 个条目？'), findsOneWidget);
      expect(core.mutations, 0);
      await click(
        tester,
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.widgetWithText(TextButton, '取消'),
        ),
      );
      expect(core.mutations, 0);
      await click(tester, find.byKey(const Key('batch-recycle')));
      await click(tester, find.byKey(const Key('confirm-recycle')));
      expect(core.lastMutation?['kind'], 'batch');
      expect(core.batchOperations.length, 2);
      expect(
        core.batchOperations.every(
          (operation) => operation['kind'] == 'delete_entry',
        ),
        isTrue,
      );
      expect(core.mutations, 1);
      expect(core.saves, 1);
      await finish(tester);
    },
  );

  testWidgets('native settings use a distinct action and name saves once', (
    tester,
  ) async {
    final core = SettingsCore();
    await prepare(tester, core);
    await nativeSettings(tester, core);
    expect(find.byType(VaultSettingsDialog), findsOneWidget);
    expect(core.settingsReads, 1);
    await tester.enterText(
      find.byKey(const Key('vault-settings-name')),
      'Synthetic renamed',
    );
    await click(tester, find.widgetWithText(KPrimaryAction, '保存'));
    expect(core.mutations, 1);
    expect(core.saves, 1);
    expect(core.lastMutation, {
      'kind': 'edit_metadata',
      'revision': 0,
      'name': 'Synthetic renamed',
    });
    expect(find.byType(VaultSettingsDialog), findsNothing);
    await finish(tester);
  });

  testWidgets('recycle policy saves once without changing history parameters', (
    tester,
  ) async {
    final core = SettingsCore();
    await prepare(tester, core);
    await nativeSettings(tester, core);
    await click(tester, find.byKey(const Key('vault-recycle-policy')));
    await click(tester, find.text('停用').last);
    expect(find.textContaining('已有回收站内容会保留'), findsOneWidget);
    await click(tester, find.widgetWithText(KPrimaryAction, '保存'));
    expect(core.lastMutation, {
      'kind': 'edit_metadata',
      'revision': 0,
      'recycle_bin_enabled': false,
    });
    expect(core.mutations, 1);
    expect(core.saves, 1);
    await finish(tester);
  });

  testWidgets('unset recycle policy remains absent on unrelated save', (
    tester,
  ) async {
    final core = SettingsCore();
    core.settings['recycle_bin_enabled'] = null;
    await prepare(tester, core);
    await nativeSettings(tester, core);
    expect(find.text('库内未设置（按默认启用）'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('vault-settings-name')),
      'Synthetic policy preserved',
    );
    await click(tester, find.widgetWithText(KPrimaryAction, '保存'));
    expect(core.lastMutation!.containsKey('recycle_bin_enabled'), isFalse);
    await finish(tester);
  });

  testWidgets(
    'disabled recycle deletion explicitly confirms and retries only save',
    (tester) async {
      final core = SettingsCore()..failSave = true;
      core.settings['recycle_bin_enabled'] = false;
      await prepare(tester, core);
      await tester.tap(find.byTooltip('移入回收站'));
      await tester.pumpAndSettle();
      expect(find.text('永久删除条目？'), findsOneWidget);
      expect(find.textContaining('此密码库已停用回收站'), findsOneWidget);
      await click(tester, find.text('取消'));
      expect(core.mutations, 0);
      await tester.tap(find.byTooltip('移入回收站'));
      await tester.pumpAndSettle();
      await click(tester, find.byKey(const Key('confirm-recycle')));
      expect(core.lastMutation, {'kind': 'delete_entry', 'id': 'synthetic-id'});
      expect(core.mutations, 1);
      expect(core.saves, 1);
      expect(find.text('保留修改并关闭'), findsOneWidget);
      expect(find.text('重试保存'), findsOneWidget);
      core.failSave = false;
      await click(tester, find.byKey(const Key('confirm-recycle')));
      expect(core.mutations, 1);
      expect(core.saves, 2);
      expect(core.dirty, isFalse);
      await finish(tester);
    },
  );

  testWidgets(
    'recycle policy query fails closed and never assumes permanent delete',
    (tester) async {
      final core = SettingsCore();
      core.settingsRead = Completer<Object?>();
      await prepare(tester, core);
      await tester.tap(find.byTooltip('移入回收站'));
      await tester.pump();
      core.settingsRead!.completeError(
        PlatformException(code: 'storage', message: 'synthetic private error'),
      );
      await tester.pumpAndSettle();
      expect(core.mutations, 0);
      expect(core.saves, 0);
      expect(find.byKey(const Key('confirm-recycle')), findsNothing);
      expect(find.textContaining('synthetic private'), findsNothing);
      await finish(tester);
    },
  );

  testWidgets('lock retires a policy query before confirmation is shown', (
    tester,
  ) async {
    final core = SettingsCore()..settingsRead = Completer<Object?>();
    core.settings['recycle_bin_enabled'] = false;
    await prepare(tester, core);
    await tester.tap(find.byTooltip('移入回收站'));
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
    core.settingsRead!.complete(core.settings);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('confirm-recycle')), findsNothing);
    expect(core.mutations, 0);
    expect(core.saves, 0);
    expect(tester.takeException(), isNull);
    await finish(tester);
  });

  testWidgets(
    'history change requires explicit confirmation and sends exact bytes',
    (tester) async {
      final core = SettingsCore();
      await prepare(tester, core);
      await nativeSettings(tester, core);
      await tester.enterText(find.byKey(const Key('history-size')), '2');
      await click(tester, find.widgetWithText(KPrimaryAction, '保存'));
      expect(core.mutations, 0);
      expect(find.textContaining('可能永久删除较早的历史版本'), findsOneWidget);
      await click(tester, find.widgetWithText(KPrimaryAction, '确认更改并保存'));
      expect(core.lastMutation, {
        'kind': 'edit_metadata',
        'revision': 0,
        'history_max_size': 2097152,
        'confirm_history_pruning': true,
      });
      expect(core.saves, 1);
      await finish(tester);
    },
  );

  testWidgets(
    'failed disk save freezes candidate and retry does not trim twice',
    (tester) async {
      final core = SettingsCore()..failSave = true;
      await prepare(tester, core);
      await nativeSettings(tester, core);
      await tester.enterText(find.byKey(const Key('history-items')), '0');
      await click(tester, find.widgetWithText(KPrimaryAction, '保存'));
      await click(tester, find.widgetWithText(KPrimaryAction, '确认更改并保存'));
      expect(core.mutations, 1);
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('history-items')))
            .enabled,
        isFalse,
      );
      core.failSave = false;
      await click(tester, find.widgetWithText(KPrimaryAction, '重试保存'));
      expect(core.mutations, 1);
      expect(core.saves, 2);
      expect(find.byType(VaultSettingsDialog), findsNothing);
      await finish(tester);
    },
  );

  for (final cancel in [false, true]) {
    testWidgets(
      'settings retry refreshes revoked authorization and ${cancel ? 'keeps candidate on cancel' : 'saves the accepted candidate'}',
      (tester) async {
        final core = SettingsCore()..failSave = true;
        await prepare(tester, core);
        await nativeSettings(tester, core);
        await tester.enterText(
          find.byKey(const Key('vault-settings-name')),
          'Preserved settings',
        );
        await click(tester, find.widgetWithText(KPrimaryAction, '保存'));
        expect(core.mutations, 1);
        expect(core.saves, 1);
        final acceptedRevision = core.historyRevision;
        final priorAuthorizations = core.authorizations;
        core
          ..authorized = false
          ..failSave = false
          ..cancelAuthorization = cancel;
        await click(tester, find.widgetWithText(KPrimaryAction, '重试保存'));
        expect(core.authorizations, priorAuthorizations + 1);
        expect(core.mutations, 1);
        expect(core.historyRevision, acceptedRevision);
        expect(core.saves, cancel ? 1 : 2);
        if (cancel) {
          expect(find.byType(VaultSettingsDialog), findsOneWidget);
          expect(tester.widget<TextField>(find.byKey(const Key('vault-settings-name'))).controller!.text, 'Preserved settings');
          expect(find.text('尚未授权保存，设置更改已保留'), findsOneWidget);
        } else {
          expect(find.byType(VaultSettingsDialog), findsNothing);
        }
        await finish(tester);
      },
    );
  }

  testWidgets(
    'missing and non-MiB metadata are preserved in a name-only save',
    (tester) async {
      final core = SettingsCore();
      core.settings['history_max_items'] = null;
      core.settings['history_max_size'] = 9007199254740993;
      await prepare(tester, core);
      await nativeSettings(tester, core);
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('history-size')))
            .controller!
            .text,
        '9007199254740993',
      );
      await tester.enterText(
        find.byKey(const Key('vault-settings-name')),
        'Exact limits',
      );
      await click(tester, find.widgetWithText(KPrimaryAction, '保存'));
      expect((core.lastMutation as Map).keys.toSet(), {
        'kind',
        'revision',
        'name',
      });
      await finish(tester);
    },
  );

  testWidgets('changing history again clears its confirmation', (tester) async {
    final core = SettingsCore();
    await prepare(tester, core);
    await nativeSettings(tester, core);
    await tester.enterText(find.byKey(const Key('history-items')), '3');
    await click(tester, find.widgetWithText(KPrimaryAction, '保存'));
    await click(tester, find.text('继续编辑'));
    await tester.enterText(find.byKey(const Key('history-items')), '2');
    await click(tester, find.widgetWithText(KPrimaryAction, '保存'));
    expect(core.mutations, 0);
    await finish(tester);
  });

  testWidgets('cancel keeps draft until the user explicitly discards it', (
    tester,
  ) async {
    final core = SettingsCore();
    await prepare(tester, core);
    await nativeSettings(tester, core);
    await tester.enterText(
      find.byKey(const Key('vault-settings-name')),
      'Unsaved settings',
    );
    await click(tester, find.widgetWithText(KTextAction, '取消'));
    expect(find.byType(VaultSettingsDialog), findsOneWidget);
    await click(tester, find.text('继续编辑'));
    expect(find.text('Unsaved settings'), findsOneWidget);
    await click(tester, find.widgetWithText(KTextAction, '取消'));
    await click(tester, find.text('放弃更改'));
    expect(core.mutations, 0);
    expect(find.byType(VaultSettingsDialog), findsNothing);
    await finish(tester);
  });

  testWidgets('read-only settings offer inspection only', (tester) async {
    final core = SettingsCore()..readOnly = true;
    await prepare(tester, core);
    await nativeSettings(tester, core);
    expect(find.text('当前密码库为只读，可查看设置。'), findsOneWidget);
    expect(find.widgetWithText(KPrimaryAction, '保存'), findsNothing);
    expect(core.authorizations, 0);
    await finish(tester);
  });

  testWidgets('cancelled directory grant keeps settings without mutation', (
    tester,
  ) async {
    final core = SettingsCore()..cancelAuthorization = true;
    await prepare(tester, core);
    await nativeSettings(tester, core);
    await tester.enterText(
      find.byKey(const Key('vault-settings-name')),
      'Kept after cancel',
    );
    await click(tester, find.widgetWithText(KPrimaryAction, '保存'));
    expect(find.text('Kept after cancel'), findsOneWidget);
    expect(core.mutations, 0);
    expect(core.saves, 0);
    await finish(tester);
  });

  testWidgets('lock clears form controllers and rejects late disk completion', (
    tester,
  ) async {
    final core = SettingsCore()..saveCompletion = Completer<Object?>();
    await prepare(tester, core);
    await nativeSettings(tester, core);
    final controller = tester
        .widget<TextField>(find.byKey(const Key('vault-settings-name')))
        .controller!;
    await tester.enterText(
      find.byKey(const Key('vault-settings-name')),
      'Retired settings',
    );
    await click(tester, find.widgetWithText(KPrimaryAction, '保存'));
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          coreChannel.name,
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('locked'),
          ),
          (_) {},
        );
    await tester.pumpAndSettle();
    expect(controller.text, isEmpty);
    expect(find.byType(VaultSettingsDialog), findsNothing);
    core.saveCompletion!.complete(null);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('unlock')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await finish(tester);
  });

  testWidgets('settings automatically save submitted changes before reading', (
    tester,
  ) async {
    final core = SettingsCore();
    await prepare(tester, core);
    core.dirty = true;
    await nativeSettings(tester, core);
    expect(core.saves, 1);
    expect(core.dirty, isFalse);
    // Safe-save reads the expected revision and verified title, then settings
    // takes its own snapshot only after that save has completed.
    expect(core.settingsReads, 3);
    expect(find.byType(VaultSettingsDialog), findsOneWidget);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('vault-settings-name')))
          .enabled,
      isTrue,
    );
    expect(core.mutations, 0);
    await finish(tester);
  });

  testWidgets(
    'settings save failure preserves content and retries on next open',
    (tester) async {
      final core = SettingsCore();
      await prepare(tester, core);
      core
        ..dirty = true
        ..failSave = true;
      await nativeSettings(tester, core);
      expect(core.saves, 1);
      expect(core.dirty, isTrue);
      expect(core.settingsReads, 1);
      expect(core.mutations, 0);
      expect(find.byType(VaultSettingsDialog), findsNothing);
      core.failSave = false;
      await nativeSettings(tester, core);
      expect(core.saves, 2);
      expect(core.settingsReads, 4);
      expect(find.byType(VaultSettingsDialog), findsOneWidget);
      await finish(tester);
    },
  );

  testWidgets(
    'settings wait for save and duplicate open cannot start another',
    (tester) async {
      final core = SettingsCore();
      await prepare(tester, core);
      core
        ..dirty = true
        ..saveCompletion = Completer<Object?>();
      await nativeSettings(tester, core);
      expect(core.saves, 1);
      expect(core.settingsReads, 1);
      expect(find.byType(VaultSettingsDialog), findsNothing);
      await nativeSettings(tester, core);
      expect(core.saves, 1);
      core.saveCompletion!.complete(null);
      await tester.pumpAndSettle();
      expect(core.settingsReads, 3);
      expect(find.byType(VaultSettingsDialog), findsOneWidget);
      await finish(tester);
    },
  );

  testWidgets('lock during prerequisite save never publishes settings', (
    tester,
  ) async {
    final core = SettingsCore();
    await prepare(tester, core);
    core
      ..dirty = true
      ..saveCompletion = Completer<Object?>();
    await nativeSettings(tester, core);
    expect(core.saves, 1);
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
    expect(core.settingsReads, 1);
    expect(find.byType(VaultSettingsDialog), findsNothing);
    expect(find.byKey(const Key('unlock')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await finish(tester);
  });

  testWidgets(
    'conflicting prerequisite save cancels settings and keeps changes',
    (tester) async {
      final core = SettingsCore();
      await prepare(tester, core);
      await stageGroup(tester, core);
      core.conflictSave = true;
      await nativeSettings(tester, core);
      expect(find.text('修改尚未保存'), findsOneWidget);
      expect(find.byType(VaultSettingsDialog), findsNothing);
      expect(core.mutations, 1);
      await click(tester, find.text('取消'));
      expect(core.dirty, isTrue);
      expect(core.saves, 1);
      expect(find.byType(VaultSettingsDialog), findsNothing);
      await finish(tester);
    },
  );

  testWidgets('lock revokes a settings query before its dialog is published', (
    tester,
  ) async {
    final core = SettingsCore()..settingsRead = Completer<Object?>();
    await prepare(tester, core);
    await nativeSettings(tester, core);
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          coreChannel.name,
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('locked'),
          ),
          (_) {},
        );
    await tester.pumpAndSettle();
    core.settingsRead!.complete(core.settings);
    await tester.pumpAndSettle();
    expect(find.byType(VaultSettingsDialog), findsNothing);
    expect(find.byKey(const Key('unlock')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await finish(tester);
  });

  testWidgets(
    'small dark window with large text remains scrollable and can save',
    (tester) async {
      final core = SettingsCore();
      await prepare(tester, core);
      tester.view.physicalSize = const Size(700, 600);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      await nativeSettings(tester, core);
      expect(tester.takeException(), isNull);
      await tester.enterText(
        find.byKey(const Key('vault-settings-name')),
        'Narrow settings',
      );
      await click(tester, find.text('保存'));
      expect(core.saves, 1);
      expect(tester.takeException(), isNull);
      await finish(tester);
    },
  );
}
