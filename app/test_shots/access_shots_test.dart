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
import 'package:keelune/platform/platform_channel.dart';
import 'package:keelune/src/rust/api/session.dart';
import 'package:keelune/src/rust/api/vault.dart';
import 'package:keelune/src/rust/frb_generated.dart';
import 'package:keelune/theme/theme.dart';
import 'package:keelune/ui/ui.dart' show KFocusVisibility, KSelectionTrigger;
import 'package:material_ui/material_ui.dart';

const _shotsDir = String.fromEnvironment('SHOTS_DIR');
const _latin = String.fromEnvironment('FONT_LATIN');
const _han = String.fromEnvironment('FONT_HAN');

/// 只实现欢迎页与解锁页用到的调用；其余调用直接失败，便于发现遗漏。
class _FakeApi implements RustLibApi {
  List<RecentVaultView> recent = const [];
  OpenErrorView? unlockError;
  bool hang = false;
  bool noStartup = false;
  SessionStatusView? settingsStatus;
  ColorStyleView settingsStyle = ColorStyleView.standard;

  @override
  SessionStatusView? crateApiSessionSessionStatus() => settingsStatus;

  @override
  AppSettingsView crateApiVaultAppSettings() => AppSettingsView(
    colorStyle: settingsStyle,
    appearanceMode: AppearanceModeView.system,
    restoreOnStartup: true,
    idleTimeout: IdleTimeoutView.fiveMinutes,
    lockOnScreenSleep: true,
    clipboardTimeout: ClipboardTimeoutView.thirtySeconds,
  );

  @override
  ReplyView crateApiVaultRestoreStartup() =>
      const ReplyView(effects: [], events: []);
  bool quick = false;

  @override
  bool crateApiVaultQuickUnlockConfigured({required String reference}) => quick;

  @override
  ColorStyleView crateApiVaultColorStyle() => ColorStyleView.standard;

  KdfKindView? kdf;

  @override
  KdfKindView? crateApiVaultVaultKdf({required String reference}) => kdf;

  /// 与 Rust 一致的恢复操作顺序；各用例按失效原因设置。
  List<RecoveryActionView> actions = const [
    RecoveryActionView.retry,
    RecoveryActionView.chooseOther,
  ];

  @override
  List<RecoveryActionView> crateApiVaultRecoveryActions({
    required String reference,
  }) => actions;

  @override
  List<RecentVaultView> crateApiVaultRecentVaults() => recent;

  @override
  String? crateApiVaultStartupSelection() =>
      noStartup || recent.isEmpty ? null : recent.first.reference;

  @override
  ReplyView crateApiSessionUnlock({
    required String reference,
    required String secret,
  }) {
    if (hang) return const ReplyView(effects: [], events: []);
    // 与 Rust 一致：文件失效时把该最近项标为不可用。
    if (unlockError == OpenErrorView.notFound ||
        unlockError == OpenErrorView.permissionDenied) {
      recent = [
        for (final r in recent)
          r.reference == reference
              ? RecentVaultView(
                  reference: r.reference,
                  displayName: r.displayName,
                  fileName: r.fileName,
                  directory: r.directory,
                  kdbxMinor: r.kdbxMinor,
                  unavailable: true,
                  readOnly: r.readOnly,
                )
              : r,
      ];
    }
    return ReplyView(
      effects: const [],
      events: [EventView(kind: EventKind.unlockFailed, error: unlockError)],
    );
  }

  OpenErrorView inspectError = OpenErrorView.permissionDenied;

  @override
  ReplyView crateApiVaultInspectFile({
    required String reference,
    required String path,
    required bool writable,
  }) => ReplyView(
    effects: const [],
    events: [EventView(kind: EventKind.inspectFailed, error: inspectError)],
  );

  @override
  @override
  ReplyView crateApiSessionQuickUnlock({required String reference}) =>
      const ReplyView(effects: [], events: []);

