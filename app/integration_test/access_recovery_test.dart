import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show ExternalLibrary;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:keelune/host/effect_host.dart';
import 'package:keelune/main.dart';
import 'package:keelune/platform/platform_channel.dart';
import 'package:keelune/src/rust/api/access.dart' as access;
import 'package:keelune/src/rust/api/session.dart' as session;
import 'package:keelune/src/rust/frb_generated.dart';
import 'package:material_ui/material_ui.dart';

import 'support/actions.dart';
import 'support/synthetic_platform.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('重新授权核对文件身份，复合凭据修复快速解锁，锁定撤销迟到读取', (t) async {
    final plain = base64Decode(
      const String.fromEnvironment('SYNTHETIC_VAULT_B64'),
    );
    final compound = base64Decode(
      const String.fromEnvironment('COMPOUND_FIXTURE_B64'),
    );
    expect(compound[8] | (compound[9] << 8), 0);
    WidgetController.hitTestWarningShouldBeFatal = true;
    await RustLib.init(
      externalLibrary: ExternalLibrary.process(iKnowHowToUseIt: true),
    );
    final dir = await Directory.systemTemp.createTemp('keelune-recovery-');
    addTearDown(() => dir.delete(recursive: true));
    final a = File('${dir.path}/a/name.kdbx');
    final b = File('${dir.path}/b/name.kdbx');
    for (final file in [a, b]) {
      await file.parent.create();
      await file.writeAsBytes(plain);
    }
    final factor = File('${dir.path}/personal.keyx');
    await factor.writeAsBytes(plain);
    final platform = SyntheticPlatform([a])
      ..capability = BiometricCapability.touchId;
    final host = EffectHost(platform);
    addTearDown(host.dispose);
    await host.run(access.startAccess(appDataDir: '${dir.path}/state'));
    await t.pumpWidget(KeeluneApp(host: host, platform: platform));
    Future<void> press(String key) async {
      final control = find.byKey(Key(key));
      await t.ensureVisible(control);
      await t.tap(control);
      await settle(t);
    }

    await settle(t);
    await press('open');
    final id = access.accessView().target!.id;
    await typePassword(t, syntheticPassword);
    platform.denyNextAccess = true;
    await press('unlock');
    platform.files[0] = b;
    await press('reauthorize');
    expect(
      access.accessView().issue?.kind,
      access.AccessIssueKind.differentFile,
    );
    expect(access.accessView().target?.id, id);
    platform.files[0] = a;
    await press('reauthorize');
    await typePassword(t, syntheticPassword);
    await press('unlock');
    expect(access.accessView().phase, access.AccessPhase.unlocked);
    await host.run(
      access.setQuickUnlock(
        id: id,
        enabled: true,
        nowMs: BigInt.from(DateTime.now().millisecondsSinceEpoch),
      ),
    );
    await press('lock');
    platform.cancelNextAuthentication = true;
    await press('quick-unlock');
    expect(access.accessView().issue, isNull);
    expect(access.accessView().phase, access.AccessPhase.locked);

    // Replace the encrypted contents in place to retain the file's identity.
    await a.writeAsBytes(compound, flush: true);
    await typePassword(t, 'draft');
    await press('quick-unlock');
    expect(
      access.accessView().issue?.kind,
      access.AccessIssueKind.requiresPassword,
    );
    expect(
      access
          .accessView()
          .actions
          .singleWhere((a) => a.kind == access.AccessIntentKind.quickUnlock)
          .enabled,
      isFalse,
    );
    platform.files[0] = factor;
    await press('choose-key-file');
    await factor.delete();
    await typePassword(t, syntheticPassword);
    await press('unlock');
    expect(find.byKey(const Key('key-file-error')), findsOneWidget);
    await factor.writeAsBytes(plain);
    await press('choose-key-file');
    await typePassword(t, syntheticPassword);
    await press('unlock');
    expect(access.accessView().phase, access.AccessPhase.unlocked);
    expect(find.text('Synthetic mail'), findsOneWidget);
    await press('lock');
    await press('quick-unlock');
    expect(access.accessView().phase, access.AccessPhase.unlocked);
    await press('lock');

    final gate = Completer<void>();
    platform.beforeNextOpen = gate;
    await typePassword(t, syntheticPassword);
    await press('unlock');
    expect(platform.beforeNextOpen, isNull);
    expect(access.accessView().phase, access.AccessPhase.unlocking);
    await host.run(session.lock());
    gate.complete();
    await settle(t);
    expect(access.accessView().phase, access.AccessPhase.locked);
    expect(find.byKey(const Key('unlock')), findsOneWidget);
  });
}
