import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:keeva/host/effect_host.dart';
import 'package:keeva/pages/app_shell.dart';
import 'package:keeva/src/rust/api/remote.dart';
import 'package:keeva/src/rust/api/session_views.dart';
import 'package:keeva/src/rust/frb_generated.dart';
import 'package:keeva/theme/theme.dart';
import 'package:keeva/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

import '../test/support/remote_fixture.dart';
import '../test/support/remote_harness.dart';
import 'support/shot_capture.dart';

Future<void> _waitFor(
  WidgetTester t,
  Finder finder, {
  Duration timeout = const Duration(seconds: 8),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (finder.evaluate().isEmpty && DateTime.now().isBefore(deadline)) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 40)),
    );
    await t.pump();
  }
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final shots = IntegrationShotCapture(binding);

  Future<void> tapKey(WidgetTester t, String keyName) async {
    final target = find.byKey(Key(keyName));
    await _waitFor(t, target);
    if (target.evaluate().isEmpty) return;
    await t.ensureVisible(target.first);
    await shots.pumpFrames(t, 2);
    await t.tap(target.first);
    await shots.pumpFrames(t, 8);
  }

  testWidgets('远端来源报错真实宿主集成截图（仅合成 fixture）', (t) async {
    if (!captureShotsEnabled) return;

    final api = RemoteFixture();
    api.resetRemote();
    api.addReply = () => remoteEvents([
      const EventView.connectionFailed(error: RemoteErrorView.authExpired),
    ]);
    RustLib.initMock(api: api);
    const platform = RemoteTestPlatform();
    final host = EffectHost(platform, clock: () => BigInt.from(424242));
    addTearDown(host.dispose);
    await t.pumpWidget(
      shots.wrap(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: keevaTheme(
            brightness: Brightness.light,
            style: KColorStyle.ocean,
            surfaceMaterial: KSurfaceMaterial.liquid,
          ),
          builder: (context, child) => KFocusVisibility(child: child!),
          home: AppShell(host: host, platform: platform),
        ),
      ),
    );
    await shots.pumpFrames(t, 12);
    await tapKey(t, 'open');
    await tapKey(t, 'add-webdav');
    final nameInput = find.descendant(
      of: find.byKey(const Key('webdav-name')),
      matching: find.byType(EditableText),
    );
    await _waitFor(t, nameInput);
    if (nameInput.evaluate().isNotEmpty) {
      await t.enterText(nameInput.first, '合成工作连接');
      await t.enterText(
        find.descendant(
          of: find.byKey(const Key('webdav-url')),
          matching: find.byType(EditableText),
        ),
        'https://dav.example.test/vaults/',
      );
      await t.enterText(
        find.descendant(
          of: find.byKey(const Key('webdav-username')),
          matching: find.byType(EditableText),
        ),
        'synthetic-user',
      );
      await t.enterText(
        find.descendant(
          of: find.byKey(const Key('webdav-password')),
          matching: find.byType(EditableText),
        ),
        'synthetic-credential',
      );
      await shots.pumpFrames(t, 4);
      await tapKey(t, 'webdav-submit');
    }
    await shots.capture(t, 'w14_remote_sources_error');
  });
}
