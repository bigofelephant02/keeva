import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/main.dart' show coreChannel;
import 'package:keeplune/preferences_dialog.dart';
import 'package:keeplune/settings_window.dart';

class SettingsBackend {
  Map<String, dynamic> preferences = const AppPreferences().toMap();
  bool canUseVaultActions = false, failSave = false, allowAction = true;
  bool malformed = false;
  bool? canManualBackup, canBrowseBackups;
  Completer<Map<String, dynamic>>? initial, saving;
  final calls = <MethodCall>[];
  Map<String, dynamic> snapshot() => {
    'preferences': preferences,
    'canUseVaultActions': canUseVaultActions,
    'canManualBackup': canManualBackup ?? canUseVaultActions,
    'canBrowseBackups': canBrowseBackups ?? canUseVaultActions,
    'quickUnlockAvailable': true,
    'accent': 0xff2878d7,
    'backupLocation': {
      'isDefault': true,
      'path': '/synthetic/default/backups',
      'available': true,
      'canChange': true,
    },
  };
  Future<Object?> handle(MethodCall call) async {
    calls.add(call);
    switch (call.method) {
      case 'snapshot':
        if (initial != null) return initial!.future;
        return malformed
            ? {'preferences': 'synthetic private diagnostic'}
            : snapshot();
      case 'savePreferences':
        final submitted = Map<String, dynamic>.from(call.arguments as Map);
        expect(
          submitted.keys.toSet(),
          const AppPreferences().toMap().keys.toSet(),
        );
        if (saving != null) await saving!.future;
        if (failSave)
          throw PlatformException(
            code: 'io',
            message: 'synthetic private diagnostic',
          );
        preferences = submitted;
        return preferences;
      case 'vaultAction':
        return allowAction;
    }
    throw StateError('unexpected settings platform operation');
  }

  int get saves =>
      calls.where((call) => call.method == 'savePreferences').length;
}

Future<void> mount(WidgetTester tester, SettingsBackend backend) async {
  tester.view.physicalSize = const Size(560, 640);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(settingsWindowChannel, backend.handle);
  messenger.setMockMethodCallHandler(
    coreChannel,
    (_) async =>
        throw StateError('settings must not create/query a vault host'),
  );
  addTearDown(() {
    messenger.setMockMethodCallHandler(settingsWindowChannel, null);
    messenger.setMockMethodCallHandler(coreChannel, null);
  });
  await tester.pumpWidget(const SettingsWindowApp());
  if (backend.initial == null) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
}

Future<void> pushed(WidgetTester tester, Map<String, dynamic> snapshot) async {
  await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .handlePlatformMessage(
        settingsWindowChannel.name,
        const StandardMethodCodec().encodeMethodCall(
          MethodCall('stateChanged', snapshot),
        ),
        (_) {},
      );
  await tester.pumpAndSettle();
}

