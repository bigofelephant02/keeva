import 'dart:convert';
import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show ExternalLibrary;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:keelune/host/effect_host.dart';
import 'package:keelune/main.dart';
import 'package:keelune/src/rust/api/access.dart' as access;
import 'package:keelune/src/rust/frb_generated.dart';
import 'package:material_ui/material_ui.dart';

import 'support/actions.dart';
import 'support/synthetic_platform.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('取消新建回到原目标，创建成功选中实际写入的库', (t) async {
    WidgetController.hitTestWarningShouldBeFatal = true;
    await RustLib.init(
      externalLibrary: ExternalLibrary.process(iKnowHowToUseIt: true),
    );
    final dir = await Directory.systemTemp.createTemp('keelune-create-');
    addTearDown(() => dir.delete(recursive: true));
    final a = File('${dir.path}/a.kdbx');
    await a.writeAsBytes(
      base64Decode(const String.fromEnvironment('SYNTHETIC_VAULT_B64')),
    );
    final b = File('${dir.path}/created.kdbx');
    final platform = SyntheticPlatform([a])..saveTarget = b;
    final host = EffectHost(platform);
    addTearDown(host.dispose);
    await host.run(access.startAccess(appDataDir: '${dir.path}/state'));
    await t.pumpWidget(KeeluneApp(host: host, platform: platform));
    Future<void> press(String key) async {
      final button = find.byKey(Key(key));
      await t.ensureVisible(button);
      await t.tap(button);
      await settle(t);
    }

    await settle(t);
    await press('create');
    await press('create-cancel');
    expect(access.accessView().phase, access.AccessPhase.welcome);
    await press('open');
    final originalId = access.accessView().target!.id;
    await press('vault-trigger');
    await press('create-menu');
    await press('create-cancel');
    expect(access.accessView().target?.id, originalId);
    await press('vault-trigger');
    await press('create-menu');
    for (final (key, text) in [
      ('create-name', 'Created'),
      ('create-password', syntheticPassword),
      ('create-confirm', syntheticPassword),
    ]) {
      final field = find.byKey(Key(key));
      await t.ensureVisible(field);
      await t.enterText(field, text);
    }
    expect(find.byKey(const Key('create-notice')), findsOneWidget);
    await press('create-submit');
    for (
      var i = 0;
      i < 10 && access.accessView().target?.id == originalId;
      i++
    ) {
      await settle(t);
    }
    expect(await b.exists(), isTrue);
    final created = access.accessView();
    expect(created.phase, access.AccessPhase.locked);
    expect(created.target?.id, isNot(originalId));
    expect(created.target?.fileName, 'created.kdbx');
    await typePassword(t, syntheticPassword);
    await press('unlock');
    expect(access.accessView().phase, access.AccessPhase.unlocked);
    expect(access.accessView().target?.id, created.target?.id);
  });
}
