import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:keelune/host/effect_host.dart';
import 'package:keelune/main.dart';
import 'package:keelune/platform/platform_channel.dart';
import 'package:keelune/src/rust/api/access.dart' as access;
import 'package:material_ui/material_ui.dart';

import 'support/actions.dart';
import 'support/qr_fixtures.dart';
import 'support/synthetic_platform.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'Android 真实宿主通道：noBackup 目录、Keystore、生物识别能力、敏感剪贴板、读图与 unsupported 边界',
    (t) async {
      const channel = PlatformChannel();

      final supportDir = await channel.applicationSupportDirectory();
      expect(supportDir, isNotEmpty);
      expect(supportDir.contains('no_backup'), isTrue);

      final capability = await channel.biometricCapability();
      expect(BiometricCapability.values.contains(capability), isTrue);

      const deviceAccount = 'android-it-device';
      final payload = Uint8List.fromList([11, 22, 33, 44, 55, 66]);
      try {
        await channel.keychainPut(
          deviceAccount,
          payload,
          'whenUnlockedThisDeviceOnly',
        );
        final accounts = await channel.keychainList();
        expect(accounts, contains(deviceAccount));

        final read = await channel.keychainGet(deviceAccount, prompt: '');
        expect(read, payload);
      } finally {
        await channel.keychainDelete(deviceAccount);
      }

      await expectLater(
        channel.keychainGet(deviceAccount, prompt: ''),
        throwsA(
          isA<PlatformException>().having((e) => e.code, 'code', 'notFound'),
        ),
      );

      if (capability != BiometricCapability.unavailable) {
        const bioAccount = 'android-it-bio';
        try {
          await channel.keychainPut(
            bioAccount,
            Uint8List.fromList([1, 2, 3, 4]),
            'biometryCurrentSet',
          );
          final accounts = await channel.keychainList();
          expect(accounts, contains(bioAccount));

          // Empty prompt must never open BiometricPrompt UI.
          await expectLater(
            channel.keychainGet(bioAccount, prompt: ''),
            throwsA(
              isA<PlatformException>().having(
                (e) => e.code,
                'code',
                'unavailable',
              ),
            ),
          );
        } finally {
          await channel.keychainDelete(bioAccount);
        }
      }

      final token = await channel.clipboardWrite(
        'synthetic-it-secret',
        concealed: true,
      );
      expect(token, isNotEmpty);
      expect(
        await channel.clipboardClearIfToken('wrong-token'),
        ClipboardClearResult.ownerChanged,
      );
      expect(
        await channel.clipboardClearIfToken(token),
        ClipboardClearResult.cleared,
      );
      expect(
        await channel.clipboardClearIfToken(token),
        ClipboardClearResult.ownerChanged,
      );

      await expectLater(
        channel.clipboardReadImage(maxEdgePx: 4096, maxBytes: 1024 * 1024),
        throwsA(
          isA<PlatformException>().having((e) => e.code, 'code', 'empty'),
        ),
      );

      expect(await channel.openUrl('file:///etc/passwd'), isFalse);
      expect(await channel.openUrl('javascript:alert(1)'), isFalse);

      await expectLater(
        channel.captureScreenImage(
          excludeSelf: true,
          maxEdgePx: 2560,
          maxBytes: 1024 * 1024,
        ),
        throwsA(
          isA<PlatformException>().having((e) => e.code, 'code', 'unsupported'),
        ),
      );
      await expectLater(
        channel.revealInFileManager('content://doc/1'),
        throwsA(
          isA<PlatformException>().having((e) => e.code, 'code', 'unsupported'),
        ),
      );
      await expectLater(
        channel.setMenuItems(const {}),
        throwsA(
          isA<PlatformException>().having((e) => e.code, 'code', 'unsupported'),
        ),
      );
    },
    skip: !Platform.isAndroid,
  );

  testWidgets(
    'Android 真机端到端：Rust FFI、新建库、解锁、库信息无 Finder、编辑保存、移动端 TOTP 二维码与锁定',
    (t) async {
      WidgetController.hitTestWarningShouldBeFatal = true;
      await initTestRustLib();

      final dir = await Directory.systemTemp.createTemp('keelune-android-e2e-');
      addTearDown(() => dir.delete(recursive: true));
      final target = File('${dir.path}/created.kdbx');
      final platform = SyntheticPlatform(const [])..saveTarget = target;
      final host = EffectHost(platform);
      addTearDown(host.dispose);

      await host.run(access.startAccess(supportDir: '${dir.path}/state'));
      await t.pumpWidget(KeeluneApp(host: host, platform: platform));
      await settle(t);

      Future<void> press(String key) async {
        final control = find.byKey(Key(key));
        if (control.evaluate().isEmpty) {
          final editor = find.byKey(const Key('workspace-draft-editor'));
          final scrollable = editor.evaluate().isNotEmpty
              ? find
                    .descendant(of: editor, matching: find.byType(Scrollable))
                    .first
              : find.byType(Scrollable).last;
          await t.scrollUntilVisible(control, 200, scrollable: scrollable);
        }
        await t.ensureVisible(control);
        await t.tap(control);
        await settle(t);
      }

      // 1. Create a new synthetic vault.
      await press('create');
      for (final (key, value) in [
        ('create-name', 'Android Vault'),
        ('create-password', syntheticPassword),
        ('create-confirm', syntheticPassword),
      ]) {
        final field = find.byKey(Key(key));
        await t.ensureVisible(field);
        await t.enterText(field, value);
      }
      await press('create-submit');
      for (
        var i = 0;
        i < 15 && access.accessView().phase != access.AccessPhase.locked;
        i++
      ) {
        await settle(t);
      }
      expect(await target.exists(), isTrue);
      expect(access.accessView().phase, access.AccessPhase.locked);

      // 2. Unlock.
      await typePassword(t, syntheticPassword);
      await press('unlock');
      expect(access.accessView().phase, access.AccessPhase.unlocked);

      // 3. Open library info panel via mobile drawer if needed; confirm no desktop Finder button.
      final infoFinder = find.byKey(const Key('workspace-library-info'));
      if (infoFinder.hitTestable().evaluate().isEmpty) {
        await press('workspace-drawer');
      }
      await press('workspace-library-info');
      final panel = find.byKey(const Key('vault-info-panel'));
      expect(panel, findsOneWidget);
      expect(
        find.descendant(of: panel, matching: find.text('created.kdbx')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('vault-info-reveal')), findsNothing);
      await press('vault-info-close');
      expect(panel, findsNothing);

      if (find
          .byKey(const Key('workspace-new-entry'))
          .hitTestable()
          .evaluate()
          .isEmpty) {
        await press('group-all');
      }

      // 4. Create entry + mobile TOTP setup (album success + camera multi-QR error).
      await press('workspace-new-entry');
      final titleField = find.descendant(
        of: find.byKey(const Key('workspace-draft-title')),
        matching: find.byType(EditableText),
      );
      await t.ensureVisible(titleField);
      await t.enterText(titleField, 'Android Synthetic');
      await settle(t);

      await press('workspace-draft-totp');
      expect(
        find.byKey(const Key('workspace-totp-mobile-album')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('workspace-totp-mobile-scan')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('workspace-totp-paste')), findsOneWidget);
      expect(find.byKey(const Key('workspace-totp-screen')), findsNothing);

      platform.clipboardImage = singleQr;
      await press('workspace-totp-paste');
      expect(platform.clipboardImageReads, 1);
      expect(find.byKey(const Key('workspace-totp-preview')), findsOneWidget);
      await press('workspace-totp-reselect');

      platform.photoImage = singleQr;
      await press('workspace-totp-mobile-album');
      expect(platform.photoImageReads, 1);
      expect(find.byKey(const Key('workspace-totp-preview')), findsOneWidget);
      final codeText =
          t.widget<Text>(find.byKey(const Key('workspace-totp-code'))).data ??
          '';
      expect(codeText.replaceAll(RegExp(r'\s'), ''), matches(r'^\d{6}$'));
      await press('workspace-totp-confirm');
      expect(find.text('已设置'), findsOneWidget);

      platform.cameraImage = doubleQr;
      await press('workspace-draft-totp');
      await press('workspace-totp-mobile-scan');
      expect(platform.cameraImageReads, 1);
      expect(find.text('不支持多个二维码。'), findsOneWidget);
      await press('workspace-totp-close');

      // 5. Save, lock, unlock again, and verify persistence.
      await press('workspace-draft-save');
      expect(find.text('Android Synthetic'), findsOneWidget);

      if (find.byKey(const Key('lock')).hitTestable().evaluate().isEmpty) {
        await press('workspace-drawer');
      }
      await press('lock');
      expect(access.accessView().phase, access.AccessPhase.locked);

      await typePassword(t, syntheticPassword);
      await press('unlock');
      expect(access.accessView().phase, access.AccessPhase.unlocked);

      final savedEntry = find.text('Android Synthetic');
      await t.ensureVisible(savedEntry);
      await t.tap(savedEntry);
      await settle(t);
      final copyTotp = find.byKey(const Key('workspace-copy-totp'));
      if (copyTotp.evaluate().isEmpty) {
        await t.scrollUntilVisible(
          copyTotp,
          200,
          scrollable: find.byType(Scrollable).last,
        );
      }
      expect(copyTotp, findsOneWidget);
    },
    skip: !Platform.isAndroid,
  );
}
