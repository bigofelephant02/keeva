import 'dart:async';
import 'dart:ui' show CheckedState;
// 应用设置页交互测试（product.md §11、§2.5）。
// 验证布局变化与焦点，以及 Rust 设置状态在界面中的呈现。

import 'package:flutter/services.dart' show EventChannel, LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/host/effect_host.dart';
import 'package:keelune/pages/app_settings.dart';
import 'package:keelune/platform/platform_channel.dart';
import 'package:keelune/src/rust/api/access.dart';
import 'package:keelune/src/rust/api/session.dart';
import 'package:keelune/src/rust/api/vault.dart';
import 'package:keelune/src/rust/frb_generated.dart';
import 'package:keelune/theme/theme.dart';
import 'package:keelune/ui/glyphs.dart';
import 'package:keelune/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

class _FakeApi implements RustLibApi {
  ColorStyleView style = ColorStyleView.ocean;
  AppearanceModeView mode = AppearanceModeView.system;
  SurfaceMaterialView material = SurfaceMaterialView.liquid;
  IconPackView pack = IconPackView.mingcute;
  bool screenLock = true, writeSucceeds = true;
  IdleTimeoutView idle = IdleTimeoutView.fiveMinutes;
  ClipboardTimeoutView clipboard = ClipboardTimeoutView.thirtySeconds;

  final saved = <ColorStyleView>[];

  @override
  AppSettingsView crateApiVaultAppSettings() => AppSettingsView(
    colorStyle: style,
    appearanceMode: mode,
    surfaceMaterial: material,
    iconPack: pack,
    idleTimeout: idle,
    lockOnScreenSleep: screenLock,
    clipboardTimeout: clipboard,
  );

  @override
  bool crateApiVaultSetColorStyle({required ColorStyleView style}) {
    saved.add(style);
    this.style = style;
    return writeSucceeds;
  }

  @override
  bool crateApiVaultSetAppearanceMode({required AppearanceModeView mode}) {
    this.mode = mode;
    return writeSucceeds;
  }

  @override
  bool crateApiVaultSetSurfaceMaterial({
    required SurfaceMaterialView material,
  }) {
    if (writeSucceeds) this.material = material;
    return writeSucceeds;
  }

  @override
  bool crateApiVaultSetIconPack({required IconPackView pack}) {
    if (writeSucceeds) this.pack = pack;
    return writeSucceeds;
  }

  @override
  bool crateApiVaultSetIdleTimeout({required IdleTimeoutView timeout}) {
    idle = timeout;
    return writeSucceeds;
  }

  @override
  bool crateApiVaultSetLockOnScreenSleep({required bool enabled}) {
    screenLock = enabled;
    return writeSucceeds;
  }

  @override
  bool crateApiVaultSetClipboardTimeout({
    required ClipboardTimeoutView timeout,
  }) {
    clipboard = timeout;
    return writeSucceeds;
  }

  bool? unlocked;
  BiometricMethod? biometric;
  bool configured = false;
  final enabled = <BigInt>[];
  final disabled = <String>[];
  EventView? enableEvent;

  @override
  AccessView crateApiAccessAccessView() {
    const vault = VaultSummary(
      id: 'a',
      displayName: 'Keelune-acceptance',
      fileName: 'synthetic.kdbx',
      directory: '',
      readOnly: false,
    );
    return AccessView(
      phase: switch (unlocked) {
        true => AccessPhase.unlocked,
        false => AccessPhase.locked,
        null => AccessPhase.welcome,
      },
      target: unlocked == null ? null : vault,
      recent: const [],
      biometric: biometric,
      actions: [
        if (configured)
          const AccessAction(
            kind: AccessIntentKind.quickUnlock,
            id: 'a',
            enabled: false,
          ),
      ],
    );
  }

