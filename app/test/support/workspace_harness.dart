import 'package:flutter/services.dart' show EventChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/host/effect_host.dart';
import 'package:keeva/pages/app_shell.dart';
import 'package:keeva/platform/platform_channel.dart';
import 'package:keeva/src/rust/api/access.dart';
import 'package:keeva/src/rust/api/remote.dart';
import 'package:keeva/theme/theme.dart';
import 'package:keeva/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

import 'access_fixture.dart';

Future<GlobalKey> mountWorkspace(
  WidgetTester tester,
  AccessFixture api, {
  Size size = const Size(1280, 800),
  ThemeData? theme,
  TargetPlatform? inputPlatform,
  double textScale = 1,
  bool readOnly = false,
  bool canRevealInFileManager = true,
  bool settle = true,
  EffectHost? host,
  ValueChanged<MockStreamHandlerEventSink>? onNativeEvents,
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size;
  addTearDown(tester.view.reset);
  final row = VaultSummary(
    sourceKind: VaultSourceKindView.local,
    id: 'workspace-a',
    displayName: '个人密码库',
    fileName: 'workspace.kdbx',
    directory: '/synthetic',
    kdbxMinor: 1,
    readOnly: readOnly,
    canRevealInFileManager: canRevealInFileManager,
  );
  api
    ..recent = [row]
    ..startup = row.id
    ..phase = AccessPhase.unlocked;
  if (host == null || onNativeEvents != null) {
    tester.binding.defaultBinaryMessenger.setMockStreamHandler(
      const EventChannel('keeva/ui/events'),
      MockStreamHandler.inline(
        onListen: (_, events) {
          onNativeEvents?.call(events);
        },
      ),
    );
  }
  const platform = PlatformChannel();
  final resolvedHost =
      host ?? EffectHost(platform, observeSystemEvents: false);
  if (host == null) addTearDown(resolvedHost.dispose);
  final boundary = GlobalKey();
  final appearance =
      theme ?? keevaTheme(brightness: Brightness.light, highContrast: false);
  await tester.pumpWidget(
    RepaintBoundary(
      key: boundary,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: appearance.copyWith(
          platform:
              inputPlatform ??
              (size.width < KBreakpoint.medium
                  ? TargetPlatform.iOS
                  : TargetPlatform.macOS),
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: KFocusVisibility(child: child!),
        ),
        home: AppShell(host: resolvedHost, platform: platform),
      ),
    ),
  );
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
    await tester.pump();
  }
  return boundary;
}

Finder workspaceKey(String name) => find.byKey(Key(name));

Future<void> tapWorkspace(WidgetTester tester, String name) async {
  final target = workspaceKey(name);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> searchWorkspace(WidgetTester tester, String text) async {
  await tester.enterText(
    find.descendant(
      of: workspaceKey('workspace-search'),
      matching: find.byType(EditableText),
    ),
    text,
  );
  await tester.pump(KDurations.searchDebounce);
  await tester.pumpAndSettle();
}
