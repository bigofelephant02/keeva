// 评审截图（docs/dev/testing.md §2「评审截图」）。
// 无窗口渲染欢迎页与解锁页各状态，PNG 写入 SHOTS_DIR，供对照 H5 人工评审。
// 不做像素断言，不进 make test。只用合成数据。

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart'
    show
        EventChannel,
        FontLoader,
        LogicalKeyboardKey,
        MethodChannel,
        rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/host/effect_host.dart';
import 'package:keelune/pages/app_settings.dart';
import 'package:keelune/pages/app_shell.dart';
import 'package:keelune/pages/unlock_page.dart';
import 'package:keelune/platform/platform_channel.dart';
import 'package:keelune/src/rust/api/session.dart';
import 'package:keelune/src/rust/api/access.dart';

import '../test/support/access_fixture.dart';
import '../test/support/mobile_settings_flow.dart';

import 'package:keelune/src/rust/api/vault.dart';
import 'package:keelune/src/rust/frb_generated.dart';
import 'package:keelune/theme/theme.dart';
import 'package:keelune/ui/ui.dart'
    show KFocusVisibility, KSelectionTrigger, KStatusToast;
import 'package:material_ui/material_ui.dart';

const _shotsDir = String.fromEnvironment('SHOTS_DIR');
const _latin = String.fromEnvironment('FONT_LATIN');
const _han = String.fromEnvironment('FONT_HAN');

Future<void> _loadFile(String family, String path) async {
  final bytes = Uint8List.fromList(File(path).readAsBytesSync());
  await (FontLoader(
    family,
  )..addFont(Future.value(ByteData.view(bytes.buffer)))).load();
}

Future<void> _loadFonts() async {
  if (_latin.isEmpty || _han.isEmpty) {
    throw StateError('FONT_LATIN / FONT_HAN 未设置；请用 make shots 运行。');
  }
  await _loadFile('ShotLatin', _latin);
  await _loadFile('ShotHan', _han);
  await (FontLoader(
    'MaterialIcons',
  )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  const dir = 'assets/fonts/harmonyos_sans_sc_3500';
  await (FontLoader(kHarmonyFontFamily)
        ..addFont(rootBundle.load('$dir/HarmonyOS_SansSC_Regular.ttf'))
        ..addFont(rootBundle.load('$dir/HarmonyOS_SansSC_Medium.ttf'))
        ..addFont(rootBundle.load('$dir/HarmonyOS_SansSC_Bold.ttf')))
      .load();
}

Future<void> _cacheVisibleImages(WidgetTester tester) async {
  await tester.runAsync(() async {
    for (final element in find.byType(Image).evaluate()) {
      await precacheImage((element.widget as Image).image, element);
    }
  });
  await tester.pump();
}

Future<void> _capture(WidgetTester tester, GlobalKey key, String name) =>
    tester.runAsync(() async {
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 2);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$_shotsDir/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
    });

/// apple：系统字体（SF + PingFang）；harmony：非 Apple 平台的鸿蒙字体。
ThemeData _theme(
  Brightness b,
  bool hc, {
  bool harmony = false,
  KColorStyle style = KColorStyle.standard,
}) => keeluneTheme(
  brightness: b,
  highContrast: hc,
  style: style,
  fontFamily: harmony ? kHarmonyFontFamily : 'ShotLatin',
  fontFamilyFallback: harmony ? null : const ['ShotHan'],
);

const _vault = VaultSummary(
  id: 'ref-a',
  displayName: 'Synthetic',
  fileName: 'synthetic.kdbx',
  directory: '~/Documents',
  kdbxMinor: 1,

  readOnly: false,
);

