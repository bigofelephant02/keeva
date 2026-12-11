import 'package:keelune/src/rust/api/remote.dart';
// Both the interaction suite and the screenshot suite exercise this production route.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/host/effect_host.dart';
import 'package:keelune/pages/app_shell.dart';
import 'package:keelune/platform/platform_channel.dart';
import 'package:keelune/src/rust/api/access.dart';
import 'package:keelune/ui/glyphs.dart';
import 'package:material_ui/material_ui.dart';

import 'access_fixture.dart';

Future<void> checkMobileSettingsReturn(
  WidgetTester tester,
  AccessFixture api,
  ThemeData theme, {
  Future<void> Function(GlobalKey boundary, String name)? capture,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 844);
  addTearDown(tester.view.reset);
  tester.binding.defaultBinaryMessenger.setMockStreamHandler(
    const EventChannel('keelune/platform/events'),
    MockStreamHandler.inline(onListen: (_, _) {}),
  );
  const platform = PlatformChannel();
  final host = EffectHost(platform);
  addTearDown(host.dispose);
  const row = VaultSummary(
    sourceKind: VaultSourceKindView.local,
    id: 'a',
    displayName: '合成密码库',
    fileName: 'synthetic.kdbx',
    directory: '/synthetic',
    readOnly: false,
    canRevealInFileManager: false,
  );
  api
    ..recent = [row]
    ..startup = row.id
    ..phase = AccessPhase.unlocked;
  final boundary = GlobalKey();
  await tester.pumpWidget(
    RepaintBoundary(
      key: boundary,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: theme.copyWith(platform: TargetPlatform.iOS),
        home: AppShell(host: host, platform: platform),
      ),
    ),
  );
  await tester.pumpAndSettle();
  Finder key(String name) => find.byKey(Key(name));
  Future<void> tap(String name) async {
    await tester.tap(key(name));
    await tester.pumpAndSettle();
  }

  expect(key('entry-synthetic'), findsOneWidget);
  await tap('workspace-drawer');
  final settings = key('workspace-settings');
  expect(
    find.descendant(
      of: settings,
      matching: find.byWidgetPredicate(
        (widget) => widget is GlyphIcon && widget.glyph == Glyph.settings,
      ),
    ),
    findsOneWidget,
  );
  expect(
    find.descendant(of: settings, matching: find.byType(Icon)),
    findsNothing,
  );
  await tester.tap(find.text('设置'));
  await tester.pumpAndSettle();
  await tap('settings-category-appearance');
  expect(key('entry-synthetic'), findsNothing);
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
  expect(key('settings-category-appearance'), findsOneWidget);
  await tap('settings-return');
  expect(key('entry-synthetic'), findsOneWidget);
  await capture?.call(boundary, 'contract-10-phone-return-session');

  await tap('workspace-drawer');
  await tester.tap(find.text('设置'));
  await tester.pumpAndSettle();
  api.phase = AccessPhase.locked;
  await host.run(changed);
  await tester.pumpAndSettle();
  expect(key('settings-return'), findsNothing);
  expect(key('password'), findsOneWidget);
  expect(key('entry-synthetic'), findsNothing);
  expect(key('group-all'), findsNothing);
  expect(tester.widget<Text>(key('selected-vault')).data, row.displayName);
  await capture?.call(boundary, 'contract-10-phone-return-locked');

  await tap('vault-trigger');
  await tap('info-a');
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
  expect(key('vault-info-panel'), findsNothing);
  expect(key('recent-a'), findsOneWidget);
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
  expect(key('recent-a'), findsNothing);
  expect(key('unlock'), findsOneWidget);

  await tester.enterText(key('password'), 'synthetic');
  await tester.testTextInput.receiveAction(TextInputAction.done);
  await tester.pumpAndSettle();
  expect(api.submitted(AccessIntentKind.unlockWithPassword).last, row.id);
}
