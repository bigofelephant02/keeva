import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/main.dart';
import 'package:keeplune/preferences_dialog.dart';

import 'editing_test.dart' show SyntheticCore;

class PreferencesBackend {
  Map<String, dynamic> preferences = {
    'appearance': 'system',
    'listDensity': 'standard',
    'idleMinutes': 5,
    'clipboardSeconds': 30,
    'restoreRecentVault': false,
    'restoreNavigation': false,
    'backupEnabled': true,
    'backupLimit': 12,
  };
  bool fail = false;
  bool restoreConflict = false,
      restoreUncertain = false,
      failRestoredReload = false;
  final closedSelections = <String?>[];
  final SyntheticCore vaultCore = SyntheticCore();
  bool resetAfterUncertain = false;
  int restoreCalls = 0, reloadCalls = 0, closeSelectionCalls = 0;
  bool cancelRestoreAuthorization = false,
      changeRevisionDuringAuthorization = false;
  Completer<Object?>? pendingRestoreAuthorization;
  String? vaultName;
  int writes = 0, backupReads = 0;
  Completer<Object?>? pending, pendingVerification;
  Future<Object?> handle(MethodCall call) async {
    switch (call.method) {
      case 'preferences':
        return preferences;
      case 'setPreferences':
        writes++;
        final value = Map<String, dynamic>.from(call.arguments as Map);
        expect(value.keys.toSet(), {
          'appearance',
          'listDensity',
          'idleMinutes',
          'clipboardSeconds',
          'restoreRecentVault',
          'restoreNavigation',
          'backupEnabled',
          'backupLimit',
        });
        if (fail)
          throw PlatformException(code: 'preferences', message: '无法保存设置，请重试');
        if (pending != null) return pending!.future;
        preferences = value;
        return preferences;
      case 'open':
        if (resetAfterUncertain)
          expect((call.arguments as Map)['selection'], isNull);
        return vaultName == null
            ? null
            : {'name': vaultName, 'selection': vaultCore.expectedSource};
      case 'backupReadScopeIdentity':
        return {'host': 2, 'source': 1, 'sourceEpoch': 1, 'registration': 9};
      case 'closeBackupReadScope':
        return true;
      case 'syntheticBackupVerify':
        if (pendingVerification != null) return pendingVerification!.future;
        return jsonEncode({'name': 'Synthetic backup', 'total': 2});
      case 'syntheticTypedBackupRestore':
        restoreCalls++;
        final args = call.arguments as Map;
        expect(args, {
          'host': 2,
          'writer': 17,
          'handle': 1,
          'epoch': 1,
          'writeRegistration': 23,
          'source': 1,
          'sourceEpoch': 1,
          'readRegistration': 9,
          'readHandle': 1,
          'readEpoch': 1,
          'verifiedToken': 13,
          'expectedRevision': vaultCore.historyRevision,
          'retentionLimit': 12,
          'password': 'synthetic-backup-password',
        });
        expect(vaultCore.authorized, isTrue);
        if (restoreUncertain) {
          resetAfterUncertain = true;
          vaultCore.snapshotUnlocked = false;
          throw PlatformException(code: 'core_15');
        }
        if (restoreConflict) throw PlatformException(code: 'core_10');
        vaultCore.snapshotUnlocked = false;
        return true;
      case 'reload':
        reloadCalls++;
        expect(call.arguments, {'selection': vaultCore.expectedSource});
        vaultCore.expectedSource = 'restored-source';
        if (failRestoredReload) {
          resetAfterUncertain = true;
          await native('sourceChanging', vaultCore.expectedSource);
          throw PlatformException(
            code: 'core_13',
            message: 'synthetic private transport detail',
          );
        }
        return {
          'name': 'restored.kdbx',
          'selection': 'restored-source',
          'recovery': 0,
        };
      case 'closeSelection':
        closeSelectionCalls++;
        closedSelections.add((call.arguments as Map)['selection'] as String?);
        expect(call.arguments, {'selection': vaultCore.expectedSource});
        vaultCore.snapshotUnlocked = false;
        await native('sessionRevoked');
        return true;
      case 'selectVaultWriteScope':
        final allowed = await handle(
          MethodCall('syntheticSelectWriteDirectory', call.arguments),
        );
        if (allowed != true) return null;
        if ((call.arguments as Map)['handle'] == null)
          return {'grantOnly': true, 'selection': vaultCore.expectedSource};
        return {
          'host': 2,
          'source': 1,
          'handle': 1,
          'epoch': 1,
          'registration': 61,
          'selection': vaultCore.expectedSource,
          'ticket': 'synthetic-editing-authorization',
        };
      case 'syntheticSelectWriteDirectory':
        vaultCore.authorizations++;
        if (pendingRestoreAuthorization != null)
          return pendingRestoreAuthorization!.future;
        if (cancelRestoreAuthorization) return false;
        vaultCore.authorized = true;
        if (changeRevisionDuringAuthorization) vaultCore.historyRevision++;
        return true;
      case 'syntheticBackupList':
        backupReads++;
        return jsonEncode([
          {
            'name': 'keeplune-backup-0123456789abcdef-1700000000-a-1.kdbx',
            'unixSeconds': 1700000000,
            'bytes': 2048,
            'kind': 'automatic',
          },
          {
            'name': 'keeplune-backup-0123456789abcdef-1700000100-h-2.kdbx',
            'unixSeconds': 1700000100,
            'bytes': 4096,
            'kind': 'highRisk',
          },
        ]);
      case 'recentVaults':
        return [];
      default:
        return vaultCore.handle(call);
    }
  }
}