void main() {
  final api = AccessFixture();
  RustLib.initMock(api: api);

  testWidgets('10 手机从设置返回有效任务及锁定的原库', (t) async {
    await t.runAsync(_loadFonts);
    await checkMobileSettingsReturn(
      t,
      api,
      _theme(Brightness.light, false),
      capture: (boundary, name) async {
        await _cacheVisibleImages(t);
        await _capture(t, boundary, name);
      },
    );
  });

  setUpAll(() async {
    if (_shotsDir.isEmpty) throw StateError('SHOTS_DIR 未设置；请用 make shots 运行。');
    Directory(_shotsDir).createSync(recursive: true);
  });

  Future<void> shot(
    WidgetTester tester,
    String name, {
    required List<VaultSummary> recent,
    Future<void> Function(WidgetTester)? act,
    bool quick = false,
    bool restoring = false,
    // 逻辑尺寸 ×2 为物理像素；桌面对齐 H5 .window（约 1036×690），窄屏对照 H5 @media(max-width:560px)。
    Size size = const Size(1036, 690),
    double textScale = 1,
  }) async {
    api.quick = quick;
    // 模拟系统打开面板：返回一个合成文件。
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('keelune/platform'),
      (call) async => call.method == 'pickOpenFile'
          ? {
              'reference': 'ref-picked',
              'path': '/s/Private.kdbx',
              'writable': true,
            }
          : null,
    );
    await tester.runAsync(_loadFonts);
    // 无原生端：系统事件通道给一个不发事件的流。
    tester.binding.defaultBinaryMessenger.setMockStreamHandler(
      const EventChannel('keelune/platform/events'),
      MockStreamHandler.inline(onListen: (_, _) {}),
    );
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    for (final (variant, b, hc, harmony, style) in const [
      ('light', Brightness.light, false, false, KColorStyle.standard),
      ('dark', Brightness.dark, false, false, KColorStyle.standard),
      ('hc-light', Brightness.light, true, false, KColorStyle.standard),
      ('harmony-light', Brightness.light, false, true, KColorStyle.standard),
      ('vibrant-light', Brightness.light, false, false, KColorStyle.vibrant),
      ('vibrant-dark', Brightness.dark, false, false, KColorStyle.vibrant),
    ]) {
      api.recent = recent;
      api.startup = recent.isEmpty ? null : recent.first.id;
      if (restoring) api.phase = AccessPhase.restoring;
      final key = GlobalKey();
      const platform = PlatformChannel();
      final host = EffectHost(platform);
      addTearDown(host.dispose);
      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: _theme(b, hc, harmony: harmony, style: style).copyWith(
              platform: size.width < KBreakpoint.medium
                  ? (harmony ? TargetPlatform.android : TargetPlatform.iOS)
                  : (harmony ? TargetPlatform.windows : TargetPlatform.macOS),
            ),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(textScale)),
              child: KFocusVisibility(child: child!),
            ),
            home: AppShell(host: host, platform: platform),
          ),
        ),
      );
      await tester.pumpAndSettle();
      if (act != null) await act(tester);
      await _cacheVisibleImages(tester);
      if (restoring) {
        expect(find.byKey(const Key('splash')), findsOneWidget);
        expect(find.byKey(const Key('password')), findsNothing);
      }
      await _capture(tester, key, 'access-$name-$variant');
    }
  }

  testWidgets('05/07/08/11 重新授权、密钥文件及快速解锁的正式页面', (t) async {
    await t.runAsync(_loadFonts);
    addTearDown(t.view.reset);
    AccessView state({
      String? keyFile = '个人.keyx',
      bool quick = true,
      AccessIssue? issue,
    }) {
      final target = VaultSummary(
        id: 'target',
        fileName: 'Keelune-acceptance.kdbx',
        displayName: '个人密码库',
        keyFileName: keyFile,
        directory: '/synthetic',
        readOnly: false,
      );
      return AccessView(
        phase: AccessPhase.locked,
        biometric: BiometricMethod.touchId,
        target: target,
        recent: [target],
        issue: issue,
        actions: [
          for (final kind in [
            AccessIntentKind.unlockWithPassword,
            AccessIntentKind.chooseKeyFile,
            if (keyFile != null) AccessIntentKind.clearKeyFile,
          ])
            AccessAction(kind: kind, id: target.id, enabled: true),
          AccessAction(
            kind: AccessIntentKind.quickUnlock,
            id: target.id,
            enabled: quick,
          ),
        ],
      );
    }

    AccessView recovery({AccessIssue? issue}) {
      const target = VaultSummary(
        id: 'target',
        displayName: '个人密码库',
        fileName: 'Keelune-acceptance.kdbx',
        directory: '/synthetic',
        readOnly: false,
        unavailableReason: UnavailableReasonView.permissionDenied,
      );
      return AccessView(
        phase: AccessPhase.locked,
        target: target,
        recent: const [target],
        issue: issue,
        actions: const [
          AccessAction(
            kind: AccessIntentKind.reauthorize,
            id: 'target',
            enabled: true,
          ),
          AccessAction(kind: AccessIntentKind.openFile, enabled: true),
        ],
      );
    }

    for (final (name, brightness, style, mobile) in [
      ('standard-light', Brightness.light, KColorStyle.standard, false),
      ('standard-dark', Brightness.dark, KColorStyle.standard, false),
      ('vibrant-light', Brightness.light, KColorStyle.vibrant, false),
      ('vibrant-dark', Brightness.dark, KColorStyle.vibrant, false),
      ('phone-keyboard-130', Brightness.light, KColorStyle.standard, true),
    ]) {
      final size = mobile ? const Size(390, 844) : const Size(700, 600);
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = size;
      t.view.padding = FakeViewPadding(top: mobile ? 44 : 0);
      t.view.viewInsets = FakeViewPadding(bottom: mobile ? 300 : 0);
      final key = GlobalKey();
      final model = ValueNotifier(state(keyFile: null));
      final theme = _theme(
        brightness,
        false,
        style: style,
      ).copyWith(platform: mobile ? TargetPlatform.iOS : TargetPlatform.macOS);
      await t.pumpWidget(
        RepaintBoundary(
          key: key,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: theme,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(mobile ? 1.3 : 1)),
              child: child!,
            ),
            home: Scaffold(
              backgroundColor: theme.colorScheme.surface,
              body: SafeArea(
                child: ValueListenableBuilder(
                  valueListenable: model,
                  builder: (context, view, _) =>
                      UnlockPage(view: view, onIntent: (_) {}, onCreate: () {}),
                ),
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      await _cacheVisibleImages(t);
      final field = find.byKey(const Key('password'));
      final toggle = find.byKey(const Key('quick-unlock'));
      if (mobile) {
        await t.ensureVisible(toggle);
        await t.pumpAndSettle();
        expect(
          t.getBottomLeft(toggle).dy,
          lessThanOrEqualTo(size.height - 300),
        );
      }
      final before = [
        t.getRect(field),
        t.getRect(toggle),
        t.getRect(find.byKey(const Key('unlock'))),
      ];
      final choose = find.byKey(const Key('choose-key-file'));
      final clear = find.byKey(const Key('clear-key-file'));
      expect(choose.hitTestable(), findsOneWidget);
      expect(clear, findsNothing);
      await _capture(t, key, 'unlock-keyfile-empty-$name');
      model.value = state(quick: false);
      await t.pumpAndSettle();
      expect(clear.hitTestable(), findsOneWidget);
      await _capture(t, key, 'unlock-keyfile-selected-$name');
      model.value = state(
        keyFile: '跨平台设计项目组共享密码库年度归档与离线恢复专用密钥文件-内部备份-2026-11.keyx',
        quick: false,
      );
      await t.pumpAndSettle();
      expect(choose.hitTestable(), findsOneWidget);
      expect(clear.hitTestable(), findsOneWidget);
      expect(before, [
        t.getRect(field),
        t.getRect(toggle),
        t.getRect(find.byKey(const Key('unlock'))),
      ]);
      await _capture(t, key, 'unlock-keyfile-long-$name');
      if (name == 'standard-light') {
        model.value = state(
          issue: AccessIssue(
            serial: BigInt.one,
            id: 'target',
            kind: AccessIssueKind.quick,
            quickError: QuickUnlockErrorView.cancelled,
          ),
        );
        await t.pumpAndSettle();
        expect(find.byType(KStatusToast), findsNothing);
        await _capture(t, key, 'contract-08-quick-cancel-$name');
      }
      model.value = state(
        issue: AccessIssue(
          serial: BigInt.two,
          id: 'target',
          kind: AccessIssueKind.requiresPassword,
        ),
        quick: false,
      );
      await t.pumpAndSettle();
      final rect = t.getRect(find.byType(KStatusToast));
      expect(rect.overlaps(t.getRect(field)), isFalse);
      expect(
        rect.overlaps(t.getRect(find.byKey(const Key('unlock')))),
        isFalse,
      );
      expect(before, [
        t.getRect(field),
        t.getRect(toggle),
        t.getRect(find.byKey(const Key('unlock'))),
      ]);
      await _capture(t, key, 'contract-08-quick-failure-$name');
      await t.pump(const Duration(seconds: 5));
      await t.pumpAndSettle();
      expect(before, [
        t.getRect(field),
        t.getRect(toggle),
        t.getRect(find.byKey(const Key('unlock'))),
      ]);
      if (name == 'standard-light') {
        await _capture(t, key, 'contract-08-toast-expired-$name');
      }
      model.value = recovery();
      await t.pumpAndSettle();
      expect(find.text('选择原文件…'), findsOneWidget);
      expect(field, findsNothing);
      await _capture(t, key, 'unlock-permission-denied-$name');
      if (name == 'standard-light') {
        model.value = recovery(
          issue: AccessIssue(
            serial: BigInt.from(3),
            id: 'target',
            kind: AccessIssueKind.differentFile,
          ),
        );
        await t.pumpAndSettle();
        await _capture(t, key, 'contract-05-reauthorize-other-$name');
        await t.pump(const Duration(seconds: 5));
        model.value = state(
          issue: AccessIssue(
            serial: BigInt.from(4),
            id: 'target',
            kind: AccessIssueKind.keyFile,
          ),
        );
        await t.pumpAndSettle();
        await _capture(t, key, 'contract-07-keyfile-error-$name');
      }
      await t.pumpWidget(const SizedBox());
      model.dispose();
    }
  });

  testWidgets('换密验证的桌面、手机及四套配色', (tester) async {
    await tester.runAsync(_loadFonts);
    Directory(_shotsDir).createSync(recursive: true);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    for (final (palette, brightness, style) in const [
      ('light', Brightness.light, KColorStyle.standard),
      ('dark', Brightness.dark, KColorStyle.standard),
      ('vibrant-light', Brightness.light, KColorStyle.vibrant),
      ('vibrant-dark', Brightness.dark, KColorStyle.vibrant),
    ]) {
      for (final (surface, size, platform) in const [
        ('desktop', Size(1280, 800), TargetPlatform.macOS),
        ('phone', Size(390, 844), TargetPlatform.iOS),
      ]) {
        tester.view.physicalSize = size * 2;
        final theme = _theme(
          brightness,
          false,
          style: style,
        ).copyWith(platform: platform);
        for (final (state, name) in const [
          ('empty', null),
          ('selected', '共享密码库离线恢复密钥-2026.keyx'),
        ]) {
          final boundary = GlobalKey();
          await tester.pumpWidget(
            RepaintBoundary(
              key: boundary,
              child: MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: theme,
                builder: (context, child) => KFocusVisibility(child: child!),
                home: Scaffold(
                  backgroundColor: theme.colorScheme.surface,
                  body: SafeArea(
                    child: CandidateAuthentication(
                      vaultName: '个人密码库',
                      keyFile: (
                        name: name,
                        error: null,
                        onChoose: () {},
                        onClear: name == null ? null : () {},
                      ),
                      onSubmit: (_) {},
                      onCancel: () {},
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          await _cacheVisibleImages(tester);
          await _capture(
            tester,
            boundary,
            'candidate-auth-$surface-$palette-$state',
          );
        }
      }
    }
  });

  testWidgets('settings layouts and palettes', (tester) async {
    await tester.runAsync(_loadFonts);
    tester.binding.defaultBinaryMessenger.setMockStreamHandler(
      const EventChannel('keelune/platform/events'),
      MockStreamHandler.inline(onListen: (_, _) {}),
    );
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final host = EffectHost(const PlatformChannel());
    addTearDown(host.dispose);
    addTearDown(() => api.quick = false);
    api.recent = [_vault];
    api.startup = _vault.id;
    api.phase = AccessPhase.unlocked;

    Future<void> settingsShot(
      String name,
      Size size, {
      String? category,
      Brightness brightness = Brightness.light,
      KColorStyle style = KColorStyle.standard,
      bool highContrast = false,
      double textScale = 1,
      TargetPlatform platform = TargetPlatform.macOS,
      bool biometricAvailable = true,
    }) async {
      tester.view.physicalSize = size * 2;
      api.quick = biometricAvailable;
      api.biometric = !biometricAvailable
          ? null
          : platform == TargetPlatform.iOS
          ? BiometricMethod.faceId
          : BiometricMethod.touchId;
      api.settingsStyle = switch (style) {
        KColorStyle.standard => ColorStyleView.standard,
        KColorStyle.vibrant => ColorStyleView.vibrant,
      };
      final key = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: keeluneTheme(
              brightness: brightness,
              highContrast: highContrast,
              style: style,
              fontFamily: 'ShotLatin',
              fontFamilyFallback: const ['ShotHan', kHarmonyFontFamily],
            ).copyWith(platform: platform),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(textScale)),
              child: KFocusVisibility(child: child!),
            ),
            home: AppSettingsPage(host: host),
          ),
        ),
      );
      await tester.pumpAndSettle();
      if (category != null) {
        await tester.tap(find.byKey(Key('settings-category-$category')));
        await tester.pumpAndSettle();
      }
      await _capture(tester, key, 'settings-$name');
    }

    const phone = Size(390, 740);
    await settingsShot('phone', phone, platform: TargetPlatform.iOS);
    await settingsShot(
      'phone-security',
      phone,
      category: 'security',
      platform: TargetPlatform.iOS,
    );
    await settingsShot(
      'phone-clipboard',
      phone,
      category: 'clipboard',
      platform: TargetPlatform.iOS,
      textScale: 1.3,
    );
    const initial = Size(KWindow.settingsWidth, KWindow.settingsHeight);
    const narrow = Size(360, 320);
    await settingsShot('compact', narrow, category: 'appearance');
    await settingsShot('desktop-appearance', initial);
    await settingsShot('desktop-security', initial, category: 'security');
    await settingsShot('desktop-clipboard', initial, category: 'clipboard');
    await settingsShot(
      'desktop-security-no-biometric',
      initial,
      category: 'security',
      biometricAvailable: false,
    );
    await settingsShot(
      'narrow-large-text',
      narrow,
      category: 'security',
      textScale: 2,
    );
    await settingsShot(
      'tablet-sidebar',
      const Size(768, 1024),
      category: 'security',
      brightness: Brightness.dark,
      style: KColorStyle.vibrant,
      platform: TargetPlatform.iOS,
    );
    for (final (name, brightness, style, highContrast) in const [
      ('standard-light', Brightness.light, KColorStyle.standard, false),
      ('standard-dark', Brightness.dark, KColorStyle.standard, false),
      ('vibrant-light', Brightness.light, KColorStyle.vibrant, false),
      ('vibrant-dark', Brightness.dark, KColorStyle.vibrant, false),
      ('hc-light', Brightness.light, KColorStyle.standard, true),
      ('hc-dark', Brightness.dark, KColorStyle.standard, true),
    ]) {
      await settingsShot(
        'wide-$name',
        const Size(1120, 560),
        brightness: brightness,
        style: style,
        highContrast: highContrast,
      );
    }
  });

  testWidgets('welcome-empty', (t) => shot(t, 'welcome-empty', recent: []));

  testWidgets('unlock-busy', (t) async {
    api.hang = true;
    await shot(
      t,
      'unlock-busy',
      recent: [_vault],
      act: (t) async {
        await t.enterText(find.byKey(const Key('password')), 'x');
        await t.tap(find.byKey(const Key('unlock')));
        await t.pump();
        // 输入框边框焦点→禁用有过渡动画；转圈让 pumpAndSettle 不收敛，显式推进到动画结束。
        await t.pump(const Duration(milliseconds: 300));
      },
    );
    api.hang = false;
  });

  testWidgets('unlocking-kdf', (t) async {
    api.hang = true;
    await shot(
      t,
      'unlocking-kdf',
      recent: [_vault],
      act: (t) async {
        await t.enterText(find.byKey(const Key('password')), 'x');
        await t.tap(find.byKey(const Key('unlock')));
        await t.pump();
        await t.pump(const Duration(milliseconds: 300));
      },
    );
    api.hang = false;
  });

  testWidgets('unlock-unavailable-permission', (t) async {
    api.recovery = const [AccessIntentKind.reauthorize];
    await shot(
      t,
      'unlock-unavailable-permission',
      recent: const [
        VaultSummary(
          id: 'ref-a',
          displayName: 'Synthetic',
          fileName: 'synthetic.kdbx',
          directory: '~/Documents',
          unavailableReason: UnavailableReasonView.permissionDenied,
          readOnly: false,
        ),
      ],
    );
    api.recovery = const [AccessIntentKind.retry];
  });

  testWidgets(
    'unlock-menu-long-path',
    (t) => shot(
      t,
      'unlock-menu-long-path',
      recent: [
        _vault,
        const VaultSummary(
          id: 'ref-l',
          displayName: '个人密码库',
          fileName: 'Personal.kdbx',
          directory: '外置磁盘 / 跨设备同步资料 / 一个用于检查文件路径截断和完整提示的长目录',
          kdbxMinor: 1,

          readOnly: false,
        ),
      ],
      act: (t) async {
        await t.tap(find.byKey(const Key('vault-trigger')));
        await t.pumpAndSettle();
      },
    ),
  );

  testWidgets(
    'unlock-quick',
    (t) => shot(t, 'unlock-quick', recent: [_vault], quick: true),
  );

  testWidgets(
    'unlock-menu-read-only',
    (t) => shot(
      t,
      'unlock-menu-read-only',
      recent: [
        _vault,
        const VaultSummary(
          id: 'ref-r',
          displayName: '个人密码库',
          fileName: 'Personal-Archive.kdbx',
          directory: '/Volumes/Backup',
          kdbxMinor: 0,

          readOnly: true,
        ),
      ],
      act: (t) async {
        await t.tap(find.byKey(const Key('vault-trigger')));
        await t.pumpAndSettle();
      },
    ),
  );

  // H5 scenario recent：base 四个库（个人、同名只读、Team、失效旅行），当前为个人。
  testWidgets(
    'unlock-menu-recent',
    (t) => shot(
      t,
      'unlock-menu-recent',
      recent: const [
        VaultSummary(
          id: 'personal',
          displayName: '个人密码库',
          fileName: 'Personal.kdbx',
          directory: '文稿 / 密码库',
          kdbxMinor: 1,

          readOnly: false,
        ),
        VaultSummary(
          id: 'read',
          displayName: '个人密码库',
          fileName: 'Personal-Archive.kdbx',
          directory: '外置磁盘 / 备份',
          kdbxMinor: 0,

          readOnly: true,
        ),
        VaultSummary(
          id: 'team',
          displayName: 'Team',
          fileName: 'Team.kdbx',
          directory: '文稿 / 工作',
          kdbxMinor: 1,

          readOnly: false,
        ),
        VaultSummary(
          id: 'missing',
          displayName: '旅行密码库',
          fileName: 'Travel.kdbx',
          directory: '外置磁盘',
          unavailableReason: UnavailableReasonView.unreadable,
          readOnly: false,
        ),
      ],
      act: (t) async {
        await t.tap(find.byKey(const Key('vault-trigger')));
        await t.pumpAndSettle();
      },
    ),
  );

  // 真实文件、库内无库名：facade 回退为去扩展名的文件名（与实机 keepass.kdbx 一致）。
  const realFile = VaultSummary(
    id: 'real',
    displayName: 'keepass',
    fileName: 'keepass.kdbx',
    directory: '文稿',
    kdbxMinor: 1,

    readOnly: false,
  );
  testWidgets(
    'unlock-real-file-no-name',
    (t) => shot(t, 'unlock-real-file-no-name', recent: const [realFile]),
  );
  testWidgets(
    'unlock-menu-real-file-no-name',
    (t) => shot(
      t,
      'unlock-menu-real-file-no-name',
      recent: const [realFile],
      act: (t) async {
        await t.tap(find.byKey(const Key('vault-trigger')));
        await t.pumpAndSettle();
      },
    ),
  );

  // H5 row-status：只读 apricot、不可用 rose 色块，失效库名 muted，同屏对照。
  testWidgets(
    'unlock-menu-status',
    (t) => shot(
      t,
      'unlock-menu-status',
      recent: [
        _vault,
        const VaultSummary(
          id: 'ref-r',
          displayName: '个人密码库',
          fileName: 'Personal-Archive.kdbx',
          directory: '/Volumes/Backup',
          kdbxMinor: 0,

          readOnly: true,
        ),
        const VaultSummary(
          id: 'ref-lost',
          displayName: 'Travel',
          fileName: 'travel.kdbx',
          directory: '/Volumes/Backup',
          unavailableReason: UnavailableReasonView.unreadable,
          readOnly: false,
        ),
      ],
      act: (t) async {
        await t.tap(find.byKey(const Key('vault-trigger')));
        await t.pumpAndSettle();
      },
    ),
  );

  // H5 @media(max-width:560px)：密码框 44、最近行与 ⓘ/× 触控 44。
  testWidgets(
    'unlock-narrow',
    (t) =>
        shot(t, 'unlock-narrow', recent: [_vault], size: const Size(390, 844)),
  );

  testWidgets(
    'unlock-menu-narrow',
    (t) => shot(
      t,
      'unlock-menu-narrow',
      recent: [
        _vault,
        const VaultSummary(
          id: 'ref-lost',
          displayName: 'Travel',
          fileName: 'travel.kdbx',
          directory: '/Volumes/Backup',
          unavailableReason: UnavailableReasonView.unreadable,
          readOnly: false,
        ),
      ],
      size: const Size(390, 844),
      act: (t) async {
        await t.tap(find.byKey(const Key('vault-trigger')));
        await t.pumpAndSettle();
      },
    ),
  );

  // H5 many 窄屏：5 条最近库，菜单限高后在菜单内滚动。
  testWidgets(
    'unlock-menu-narrow-full',
    (t) => shot(
      t,
      'unlock-menu-narrow-full',
      recent: [
        _vault,
        for (final (i, n) in const ['Team', 'Family', 'Work'].indexed)
          VaultSummary(
            id: 'ref-$i',
            displayName: n,
            fileName: '${n.toLowerCase()}.kdbx',
            directory: '~/Documents',

            readOnly: false,
          ),
        const VaultSummary(
          id: 'ref-lost',
          displayName: 'Travel',
          fileName: 'travel.kdbx',
          directory: '/Volumes/Backup',
          unavailableReason: UnavailableReasonView.unreadable,
          readOnly: false,
        ),
      ],
      size: const Size(390, 844),
      act: (t) async {
        await t.tap(find.byKey(const Key('vault-trigger')));
        await t.pumpAndSettle();
      },
    ),
  );

  // H5 row-status：当前库为只读时，状态与勾选同时显示。
  testWidgets(
    'unlock-menu-current-read-only',
    (t) => shot(
      t,
      'unlock-menu-current-read-only',
      recent: [
        const VaultSummary(
          id: 'ref-r',
          displayName: '个人密码库',
          fileName: 'Personal-Archive.kdbx',
          directory: '/Volumes/Backup',
          kdbxMinor: 0,

          readOnly: true,
        ),
        _vault,
      ],
      act: (t) async {
        await t.tap(find.byKey(const Key('vault-trigger')));
        await t.pumpAndSettle();
      },
    ),
  );

  // H5 scenario readonly：当前库为只读，菜单收起的解锁页。
  testWidgets(
    'unlock-current-read-only',
    (t) => shot(
      t,
      'unlock-current-read-only',
      recent: [
        const VaultSummary(
          id: 'ref-r',
          displayName: '个人密码库',
          fileName: 'Personal-Archive.kdbx',
          directory: '/Volumes/Backup',
          kdbxMinor: 0,

          readOnly: true,
        ),
        _vault,
      ],
    ),
  );

  for (final (name, size, textScale) in const [
    ('create', Size(1036, 690), 1.0),
    ('create-phone-text130', Size(390, 844), 1.3),
  ]) {
    testWidgets(
      name,
      (t) => shot(
        t,
        name,
        recent: [],
        size: size,
        textScale: textScale,
        act: (t) async {
          await t.tap(find.byKey(const Key('create')));
          await t.pumpAndSettle();
        },
      ),
    );
  }

  testWidgets(
    'unlock',
    (t) => shot(
      t,
      'unlock',
      recent: const [
        _vault,
        VaultSummary(
          id: 'ref-b',
          fileName: 'team.kdbx',
          directory: '~/Shared',

          readOnly: false,
        ),
      ],
    ),
  );

  testWidgets(
    'unlock-menu',
    (t) => shot(
      t,
      'unlock-menu',
      // 产品清单 §2.3：最近列表最多 5 条。与 H5 many 场景同 id，散列取色逐行一致。
      recent: const [
        VaultSummary(
          id: 'personal',
          displayName: '个人密码库',
          fileName: 'Personal.kdbx',
          directory: '文稿 / 私人',
          kdbxMinor: 1,

          readOnly: false,
        ),
        VaultSummary(
          id: 'read',
          displayName: '个人密码库',
          fileName: 'Personal-Archive.kdbx',
          directory: '外置磁盘 / 备份',
          kdbxMinor: 0,

          readOnly: true,
        ),
        VaultSummary(
          id: 'recent-0',
          displayName: '日常登录',
          fileName: 'Vault-1.kdbx',
          directory: '/Users/demo/Documents/密码库',
          kdbxMinor: 0,

          readOnly: false,
        ),
        VaultSummary(
          id: 'team',
          displayName: 'Team',
          fileName: 'Team.kdbx',
          directory: '文稿 / 工作',
          kdbxMinor: 1,

          readOnly: false,
        ),
        VaultSummary(
          id: 'missing',
          displayName: '旅行密码库',
          fileName: 'Travel.kdbx',
          directory: '外置磁盘',
          unavailableReason: UnavailableReasonView.unreadable,
          readOnly: false,
        ),
      ],
      act: (t) async {
        await t.tap(find.byKey(const Key('vault-trigger')));
        await t.pumpAndSettle();
      },
    ),
  );

  // 键盘打开菜单：当前行显示 H5 .vault-row:focus-visible 的 2px --focus 内描边。
  testWidgets(
    'unlock-menu-keyboard',
    (t) => shot(
      t,
      'unlock-menu-keyboard',
      recent: [
        _vault,
        const VaultSummary(
          id: 'ref-lost',
          displayName: 'Travel',
          fileName: 'travel.kdbx',
          directory: '/Volumes/Backup',
          unavailableReason: UnavailableReasonView.unreadable,
          readOnly: false,
        ),
      ],
      act: (t) async {
        final trigger = find.byKey(const Key('vault-trigger'));
        // Focus.of 向上查找会越过按钮自身的 FocusNode（落到外层 scope → 密码框），直接取按钮的节点。
        t.widget<KSelectionTrigger>(trigger).focusNode!.requestFocus();
        await t.pump();
        await t.sendKeyEvent(LogicalKeyboardKey.enter);
        await t.pumpAndSettle();
      },
    ),
  );

  // 键盘焦点停在未选中行（Travel）：焦点描边单独可见，不与选中底色重叠。
  testWidgets(
    'unlock-menu-keyboard-unselected',
    (t) => shot(
      t,
      'unlock-menu-keyboard-unselected',
      recent: [
        _vault,
        const VaultSummary(
          id: 'ref-lost',
          displayName: 'Travel',
          fileName: 'travel.kdbx',
          directory: '/Volumes/Backup',
          unavailableReason: UnavailableReasonView.unreadable,
          readOnly: false,
        ),
      ],
      act: (t) async {
        final trigger = find.byKey(const Key('vault-trigger'));
        t.widget<KSelectionTrigger>(trigger).focusNode!.requestFocus();
        await t.pump();
        await t.sendKeyEvent(LogicalKeyboardKey.enter);
        await t.pumpAndSettle();
        await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await t.pumpAndSettle();
      },
    ),
  );

  testWidgets(
    'unlock-info-panel',
    (t) => shot(
      t,
      'unlock-info-panel',
      recent: [
        _vault,
        const VaultSummary(
          id: 'ref-lost',
          displayName: 'Travel',
          fileName: 'travel.kdbx',
          directory: '/Volumes/Backup',
          unavailableReason: UnavailableReasonView.unreadable,
          readOnly: false,
        ),
      ],
      act: (t) async {
        await t.tap(find.byKey(const Key('vault-trigger')));
        await t.pumpAndSettle();
        await t.tap(find.byKey(Key('info-${_vault.id}')));
        await t.pumpAndSettle();
      },
    ),
  );

  testWidgets(
    'startup-loading',
    (t) => shot(t, 'startup-loading', recent: [_vault], restoring: true),
  );

  testWidgets(
    'open-rejected',
    (t) => shot(
      t,
      'open-rejected',
      recent: [_vault],
      act: (t) async {
        await t.tap(find.byKey(const Key('vault-trigger')));
        await t.pumpAndSettle();
        await t.tap(find.byKey(const Key('open')));
        await t.pumpAndSettle();
      },
    ),
  );

  testWidgets('unlock-lost', (t) async {
    api.unlockError = OpenErrorView.notFound;
    await shot(
      t,
      'unlock-lost',
      recent: [_vault],
      act: (t) async {
        await t.enterText(find.byKey(const Key('password')), 'x');
        await t.tap(find.byKey(const Key('unlock')));
        await t.pumpAndSettle();
      },
    );
    api.unlockError = null;
  });

  testWidgets(
    'unlock-menu-same-name',
    (t) => shot(
      t,
      'unlock-menu-same-name',
      recent: [
        _vault,
        const VaultSummary(
          id: 'ref-same',
          displayName: 'Synthetic',
          fileName: 'synthetic-archive.kdbx',
          directory: '/Volumes/Backup',
          kdbxMinor: 0,

          readOnly: true,
        ),
      ],
      act: (t) async {
        await t.tap(find.byKey(const Key('vault-trigger')));
        await t.pumpAndSettle();
      },
    ),
  );

  testWidgets(
    'unlock-empty-password',
    (t) => shot(
      t,
      'unlock-empty-password',
      recent: [_vault],
      act: (t) async {
        await t.tap(find.byKey(const Key('unlock')));
        await t.pumpAndSettle();
      },
    ),
  );

  testWidgets(
    'unlock-wrong-password',
    (t) => shot(
      t,
      'unlock-wrong-password',
      recent: const [_vault],
      act: (t) async {
        api.unlockError = OpenErrorView.wrongPassword;
        await t.enterText(find.byKey(const Key('password')), 'synthetic');
        await t.tap(find.byKey(const Key('unlock')));
        await t.pumpAndSettle();
      },
    ),
  );

  testWidgets(
    'unlock-unavailable',
    (t) => shot(
      t,
      'unlock-unavailable',
      recent: const [
        VaultSummary(
          id: 'ref-a',
          displayName: 'Synthetic',
          fileName: 'synthetic.kdbx',
          directory: '~/Documents',
          unavailableReason: UnavailableReasonView.unreadable,
          readOnly: false,
        ),
      ],
    ),
  );
}
