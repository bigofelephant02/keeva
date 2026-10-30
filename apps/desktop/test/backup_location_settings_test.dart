import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/preferences_dialog.dart';
import 'package:keeplune/settings_window.dart';

import 'settings_window_test.dart' show SettingsBackend, mount, tap, pushed;

Map<String, dynamic> location({
  bool isDefault = true,
  bool available = true,
  bool canChange = true,
  String? path,
}) => {
  'isDefault': isDefault,
  'path':
      path ??
      (isDefault ? '/synthetic/default/backups' : '/Volumes/Synthetic/Backups'),
  'available': available,
  'canChange': canChange,
};

class LocationBackend extends SettingsBackend {
  Map<String, dynamic> currentLocation = location();
  bool omitLocation = false,
      cancel = false,
      failLocation = false,
      malformedLocationReply = false;
  Completer<Object?>? choosing, refreshSnapshot;
  bool failRefreshSnapshot = false;
  int chooses = 0, defaults = 0;
  @override
  Map<String, dynamic> snapshot() => {
    ...super.snapshot(),
    if (!omitLocation) 'backupLocation': currentLocation,
  }..removeWhere((key, value) => omitLocation && key == 'backupLocation');
  @override
  Future<Object?> handle(MethodCall call) async {
    if (call.method == 'snapshot' && chooses > 0) {
      calls.add(call);
      if (failRefreshSnapshot)
        throw PlatformException(
          code: 'io',
          message: 'PRIVATE_SNAPSHOT_DIAGNOSTIC',
        );
      if (refreshSnapshot != null) return refreshSnapshot!.future;
      return snapshot();
    }
    if ([
      'chooseBackupLocation',
      'useDefaultBackupLocation',
    ].contains(call.method)) {
      calls.add(call);
      expectSync(call.arguments, isNull);
      if (call.method == 'chooseBackupLocation') {
        chooses++;
      } else {
        defaults++;
      }
      if (choosing != null) return choosing!.future;
      if (failLocation)
        throw PlatformException(
          code: 'private',
          message: 'PRIVATE_LOCATION_DIAGNOSTIC',
        );
      if (cancel) return null;
      if (malformedLocationReply)
        return {
          ...snapshot(),
          'backupLocation': {
            'isDefault': false,
            'path': 'relative',
            'available': true,
            'canChange': true,
          },
        };
      currentLocation = location(
        isDefault: call.method == 'useDefaultBackupLocation',
      );
      return snapshot();
    }
    return super.handle(call);
  }
}