Future<void> setup(
  WidgetTester tester,
  PreferencesBackend backend, {
  Size size = const Size(1120, 760),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(coreChannel, backend.handle);
  addTearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(coreChannel, null),
  );
  await tester.pumpWidget(const KeepluneApp());
  await tester.pumpAndSettle();
}

Future<void> choose(WidgetTester tester, String key, String text) async {
  await tester.ensureVisible(find.byKey(Key(key)));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(Key(key)));
  await tester.pumpAndSettle();
  await tester.tap(find.text(text).last);
  await tester.pumpAndSettle();
}

Future<void> unlockForBackup(
  WidgetTester tester,
  PreferencesBackend backend,
) async {
  backend.vaultName = 'synthetic.kdbx';
  await tester.tap(find.byKey(const Key('open')));
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const Key('password')), 'synthetic-only');
  await tester.tap(find.byKey(const Key('unlock')));
  await tester.pumpAndSettle();
}

Future<void> confirmBackupRestore(WidgetTester tester) async {
  unawaited(native('backupListRequested'));
  await tester.pumpAndSettle();
  await tester.tap(find.textContaining('每日自动'));
  await tester.pumpAndSettle();
  await tester.enterText(
    find.byKey(const Key('backup-password')),
    'synthetic-backup-password',
  );
  await tester.tap(find.byKey(const Key('backup-verify')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('backup-restore')));
  await tester.pumpAndSettle();
}

Future<void> openPreferences(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('preferences')));
  await tester.pumpAndSettle();
}

Future<void> native(String name, [Object? value]) =>
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          coreChannel.name,
          const StandardMethodCodec().encodeMethodCall(MethodCall(name, value)),
          (_) {},
        );
