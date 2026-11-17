import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/bridge_bootstrap.dart';
import 'package:keeplune/keelune_theme.dart';

void main() {
  testWidgets('vault UI mounts only after initialization succeeds', (
    tester,
  ) async {
    final pending = Completer<void>();
    var builds = 0;
    await tester.pumpWidget(
      KeeluneAppShell(
        home: BridgeBootstrap(
          initialize: () => pending.future,
          child: Builder(
            builder: (_) {
              builds++;
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    expect(find.text('正在启动…'), findsOneWidget);
    expect(builds, 0);
    pending.complete();
    await tester.pumpAndSettle();
    expect(builds, 1);
    expect(find.text('正在启动…'), findsNothing);
  });

  testWidgets('startup failure keeps vault UI blocked and retry can recover', (
    tester,
  ) async {
    var attempts = 0, builds = 0;
    await tester.pumpWidget(
      KeeluneAppShell(
        home: BridgeBootstrap(
          initialize: () async {
            if (++attempts == 1) throw StateError('synthetic internal failure');
          },
          child: Builder(
            builder: (_) {
              builds++;
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('暂时无法打开 Keelune'), findsOneWidget);
    expect(find.textContaining('synthetic internal failure'), findsNothing);
    expect(builds, 0);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(attempts, 2);
    expect(builds, 1);
  });

  testWidgets('a missing runtime capability is surfaced without retry UI', (tester) async {
    final pending = Completer<void>();
    await tester.pumpWidget(
      KeeluneAppShell(
        home: BridgeBootstrap(
          initialize: () => pending.future,
          child: const Text('synthetic vault workspace'),
        ),
      ),
    );
    pending.completeError(UnimplementedError('synthetic runtime capability'));
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('当前平台暂时无法打开 Keelune'), findsOneWidget);
    expect(find.text('synthetic vault workspace'), findsNothing);
    expect(find.text('重试'), findsNothing);
  });

  testWidgets('startup failure title uses the active dark theme', (
    tester,
  ) async {
    tester.binding.platformDispatcher.platformBrightnessTestValue =
        Brightness.dark;
    addTearDown(
      tester.binding.platformDispatcher.clearPlatformBrightnessTestValue,
    );
    await tester.pumpWidget(
      KeeluneAppShell(
        home: BridgeBootstrap(
          initialize: () async => throw StateError('synthetic'),
          child: const SizedBox(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final title = tester.widget<Text>(find.text('暂时无法打开 Keelune'));
    expect(
      title.style?.color,
      KeepluneTheme.create(Brightness.dark).textTheme.titleMedium?.color,
    );
  });

  testWidgets('unmount ignores a late initialization result', (tester) async {
    final pending = Completer<void>();
    await tester.pumpWidget(
      KeeluneAppShell(
        home: BridgeBootstrap(
          initialize: () => pending.future,
          child: const SizedBox(),
        ),
      ),
    );
    await tester.pumpWidget(const SizedBox());
    pending.completeError(StateError('synthetic failure'));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
