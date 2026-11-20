import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/application/app_entry.dart';
import 'package:keeplune/platform/composition.dart';
import 'package:keeplune/main.dart' show KeepluneApp, VaultWindow, buildVaultWindow;
import 'package:keeplune/platform/contracts.dart';
import 'package:keeplune/platform/document_files.dart';
import 'package:keeplune/platform/macos_services.dart';
import 'package:keeplune/platform/preference_storage.dart';
import 'package:keeplune/src/rust/api.dart' show BridgePreferenceWriteIdentity, BridgeSafeSavePolicy;

class CountingRuntime implements CoreRuntime {
  CountingRuntime({this.pending});

  final Future<void>? pending;
  int starts = 0;
  @override
  Future<void> initialize() async {
    starts++;
    await pending;
  }
}

class EmptyDocuments implements DocumentFiles {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StartupPreferences implements PreferenceStorage {
  @override
  Future<Map<String, dynamic>> read() async => {'restoreRecentVault': false};

  @override
  Future<Map<String, dynamic>> write(
    Map<String, dynamic> value, {
    required void Function() onCommitted,
    BridgePreferenceWriteIdentity? settings,
  }) async {
    onCommitted();
    return value;
  }

  @override
  Future<BridgeSafeSavePolicy> readSavePolicy() async =>
      const BridgeSafeSavePolicy(automaticEnabled: true, retentionLimit: 12);

  @override
  Future<int> idleLockRemainingMs(int elapsedMs) async =>
      (300000 - elapsedMs).clamp(0, 300000).toInt();
}

void main() {
  testWidgets('runtime startup and ready workspace share the same navigator', (
    tester,
  ) async {
    final pending = Completer<void>();
    final runtime = CountingRuntime(pending: pending.future);
    final services = PlatformServices(
      vaultFiles: const MacosVaultLocations(MethodChannel('test/vault-locations')),
      preferences: _StartupPreferences(),
      runtime: runtime,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [platformServicesProvider.overrideWithValue(services)],
        child: const KeepluneApp(),
      ),
    );
    expect(find.text('正在启动…'), findsOneWidget);
    expect(find.byType(MaterialApp), findsOneWidget);
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));

    pending.complete();
    await tester.pumpAndSettle();

    expect(find.byType(VaultWindow), findsOneWidget);
    expect(find.byType(MaterialApp), findsOneWidget);
    expect(
      tester.state<NavigatorState>(find.byType(Navigator)),
      same(navigator),
    );
    expect(runtime.starts, 1);
  });

  testWidgets('document entry waits for the shared runtime exactly once', (
    tester,
  ) async {
    final pending = Completer<void>();
    final runtime = CountingRuntime(pending: pending.future);
    final services = PlatformServices(
      runtime: runtime,
      vaultFiles: EmptyDocuments(),
      preferences: _StartupPreferences(),
    );
    await tester.pumpWidget(ProviderScope(
      overrides: [platformServicesProvider.overrideWithValue(services)],
      child: const KeepluneApp(
        home: AppEntry(
            buildWindow: buildVaultWindow,
          ),
      ),
    ));
    expect(find.text('正在启动…'), findsOneWidget);
    expect(find.text('打开密码库'), findsNothing);
    pending.complete();
    await tester.pumpAndSettle();
    expect(find.text('打开密码库'), findsOneWidget);
    expect(find.byType(VaultWindow), findsOneWidget);
    expect(runtime.starts, 1);
  });

  for (final hasRuntime in [false, true]) {
    testWidgets('incomplete host fails before initialization with runtime=$hasRuntime', (
      tester,
    ) async {
      final runtime = CountingRuntime();
      final services = PlatformServices(
        runtime: hasRuntime ? runtime : null,
        vaultFiles: hasRuntime ? null : EmptyDocuments(),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [platformServicesProvider.overrideWithValue(services)],
          child: const KeepluneApp(
            home: AppEntry(
              buildWindow: buildVaultWindow,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('当前平台暂时无法打开 Keelune'), findsOneWidget);
      expect(runtime.starts, 0);
    });
  }
}