void main() {
  test('recent file location defaults on and preserves explicit opt-out', () {
    expect(const AppPreferences().restoreRecentVault, isTrue);
    expect(AppPreferences.fromMap({}).restoreRecentVault, isTrue);
    expect(
      AppPreferences.fromMap({'restoreRecentVault': false}).restoreRecentVault,
      isFalse,
    );
  });
  test('malformed preferences fall back to bounded defaults', () {
    final value = AppPreferences.fromMap({
      'appearance': true,
      'listDensity': 'oversized',
      'idleMinutes': 2.0,
      'clipboardSeconds': false,
    });
    expect(value.toMap(), {
      'appearance': 'system',
      'listDensity': 'standard',
      'idleMinutes': 5,
      'clipboardSeconds': 30,
      'restoreRecentVault': true,
      'restoreNavigation': false,
      'backupEnabled': true,
      'backupLimit': 12,
    });
  });
  testWidgets('navigation restoration is an explicit saved preference', (
    tester,
  ) async {
    final backend = PreferencesBackend();
    await setup(tester, backend);
    await openPreferences(tester);
    await tester.tap(find.byKey(const Key('restore-navigation-preference')));
    await tester.ensureVisible(find.byKey(const Key('save-preferences')));
    await tester.tap(find.byKey(const Key('save-preferences')));
    await tester.pumpAndSettle();
    expect(backend.preferences['restoreNavigation'], isTrue);
    await openPreferences(tester);
    expect(
      tester
          .widget<SwitchListTile>(
            find.byKey(const Key('restore-navigation-preference')),
          )
          .value,
      isTrue,
    );
  });
  testWidgets(
    'branded unlock stays usable at minimum size with long selected names',
    (tester) async {
      final backend = PreferencesBackend()
        ..vaultName = '${List.filled(30, '合成').join()}.kdbx';
      await setup(tester, backend, size: const Size(900, 640));
      await tester.tap(find.byKey(const Key('open')));
      await tester.pumpAndSettle();
      expect(find.text('选择密钥文件'), findsNothing);
      expect(find.text('同时使用主密码'), findsNothing);
      expect(find.byKey(const Key('password')), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('unlock')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('unlock')), findsOneWidget);
      expect(find.byType(Image), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'preferences save appearance and bounded security choices without secret data',
    (tester) async {
      final backend = PreferencesBackend();
      await setup(tester, backend, size: const Size(900, 640));
      await openPreferences(tester);
      await choose(tester, 'appearance-preference', '深色');
      await choose(tester, 'density-preference', '紧凑');
      await choose(tester, 'idle-preference', '2 分钟');
      await choose(tester, 'clipboard-preference', '15 秒');
      await choose(tester, 'backup-limit', '3 份');
      await tester.ensureVisible(find.byKey(const Key('save-preferences')));
      await tester.tap(find.byKey(const Key('save-preferences')));
      await tester.pumpAndSettle();
      expect(backend.preferences, {
        'appearance': 'dark',
        'listDensity': 'compact',
        'idleMinutes': 2,
        'clipboardSeconds': 15,
        'restoreRecentVault': false,
        'restoreNavigation': false,
        'backupEnabled': true,
        'backupLimit': 3,
      });
      expect(
        tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
        ThemeMode.dark,
      );
      expect(
        tester.widget<VaultWindow>(find.byType(VaultWindow)).listDensity,
        'compact',
      );
      expect(find.byType(PreferencesDialog), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'canceling settings leaves appearance and native preferences unchanged',
    (tester) async {
      final backend = PreferencesBackend();
      await setup(tester, backend);
      await openPreferences(tester);
      await choose(tester, 'appearance-preference', '深色');
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(backend.writes, 0);
      expect(
        tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
        ThemeMode.system,
      );
    },
  );
  testWidgets('settings failure keeps choices and permits retry', (
    tester,
  ) async {
    final backend = PreferencesBackend()..fail = true;
    await setup(tester, backend);
    await openPreferences(tester);
    await choose(tester, 'appearance-preference', '浅色');
    await tester.tap(find.byKey(const Key('save-preferences')));
    await tester.pumpAndSettle();
    expect(find.text('无法保存设置，请重试'), findsOneWidget);
    backend.fail = false;
    await tester.tap(find.byKey(const Key('save-preferences')));
    await tester.pumpAndSettle();
    expect(backend.writes, 2);
    expect(backend.preferences['appearance'], 'light');
  });
  testWidgets('saved appearance is loaded by a new application state', (
    tester,
  ) async {
    final backend = PreferencesBackend()
      ..preferences = {
        'appearance': 'dark',
        'listDensity': 'compact',
        'idleMinutes': 10,
        'clipboardSeconds': 60,
        'restoreRecentVault': false,
        'restoreNavigation': false,
        'backupEnabled': true,
        'backupLimit': 12,
      };
    await setup(tester, backend);
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.dark,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.pumpWidget(const KeepluneApp());
    await tester.pumpAndSettle();
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.dark,
    );
    await openPreferences(tester);
    expect(find.text('10 分钟'), findsOneWidget);
    expect(find.text('60 秒'), findsOneWidget);
  });
  testWidgets(
    'lock dismisses settings and a late save cannot close a later dialog',
    (tester) async {
      final backend = PreferencesBackend()..pending = Completer<Object?>();
      await setup(tester, backend);
      await openPreferences(tester);
      await tester.tap(find.byKey(const Key('save-preferences')));
      await tester.pump();
      await native('locked');
      await tester.pumpAndSettle();
      expect(find.byType(PreferencesDialog), findsNothing);
      await openPreferences(tester);
      backend.pending!.complete({
        'appearance': 'dark',
        'listDensity': 'standard',
        'idleMinutes': 5,
        'clipboardSeconds': 30,
        'restoreRecentVault': false,
        'restoreNavigation': false,
        'backupEnabled': true,
        'backupLimit': 12,
      });
      await tester.pumpAndSettle();
      expect(find.byType(PreferencesDialog), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
    },
  );
  testWidgets('native settings and help commands open useful views', (
    tester,
  ) async {
    await setup(tester, PreferencesBackend());
    final settings = native('settingsRequested');
    await tester.pumpAndSettle();
    expect(find.byType(PreferencesDialog), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    await settings;
    final help = native('helpRequested');
    await tester.pumpAndSettle();
    expect(find.text('使用 Keeplune'), findsOneWidget);
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    await help;
  });

  testWidgets('backup list shows daily and high-risk snapshots', (
    tester,
  ) async {
    final backend = PreferencesBackend();
    await setup(tester, backend);
    unawaited(native('backupListRequested'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('backup-list-dialog')), findsOneWidget);
    unawaited(native('backupListRequested'));
    await tester.pumpAndSettle();
    expect(backend.backupReads, 1);
    expect(find.byKey(const Key('backup-list-dialog')), findsOneWidget);
    expect(find.textContaining('高风险操作前'), findsOneWidget);
    expect(find.textContaining('每日自动'), findsOneWidget);
    expect(find.textContaining('2.0 KB'), findsOneWidget);
    expect(find.textContaining('keeplune-backup-'), findsNothing);
    expect(find.textContaining('.000'), findsNothing);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('backup-list-dialog')), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('backup verification returns only name and entry count', (
    tester,
  ) async {
    final backend = PreferencesBackend();
    await setup(tester, backend);
    unawaited(native('backupListRequested'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('每日自动'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('backup-password-dialog')), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('backup-password')),
      'synthetic-backup-password',
    );
    await tester.tap(find.byKey(const Key('backup-verify')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('backup-verify-result')), findsOneWidget);
    expect(find.textContaining('Synthetic backup'), findsOneWidget);
    expect(find.textContaining('条目数：2'), findsOneWidget);
    await tester.tap(find.text('关闭').last);
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'uncertain restore clears old projections and permits a fresh open',
    (tester) async {
      final backend = PreferencesBackend()..restoreUncertain = true;
      await setup(tester, backend);
      await unlockForBackup(tester, backend);
      await tester.tap(find.text('Synthetic title'));
      await tester.pumpAndSettle();
      await confirmBackupRestore(tester);
      await tester.tap(find.byKey(const Key('backup-restore-confirm')));
      await tester.pumpAndSettle();
      expect(find.text('恢复结果需要确认'), findsOneWidget);
      expect(find.textContaining('文件可能已恢复'), findsOneWidget);
      expect(find.text('Synthetic title'), findsNothing);
      expect(find.byKey(const Key('unlock')), findsNothing);
      expect(backend.restoreCalls, 1);
      expect(backend.closeSelectionCalls, 1);
      expect(backend.reloadCalls, 0);
      await tester.tap(find.text('关闭').last);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('open')), findsOneWidget);
      await tester.tap(find.byKey(const Key('open')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('password')), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'committed backup restore reload failure closes the new native source selection',
    (tester) async {
      final backend = PreferencesBackend()..failRestoredReload = true;
      await setup(tester, backend);
      await unlockForBackup(tester, backend);
      final oldSelection = backend.vaultCore.expectedSource;
      await tester.tap(find.text('Synthetic title'));
      await tester.pumpAndSettle();
      await confirmBackupRestore(tester);
      await tester.tap(find.byKey(const Key('backup-restore-confirm')));
      await tester.pumpAndSettle();
      expect(backend.restoreCalls, 1);
      expect(backend.reloadCalls, 1);
      expect(backend.closeSelectionCalls, 1);
      expect(backend.closedSelections, ['restored-source']);
      expect(backend.closedSelections, isNot(contains(oldSelection)));
      expect(find.text('恢复结果需要确认'), findsOneWidget);
      expect(find.textContaining('文件可能已恢复'), findsOneWidget);
      expect(
        find.textContaining('synthetic private transport detail'),
        findsNothing,
      );
      expect(find.text('Synthetic title'), findsNothing);
      expect(find.byKey(const Key('unlock')), findsNothing);
      expect(find.text('备份已恢复，请使用该备份密码解锁'), findsNothing);
      await tester.tap(find.text('关闭').last);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('open')), findsOneWidget);
      await tester.tap(find.byKey(const Key('open')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('password')), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final event in ['locked', 'sessionRevoked'])
    testWidgets(
      'a verification completed after $event cannot reopen backup details',
      (tester) async {
        final backend = PreferencesBackend()
          ..pendingVerification = Completer<Object?>();
        await setup(tester, backend);
        await unlockForBackup(tester, backend);
        unawaited(native('backupListRequested'));
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('每日自动'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('backup-password')),
          'synthetic-backup-password',
        );
        await tester.tap(find.byKey(const Key('backup-verify')));
        await tester.pumpAndSettle();
        await native(event);
        await tester.pumpAndSettle();
        backend.pendingVerification!.complete(
          jsonEncode({'name': 'Synthetic backup', 'total': 2}),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('backup-list-dialog')), findsNothing);
        expect(find.byKey(const Key('backup-verify-result')), findsNothing);
        expect(backend.restoreCalls, 0);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

  testWidgets('locking the vault retires a pending restore confirmation', (
    tester,
  ) async {
    final backend = PreferencesBackend();
    await setup(tester, backend);
    await unlockForBackup(tester, backend);
    await confirmBackupRestore(tester);
    await native('locked');
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('backup-restore-confirm-dialog')),
      findsNothing,
    );
    expect(backend.restoreCalls, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('restoring a backup confirms and reopens the restored vault', (
    tester,
  ) async {
    final backend = PreferencesBackend();
    await setup(tester, backend);
    await unlockForBackup(tester, backend);
    unawaited(native('backupListRequested'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('每日自动'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('backup-password')),
      'synthetic-backup-password',
    );
    await tester.tap(find.byKey(const Key('backup-verify')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('backup-restore')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('backup-restore-confirm-dialog')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('backup-restore-confirm')));
    await tester.pumpAndSettle();
    expect(backend.restoreCalls, 1);
    expect(backend.reloadCalls, 1);
    expect(backend.closeSelectionCalls, 0);
    expect(find.text('备份已恢复，请使用该备份密码解锁'), findsOneWidget);
    expect(find.byKey(const Key('unlock')), findsOneWidget);
    expect(find.byKey(const Key('password')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'restore conflict keeps the current vault and explains recovery',
    (tester) async {
      final backend = PreferencesBackend()..restoreConflict = true;
      await setup(tester, backend);
      await unlockForBackup(tester, backend);
      unawaited(native('backupListRequested'));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('每日自动'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('backup-password')),
        'synthetic-backup-password',
      );
      await tester.tap(find.byKey(const Key('backup-verify')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('backup-restore')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('backup-restore-confirm')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('backup-restore-error')), findsOneWidget);
      expect(find.textContaining('未执行替换'), findsOneWidget);
      expect(backend.restoreCalls, 1);
      expect(backend.reloadCalls, 0);
      expect(backend.closeSelectionCalls, 0);
      await tester.tap(find.text('关闭').last);
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'backup restore authorization cancellation does not dispatch typed restore',
    (tester) async {
      final backend = PreferencesBackend()..cancelRestoreAuthorization = true;
      await setup(tester, backend);
      await unlockForBackup(tester, backend);
      backend.vaultCore.authorized = false;
      await confirmBackupRestore(tester);
      await tester.tap(find.byKey(const Key('backup-restore-confirm')));
      await tester.pumpAndSettle();
      expect(backend.vaultCore.authorizations, 1);
      expect(backend.restoreCalls, 0);
      expect(backend.reloadCalls, 0);
      expect(backend.closeSelectionCalls, 0);
      expect(find.byKey(const Key('backup-restore-error')), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'authorization cannot replace the revision observed before restore confirmation',
    (tester) async {
      final backend = PreferencesBackend()
        ..changeRevisionDuringAuthorization = true;
      await setup(tester, backend);
      await unlockForBackup(tester, backend);
      backend.vaultCore.authorized = false;
      await confirmBackupRestore(tester);
      await tester.tap(find.byKey(const Key('backup-restore-confirm')));
      await tester.pumpAndSettle();
      expect(backend.vaultCore.authorizations, 1);
      expect(backend.vaultCore.historyRevision, 1);
      expect(backend.restoreCalls, 0);
      expect(backend.reloadCalls, 0);
      expect(backend.closeSelectionCalls, 0);
      expect(find.byKey(const Key('backup-restore-error')), findsOneWidget);
      expect(find.textContaining('未执行替换'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'lock during restore authorization prevents typed dispatch and reload',
    (tester) async {
      final backend = PreferencesBackend()
        ..pendingRestoreAuthorization = Completer<Object?>();
      await setup(tester, backend);
      await unlockForBackup(tester, backend);
      backend.vaultCore.authorized = false;
      await confirmBackupRestore(tester);
      await tester.tap(find.byKey(const Key('backup-restore-confirm')));
      await tester.pumpAndSettle();
      await native('locked');
      await tester.pumpAndSettle();
      backend.pendingRestoreAuthorization!.complete(true);
      await tester.pumpAndSettle();
      expect(backend.restoreCalls, 0);
      expect(backend.reloadCalls, 0);
      expect(backend.closeSelectionCalls, 0);
      expect(find.byKey(const Key('unlock')), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