  @override
  Future<ReplyView> crateApiAccessSetQuickUnlock({
    required String id,
    required bool enabled,
    required BigInt nowMs,
  }) async {
    if (enabled) {
      this.enabled.add(nowMs);
      final event = enableEvent;
      if (event == null) return Completer<ReplyView>().future;
      return ReplyView(changed: true, effects: const [], events: [event]);
    }
    disabled.add(id);
    configured = false;
    return const ReplyView(
      changed: true,
      effects: [],
      events: [EventView.quickUnlockDisabled()],
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('fake api: ${invocation.memberName}');
}

void main() {
  final api = _FakeApi();
  RustLib.initMock(api: api);

  Finder keyed(String key) => find.byKey(Key(key));

  void expectHorizontalCategory(
    WidgetTester tester,
    String category,
    String label,
    IdentityGlyph glyph,
  ) {
    final item = keyed('settings-category-$category');
    final mark = find.descendant(
      of: item,
      matching: find.byWidgetPredicate(
        (w) => w is IdentityGlyphIcon && w.glyph == glyph,
      ),
    );
    final name = find.descendant(of: item, matching: find.text(label));
    expect(tester.getTopRight(mark).dx, lessThan(tester.getTopLeft(name).dx));
    expect(tester.getCenter(mark).dy, tester.getCenter(name).dy);
  }

  Future<void> resize(WidgetTester tester, double width, double height) async {
    tester.view.physicalSize = Size(width, height);
    await tester.pumpAndSettle();
  }

  Future<void> select(WidgetTester tester, String category) async {
    await tester.tap(keyed('settings-category-$category'));
    await tester.pumpAndSettle();
  }

  Future<void> pump(
    WidgetTester tester, {
    VoidCallback? onSettingsChanged,
    bool openSecurity = false,
    bool pushSettings = false,
    Size size = const Size(900, 600),
    String? quickUnlockMethod = 'Touch ID',
    TargetPlatform platform = TargetPlatform.macOS,
    double textScale = 1,
  }) async {
    api.biometric = switch (quickUnlockMethod) {
      'Touch ID' => BiometricMethod.touchId,
      'Face ID' => BiometricMethod.faceId,
      null => null,
      _ => BiometricMethod.device,
    };
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    tester.binding.defaultBinaryMessenger.setMockStreamHandler(
      const EventChannel('keelune/platform/events'),
      MockStreamHandler.inline(onListen: (_, _) {}),
    );
    final host = EffectHost(const PlatformChannel());
    addTearDown(host.dispose);
    if (onSettingsChanged != null) {
      host.changes.listen((_) => onSettingsChanged());
    }
    final settings = AppSettingsPage(host: host);
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        theme: keeluneTheme(brightness: Brightness.light)
            .copyWith(platform: platform),
        builder: (context, child) => KFocusVisibility(
          child: MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
        ),
        home: pushSettings ? const SizedBox.shrink() : settings,
      ),
    );
    if (pushSettings) {
      unawaited(
        navigator.currentState!.push<void>(
          MaterialPageRoute<void>(builder: (_) => settings),
        ),
      );
    }
    await tester.pumpAndSettle();
    if (openSecurity) await select(tester, 'security');
  }

  setUp(() {
    api
      ..unlocked = null
      ..configured = false
      ..enableEvent = null
      ..enabled.clear()
      ..disabled.clear();
  });

  KSwitchRow row(WidgetTester t) =>
      t.widget<KSwitchRow>(find.byKey(const Key('quick-unlock-switch')));

  setUp(
    () => api
      ..style = ColorStyleView.ocean
      ..mode = AppearanceModeView.system
      ..material = SurfaceMaterialView.liquid
      ..pack = IconPackView.mingcute
      ..screenLock = true
      ..writeSucceeds = true
      ..idle = IdleTimeoutView.fiveMinutes
      ..clipboard = ClipboardTimeoutView.thirtySeconds
      ..saved.clear(),
  );

