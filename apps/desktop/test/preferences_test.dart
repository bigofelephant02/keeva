import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keeplune/platform/composition.dart';
import 'package:keeplune/platform/contracts.dart';
import 'package:keeplune/main.dart';
import 'package:keeplune/preferences_dialog.dart';

import 'synthetic_preference_storage.dart';

import 'editing_test.dart' show SyntheticCore;
import 'synthetic_macos_host.dart';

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
  final SyntheticCore vaultCore = SyntheticCore();
  String? vaultName;
  int writes = 0;
  Completer<Object?>? pending, pendingRead;
  Future<Object?> handle(MethodCall call) async {
    switch (call.method) {
      case 'preferences':
        return pendingRead?.future ?? preferences;
      case 'readPreferences':
        return jsonEncode(
          await (pendingRead?.future ?? Future.value(preferences)),
        );
      case 'writePreferences':
        writes++;
        final value =
            jsonDecode(call.arguments as String) as Map<String, dynamic>;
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
        if (pending != null) return jsonEncode(await pending!.future);
        preferences = value;
        return call.arguments;
      case 'adoptSelection':
      case 'syntheticRemember':
        return true;
      case 'open':
        return vaultName == null
            ? null
            : {'name': vaultName, 'selection': vaultCore.expectedSource};
      case 'syntheticLastOpened':
        return null;
      default:
        return vaultCore.handle(call);
    }
  }
}

Widget preferencesFixtureApp() {
  final host = syntheticMacosHost();
  return ProviderScope(
    overrides: [
      platformServicesProvider.overrideWithValue(
        PlatformServices(
          hasSystemAppMenu: host.hasSystemAppMenu,
          vaultFiles: host.vaultFiles,
          runtime: host.runtime,
          vaultUnlockAccess: host.vaultUnlockAccess,
          entryMetadataStore: host.entryMetadataStore,
          preferences: const SyntheticPreferenceStorage(coreChannel),
          safeWriteAccess: host.safeWriteAccess,
          recoveryReadAccess: host.recoveryReadAccess,
          systemLockEvents: host.systemLockEvents,
          revokeVaultSessions: host.revokeVaultSessions,
          secureInput: host.secureInput,
          workspaceWindow: host.workspaceWindow,
        ),
      ),
    ],
    child: KeepluneApp(home: buildVaultWindow()),
  );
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
  await tester.pumpWidget(preferencesFixtureApp());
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

Future<void> openPreferences(WidgetTester tester) async {
  unawaited(native('settingsRequested'));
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
  test(
    'stored preferences distinguish absent keys from invalid policy values',
    () {
      expect(
        AppPreferences.decodeStored({'clipboardSeconds': 15}).clipboardSeconds,
        15,
      );
      expect(
        AppPreferences.decodeStored({}).backupLimit,
        const AppPreferences().backupLimit,
      );
      expect(
        () => AppPreferences.decodeStored({'backupEnabled': 'false'}),
        throwsA(isA<PlatformException>()),
      );
    },
  );
  test('recent file location defaults on and preserves explicit opt-out', () {
    expect(const AppPreferences().restoreRecentVault, isTrue);
    expect(AppPreferences.decodeStored({}).restoreRecentVault, isTrue);
    expect(
      AppPreferences.decodeStored({'restoreRecentVault': false})
          .restoreRecentVault,
      isFalse,
    );
  });
  test('malformed stored preferences are rejected', () {
    for (final invalid in <Map<String, dynamic>>[
      {'appearance': true},
      {'listDensity': 'oversized'},
      {'idleMinutes': 2.0},
      {'clipboardSeconds': false},
    ]) {
      expect(
        () => AppPreferences.decodeStored(invalid),
        throwsA(isA<PlatformException>()),
      );
    }
  });
  test('settings acknowledgements require a complete matching snapshot', () {
    const expected = AppPreferences();
    expect(
      AppPreferences.parseSnapshot(expected.toMap(), expected: expected),
      isNotNull,
    );
    expect(AppPreferences.parseSnapshot({}, expected: expected), isNull);
    expect(
      AppPreferences.parseSnapshot({
        ...expected.toMap(),
        'idleMinutes': 5.0,
      }, expected: expected),
      isNull,
    );
    expect(
      AppPreferences.parseSnapshot(
        expected.copyWith(listDensity: 'compact').toMap(),
        expected: expected,
      ),
      isNull,
    );
  });

  testWidgets('navigation restoration is an explicit saved preference', (
    tester,
  ) async {
    final backend = PreferencesBackend();
    await setup(tester, backend);
    await openPreferences(tester);
    await tester.tap(find.byKey(const Key('restore-navigation-preference')));
    await tester.pumpAndSettle();
    expect(backend.preferences['restoreNavigation'], isTrue);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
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
      await tester.tap(find.byKey(const Key('open')).first);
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
      await tester.ensureVisible(find.text('关闭'));
      await tester.tap(find.text('关闭'));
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
      expect(find.byType(PreferencesAutosaveDialog), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('closing settings retains the saved appearance', (tester) async {
    final backend = PreferencesBackend();
    await setup(tester, backend);
    await openPreferences(tester);
    await choose(tester, 'appearance-preference', '深色');
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(backend.writes, 1);
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.dark,
    );
  });
  testWidgets('settings failure keeps choices and permits retry', (
    tester,
  ) async {
    final backend = PreferencesBackend()..fail = true;
    await setup(tester, backend);
    await openPreferences(tester);
    await choose(tester, 'appearance-preference', '浅色');
    expect(find.text(AppPreferences.saveUnconfirmedMessage), findsOneWidget);
    backend.fail = false;
    await tester.ensureVisible(find.text('重试保存'));
    await tester.tap(find.text('重试保存'));
    await tester.pumpAndSettle();
    expect(backend.writes, 2);
    expect(backend.preferences['appearance'], 'light');
  });
  testWidgets('a native settings request uses the shared preferences save', (
    tester,
  ) async {
    final backend = PreferencesBackend();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(coreChannel, backend.handle);
    addTearDown(() => messenger.setMockMethodCallHandler(coreChannel, null));
    await tester.pumpWidget(preferencesFixtureApp());
    await tester.pumpAndSettle();

    await native('saveApplicationPreferences', {
      'presentation': 'synthetic-settings',
      'operation': 'synthetic-save',
      'preferences': {
        ...backend.preferences,
        'appearance': 'dark',
        'listDensity': 'compact',
      },
    });
    await tester.pumpAndSettle();

    expect(backend.writes, 1);
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.dark,
    );
    expect(
      tester.widget<VaultWindow>(find.byType(VaultWindow)).listDensity,
      'compact',
    );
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
    await tester.pumpWidget(preferencesFixtureApp());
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
      await tester.tap(find.byKey(const Key('restore-navigation-preference')));
      await tester.pump();
      await sendSyntheticSystemLock();
      await tester.pumpAndSettle();
      expect(find.byType(PreferencesAutosaveDialog), findsNothing);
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
      expect(find.byType(PreferencesAutosaveDialog), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
    },
  );
  testWidgets('native settings command opens the settings form', (
    tester,
  ) async {
    await setup(tester, PreferencesBackend());
    final settings = native('settingsRequested');
    await tester.pumpAndSettle();
    expect(find.byType(PreferencesAutosaveDialog), findsOneWidget);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    await settings;
  });
}