void main() {
  test('location snapshots reject missing fields, wrong types, relative paths and hidden authority', () {
    expect(BackupLocationSnapshot.parse(location()), isNotNull);
    for (final key in ['isDefault', 'path', 'available', 'canChange']) {
      final raw = location()..remove(key);
      expect(BackupLocationSnapshot.parse(raw), isNull);
    }
    for (final raw in [
      null,
      {},
      {...location(), 'path': ''},
      {...location(), 'path': 'relative'},
      {...location(), 'path': '/synthetic\nprivate'},
      {...location(), 'available': 'true'},
      {...location(), 'bookmark': 'private'},
    ]) {
      expect(BackupLocationSnapshot.parse(raw), isNull);
    }
  });
  testWidgets(
    'default location is visible without offering a redundant reset',
    (tester) async {
      final backend = LocationBackend();
      await mount(tester, backend);
      await tester.ensureVisible(find.byKey(const Key('backup-location-path')));
      expect(find.text('备份位置：默认位置'), findsOneWidget);
      expect(find.text('/synthetic/default/backups'), findsOneWidget);
      expect(find.byKey(const Key('default-backup-location')), findsNothing);
      expect(backend.saves, 0);
    },
  );
  testWidgets(
    'choose and reset acknowledge full snapshot without writing preferences',
    (tester) async {
      final backend = LocationBackend();
      await mount(tester, backend);
      await tap(tester, find.byKey(const Key('choose-backup-location')));
      expect(find.text('/Volumes/Synthetic/Backups'), findsOneWidget);
      expect(backend.chooses, 1);
      expect(backend.saves, 0);
      expect(find.textContaining('不会移动或删除原位置'), findsOneWidget);
      await tap(tester, find.byKey(const Key('default-backup-location')));
      expect(find.text('/synthetic/default/backups'), findsOneWidget);
      expect(backend.defaults, 1);
      expect(backend.saves, 0);
    },
  );
  testWidgets(
    'picker cancellation preserves the original location without error',
    (tester) async {
      final backend = LocationBackend()..cancel = true;
      await mount(tester, backend);
      await tap(tester, find.byKey(const Key('choose-backup-location')));
      expect(find.text('/synthetic/default/backups'), findsOneWidget);
      expect(find.textContaining('无法'), findsNothing);
      expect(backend.saves, 0);
    },
  );
  testWidgets(
    'old snapshot with no location is rejected rather than silently defaulted',
    (tester) async {
      final backend = LocationBackend()..omitLocation = true;
      await mount(tester, backend);
      expect(find.text('无法读取设置，请重试'), findsOneWidget);
      expect(find.byType(PreferencesForm), findsNothing);
      expect(find.text('备份位置：默认位置'), findsNothing);
    },
  );
  testWidgets(
    'malformed location acknowledgement leaves original display and requires verification',
    (tester) async {
      final backend = LocationBackend()..malformedLocationReply = true;
      await mount(tester, backend);
      await tap(tester, find.byKey(const Key('choose-backup-location')));
      expect(find.text('/synthetic/default/backups'), findsOneWidget);
      expect(find.text('无法确认备份位置更改，请重新选择或重新打开设置核对。'), findsOneWidget);
      expect(backend.saves, 0);
    },
  );
  testWidgets('location transport errors are sanitized and never claim saved', (
    tester,
  ) async {
    final backend = LocationBackend()..failLocation = true;
    await mount(tester, backend);
    await tap(tester, find.byKey(const Key('choose-backup-location')));
    expect(find.textContaining('PRIVATE_LOCATION_DIAGNOSTIC'), findsNothing);
    expect(find.text('无法更改备份位置，请检查文件夹与权限后重试。'), findsOneWidget);
    expect(find.text('/synthetic/default/backups'), findsOneWidget);
    expect(backend.saves, 0);
  });
  testWidgets(
    'offline external location remains selected with actionable recovery',
    (tester) async {
      final backend = LocationBackend()
        ..currentLocation = location(isDefault: false, available: false);
      await mount(tester, backend);
      await tester.ensureVisible(
        find.byKey(const Key('choose-backup-location')),
      );
      expect(find.text('/Volumes/Synthetic/Backups'), findsOneWidget);
      expect(find.textContaining('请连接对应磁盘或重新选择'), findsOneWidget);
      expect(
        tester
            .widget<TextButton>(find.byKey(const Key('choose-backup-location')))
            .onPressed,
        isNotNull,
      );
      expect(find.byKey(const Key('default-backup-location')), findsOneWidget);
      expect(backend.defaults, 0);
    },
  );
  testWidgets(
    'pending directory selection disables all preference and backup actions',
    (tester) async {
      final backend = LocationBackend()
        ..canUseVaultActions = true
        ..choosing = Completer<Object?>();
      await mount(tester, backend);
      await tap(tester, find.byKey(const Key('choose-backup-location')));
      expect(
        tester
            .widget<SwitchListTile>(find.byKey(const Key('backup-enabled')))
            .onChanged,
        isNull,
      );
      expect(
        tester
            .widget<SwitchListTile>(
              find.byKey(const Key('restore-navigation-preference')),
            )
            .onChanged,
        isNull,
      );
      for (final key in [
        'choose-backup-location',
        'settings-manual-backup',
        'settings-browse-backups',
      ]) {
        expect(
          tester.widget<TextButton>(find.byKey(Key(key))).onPressed,
          isNull,
        );
      }
      expect(find.text('正在更改备份位置…'), findsOneWidget);
      expect(backend.saves, 0);
      expect(backend.chooses, 1);
      backend.choosing!.complete(null);
      await tester.pumpAndSettle();
      expect(backend.saves, 0);
    },
  );
  testWidgets(
    'pending selection rejects pushed location overwrite until acknowledged',
    (tester) async {
      final backend = LocationBackend()..choosing = Completer<Object?>();
      await mount(tester, backend);
      await tap(tester, find.byKey(const Key('choose-backup-location')));
      backend.currentLocation = location(
        isDefault: false,
        path: '/Volumes/Synthetic/Pushed',
      );
      await pushed(tester, backend.snapshot());
      expect(find.text('/synthetic/default/backups'), findsOneWidget);
      backend.currentLocation = location(
        isDefault: false,
        path: '/Volumes/Synthetic/Chosen',
      );
      backend.choosing!.complete(backend.snapshot());
      await tester.pumpAndSettle();
      expect(find.text('/Volumes/Synthetic/Chosen'), findsOneWidget);
      expect(backend.saves, 0);
    },
  );
  testWidgets(
    'termination flush waits for pending location without choosing twice',
    (tester) async {
      final backend = LocationBackend()..choosing = Completer<Object?>();
      await mount(tester, backend);
      await tap(tester, find.byKey(const Key('choose-backup-location')));
      var flushed = false;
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
      expect(flushed, false);
      backend.choosing!.complete(null);
      await tester.pumpAndSettle();
      expect(flushed, true);
      expect(backend.chooses, 1);
    },
  );
  testWidgets('disposed settings ignore late location result', (tester) async {
    final backend = LocationBackend()..choosing = Completer<Object?>();
    await mount(tester, backend);
    await tap(tester, find.byKey(const Key('choose-backup-location')));
    await tester.pumpWidget(const SizedBox.shrink());
    backend.choosing!.complete(backend.snapshot());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'location controls remain readable at minimum size and double text',
    (tester) async {
      final backend = LocationBackend()
        ..currentLocation = location(
          isDefault: false,
          path: '/Volumes/${List.filled(12, '合成目录').join('/')}/Backups',
        );
      await mount(tester, backend);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const Key('choose-backup-location')),
      );
      await tester.pumpAndSettle();
      expect(find.text('更改…'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'native change restriction disables location operations without hiding its path',
    (tester) async {
      final backend = LocationBackend()
        ..currentLocation = location(isDefault: false, canChange: false);
      await mount(tester, backend);
      await tester.ensureVisible(
        find.byKey(const Key('choose-backup-location')),
      );
      expect(
        tester
            .widget<TextButton>(find.byKey(const Key('choose-backup-location')))
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<TextButton>(
              find.byKey(const Key('default-backup-location')),
            )
            .onPressed,
        isNull,
      );
      expect(find.text('/Volumes/Synthetic/Backups'), findsOneWidget);
      expect(backend.chooses + backend.defaults, 0);
    },
  );
  testWidgets(
    'missing default-location acknowledgment does not claim a reset',
    (tester) async {
      final backend = LocationBackend()
        ..currentLocation = location(isDefault: false)
        ..cancel = true;
      await mount(tester, backend);
      await tap(tester, find.byKey(const Key('default-backup-location')));
      expect(find.text('/Volumes/Synthetic/Backups'), findsOneWidget);
      expect(find.text('无法确认备份位置更改，请重新选择或重新打开设置核对。'), findsOneWidget);
      expect(backend.defaults, 1);
      expect(backend.saves, 0);
    },
  );
  test('only explicitly unavailable external metadata permits an unknown empty path', () {
    expect(
      BackupLocationSnapshot.parse(
        location(isDefault: false, available: false, path: ''),
      ),
      isNotNull,
    );
    for (final raw in [
      location(path: ''),
      location(isDefault: false, path: ''),
      location(available: false, path: ''),
    ]) {
      expect(BackupLocationSnapshot.parse(raw), isNull);
    }
  });
  testWidgets(
    'damaged external metadata stays external and leaves ordinary settings usable',
    (tester) async {
      final backend = LocationBackend()
        ..currentLocation = location(
          isDefault: false,
          available: false,
          path: '',
        );
      await mount(tester, backend);
      await tester.ensureVisible(
        find.byKey(const Key('choose-backup-location')),
      );
      expect(find.text('无法读取已选位置'), findsOneWidget);
      expect(find.text('备份位置：默认位置'), findsNothing);
      expect(find.byKey(const Key('default-backup-location')), findsOneWidget);
      expect(
        tester
            .widget<SwitchListTile>(find.byKey(const Key('backup-enabled')))
            .onChanged,
        isNotNull,
      );
      await tap(tester, find.byKey(const Key('choose-backup-location')));
      expect(find.text('/Volumes/Synthetic/Backups'), findsOneWidget);
      expect(backend.chooses, 1);
    },
  );
  testWidgets(
    'cancel refreshes busy and offline capabilities without changing selected path',
    (tester) async {
      final backend = LocationBackend()
        ..currentLocation = location(isDefault: false)
        ..choosing = Completer<Object?>();
      await mount(tester, backend);
      await tap(tester, find.byKey(const Key('choose-backup-location')));
      backend.currentLocation = location(
        isDefault: false,
        available: false,
        canChange: false,
      );
      await pushed(tester, backend.snapshot());
      backend.choosing!.complete(null);
      await tester.pumpAndSettle();
      expect(find.text('/Volumes/Synthetic/Backups'), findsOneWidget);
      expect(
        tester
            .widget<TextButton>(find.byKey(const Key('choose-backup-location')))
            .onPressed,
        isNull,
      );
      expect(find.textContaining('无法创建备份'), findsOneWidget);
      expect(backend.defaults, 0);
      expect(backend.saves, 0);
    },
  );
  testWidgets(
    'cancel snapshot failure retains path and blocks stale location actions',
    (tester) async {
      final backend = LocationBackend()
        ..currentLocation = location(isDefault: false)
        ..cancel = true
        ..failRefreshSnapshot = true;
      await mount(tester, backend);
      await tap(tester, find.byKey(const Key('choose-backup-location')));
      expect(find.text('/Volumes/Synthetic/Backups'), findsOneWidget);
      for (final key in ['choose-backup-location', 'default-backup-location']) {
        expect(
          tester.widget<TextButton>(find.byKey(Key(key))).onPressed,
          isNull,
        );
      }
      expect(find.textContaining('已取消选择，但无法刷新'), findsOneWidget);
      expect(find.textContaining('PRIVATE_SNAPSHOT_DIAGNOSTIC'), findsNothing);
      expect(backend.saves, 0);
    },
  );
  testWidgets(
    'cancel refresh does not overwrite preferences and newer push wins capabilities',
    (tester) async {
      final backend = LocationBackend()
        ..cancel = true
        ..refreshSnapshot = Completer<Object?>();
      await mount(tester, backend);
      await tap(tester, find.byKey(const Key('choose-backup-location')));
      final stale = backend.snapshot();
      backend.currentLocation = location(available: false, canChange: false);
      backend.preferences = const AppPreferences(appearance: 'dark').toMap();
      await pushed(tester, backend.snapshot());
      backend.refreshSnapshot!.complete(stale);
      await tester.pumpAndSettle();
      expect(
        tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
        ThemeMode.system,
      );
      expect(find.text('/synthetic/default/backups'), findsOneWidget);
      expect(
        tester
            .widget<TextButton>(find.byKey(const Key('choose-backup-location')))
            .onPressed,
        isNull,
      );
      expect(find.textContaining('无法创建备份'), findsOneWidget);
    },
  );
  testWidgets(
    'cancel cannot manufacture a different location from its refresh',
    (tester) async {
      final backend = LocationBackend()
        ..cancel = true
        ..refreshSnapshot = Completer<Object?>();
      await mount(tester, backend);
      await tap(tester, find.byKey(const Key('choose-backup-location')));
      backend.currentLocation = location(isDefault: false);
      backend.refreshSnapshot!.complete(backend.snapshot());
      await tester.pumpAndSettle();
      expect(find.text('/synthetic/default/backups'), findsOneWidget);
      expect(find.text('/Volumes/Synthetic/Backups'), findsNothing);
      expect(find.textContaining('已取消选择，但无法刷新'), findsOneWidget);
      expect(
        tester
            .widget<TextButton>(find.byKey(const Key('choose-backup-location')))
            .onPressed,
        isNull,
      );
    },
  );
}