  for (final compact in [false, true]) {
    testWidgets('六套主题卡片对齐且深浅色保持同一行（窄屏 $compact）', (tester) async {
      await pump(
        tester,
        size: compact ? const Size(390, 650) : const Size(640, 480),
        platform: compact ? TargetPlatform.android : TargetPlatform.macOS,
        textScale: 1.3,
      );
      if (compact) await select(tester, 'appearance');

      final cards = [
        for (final style in ColorStyleView.values)
          tester.getRect(keyed('settings-palette-${style.name}')),
      ];
      final columns = compact ? 2 : 3;
      for (final (index, card) in cards.indexed) {
        final firstInRow = cards[index - index % columns];
        expect(card.top, firstInRow.top);
        expect(card.left, closeTo(cards[index % columns].left, 0.01));
        expect(card.size.width, closeTo(cards.first.width, 0.01));
        expect(card.size.height, closeTo(cards.first.height, 0.01));
        if (index >= columns) {
          expect(card.top, greaterThan(cards[index - columns].bottom));
        }
      }
      expect(find.text('配色主题'), findsOneWidget);
      final modeRow = [
        for (final mode in AppearanceModeView.values)
          tester.getRect(keyed('settings-mode-${mode.name}')),
      ];
      for (final segment in modeRow) {
        expect(segment.top, closeTo(modeRow.first.top, 0.01));
      }
      expect(modeRow.first.top, greaterThan(cards.last.bottom));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('桌面返回与详情和分类共用标题带', (tester) async {
    await pump(tester, pushSettings: true);
    final back = keyed('settings-return');
    final heading = keyed('settings-detail-appearance');
    final category = keyed('settings-category-appearance');
    expect(tester.getCenter(back).dy, tester.getCenter(heading).dy);
    expect(tester.getCenter(back).dy, tester.getCenter(category).dy);
    await tester.tap(back);
    await tester.pumpAndSettle();
    expect(find.byType(AppSettingsPage), findsNothing);
  });

  testWidgets('配色与深浅色各自保存并通知窗口', (tester) async {
    api.style = ColorStyleView.violet;
    var notified = 0;
    await pump(tester, onSettingsChanged: () => notified++);
    final violet = keyed('settings-palette-violet');
    final ocean = keyed('settings-palette-ocean');
    expect(tester.widget<KChoice>(violet).selected, isTrue);
    await tester.tap(ocean);
    await tester.pumpAndSettle();
    expect(api.saved, [ColorStyleView.ocean]);
    expect(tester.widget<KChoice>(ocean).selected, isTrue);
    await tester.tap(keyed('settings-mode-dark'));
    await tester.pumpAndSettle();
    expect(api.mode, AppearanceModeView.dark);
    expect(tester.widget<KChoice>(ocean).selected, isTrue);
    expect(notified, 2);
  });

  testWidgets('保存失败后呈现已生效的值并通知窗口', (tester) async {
    api.writeSucceeds = false;
    var notified = 0;
    await pump(tester, onSettingsChanged: () => notified++);
    final dark = keyed('settings-mode-dark');
    await tester.tap(dark);
    await tester.pump();
    expect(
      tester.getSemantics(dark).flagsCollection.isChecked,
      CheckedState.isTrue,
    );
    expect(find.text('未能保存设置，本次运行仍然生效。'), findsOneWidget);
    expect(notified, 1);
  });

  testWidgets('分类随宽度重排，保留详情、选择和焦点', (tester) async {
    await pump(tester, size: const Size(599, 600));
    expect(keyed('settings-category-list'), findsOneWidget);
    expect(keyed('settings-detail-appearance'), findsNothing);
    await select(tester, 'security');
    expect(keyed('settings-category-list'), findsNothing);
    expect(keyed('settings-detail-security'), findsOneWidget);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'settings-detail-heading',
    );

    await resize(tester, 600, 600);
    expect(keyed('settings-category-sidebar'), findsOneWidget);
    expect(keyed('settings-detail-security'), findsOneWidget);
    final category = keyed('settings-category-security');
    final focus = tester.widget<KNavigationItem>(category).focusNode!;
    focus.requestFocus();
    await tester.pump();

    await resize(tester, 840, 600);
    expect(keyed('settings-category-sidebar'), findsOneWidget);
    expect(tester.widget<KNavigationItem>(category).selected, isTrue);
    expect(focus.hasFocus, isTrue);

    await resize(tester, 560, 400);
    expect(keyed('settings-detail-security'), findsOneWidget);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'settings-detail-heading',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(keyed('settings-category-list'), findsOneWidget);
    expect(focus.hasFocus, isTrue);
  });

  testWidgets('窄屏可通过系统返回回到分类', (tester) async {
    await pump(
      tester,
      size: const Size(390, 650),
      platform: TargetPlatform.android,
    );
    await select(tester, 'clipboard');
    expect(keyed('settings-detail-clipboard'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(keyed('settings-category-list'), findsOneWidget);
    expect(keyed('settings-detail-clipboard'), findsNothing);
  });

  testWidgets('缩小窗口并放大文字后，滚动详情仍可辨认分类并返回', (tester) async {
    api.unlocked = true;
    await pump(tester, size: const Size(560, 400), textScale: 2);
    await select(tester, 'security');
    await resize(tester, 360, 320);
    final heading = keyed('settings-detail-security');
    final back = keyed('settings-back');
    final headingBefore = tester.getRect(heading);
    final lastRow = keyed('settings-lock-on-screen-sleep');
    final rowBefore = tester.getTopLeft(lastRow);
    await tester.ensureVisible(lastRow);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(lastRow).dy, lessThan(rowBefore.dy));
    expect(tester.getRect(heading), headingBefore);
    expect(headingBefore.center.dy, tester.getCenter(back).dy);
    await tester.tap(lastRow);
    await tester.pumpAndSettle();
    expect(api.screenLock, isFalse);
    await tester.tap(back);
    await tester.pumpAndSettle();
    expect(keyed('settings-category-list'), findsOneWidget);
  });

  testWidgets('默认桌面窗口可完整显示分类和已解锁的安全选项', (tester) async {
    api.unlocked = true;
    const size = Size(KWindow.settingsWidth, KWindow.settingsHeight);
    await pump(tester, size: size);
    expect(keyed('settings-detail-appearance'), findsOneWidget);
    expect(keyed('settings-category-sidebar'), findsOneWidget);
    expectHorizontalCategory(tester, 'appearance', '外观', IdentityGlyph.palette);
    expect(
      tester.getBottomRight(keyed('settings-category-clipboard')).dy,
      lessThanOrEqualTo(size.height),
    );
    await select(tester, 'security');
    expect(
      tester.getBottomRight(keyed('settings-lock-on-screen-sleep')).dy,
      lessThanOrEqualTo(size.height),
    );
  });

  testWidgets('切换外观、安全和剪贴板时，首张卡片顶部对齐', (tester) async {
    api.unlocked = true;
    await pump(tester);
    double firstCardTop(String key) => tester.getTopLeft(keyed(key)).dy;

    final appearanceTop = firstCardTop('settings-palette-ocean');
    await select(tester, 'security');
    expect(firstCardTop('quick-unlock-switch'), appearanceTop);

    await select(tester, 'clipboard');
    expect(firstCardTop('settings-clipboard-time'), appearanceTop);
  });

  testWidgets('手机横屏仍逐级返回，旋转保留分类', (tester) async {
    await pump(
      tester,
      size: const Size(768, 390),
      platform: TargetPlatform.android,
      textScale: 2,
    );
    expect(keyed('settings-category-list'), findsOneWidget);
    expect(keyed('settings-detail-appearance'), findsNothing);
    await select(tester, 'security');
    await resize(tester, 390, 768);
    expect(keyed('settings-detail-security'), findsOneWidget);
    expect(keyed('settings-category-security'), findsNothing);
    await resize(tester, 768, 390);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(keyed('settings-category-list'), findsOneWidget);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'settings-category-security',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('平板在 600 宽展开横向分类，放大文字仍可切换', (tester) async {
    await pump(
      tester,
      size: const Size(600, 768),
      platform: TargetPlatform.iOS,
      textScale: 2,
    );
    expect(keyed('settings-category-sidebar'), findsOneWidget);
    expectHorizontalCategory(tester, 'appearance', '外观', IdentityGlyph.palette);
    await select(tester, 'clipboard');
    expect(keyed('settings-detail-clipboard'), findsOneWidget);
    expect(keyed('settings-category-clipboard'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('锁定和剪贴板设置提交实际意图', (tester) async {
    var notified = 0;
    await pump(tester, openSecurity: true, onSettingsChanged: () => notified++);
    await tester.tap(find.text('5 分钟'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('15 分钟'));
    await tester.pumpAndSettle();
    expect(api.idle, IdleTimeoutView.fifteenMinutes);
    await tester.tap(keyed('settings-lock-on-screen-sleep'));
    await tester.pumpAndSettle();
    expect(api.screenLock, isFalse);

    await select(tester, 'clipboard');
    await tester.tap(find.text('30 秒后'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('15 秒后'));
    await tester.pumpAndSettle();
    expect(api.clipboard, ClipboardTimeoutView.fifteenSeconds);

    expect(keyed('settings-category-startup'), findsNothing);
    expect(notified, 3);
  });

  testWidgets('设备不可用时隐藏开关，仍可移除已有登记', (tester) async {
    api.unlocked = true;
    await pump(tester, openSecurity: true, quickUnlockMethod: null);
    expect(keyed('quick-unlock-unavailable'), findsOneWidget);
    expect(keyed('quick-unlock-switch'), findsNothing);
    api.configured = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(row(tester).onChanged, isNotNull);
    await tester.tap(keyed('quick-unlock-switch'));
    await tester.pumpAndSettle();
    expect(api.disabled, ['a']);
    expect(keyed('quick-unlock-unavailable'), findsOneWidget);
  });

  testWidgets('Esc 先关闭菜单，再返回分类', (tester) async {
    await pump(tester, size: const Size(560, 400), openSecurity: true);
    await tester.tap(find.text('5 分钟'));
    await tester.pumpAndSettle();
    expect(find.text('15 分钟'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('15 分钟'), findsNothing);
    expect(keyed('settings-detail-security'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(keyed('settings-category-list'), findsOneWidget);
  });

  testWidgets('桌面设置中的 Esc 先关闭下拉菜单，再关闭设置', (tester) async {
    var notified = 0;
    await pump(tester, pushSettings: true, onSettingsChanged: () => notified++);
    await select(tester, 'clipboard');
    await tester.tap(find.text('30 秒后'));
    await tester.pumpAndSettle();
    final option = find.text('15 秒后');
    expect(option.hitTestable(), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(option, findsNothing);
    expect(keyed('settings-clipboard-time').hitTestable(), findsOneWidget);
    expect(api.clipboard, ClipboardTimeoutView.thirtySeconds);
    expect(notified, 0);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(AppSettingsPage), findsNothing);
  });

  testWidgets('没有会话：不给开关，只给说明', (tester) async {
    await pump(tester, openSecurity: true);
    expect(find.byKey(const Key('quick-unlock-switch')), findsNothing);
    expect(find.byKey(const Key('quick-unlock-none')), findsOneWidget);
  });

  testWidgets('已锁定且未开启：开关关闭且不可用', (tester) async {
    api.unlocked = false;
    await pump(tester, openSecurity: true);
    expect(row(tester).value, isFalse);
    expect(row(tester).onChanged, isNull);
  });

  testWidgets('已锁定且已开启：可以关闭，提交关闭意图', (tester) async {
    api
      ..unlocked = false
      ..configured = true;
    await pump(tester, openSecurity: true);
    expect(row(tester).value, isTrue);
    expect(row(tester).onChanged, isNotNull);
    await tester.tap(find.byKey(const Key('quick-unlock-switch')));
    await tester.pumpAndSettle();
    expect(api.disabled, ['a']);
    expect(row(tester).value, isFalse);
  });

  testWidgets('已解锁：打开开关提交开启意图，进行中不可再点', (tester) async {
    api.unlocked = true;
    await pump(tester, openSecurity: true);
    expect(row(tester).onChanged, isNotNull);
    await tester.tap(find.byKey(const Key('quick-unlock-switch')));
    await tester.pump();
    expect(api.enabled, hasLength(1));
    expect(row(tester).onChanged, isNull);
  });

  testWidgets('开启成功：开关随 Rust 状态变为开', (tester) async {
    api
      ..unlocked = true
      ..enableEvent = const EventView.quickUnlockEnabled();
    var notified = 0;
    await pump(tester, openSecurity: true, onSettingsChanged: () => notified++);
    api.configured = true; // Rust 写入成功后登记。
    await tester.tap(find.byKey(const Key('quick-unlock-switch')));
    await tester.pumpAndSettle();
    expect(row(tester).value, isTrue);
    expect(row(tester).onChanged, isNotNull);
    expect(notified, 1);
  });

  testWidgets('开启失败：开关回到关，可以重试', (tester) async {
    api
      ..unlocked = true
      ..enableEvent = const EventView.quickUnlockEnableFailed(
        error: QuickUnlockErrorView.unavailable,
      );
    await pump(tester, openSecurity: true);
    await tester.tap(find.byKey(const Key('quick-unlock-switch')));
    await tester.pumpAndSettle();
    expect(row(tester).value, isFalse);
    expect(row(tester).onChanged, isNotNull);
  });
}
