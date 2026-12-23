import 'dart:convert';
import 'dart:io' show Directory, File, Platform;

import 'package:flutter/services.dart' show EventChannel, LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:keeva/host/effect_host.dart';
import 'package:keeva/main.dart' show KeevaApp;
import 'package:keeva/pages/create_vault.dart';
import 'package:keeva/pages/shared/totp_preview_card.dart';
import 'package:keeva/pages/unlock_page.dart';
import 'package:keeva/platform/platform_channel.dart';
import 'package:keeva/src/rust/api/access.dart';
import 'package:keeva/src/rust/api/remote.dart';
import 'package:keeva/src/rust/api/vault.dart';
import 'package:keeva/theme/theme.dart';
import 'package:keeva/ui/glyphs.dart';
import 'package:keeva/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

import 'support/actions.dart';
import 'support/shot_capture.dart';

const _syntheticVaultB64 = String.fromEnvironment('SYNTHETIC_VAULT_B64');

Future<void> _waitFor(
  WidgetTester t,
  Finder finder, {
  Duration timeout = const Duration(seconds: 12),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (finder.evaluate().isEmpty && DateTime.now().isBefore(deadline)) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await t.pump();
  }
}

Future<void> _pumpFrames(WidgetTester t, [int count = 6]) async {
  for (var i = 0; i < count; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 40)),
    );
    await t.pump();
  }
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final shots = IntegrationShotCapture(binding);

  Future<void> shot(WidgetTester t, String name) => shots.capture(t, name);

  Future<void> tapKey(WidgetTester t, String keyName) async {
    final target = find.byKey(Key(keyName));
    await _waitFor(t, target);
    if (target.evaluate().isEmpty) return;
    final first = target.first;
    await t.ensureVisible(first);
    await _pumpFrames(t, 2);
    await t.tap(first);
    await _pumpFrames(t, 6);
  }

  testWidgets('全页面真实集成截图巡检（仅合成库）', (t) async {
    if (!captureShotsEnabled) {
      // Keep `make test-ui` green when invoked without `flutter drive`.
      await initTestRustLib();
      expect(accessView().phase, isA<AccessPhase>());
      return;
    }

    await initTestRustLib();
    if (Platform.isAndroid) {
      t.binding.defaultBinaryMessenger.setMockStreamHandler(
        const EventChannel('keeva/ui/events'),
        MockStreamHandler.inline(onListen: (_, _) {}),
      );
    }
    const platform = PlatformChannel();
    final host = EffectHost(
      platform,
      windowId: 'main',
      observeFileDrops: !Platform.isAndroid,
    );
    addTearDown(host.dispose);

    // Ensure a local synthetic vault file exists inside temp directory.
    Directory? tempDir;
    File? syntheticFile;
    if (_syntheticVaultB64.isNotEmpty) {
      tempDir = Directory.systemTemp.createTempSync('keeva_integ_');
      addTearDown(() {
        if (tempDir!.existsSync()) tempDir.deleteSync(recursive: true);
      });
      syntheticFile = File('${tempDir.path}/synthetic_vault.kdbx');
      syntheticFile.writeAsBytesSync(base64Decode(_syntheticVaultB64));
    }

    await t.pumpWidget(shots.wrap(KeevaApp(host: host, platform: platform)));
    await _pumpFrames(t, 12);

    final compact =
        MediaQuery.sizeOf(t.element(find.byType(MaterialApp).first)).width <
        KBreakpoint.medium;

    // 1. Initial unlock / welcome screen.
    await shot(t, '01_initial_entry');

    // 2. If on welcome screen, capture create-vault screen.
    final createBtn = find.byKey(const Key('create'));
    if (createBtn.evaluate().isNotEmpty) {
      await tapKey(t, 'create');
      await shot(t, '02_create_vault');

      final cancelBtn = find.byKey(const Key('create-cancel'));
      if (cancelBtn.evaluate().isNotEmpty) {
        await tapKey(t, 'create-cancel');
      } else {
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await _pumpFrames(t, 4);
      }
    }

    // 3. Unlock screen vault picker (if recent vaults exist).
    if (find.byKey(const Key('vault-trigger')).evaluate().isNotEmpty) {
      await tapKey(t, 'vault-trigger');
      await shot(t, '03_unlock_vault_picker');
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await _pumpFrames(t, 4);
    }

    // 4. Open App Settings from real AppShell header.
    final settingsBtn = find.byKey(const Key('app-settings'));
    if (settingsBtn.evaluate().isNotEmpty) {
      await tapKey(t, 'app-settings');
      await shot(t, '04_settings_home');

      final appearanceBtn = find.byKey(
        const Key('settings-category-appearance'),
      );
      if (appearanceBtn.evaluate().isNotEmpty) {
        await tapKey(t, 'settings-category-appearance');
        await shot(t, '05_settings_appearance');

        final unlockLanding = find.byKey(const Key('settings-unlock-landing'));
        if (unlockLanding.evaluate().isNotEmpty) {
          await t.ensureVisible(unlockLanding);
          await _pumpFrames(t, 4);
          await shot(t, '06_settings_appearance_scrolled');
        }
        if (compact) {
          final backBtn = find.byKey(const Key('settings-back'));
          if (backBtn.evaluate().isNotEmpty) await tapKey(t, 'settings-back');
        }
      }

      for (final (cat, shotName) in const [
        ('security', '07_settings_security'),
        ('autofill', '08_settings_autofill'),
        ('remote', '09_settings_remote'),
        ('advanced', '10_settings_diagnostics'),
      ]) {
        final btn = find.byKey(Key('settings-category-$cat'));
        if (btn.evaluate().isNotEmpty) {
          await tapKey(t, 'settings-category-$cat');
          await shot(t, shotName);
          if (compact) {
            final backBtn = find.byKey(const Key('settings-back'));
            if (backBtn.evaluate().isNotEmpty) await tapKey(t, 'settings-back');
          }
        }
      }

      final returnBtn = find.byKey(const Key('settings-return'));
      if (returnBtn.evaluate().isNotEmpty) {
        await tapKey(t, 'settings-return');
      } else {
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await _pumpFrames(t, 6);
      }
    }

    // 5. Open password generator from AppShell header if available.
    final genBtn = find.byKey(const Key('app-generator'));
    if (genBtn.evaluate().isNotEmpty) {
      await tapKey(t, 'app-generator');
      await shot(t, '11_password_generator');
      final closeGen = find.byKey(const Key('generator-close'));
      if (closeGen.evaluate().isNotEmpty) {
        await tapKey(t, 'generator-close');
      } else {
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await _pumpFrames(t, 4);
      }
    }

    // 6. Real OS-rendered showcase of Unlock recovery hero KNotice,
    // Create Vault form, Notice taxonomy, and TOTP preview/cards (both platforms).
    Widget hostTheme(
      Widget child, {
      Brightness brightness = Brightness.light,
    }) => shots.wrap(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: keevaTheme(
          brightness: brightness,
          surfaceMaterial: KSurfaceMaterial.liquid,
        ),
        builder: (context, inner) => KFocusVisibility(child: inner!),
        home: Scaffold(
          resizeToAvoidBottomInset: false,
          body: KAmbientCanvas(child: SafeArea(child: child)),
        ),
      ),
    );

    const sampleRemote = VaultSummary(
      id: 'integ-remote',
      sourceKind: VaultSourceKindView.dropbox,
      sourceLabel: 'Dropbox',
      displayName: '工作密码库',
      fileName: 'work.kdbx',
      directory: '/work',
      readOnly: false,
      unavailableReason: UnavailableReasonView.networkUnavailable,
      canRevealInFileManager: false,
    );

    await t.pumpWidget(
      hostTheme(
        UnlockPage(
          view: const AccessView(
            phase: AccessPhase.locked,
            target: sampleRemote,
            recent: [sampleRemote],
            recovery: AccessRecoveryView(
              reason: UnavailableReasonView.networkUnavailable,
              actions: [
                RecoveryActionView(
                  kind: RecoveryActionKindView.retry(),
                  enabled: true,
                  isPrimary: true,
                ),
                RecoveryActionView(
                  kind: RecoveryActionKindView.openOfflineCache(),
                  enabled: true,
                  isPrimary: false,
                ),
              ],
            ),
            actions: [],
            autoQuickUnlockReady: false,
          ),
          skipSplashHold: true,
          onIntent: (_) {},
          onCreate: () {},
        ),
      ),
    );
    await shot(t, '12_unlock_recovery_clean');

    await t.pumpWidget(hostTheme(CreateVaultForm(onCancel: () {})));
    await shot(t, '13_create_vault_styled');

    await t.pumpWidget(
      hostTheme(
        SingleChildScrollView(
          padding: const EdgeInsets.all(KSpace.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: KSpace.md,
            children: [
              const KNotice(
                tone: KNoticeTone.neutral,
                body: '仅包含二次验证码，可点「编辑」补充密码与网址。',
              ),
              const KNotice(
                tone: KNoticeTone.info,
                body: '取消不会删除此文件，请与密码库分开保管。',
              ),
              KNotice(
                tone: KNoticeTone.warning,
                body: '密码库版本冲突，当前内容未被覆盖。可先复制内容，重新加载将放弃当前草稿。',
                actions: [
                  KButton(
                    '加载最新版',
                    kind: KButtonKind.tonal,
                    layout: KButtonLayout.compact,
                    onPressed: () {},
                  ),
                ],
              ),
              KNotice(
                tone: KNoticeTone.error,
                body: '无法读取二维码图片，请确认文件完整。',
                actions: [
                  KButton(
                    '重试',
                    kind: KButtonKind.tonal,
                    layout: KButtonLayout.compact,
                    onPressed: () {},
                  ),
                ],
              ),
              const TotpPreviewCard(
                keyPrefix: 'integ',
                issuer: 'Beacon',
                account: 'demo@beacon.example',
                digits: 6,
                period: 30,
                code: '482619',
                remainingMs: 22000,
              ),
              const TotpPreviewCard(
                keyPrefix: 'integ-urgent',
                issuer: 'AWS Root',
                account: 'ops@example.invalid',
                digits: 6,
                period: 10,
                code: '205841',
                remainingMs: 3000,
              ),
              const Wrap(
                spacing: KSpace.sm,
                runSpacing: KSpace.sm,
                children: [
                  KStatusChip(
                    label: '离线',
                    tone: KStatusTone.warning,
                    glyph: Glyph.wifiOff,
                    pill: true,
                  ),
                  KStatusChip(
                    label: '只读',
                    tone: KStatusTone.warning,
                    pill: true,
                  ),
                  KStatusChip(
                    label: '回收站',
                    tone: KStatusTone.neutral,
                    pill: true,
                  ),
                  KStatusChip(
                    label: '不可用',
                    tone: KStatusTone.error,
                    pill: true,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    await shot(t, '14_feedback_and_totp_light');

    await t.pumpWidget(
      hostTheme(
        SingleChildScrollView(
          padding: const EdgeInsets.all(KSpace.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: KSpace.md,
            children: [
              const KNotice(
                tone: KNoticeTone.warning,
                body: '二维码来自跨站嵌入页面\nhttps://frame.other.example\n请确认来源可信后再绑定。',
              ),
              const KNotice(tone: KNoticeTone.error, body: '无法读取验证码，请重试。'),
              const TotpPreviewCard(
                keyPrefix: 'integ-dark',
                issuer: 'GitHub',
                account: 'dev@example.invalid',
                digits: 6,
                period: 30,
                code: '917304',
                remainingMs: 18000,
              ),
              const TotpPreviewCard(
                keyPrefix: 'integ-dark-urgent',
                issuer: 'Cloudflare',
                account: 'ops@example.invalid',
                digits: 6,
                period: 15,
                code: '205841',
                remainingMs: 2400,
              ),
            ],
          ),
        ),
        brightness: Brightness.dark,
      ),
    );
    await shot(t, '15_feedback_and_totp_dark');

    expect(syntheticFile == null || syntheticFile.existsSync(), isTrue);
  });
}