Future<void> tap(WidgetTester tester, Finder finder) async {
  await tester.pump();
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  bool focusWithin(String key) {
    var found = false;
    final context = FocusManager.instance.primaryFocus?.context;
    if (context?.widget.key == Key(key)) return true;
    context?.visitAncestorElements((element) {
      found = element.widget.key == Key(key);
      return !found;
    });
    return found;
  }

  testWidgets(
    'keyboard focus stays on a changed setting after automatic save',
    (tester) async {
      final backend = SettingsBackend()
        ..saving = Completer<Map<String, dynamic>>();
      await mount(tester, backend);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(focusWithin('restore-recent-preference'), true);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(backend.saves, 1);
      backend.saving!.complete(backend.preferences);
      await tester.pumpAndSettle();
      expect(focusWithin('restore-recent-preference'), true);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(focusWithin('restore-navigation-preference'), true);
    },
  );
  for (final delayed in [false, true])
    testWidgets(
      'keyboard focus continues after dropdown save: delayed=$delayed',
      (tester) async {
        final backend = SettingsBackend();
        if (delayed) backend.saving = Completer<Map<String, dynamic>>();
        await mount(tester, backend);
        for (var i = 0; i < 3; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pumpAndSettle();
        }
        expect(focusWithin('appearance-preference'), true);
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect(backend.saves, 1);
        backend.saving?.complete(backend.preferences);
        await tester.pumpAndSettle();
        expect(focusWithin('appearance-preference'), true);
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
        expect(focusWithin('density-preference'), true);
      },
    );

  testWidgets(
    'failed automatic save retains keyboard focus on the changed setting',
    (tester) async {
      final backend = SettingsBackend()..failSave = true;
      await mount(tester, backend);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(backend.saves, 1);
      expect(focusWithin('restore-recent-preference'), true);
      expect(find.text('无法保存设置，更改尚未保存。请重试。'), findsOneWidget);
    },
  );
  testWidgets(
    'save completion does not steal focus moved to selectable backup location',
    (tester) async {
      final backend = SettingsBackend()
        ..saving = Completer<Map<String, dynamic>>();
      await mount(tester, backend);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      final location = tester.widget<EditableText>(
        find.descendant(
          of: find.byKey(const Key('backup-location-path')),
          matching: find.byType(EditableText),
        ),
      );
      location.focusNode.requestFocus();
      await tester.pump();
      expect(
        identical(FocusManager.instance.primaryFocus, location.focusNode),
        true,
      );
      backend.saving!.complete(backend.preferences);
      await tester.pumpAndSettle();
      expect(
        identical(FocusManager.instance.primaryFocus, location.focusNode),
        true,
      );
    },
  );
  testWidgets(
    'separate backup command capabilities never fall back to combined legacy flag',
    (tester) async {
      final backend = SettingsBackend()
        ..canUseVaultActions = true
        ..canManualBackup = false
        ..canBrowseBackups = true;
      await mount(tester, backend);
      TextButton button(String key) =>
          tester.widget<TextButton>(find.byKey(Key(key)));
      expect(button('settings-manual-backup').onPressed, isNull);
      expect(button('settings-browse-backups').onPressed, isNotNull);
      backend.canManualBackup = true;
      backend.canBrowseBackups = false;
      await pushed(tester, backend.snapshot());
      expect(button('settings-manual-backup').onPressed, isNotNull);
      expect(button('settings-browse-backups').onPressed, isNull);
      final malformed = backend.snapshot()..remove('canManualBackup');
      await pushed(tester, malformed);
      expect(find.textContaining('无法读取备份位置状态'), findsOneWidget);
      expect(button('settings-manual-backup').onPressed, isNull);
      expect(button('settings-browse-backups').onPressed, isNull);
    },
  );
  testWidgets(
    'standalone Flutter content has no vault host initialization or explicit save button',
    (tester) async {
      final backend = SettingsBackend();
      await mount(tester, backend);
      expect(find.byType(PreferencesForm), findsOneWidget);
      expect(find.byKey(const Key('save-preferences')), findsNothing);
      expect(find.text('更改会自动保存'), findsOneWidget);
      expect(backend.calls.map((call) => call.method), ['snapshot']);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'settings apply automatically and persist without a second save action',
    (tester) async {
      final backend = SettingsBackend();
      await mount(tester, backend);
      await tap(tester, find.byKey(const Key('restore-navigation-preference')));
      expect(backend.preferences['restoreNavigation'], isTrue);
      expect(backend.saves, 1);
      expect(
        tester
            .widget<SwitchListTile>(
              find.byKey(const Key('restore-navigation-preference')),
            )
            .value,
        isTrue,
      );
    },
  );

  testWidgets(
    'pending persistence disables controls and does not duplicate writes',
    (tester) async {
      final backend = SettingsBackend()
        ..saving = Completer<Map<String, dynamic>>();
      await mount(tester, backend);
      await tap(tester, find.byKey(const Key('restore-navigation-preference')));
      expect(find.text('正在保存…'), findsOneWidget);
      expect(
        tester
            .widget<SwitchListTile>(
              find.byKey(const Key('restore-navigation-preference')),
            )
            .onChanged,
        isNull,
      );
      await tap(tester, find.byKey(const Key('restore-recent-preference')));
      expect(backend.saves, 1);
      backend.saving!.complete({});
      await tester.pumpAndSettle();
      expect(backend.preferences['restoreNavigation'], isTrue);
    },
  );

  testWidgets(
    'persistence failure retains the proposed setting and sanitized retry',
    (tester) async {
      final backend = SettingsBackend()..failSave = true;
      await mount(tester, backend);
      await tap(tester, find.byKey(const Key('restore-navigation-preference')));
      expect(
        tester
            .widget<SwitchListTile>(
              find.byKey(const Key('restore-navigation-preference')),
            )
            .value,
        isTrue,
      );
      expect(backend.preferences['restoreNavigation'], isFalse);
      expect(find.textContaining('synthetic private diagnostic'), findsNothing);
      expect(find.text('无法保存设置，更改尚未保存。请重试。'), findsOneWidget);
      backend.failSave = false;
      await tap(tester, find.text('重试保存'));
      expect(backend.preferences['restoreNavigation'], isTrue);
      expect(backend.saves, 2);
    },
  );

  testWidgets(
    'state pushes update theme, preferences and locked action availability',
    (tester) async {
      final backend = SettingsBackend()..canUseVaultActions = true;
      await mount(tester, backend);
      await tester.ensureVisible(
        find.byKey(const Key('settings-manual-backup')),
      );
      expect(
        tester
            .widget<TextButton>(find.byKey(const Key('settings-manual-backup')))
            .onPressed,
        isNotNull,
      );
      backend.canUseVaultActions = false;
      backend.preferences = const AppPreferences(
        appearance: 'dark',
        listDensity: 'compact',
        restoreNavigation: true,
      ).toMap();
      await pushed(tester, backend.snapshot());
      expect(
        tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
        ThemeMode.dark,
      );
      expect(
        tester
            .widget<SwitchListTile>(
              find.byKey(const Key('restore-navigation-preference')),
            )
            .value,
        isTrue,
      );
      expect(
        tester
            .widget<TextButton>(find.byKey(const Key('settings-manual-backup')))
            .onPressed,
        isNull,
      );
      expect(backend.saves, 0);
    },
  );

  testWidgets(
    'stale initial response cannot overwrite a pushed state or a saved preference',
    (tester) async {
      final backend = SettingsBackend()
        ..initial = Completer<Map<String, dynamic>>();
      final stale = backend.snapshot();
      await mount(tester, backend);
      backend.preferences = const AppPreferences(appearance: 'dark').toMap();
      await pushed(tester, backend.snapshot());
      await tap(tester, find.byKey(const Key('restore-navigation-preference')));
      backend.initial!.complete(stale);
      await tester.pumpAndSettle();
      expect(
        tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
        ThemeMode.dark,
      );
      expect(
        tester
            .widget<SwitchListTile>(
              find.byKey(const Key('restore-navigation-preference')),
            )
            .value,
        isTrue,
      );
    },
  );

  testWidgets('backup intent forwards only the selected UI action', (
    tester,
  ) async {
    final backend = SettingsBackend()..canUseVaultActions = true;
    await mount(tester, backend);
    await tap(tester, find.byKey(const Key('settings-browse-backups')));
    final call = backend.calls.last;
    expect(call.method, 'vaultAction');
    expect(call.arguments, 'browseBackups');
    expect(backend.saves, 0);
  });

  testWidgets(
    'a rejected backup handoff does not offer a misleading preference save',
    (tester) async {
      final backend = SettingsBackend()
        ..canUseVaultActions = true
        ..allowAction = false;
      await mount(tester, backend);
      await tap(tester, find.byKey(const Key('settings-manual-backup')));
      expect(find.text('当前无法打开该操作，请先解锁密码库并完成正在进行的操作。'), findsOneWidget);
      expect(find.text('重试保存'), findsNothing);
      expect(backend.saves, 0);
    },
  );

  testWidgets('disposed settings ignore a late platform acknowledgment', (
    tester,
  ) async {
    final backend = SettingsBackend()
      ..saving = Completer<Map<String, dynamic>>();
    await mount(tester, backend);
    await tap(tester, find.byKey(const Key('restore-navigation-preference')));
    await tester.pumpWidget(const SizedBox.shrink());
    backend.saving!.complete({});
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'termination flush waits for the existing settings write without repeating it',
    (tester) async {
      final backend = SettingsBackend()
        ..saving = Completer<Map<String, dynamic>>();
      await mount(tester, backend);
      await tap(tester, find.byKey(const Key('restore-navigation-preference')));
      bool flushed = false;
      unawaited(
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
              settingsWindowChannel.name,
              const StandardMethodCodec().encodeMethodCall(
                const MethodCall('flush'),
              ),
              (_) {
                flushed = true;
              },
            ),
      );
      await tester.pump();
      expect(flushed, isFalse);
      backend.saving!.complete({});
      await tester.pumpAndSettle();
      expect(flushed, isTrue);
      expect(backend.saves, 1);
      expect(backend.preferences['restoreNavigation'], isTrue);
    },
  );

  testWidgets('invalid platform snapshot offers a sanitized reconnect', (
    tester,
  ) async {
    final backend = SettingsBackend()..malformed = true;
    await mount(tester, backend);
    expect(find.text('无法读取设置，请重试'), findsOneWidget);
    expect(find.textContaining('synthetic private diagnostic'), findsNothing);
    backend.malformed = false;
    await tap(tester, find.text('重试'));
    expect(find.byType(PreferencesForm), findsOneWidget);
    expect(
      tester
          .getSemantics(find.byKey(const Key('restore-recent-preference')))
          .getSemanticsData()
          .label,
      contains('启动时打开最近的密码库'),
    );
  });

  testWidgets(
    'minimum window and double-size text remain scrollable in dark appearance',
    (tester) async {
      final backend = SettingsBackend()
        ..preferences = const AppPreferences(appearance: 'dark').toMap();
      await mount(tester, backend);
      tester.view.physicalSize = const Size(520, 440);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('此 Mac 支持生物识别。快速解锁尚未启用，仍需输入主密码。'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
}