  @override
  ReplyView crateApiSessionSweepQuickUnlock() =>
      const ReplyView(effects: [], events: []);

  @override
  ReplyView crateApiSessionEnableQuickUnlock({required BigInt nowMs}) =>
      const ReplyView(effects: [], events: []);

  @override
  ReplyView crateApiSessionDisableQuickUnlock({required String reference}) =>
      const ReplyView(effects: [], events: []);

  @override
  ReplyView crateApiSessionReportActivity({required BigInt nowMs}) =>
      const ReplyView(effects: [], events: []);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('fake api: ${invocation.memberName}');
}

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

const _vault = RecentVaultView(
  reference: 'ref-a',
  displayName: 'Synthetic',
  fileName: 'synthetic.kdbx',
  directory: '~/Documents',
  kdbxMinor: 1,
  unavailable: false,
  readOnly: false,
);

void main() {
  final api = _FakeApi();
  RustLib.initMock(api: api);

  setUpAll(() async {
    if (_shotsDir.isEmpty) throw StateError('SHOTS_DIR 未设置；请用 make shots 运行。');
    Directory(_shotsDir).createSync(recursive: true);
  });

  Future<void> shot(
    WidgetTester tester,
    String name, {
    required List<RecentVaultView> recent,
    Future<void> Function(WidgetTester)? act,
    bool quick = false,
    bool settle = true,
    // 逻辑尺寸 ×2 为物理像素；桌面对齐 H5 .window（约 1036×690），窄屏对照 H5 @media(max-width:560px)。
    Size size = const Size(1036, 690),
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
      final key = GlobalKey();
      const platform = PlatformChannel();
      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: _theme(b, hc, harmony: harmony, style: style),
            builder: (context, child) => KFocusVisibility(child: child!),
            home: AppShell(host: EffectHost(platform), platform: platform),
          ),
        ),
      );
      Future<void> precache() => tester.runAsync(() async {
        for (final el in find.byType(Image).evaluate()) {
          await precacheImage((el.widget as Image).image, el);
        }
      });
      if (settle) {
        await tester.pumpAndSettle();
        if (act != null) await act(tester);
        // 先解码标志图再截图，否则首帧图片未就绪（欢迎页曾缺 H5 .logo）。
        await precache();
        await tester.pump();
      } else {
        // 只截首帧（启动恢复期间的加载）：多 pump 一帧会跑完恢复回调，
        // 所以先在首帧缓存图片，再换一棵新树截它的首帧。
        await tester.pump();
        await precache();
        await tester.pumpWidget(const SizedBox());
        await tester.pumpWidget(
          RepaintBoundary(
            key: key,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: _theme(b, hc, harmony: harmony, style: style),
              builder: (context, child) => KFocusVisibility(child: child!),
              home: AppShell(host: EffectHost(platform), platform: platform),
            ),
          ),
        );
      }
      await _capture(tester, key, 'access-$name-$variant');
    }
  }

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
    api.quick = true;
    addTearDown(() => api.quick = false);
    api.recent = [_vault];
    api.settingsStatus = SessionStatusView(
      reference: _vault.reference,
      unlocked: true,
      unlocking: false,
    );

    Future<void> settingsShot(
      String name,
      Size size, {
      String? category,
      Brightness brightness = Brightness.light,
      KColorStyle style = KColorStyle.standard,
      bool highContrast = false,
      double textScale = 1,
      TargetPlatform platform = TargetPlatform.macOS,
    }) async {
      tester.view.physicalSize = size * 2;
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
            home: AppSettingsPage(
              host: host,
              quickUnlockMethod: platform == TargetPlatform.iOS
                  ? 'Face ID'
                  : 'Touch ID',
            ),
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
    const initial = Size(KWindow.settingsWidth, KWindow.settingsHeight);
    const narrow = Size(360, 320);
    await settingsShot('compact', narrow, category: 'appearance');
    await settingsShot('desktop-appearance', initial);
    await settingsShot('desktop-security', initial, category: 'security');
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
    api
      ..hang = true
      ..kdf = KdfKindView.argon2Id;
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
    api
      ..hang = false
      ..kdf = null;
  });

  testWidgets('unlock-unavailable-permission', (t) async {
    api.actions = const [
      RecoveryActionView.reauthorize,
      RecoveryActionView.chooseOther,
    ];
    await shot(
      t,
      'unlock-unavailable-permission',
      recent: const [
        RecentVaultView(
          reference: 'ref-a',
          displayName: 'Synthetic',
          fileName: 'synthetic.kdbx',
          directory: '~/Documents',
          unavailable: true,
          unavailableReason: UnavailableReasonView.permissionDenied,
          readOnly: false,
        ),
      ],
    );
    api.actions = const [
      RecoveryActionView.retry,
      RecoveryActionView.chooseOther,
    ];
  });

  testWidgets('welcome-history-only', (t) async {
    api.noStartup = true;
    await shot(t, 'welcome-history-only', recent: [_vault]);
    api.noStartup = false;
  });

  testWidgets(
    'unlock-menu-long-path',
    (t) => shot(
      t,
      'unlock-menu-long-path',
      recent: [
        _vault,
        const RecentVaultView(
          reference: 'ref-l',
          displayName: '个人密码库',
          fileName: 'Personal.kdbx',
          directory: '外置磁盘 / 跨设备同步资料 / 一个用于检查文件路径截断和完整提示的长目录',
          kdbxMinor: 1,
          unavailable: false,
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
        const RecentVaultView(
          reference: 'ref-r',
          displayName: '个人密码库',
          fileName: 'Personal-Archive.kdbx',
          directory: '/Volumes/Backup',
          kdbxMinor: 0,
          unavailable: false,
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
        RecentVaultView(
          reference: 'personal',
          displayName: '个人密码库',
          fileName: 'Personal.kdbx',
          directory: '文稿 / 密码库',
          kdbxMinor: 1,
          unavailable: false,
          readOnly: false,
        ),
        RecentVaultView(
          reference: 'read',
          displayName: '个人密码库',
          fileName: 'Personal-Archive.kdbx',
          directory: '外置磁盘 / 备份',
          kdbxMinor: 0,
          unavailable: false,
          readOnly: true,
        ),
        RecentVaultView(
          reference: 'team',
          displayName: 'Team',
          fileName: 'Team.kdbx',
          directory: '文稿 / 工作',
          kdbxMinor: 1,
          unavailable: false,
          readOnly: false,
        ),
        RecentVaultView(
          reference: 'missing',
          displayName: '旅行密码库',
          fileName: 'Travel.kdbx',
          directory: '外置磁盘',
          unavailable: true,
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
  const realFile = RecentVaultView(
    reference: 'real',
    displayName: 'keepass',
    fileName: 'keepass.kdbx',
    directory: '文稿',
    kdbxMinor: 1,
    unavailable: false,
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
        const RecentVaultView(
          reference: 'ref-r',
          displayName: '个人密码库',
          fileName: 'Personal-Archive.kdbx',
          directory: '/Volumes/Backup',
          kdbxMinor: 0,
          unavailable: false,
          readOnly: true,
        ),
        const RecentVaultView(
          reference: 'ref-lost',
          displayName: 'Travel',
          fileName: 'travel.kdbx',
          directory: '/Volumes/Backup',
          unavailable: true,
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
        const RecentVaultView(
          reference: 'ref-lost',
          displayName: 'Travel',
          fileName: 'travel.kdbx',
          directory: '/Volumes/Backup',
          unavailable: true,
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
          RecentVaultView(
            reference: 'ref-$i',
            displayName: n,
            fileName: '${n.toLowerCase()}.kdbx',
            directory: '~/Documents',
            unavailable: false,
            readOnly: false,
          ),
        const RecentVaultView(
          reference: 'ref-lost',
          displayName: 'Travel',
          fileName: 'travel.kdbx',
          directory: '/Volumes/Backup',
          unavailable: true,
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
        const RecentVaultView(
          reference: 'ref-r',
          displayName: '个人密码库',
          fileName: 'Personal-Archive.kdbx',
          directory: '/Volumes/Backup',
          kdbxMinor: 0,
          unavailable: false,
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
        const RecentVaultView(
          reference: 'ref-r',
          displayName: '个人密码库',
          fileName: 'Personal-Archive.kdbx',
          directory: '/Volumes/Backup',
          kdbxMinor: 0,
          unavailable: false,
          readOnly: true,
        ),
        _vault,
      ],
    ),
  );

  testWidgets(
    'create',
    (t) => shot(
      t,
      'create',
      recent: [],
      act: (t) async {
        await t.tap(find.byKey(const Key('create')));
        await t.pumpAndSettle();
      },
    ),
  );

  testWidgets(
    'unlock',
    (t) => shot(
      t,
      'unlock',
      recent: const [
        _vault,
        RecentVaultView(
          reference: 'ref-b',
          fileName: 'team.kdbx',
          directory: '~/Shared',
          unavailable: false,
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
        RecentVaultView(
          reference: 'personal',
          displayName: '个人密码库',
          fileName: 'Personal.kdbx',
          directory: '文稿 / 私人',
          kdbxMinor: 1,
          unavailable: false,
          readOnly: false,
        ),
        RecentVaultView(
          reference: 'read',
          displayName: '个人密码库',
          fileName: 'Personal-Archive.kdbx',
          directory: '外置磁盘 / 备份',
          kdbxMinor: 0,
          unavailable: false,
          readOnly: true,
        ),
        RecentVaultView(
          reference: 'recent-0',
          displayName: '日常登录',
          fileName: 'Vault-1.kdbx',
          directory: '/Users/demo/Documents/密码库',
          kdbxMinor: 0,
          unavailable: false,
          readOnly: false,
        ),
        RecentVaultView(
          reference: 'team',
          displayName: 'Team',
          fileName: 'Team.kdbx',
          directory: '文稿 / 工作',
          kdbxMinor: 1,
          unavailable: false,
          readOnly: false,
        ),
        RecentVaultView(
          reference: 'missing',
          displayName: '旅行密码库',
          fileName: 'Travel.kdbx',
          directory: '外置磁盘',
          unavailable: true,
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
        const RecentVaultView(
          reference: 'ref-lost',
          displayName: 'Travel',
          fileName: 'travel.kdbx',
          directory: '/Volumes/Backup',
          unavailable: true,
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
        const RecentVaultView(
          reference: 'ref-lost',
          displayName: 'Travel',
          fileName: 'travel.kdbx',
          directory: '/Volumes/Backup',
          unavailable: true,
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
        const RecentVaultView(
          reference: 'ref-lost',
          displayName: 'Travel',
          fileName: 'travel.kdbx',
          directory: '/Volumes/Backup',
          unavailable: true,
          readOnly: false,
        ),
      ],
      act: (t) async {
        await t.tap(find.byKey(const Key('vault-trigger')));
        await t.pumpAndSettle();
        await t.tap(find.byKey(Key('info-${_vault.reference}')));
        await t.pumpAndSettle();
      },
    ),
  );

  testWidgets(
    'startup-loading',
    (t) => shot(t, 'startup-loading', recent: [_vault], settle: false),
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
        const RecentVaultView(
          reference: 'ref-same',
          displayName: 'Synthetic',
          fileName: 'synthetic-archive.kdbx',
          directory: '/Volumes/Backup',
          kdbxMinor: 0,
          unavailable: false,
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
        RecentVaultView(
          reference: 'ref-a',
          displayName: 'Synthetic',
          fileName: 'synthetic.kdbx',
          directory: '~/Documents',
          unavailable: true,
          readOnly: false,
        ),
      ],
    ),
  );
}
