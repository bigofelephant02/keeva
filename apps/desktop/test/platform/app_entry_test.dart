import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/application/app_entry.dart';
import 'package:keeplune/platform/composition.dart';
import 'package:keeplune/main.dart' show KeepluneApp, buildUnlockedVaultWorkspace;
import 'package:keeplune/platform/contracts.dart';
import 'package:keeplune/platform/document_files.dart';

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
  Future<List<RecentLocation>> recent() async => [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('runtime startup and ready workspace share the same navigator', (
    tester,
  ) async {
    final pending = Completer<void>();
    final runtime = CountingRuntime(pending: pending.future);
    final services = PlatformServices(
      capabilities: {PlatformCapability.coreRuntime},
      locations: UnsupportedLocations(),
      runtime: runtime,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [platformServicesProvider.overrideWithValue(services)],
        child: const KeepluneApp(
          home: AppEntry(
            readyWorkspace: Text('session UI'),
            buildWorkspace: buildUnlockedVaultWorkspace,
          ),
        ),
      ),
    );
    expect(find.text('正在启动…'), findsOneWidget);
    expect(find.byType(MaterialApp), findsOneWidget);
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));

    pending.complete();
    await tester.pumpAndSettle();

    expect(find.text('session UI'), findsOneWidget);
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
      capabilities: {PlatformCapability.coreRuntime},
      locations: UnsupportedLocations(),
      runtime: runtime,
      documentFiles: EmptyDocuments(),
    );
    await tester.pumpWidget(ProviderScope(
      overrides: [platformServicesProvider.overrideWithValue(services)],
      child: const KeepluneApp(
        home: AppEntry(
            readyWorkspace: Text('native session UI'),
            buildWorkspace: buildUnlockedVaultWorkspace,
          ),
      ),
    ));
    expect(find.text('正在启动…'), findsOneWidget);
    expect(find.text('打开密码库'), findsNothing);
    pending.complete();
    await tester.pumpAndSettle();
    expect(find.text('打开密码库'), findsOneWidget);
    expect(runtime.starts, 1);
  });

  testWidgets('welcome renders without initializing unavailable runtime', (
    tester,
  ) async {
    final runtime = CountingRuntime();
    final services = PlatformServices(
      capabilities: {},
      locations: UnsupportedLocations(),
      runtime: runtime,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [platformServicesProvider.overrideWithValue(services)],
        child: const KeepluneApp(
          home: AppEntry(
            readyWorkspace: Text('session UI'),
            buildWorkspace: buildUnlockedVaultWorkspace,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('打开密码库'), findsOneWidget);
    expect(find.text('新建密码库'), findsOneWidget);
    expect(find.text('session UI'), findsNothing);
    expect(runtime.starts, 0);
    await tester.tap(find.text('打开密码库'));
    await tester.pumpAndSettle();
    expect(find.text('此版本暂不支持密码库操作。'), findsOneWidget);
    expect(runtime.starts, 0);
  });
}
