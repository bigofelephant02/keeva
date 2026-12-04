import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart' show LogicalKeyboardKey, TextInputAction;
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

  testWidgets('切库清除草稿，键盘提交可重试，复合凭据解锁后原库保持一致', (t) async {
    WidgetController.hitTestWarningShouldBeFatal = true;
    if (!t.testTextInput.isRegistered) {
      t.testTextInput.register();
      addTearDown(t.testTextInput.unregister);
    }
    await RustLib.init(
      externalLibrary: ExternalLibrary.process(iKnowHowToUseIt: true),
    );
    final plain = base64Decode(
      const String.fromEnvironment('SYNTHETIC_VAULT_B64'),
    );
    final compound = base64Decode(
      const String.fromEnvironment('COMPOUND_FIXTURE_B64'),
    );
    final dir = await Directory.systemTemp.createTemp('keelune-unlock-');
    addTearDown(() => dir.delete(recursive: true));
    final alpha = await File('${dir.path}/alpha.kdbx').writeAsBytes(plain);
    final beta = await File('${dir.path}/beta.kdbx').writeAsBytes(compound);
    final factor = await File('${dir.path}/factor.keyx').writeAsBytes(plain);
    final platform = SyntheticPlatform([alpha]);
    final host = EffectHost(platform);
    addTearDown(host.dispose);
    await host.run(access.startAccess(appDataDir: '${dir.path}/state'));
    await t.pumpWidget(KeeluneApp(host: host, platform: platform));
    await settle(t);

    Future<void> press(String key) async {
      final control = find.byKey(Key(key));
      await t.ensureVisible(control);
      await t.tap(control);
      await settle(t);
    }

    Future<void> submitPassword(String value) async {
      await typePassword(t, value);
      await t.testTextInput.receiveAction(TextInputAction.done);
      await settle(t);
    }

    EditableText passwordField() => t.widget<EditableText>(
      find.descendant(
        of: find.byKey(const Key('password')),
        matching: find.byType(EditableText),
      ),
    );

    await press('open');
    final alphaId = access.accessView().target!.id;
    platform.files[0] = beta;
    await press('vault-trigger');
    await press('open');
    final betaId = access.accessView().target!.id;
    expect(betaId, isNot(alphaId));
    await typePassword(t, 'synthetic draft');
    await press('toggle-password-visibility');
    expect(passwordField().obscureText, isFalse);
    expect(passwordField().controller.text.isNotEmpty, isTrue);

    await press('vault-trigger');
    await press('info-$alphaId');
    final panel = find.byKey(const Key('vault-info-panel'));
    expect(
      find.descendant(of: panel, matching: find.text('alpha.kdbx')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: panel, matching: find.text('KDBX 4.1')),
      findsOneWidget,
    );
    expect(access.accessView().target?.id, betaId);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(t);
    expect(panel, findsNothing);
    await press('recent-$alphaId');
    expect(access.accessView().target?.id, alphaId);
    expect(passwordField().controller.text.isEmpty, isTrue);
    expect(passwordField().obscureText, isTrue);

    await submitPassword('synthetic wrong password');
    final error = find.text('请检查主密码和密钥文件。密码库文件也可能已更改。');
    expect(access.accessView().phase, access.AccessPhase.locked);
    expect(access.accessView().issue?.kind, access.AccessIssueKind.password);
    expect(passwordField().controller.text.isEmpty, isTrue);
    expect(error, findsOneWidget);
    await typePassword(t, 'x');
    expect(error, findsNothing);
    await submitPassword(syntheticPassword);
    expect(access.accessView().phase, access.AccessPhase.unlocked);
    await press('lock');
    expect(access.accessView().phase, access.AccessPhase.locked);

    await press('vault-trigger');
    await press('recent-$betaId');
    expect(access.accessView().target?.id, betaId);
    platform.files[0] = factor;
    await press('choose-key-file');
    expect(access.accessView().target?.keyFileName, 'factor.keyx');
    await typePassword(t, syntheticPassword);
    await press('unlock');
    expect(access.accessView().phase, access.AccessPhase.unlocked);
    await press('lock');
    expect(access.accessView().phase, access.AccessPhase.locked);
    expect(listEquals(await alpha.readAsBytes(), plain), isTrue);
    expect(listEquals(await beta.readAsBytes(), compound), isTrue);
  });
}
