import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart'
    show EventChannel, MethodCall, MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/host/effect_host.dart';
import 'package:keeva/main.dart';
import 'package:keeva/pages/unlock_page.dart';
import 'package:keeva/platform/platform_channel.dart';
import 'package:keeva/src/rust/api/access.dart';
import 'package:keeva/src/rust/api/menu.dart';
import 'package:keeva/src/rust/api/session.dart';
import 'package:keeva/src/rust/api/ui.dart';
import 'package:keeva/src/rust/frb_generated.dart';
import 'package:material_ui/material_ui.dart';

import 'support/structure_fixture.dart';

void main() {
  test('桌面展示与浏览器自动填充平台矩阵一致', () {
    for (final platform in TargetPlatform.values) {
      expect(hasSystemMenuBar(platform), platform == TargetPlatform.macOS);
      expect(
        supportsBrowserAutofill(platform),
        platform == TargetPlatform.macOS ||
            platform == TargetPlatform.windows ||
            platform == TargetPlatform.linux,
      );
      expect(
        supportsSystemAutofillSettings(platform),
        platform == TargetPlatform.macOS ||
            platform == TargetPlatform.windows ||
            platform == TargetPlatform.linux ||
            platform == TargetPlatform.android,
      );
    }
    expect(usesDesktopWindows(TargetPlatform.windows), isTrue);
    expect(usesDesktopWindows(TargetPlatform.linux), isTrue);
    for (final platform in TargetPlatform.values) {
      expect(
        usesSeparateSettingsWindow(platform),
        platform == TargetPlatform.macOS ||
            platform == TargetPlatform.windows ||
            platform == TargetPlatform.linux,
      );
    }
  });

  final api = WorkspaceStructureFixture();
  RustLib.initMock(api: api);
  const channel = MethodChannel('keeva/ui');

  for (final platform in [
    TargetPlatform.macOS,
    TargetPlatform.windows,
    TargetPlatform.linux,
  ]) {
    testWidgets('$platform 设置使用独立窗口入口，锁定不再由 Dart 调用 closeSecondaryWindows', (
      tester,
    ) async {
      api.resetStructure();
      api.phase = AccessPhase.unlocked;
      api.menuItems = const [
        BoundMenuItemView(
          id: 'appSettings',
          action: MenuItemActionView.appSettings,
          visible: true,
          enabled: true,
          reference: 'R-settings',
        ),
      ];
      api.menuResults['R-settings'] = () => MenuResultView(
        command: MenuItemActionView.appSettings,
        result: CommandResultView(
          stateSeq: BigInt.zero,
          changed: false,
          events: const [],
        ),
      );
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(1280, 800);
      addTearDown(tester.view.reset);

      final calls = <MethodCall>[];
      late MockStreamHandlerEventSink events;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return null;
      });
      messenger.setMockStreamHandler(
        const EventChannel('keeva/ui/events'),
        MockStreamHandler.inline(
          onListen: (_, sink) {
            events = sink;
          },
        ),
      );
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      const native = PlatformChannel();
      final host = EffectHost(native, observeSystemEvents: false);
      addTearDown(host.dispose);
      await tester.pumpWidget(bindMainWindow(host, native));
      await tester.pumpAndSettle();

      events.success({'event': 'menuSelected', 'item': 'R-settings'});
      await tester.pumpAndSettle();

      final opens = calls.where((c) => c.method == 'openWindow').toList();
      expect(opens, hasLength(1));
      expect((opens.single.arguments as Map)['main'], 'settingsMain');
      expect((opens.single.arguments as Map)['id'], 'settings');

      await host.run(lock());
      await tester.pumpAndSettle();
      expect(
        calls.where((c) => c.method == 'closeSecondaryWindows'),
        isEmpty,
      );
      expect(find.byType(UnlockPage), findsOneWidget);
    });
  }
}
