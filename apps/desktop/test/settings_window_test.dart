import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keeplune/application/action_registry.dart';
import 'package:keeplune/application/app_preferences.dart';
import 'package:keeplune/keelune_theme.dart';
import 'package:keeplune/main.dart' show coreChannel;
import 'package:keeplune/preferences_dialog.dart';
import 'package:keeplune/platform/composition.dart';
import 'package:keeplune/settings_window.dart';

class SettingsBackend {
  Map<String, dynamic> preferences = const AppPreferences().toMap();
  bool canUseVaultActions = false, failSave = false, allowAction = true;
  bool malformed = false, lostQuickActionReply = false, quickAvailable = true;
  String presentation = 'settings-a';
  Completer<bool>? quickReply;
  Map<String, dynamic>? preferenceWrite;
  bool lostSaveReply = false,
      malformedSaveReply = false,
      omitPreferenceReceipt = false;
  bool failSnapshot = false, useDefaultBackupLocation = true;
  Completer<Map<String, dynamic>>? reconciliation;

  Map<String, dynamic> quick = {
    'configured': false,
    'canEnable': false,
    'canDisable': false,
    'working': false,
    'error': null,
  };
  bool? canManualBackup, canBrowseBackups;
  Completer<Map<String, dynamic>>? initial, saving;
  final calls = <MethodCall>[];
  Map<String, dynamic> snapshot() => {
    'preferences': preferences,
    'canUseVaultActions': canUseVaultActions,
    'canManualBackup': canManualBackup ?? canUseVaultActions,
    'canBrowseBackups': canBrowseBackups ?? canUseVaultActions,
    'quickUnlockAvailable': quickAvailable,
    'presentation': presentation,
    if (!omitPreferenceReceipt) 'preferenceWrite': preferenceWrite,
    'quickUnlock': quick,
    'accent': 0xff2878d7,
    'backupLocation': {
      'isDefault': useDefaultBackupLocation,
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
        if (saves > 0 && reconciliation != null) return reconciliation!.future;
        if (failSnapshot && saves > 0)
          throw PlatformException(code: 'snapshot');
        return malformed
            ? {'preferences': 'synthetic private diagnostic'}
            : snapshot();
      case 'savePreferences':
        final args = Map<String, dynamic>.from(call.arguments as Map);
        expect(args.keys.toSet(), {'preferences', 'presentation', 'operation'});
        expect(args['operation'], isA<String>());
        final submitted = Map<String, dynamic>.from(args['preferences'] as Map);
        expect(
          submitted.keys.toSet(),
          const AppPreferences().toMap().keys.toSet(),
        );
        if (saving != null) await saving!.future;
        if (failSave || args['presentation'] != presentation)
          throw PlatformException(
            code: 'io',
            message: 'synthetic private diagnostic',
          );
        preferences = submitted;
        preferenceWrite = {
          'presentation': args['presentation'],
          'operation': args['operation'],
        };
        if (lostSaveReply) throw PlatformException(code: 'lost-ack');
        if (malformedSaveReply) return {'unexpected': true};
        return {'preferences': preferences, ...preferenceWrite!};
      case 'vaultAction':
        return allowAction;
      case 'quickUnlockAction':
        final args = call.arguments as Map;
        expect(args.keys.toSet(), {'action', 'presentation'});
        if (quickReply != null) return quickReply!.future;
        if (args['presentation'] != presentation) return false;
        if (lostQuickActionReply) {
          quick = {
            'configured': args['action'] == 'enable',
            'canEnable': args['action'] != 'enable',
            'canDisable': args['action'] == 'enable',
            'working': false,
            'error': null,
          };
          throw PlatformException(code: 'lost-ack');
        }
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
  testWidgets('workspace preferences invoke the selected backup action after closing', (
    tester,
  ) async {
    var open = false;
    var backupRuns = 0;
    final commands = ActionRegistry({
      AppCommand.backupList: CommandBinding(
        enabled: () => !open,
        execute: () => backupRuns++,
      ),
    });
    await tester.pumpWidget(ProviderScope(
      overrides: [
        platformServicesProvider.overrideWithValue(
          createPlatformServices(TargetPlatform.windows),
        ),
      ],
      child: KeeluneAppShell(
        home: Consumer(builder: (context, ref, _) => Scaffold(
          body: TextButton(
            onPressed: () => runAppPreferences(
              context: context,
              ref: ref,
              commands: commands,
              isCurrent: () => context.mounted,
              onOpenChanged: (value) => open = value,
              showRestoreNavigation: true,
              showBackupOptions: false,
            ),
            child: const Text('打开设置'),
          ),
        )),
      ),
    ));
    await tester.tap(find.text('打开设置'));
    await tester.pumpAndSettle();
    expect(find.byType(PreferencesAutosaveDialog), findsOneWidget);
    expect(find.byKey(const Key('backup-enabled')), findsNothing);
    expect(find.byKey(const Key('settings-manual-backup')), findsNothing);
    await tap(tester, find.byKey(const Key('settings-browse-backups')));
    await tester.pumpAndSettle();
    expect(find.byType(PreferencesAutosaveDialog), findsNothing);
    expect(open, isFalse);
    expect(backupRuns, 1);
  });

  testWidgets('document preferences autosave and retry the retained value', (
    tester,
  ) async {
    final attempts = <AppPreferences>[];
    await tester.pumpWidget(KeeluneAppShell(
      home: Scaffold(
        body: PreferencesAutosaveDialog(
          initial: const AppPreferences(),
          showRestoreNavigation: true,
          save: (next) async {
            attempts.add(next);
            if (attempts.length == 1) {
              throw PlatformException(code: 'preferences');
            }
            return next;
          },
        ),
      ),
    ));
    expect(find.byKey(const Key('save-preferences')), findsNothing);
    await tap(tester, find.byKey(const Key('restore-navigation-preference')));
    expect(attempts.single.restoreNavigation, isTrue);
    expect(find.text('无法保存设置，请重试'), findsOneWidget);
    await tap(tester, find.text('重试保存'));
    expect(attempts.length, 2);
    expect(attempts.last.restoreNavigation, isTrue);
    expect(find.text('更改会自动保存'), findsOneWidget);
  });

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

  for (final malformedAck in [false, true]) {
    testWidgets(
      'preference write loss reconciles exact receipt once and restores focus: malformed=$malformedAck',
      (tester) async {
        final backend = SettingsBackend()
          ..lostSaveReply = !malformedAck
          ..malformedSaveReply = malformedAck;
        await mount(tester, backend);
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pumpAndSettle();
        expect(backend.saves, 1);
        expect(
          backend.calls.where((call) => call.method == 'snapshot').length,
          2,
        );
        expect(backend.preferences['restoreRecentVault'], false);
        expect(find.text('重试保存'), findsNothing);
        expect(focusWithin('restore-recent-preference'), true);
      },
    );
  }
  for (final receipt in [
    'missing',
    'other-operation',
    'other-presentation',
    'different-values',
    'unavailable',
  ]) {
    testWidgets(
      'matching preferences alone never prove this operation saved: $receipt',
      (tester) async {
        final wait = Completer<Map<String, dynamic>>();
        final backend = SettingsBackend()..saving = wait;
        await mount(tester, backend);
        await tap(
          tester,
          find.byKey(const Key('restore-navigation-preference')),
        );
        final args =
            backend.calls
                    .lastWhere((call) => call.method == 'savePreferences')
                    .arguments
                as Map;
        backend.failSave = true;
        backend.preferences = Map<String, dynamic>.from(
          args['preferences'] as Map,
        );
        backend.preferenceWrite = {
          'presentation': args['presentation'],
          'operation': args['operation'],
        };
        if (receipt == 'missing') backend.omitPreferenceReceipt = true;
        if (receipt == 'other-operation')
          backend.preferenceWrite!['operation'] = 'foreign-write';
        if (receipt == 'other-presentation')
          backend.preferenceWrite!['presentation'] = 'settings-foreign';
        if (receipt == 'different-values')
          backend.preferences = const AppPreferences().toMap();
        if (receipt == 'unavailable') backend.failSnapshot = true;
        wait.complete(backend.preferences);
        await tester.pumpAndSettle();
        expect(backend.saves, 1);
        expect(
          backend.calls.where((call) => call.method == 'snapshot').length,
          2,
        );
        expect(find.text('无法确认设置是否已保存，更改已保留，请重试。'), findsOneWidget);
        expect(
          tester
              .widget<SwitchListTile>(
                find.byKey(const Key('restore-navigation-preference')),
              )
              .value,
          true,
        );
        expect(
          find.textContaining('synthetic private diagnostic'),
          findsNothing,
        );
      },
    );
  }
  testWidgets(
    'reopened settings revoke an old write and preserve the newer form and operation identity',
    (tester) async {
      final old = Completer<Map<String, dynamic>>();
      final backend = SettingsBackend()..saving = old;
      await mount(tester, backend);
      await tap(tester, find.byKey(const Key('restore-navigation-preference')));
      final original =
          backend.calls
                  .lastWhere((call) => call.method == 'savePreferences')
                  .arguments
              as Map;
      backend.presentation = 'settings-b';
      backend.preferences = const AppPreferences(appearance: 'dark').toMap();
      await pushed(tester, backend.snapshot());
      expect(
        tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
        ThemeMode.dark,
      );
      old.complete(backend.preferences);
      await tester.pumpAndSettle();
      expect(find.text('重试保存'), findsNothing);
      expect(
        backend.calls.where((call) => call.method == 'snapshot').length,
        1,
      );
      backend.saving = null;
      await tap(tester, find.byKey(const Key('restore-navigation-preference')));
      final latest =
          backend.calls
                  .lastWhere((call) => call.method == 'savePreferences')
                  .arguments
              as Map;
      expect(latest['presentation'], 'settings-b');
      expect(latest['operation'], isNot(original['operation']));
      expect((latest['preferences'] as Map)['appearance'], 'dark');
      expect(backend.saves, 2);
    },
  );
  testWidgets(
    'a newer pushed receipt defeats an older successful reconciliation snapshot without another write',
    (tester) async {
      final read = Completer<Map<String, dynamic>>();
      final backend = SettingsBackend()
        ..lostSaveReply = true
        ..reconciliation = read;
      await mount(tester, backend);
      await tap(tester, find.byKey(const Key('restore-navigation-preference')));
      final stale = backend.snapshot();
      backend.preferenceWrite = {
        'presentation': backend.presentation,
        'operation': 'newer-write',
      };
      await pushed(tester, backend.snapshot());
      read.complete(stale);
      await tester.pumpAndSettle();
      expect(backend.saves, 1);
      expect(find.text('无法确认设置是否已保存，更改已保留，请重试。'), findsOneWidget);
      expect(
        tester
            .widget<SwitchListTile>(
              find.byKey(const Key('restore-navigation-preference')),
            )
            .value,
        true,
      );
    },
  );
  testWidgets(
    'a reconciliation snapshot from another presentation cannot replace the pending preference draft',
    (tester) async {
      final read = Completer<Map<String, dynamic>>();
      final backend = SettingsBackend()
        ..lostSaveReply = true
        ..reconciliation = read;
      await mount(tester, backend);
      await tap(tester, find.byKey(const Key('restore-navigation-preference')));
      final foreign = {
        ...backend.snapshot(),
        'presentation': 'settings-foreign',
        'preferences': const AppPreferences(appearance: 'dark').toMap(),
      };
      read.complete(foreign);
      await tester.pumpAndSettle();
      expect(
        tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
        ThemeMode.system,
      );
      expect(find.text('重试保存'), findsOneWidget);
      expect(backend.saves, 1);
    },
  );

  testWidgets(
    'settings gestures echo their originating presentation and ignore stale acknowledgments after reopening',
    (tester) async {
      final oldReply = Completer<bool>();
      final backend = SettingsBackend()
        ..quickReply = oldReply
        ..quick = {
          'configured': false,
          'canEnable': true,
          'canDisable': false,
          'working': false,
          'error': null,
        };
      await mount(tester, backend);
      await tap(tester, find.byKey(const Key('quick-unlock-preference')));
      expect(
        backend.calls
            .lastWhere((call) => call.method == 'quickUnlockAction')
            .arguments,
        {'action': 'enable', 'presentation': 'settings-a'},
      );
      backend.presentation = 'settings-b';
      await pushed(tester, backend.snapshot());
      oldReply.complete(false);
      await tester.pumpAndSettle();
      expect(
        backend.calls.where((call) => call.method == 'snapshot').length,
        1,
      );
      expect(find.text('暂时无法更改快速解锁，请稍后重试。'), findsNothing);
      backend.quickReply = null;
      await tap(tester, find.byKey(const Key('quick-unlock-preference')));
      expect(
        backend.calls
            .lastWhere((call) => call.method == 'quickUnlockAction')
            .arguments,
        {'action': 'enable', 'presentation': 'settings-b'},
      );
      expect(
        backend.calls
            .where((call) => call.method == 'quickUnlockAction')
            .length,
        2,
      );
    },
  );

  testWidgets(
    'unavailable biometry never blocks disabling an existing configuration',
    (tester) async {
      final backend = SettingsBackend()
        ..quickAvailable = false
        ..quick = {
          'configured': true,
          'canEnable': false,
          'canDisable': true,
          'working': false,
          'error': null,
        };
      await mount(tester, backend);
      expect(
        tester
            .widget<SwitchListTile>(
              find.byKey(const Key('quick-unlock-preference')),
            )
            .onChanged,
        isNotNull,
      );
      await tap(tester, find.byKey(const Key('quick-unlock-preference')));
      expect(
        backend.calls
            .lastWhere((call) => call.method == 'quickUnlockAction')
            .arguments,
        {'action': 'disable', 'presentation': backend.presentation},
      );
      expect(backend.saves, 0);
    },
  );

  testWidgets(
    'lost settings delivery ACK reloads real state without submitting again or showing false failure',
    (tester) async {
      final backend = SettingsBackend()
        ..lostQuickActionReply = true
        ..quick = {
          'configured': false,
          'canEnable': true,
          'canDisable': false,
          'working': false,
          'error': null,
        };
      await mount(tester, backend);
      await tap(tester, find.byKey(const Key('quick-unlock-preference')));
      expect(
        backend.calls
            .where((call) => call.method == 'quickUnlockAction')
            .length,
        1,
      );
      expect(
        tester
            .widget<SwitchListTile>(
              find.byKey(const Key('quick-unlock-preference')),
            )
            .value,
        isTrue,
      );
      expect(find.text('暂时无法更改快速解锁，请稍后重试。'), findsNothing);
      expect(backend.saves, 0);
    },
  );

  testWidgets(
    'quick unlock sends one task intent and waits for authoritative configuration',
    (tester) async {
      final backend = SettingsBackend()
        ..quick = {
          'configured': false,
          'canEnable': true,
          'canDisable': false,
          'working': false,
          'error': null,
        };
      await mount(tester, backend);
      await tap(tester, find.byKey(const Key('quick-unlock-preference')));
      expect(
        backend.calls
            .where((call) => call.method == 'quickUnlockAction')
            .length,
        1,
      );
      expect(
        backend.calls
            .lastWhere((call) => call.method == 'quickUnlockAction')
            .arguments,
        {'action': 'enable', 'presentation': backend.presentation},
      );
      expect(
        tester
            .widget<SwitchListTile>(
              find.byKey(const Key('quick-unlock-preference')),
            )
            .value,
        isFalse,
      );
      expect(
        tester
            .widget<SwitchListTile>(
              find.byKey(const Key('quick-unlock-preference')),
            )
            .onChanged,
        isNull,
      );
      backend.quick = {
        'configured': true,
        'canEnable': false,
        'canDisable': true,
        'working': false,
        'error': null,
      };
      await pushed(tester, backend.snapshot());
      expect(
        tester
            .widget<SwitchListTile>(
              find.byKey(const Key('quick-unlock-preference')),
            )
            .value,
        isTrue,
      );
      expect(backend.saves, 0);
      await tap(tester, find.byKey(const Key('quick-unlock-preference')));
      expect(
        backend.calls
            .lastWhere((call) => call.method == 'quickUnlockAction')
            .arguments,
        {'action': 'disable', 'presentation': backend.presentation},
      );
      expect(
        backend.calls
            .where((call) => call.method == 'quickUnlockAction')
            .length,
        2,
      );
    },
  );

  testWidgets(
    'quick unlock cancellation leaves disabled state without an error or preference write',
    (tester) async {
      final backend = SettingsBackend()
        ..quick = {
          'configured': false,
          'canEnable': true,
          'canDisable': false,
          'working': false,
          'error': null,
        };
      await mount(tester, backend);
      await tap(tester, find.byKey(const Key('quick-unlock-preference')));
      await pushed(tester, backend.snapshot());
      expect(
        tester
            .widget<SwitchListTile>(
              find.byKey(const Key('quick-unlock-preference')),
            )
            .value,
        isFalse,
      );
      expect(
        tester
            .widget<SwitchListTile>(
              find.byKey(const Key('quick-unlock-preference')),
            )
            .onChanged,
        isNotNull,
      );
      expect(find.byType(AlertDialog), findsNothing);
      expect(backend.saves, 0);
    },
  );

  testWidgets(
    'quick unlock failure shows one actionable error and does not claim enabled',
    (tester) async {
      final backend = SettingsBackend()
        ..quick = {
          'configured': false,
          'canEnable': true,
          'canDisable': false,
          'working': false,
          'error': '无法开启快速解锁，请使用主密码并稍后重试。',
        };
      await mount(tester, backend);
      await tester.ensureVisible(
        find.byKey(const Key('quick-unlock-preference')),
      );
      expect(find.text('无法开启快速解锁，请使用主密码并稍后重试。'), findsOneWidget);
      expect(
        tester
            .widget<SwitchListTile>(
              find.byKey(const Key('quick-unlock-preference')),
            )
            .value,
        isFalse,
      );
      expect(backend.saves, 0);
    },
  );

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
      expect(find.text('无法确认设置是否已保存，更改已保留，请重试。'), findsOneWidget);
    },
  );
  testWidgets(
    'save completion does not steal focus moved to selectable backup location',
    (tester) async {
      final backend = SettingsBackend()
        ..saving = Completer<Map<String, dynamic>>()
        ..useDefaultBackupLocation = false;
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
      expect(find.text('无法确认设置是否已保存，更改已保留，请重试。'), findsOneWidget);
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
      await tester.ensureVisible(find.text('请先用主密码解锁密码库。'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
}
