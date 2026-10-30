import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/main.dart';
import 'package:keeplune/vault_settings_dialog.dart';

import 'editing_test.dart' show SyntheticCore, prepare;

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

Future<void> nativeSettings(WidgetTester tester) async {
  unawaited(
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          coreChannel.name,
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('vaultSettingsRequested'),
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
  testWidgets('native settings use a distinct action and name saves once', (
    tester,
  ) async {
    final core = SettingsCore();
    await prepare(tester, core);
    await nativeSettings(tester);
    expect(find.byType(VaultSettingsDialog), findsOneWidget);
    expect(core.settingsReads, 1);
    await tester.enterText(
      find.byKey(const Key('vault-settings-name')),
      'Synthetic renamed',
    );
    await click(tester, find.widgetWithText(FilledButton, '保存'));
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

  testWidgets(
    'history change requires explicit confirmation and sends exact bytes',
    (tester) async {
      final core = SettingsCore();
      await prepare(tester, core);
      await nativeSettings(tester);
      await tester.enterText(find.byKey(const Key('history-size')), '2');
      await click(tester, find.widgetWithText(FilledButton, '保存'));
      expect(core.mutations, 0);
      expect(find.text('请先确认历史版本可能被永久删除'), findsOneWidget);
      await click(tester, find.byType(CheckboxListTile));
      await click(tester, find.widgetWithText(FilledButton, '保存'));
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
      await nativeSettings(tester);
      await tester.enterText(find.byKey(const Key('history-items')), '0');
      await click(tester, find.byType(CheckboxListTile));
      await click(tester, find.widgetWithText(FilledButton, '保存'));
      expect(core.mutations, 1);
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('history-items')))
            .enabled,
        isFalse,
      );
      core.failSave = false;
      await click(tester, find.widgetWithText(FilledButton, '重试保存'));
      expect(core.mutations, 1);
      expect(core.saves, 2);
      expect(find.byType(VaultSettingsDialog), findsNothing);
      await finish(tester);
    },
  );

  testWidgets(
    'missing and non-MiB metadata are preserved in a name-only save',
    (tester) async {
      final core = SettingsCore();
      core.settings['history_max_items'] = null;
      core.settings['history_max_size'] = 9007199254740993;
      await prepare(tester, core);
      await nativeSettings(tester);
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
      await click(tester, find.widgetWithText(FilledButton, '保存'));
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
    await nativeSettings(tester);
    await tester.enterText(find.byKey(const Key('history-items')), '3');
    await click(tester, find.byType(CheckboxListTile));
    await tester.enterText(find.byKey(const Key('history-items')), '2');
    await click(tester, find.widgetWithText(FilledButton, '保存'));
    expect(core.mutations, 0);
    await finish(tester);
  });

  testWidgets('cancel keeps draft until the user explicitly discards it', (
    tester,
  ) async {
    final core = SettingsCore();
    await prepare(tester, core);
    await nativeSettings(tester);
    await tester.enterText(
      find.byKey(const Key('vault-settings-name')),
      'Unsaved settings',
    );
    await click(tester, find.widgetWithText(TextButton, '取消'));
    expect(find.byType(VaultSettingsDialog), findsOneWidget);
    await click(tester, find.text('继续编辑'));
    expect(find.text('Unsaved settings'), findsOneWidget);
    await click(tester, find.widgetWithText(TextButton, '取消'));
    await click(tester, find.text('放弃更改'));
    expect(core.mutations, 0);
    expect(find.byType(VaultSettingsDialog), findsNothing);
    await finish(tester);
  });

  testWidgets('read-only and existing unsaved changes offer inspection only', (
    tester,
  ) async {
    final core = SettingsCore()..readOnly = true;
    await prepare(tester, core);
    await nativeSettings(tester);
    expect(find.text('当前密码库为只读，可查看设置。'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, '保存'), findsNothing);
    expect(core.authorizations, 0);
    await finish(tester);
  });

  testWidgets('cancelled directory grant keeps settings without mutation', (
    tester,
  ) async {
    final core = SettingsCore()..cancelAuthorization = true;
    await prepare(tester, core);
    await nativeSettings(tester);
    await tester.enterText(
      find.byKey(const Key('vault-settings-name')),
      'Kept after cancel',
    );
    await click(tester, find.widgetWithText(FilledButton, '保存'));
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
    await nativeSettings(tester);
    final controller = tester
        .widget<TextField>(find.byKey(const Key('vault-settings-name')))
        .controller!;
    await tester.enterText(
      find.byKey(const Key('vault-settings-name')),
      'Retired settings',
    );
    await click(tester, find.widgetWithText(FilledButton, '保存'));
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

  testWidgets('existing unsaved model changes block settings mutation', (
    tester,
  ) async {
    final core = SettingsCore();
    await prepare(tester, core);
    core.dirty = true;
    await nativeSettings(tester);
    expect(find.text('请先保存密码库中的修改，再调整设置。'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, '保存'), findsNothing);
    expect(core.mutations, 0);
    await finish(tester);
  });

  testWidgets('lock revokes a settings query before its dialog is published', (
    tester,
  ) async {
    final core = SettingsCore()..settingsRead = Completer<Object?>();
    await prepare(tester, core);
    await nativeSettings(tester);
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
      await nativeSettings(tester);
      expect(tester.takeException(), isNull);
      await tester.enterText(
        find.byKey(const Key('vault-settings-name')),
        'Narrow settings',
      );
      await click(tester, find.widgetWithText(FilledButton, '保存'));
      expect(core.saves, 1);
      expect(tester.takeException(), isNull);
      await finish(tester);
    },
  );
}
