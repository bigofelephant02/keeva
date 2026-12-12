import 'package:keelune/src/rust/api/remote.dart';

import 'dart:async';

import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/gestures.dart'
    show PointerDeviceKind, PointerScrollEvent, kPrimaryMouseButton;
import 'package:flutter/services.dart'
    show
        EventChannel,
        LogicalKeyboardKey,
        MethodChannel,
        SystemChrome,
        SystemUiOverlayStyle;
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/host/effect_host.dart';
import 'package:keelune/main.dart' show KeeluneApp;
import 'package:keelune/pages/app_settings.dart';
import 'package:keelune/pages/app_shell.dart';
import 'package:keelune/pages/workspace_view.dart';
import 'package:keelune/platform/platform_channel.dart';
import 'package:keelune/src/rust/api/access.dart';
import 'package:keelune/src/rust/api/vault.dart';
import 'package:keelune/src/rust/frb_generated.dart';
import 'package:keelune/theme/theme.dart';
import 'package:keelune/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

import 'support/draft_fixture.dart';
import 'support/workspace_fixture.dart';
import 'support/workspace_harness.dart';

void main() {
  final api = WorkspaceDraftFixture();
  RustLib.initMock(api: api);

  const macTitlebarHeight = 38.0;
  const macInsets = WindowInsets(
    topInset: macTitlebarHeight,
    extendsIntoTitlebar: true,
    controlRects: [
      Rect.fromLTWH(14, 12, 14, 14),
      Rect.fromLTWH(34, 12, 14, 14),
      Rect.fromLTWH(54, 12, 14, 14),
    ],
  );
  const trafficLights = Rect.fromLTWH(0, 0, 78, macTitlebarHeight);

  void expectClearOfTrafficLights(WidgetTester t, Finder finder, String label) {
    final rect = t.getRect(finder);
    expect(
      rect.overlaps(trafficLights),
      isFalse,
      reason: '$label 不应与交通灯区域重叠: $rect',
    );
    expect(
      rect.top,
      greaterThanOrEqualTo(macTitlebarHeight),
      reason: '$label 应位于 macOS 透明标题栏下方: $rect',
    );
  }

  void expectEdgeToEdge(
    WidgetTester t,
    Finder finder,
    Size size,
    String label,
  ) {
    final rect = t.getRect(finder);
    expect(rect.top, 0, reason: '$label 顶部应延伸至边缘');
    expect(rect.bottom, size.height, reason: '$label 底部应延伸至边缘');
    expect(rect.left, 0, reason: '$label 左侧应延伸至边缘');
    expect(rect.right, size.width, reason: '$label 右侧应延伸至边缘');
  }

  Future<void> mountShell(
    WidgetTester t, {
    required Size size,
    required TargetPlatform platform,
    required AccessPhase phase,
    double textScale = 1.0,
    Brightness brightness = Brightness.light,
    TextDirection direction = TextDirection.ltr,
    FakeViewPadding padding = FakeViewPadding.zero,
    FakeViewPadding viewInsets = FakeViewPadding.zero,
  }) async {
    t.view
      ..devicePixelRatio = 1
      ..physicalSize = size
      ..padding = padding
      ..viewInsets = viewInsets;
    addTearDown(t.view.reset);

    const row = VaultSummary(
      sourceKind: VaultSourceKindView.local,
      id: 'vault-1',
      displayName: '个人密码库',
      fileName: 'vault.kdbx',
      directory: '/synthetic',
      kdbxMinor: 1,
      readOnly: false,
      canRevealInFileManager: true,
    );
    api
      ..recent = const [row]
      ..startup = row.id
      ..phase = phase
      ..settingsMode = brightness == Brightness.light
          ? AppearanceModeView.light
          : AppearanceModeView.dark;

    t.binding.defaultBinaryMessenger.setMockStreamHandler(
      const EventChannel('keelune/platform/events'),
      MockStreamHandler.inline(onListen: (_, _) {}),
    );
    const channel = PlatformChannel();
    final host = EffectHost(channel, observeSystemEvents: false);
    addTearDown(host.dispose);

    await t.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: keeluneTheme(brightness: brightness)
            .copyWith(platform: platform),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: KWindowChrome.host(
            insets: platform == TargetPlatform.macOS
                ? macInsets
                : WindowInsets.zero,
            child: KFocusVisibility(child: child!),
          ),
        ),
        home: Directionality(
          textDirection: direction,
          child: AppShell(key: UniqueKey(), host: host, platform: channel),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> mountSettingsWindow(
    WidgetTester t, {
    required Size size,
    double textScale = 1.0,
    Brightness brightness = Brightness.light,
  }) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    t.view
      ..devicePixelRatio = 1
      ..physicalSize = size
      ..padding = FakeViewPadding.zero
      ..viewInsets = FakeViewPadding.zero;
    addTearDown(t.view.reset);

    const row = VaultSummary(
      sourceKind: VaultSourceKindView.local,
      id: 'vault-1',
      displayName: '个人密码库',
      fileName: 'vault.kdbx',
      directory: '/synthetic',
      kdbxMinor: 1,
      readOnly: false,
      canRevealInFileManager: true,
    );
    api
      ..recent = const [row]
      ..startup = row.id
      ..phase = AccessPhase.unlocked
      ..settingsMode = brightness == Brightness.light
          ? AppearanceModeView.light
          : AppearanceModeView.dark;

    const methodChannel = MethodChannel('keelune/platform');
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      methodChannel,
      (call) async => switch (call.method) {
        'windowInsets' => {
          'topInset': macTitlebarHeight,
          'extendsIntoTitlebar': true,
          'controlRects': [
            {'x': 14.0, 'y': 12.0, 'width': 14.0, 'height': 14.0},
            {'x': 34.0, 'y': 12.0, 'width': 14.0, 'height': 14.0},
            {'x': 54.0, 'y': 12.0, 'width': 14.0, 'height': 14.0},
          ],
        },
        _ => null,
      },
    );
    addTearDown(
      () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        methodChannel,
        null,
      ),
    );
    t.binding.defaultBinaryMessenger.setMockStreamHandler(
      const EventChannel('keelune/platform/events'),
      MockStreamHandler.inline(onListen: (_, _) {}),
    );
    const channel = PlatformChannel();
    final host = EffectHost(channel, observeSystemEvents: false);
    addTearDown(host.dispose);

    await t.pumpWidget(
      MediaQuery(
        data: MediaQueryData.fromView(t.view)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: KeeluneApp.settings(host: host, platform: channel),
      ),
    );
    await t.pumpAndSettle();
  }

  setUp(() {
    api.resetDraft();
    api.browseReply = null;
  });

  group('编辑面板安全区', () {
    for (final direction in TextDirection.values) {
      for (final mobile in [false, true]) {
        testWidgets('编辑确认框在面板安全区居中 $direction mobile=$mobile', (t) async {
          final ltr = direction == TextDirection.ltr;
          const start = 48.0;
          final size = mobile ? const Size(390, 844) : const Size(1280, 800);
          final padding = FakeViewPadding(
            left: ltr ? start : 0,
            right: ltr ? 0 : start,
          );
          await mountShell(
            t,
            size: size,
            platform: mobile ? TargetPlatform.iOS : TargetPlatform.macOS,
            phase: AccessPhase.unlocked,
            direction: direction,
            padding: padding,
          );
          await tapWorkspace(t, 'entry-synthetic');
          await tapWorkspace(t, 'workspace-edit-entry');
          final title = find.descendant(
            of: workspaceKey('workspace-draft-title'),
            matching: find.byType(EditableText),
          );
          await t.enterText(title, '合成标题');
          await t.sendKeyEvent(LogicalKeyboardKey.escape);
          await t.pumpAndSettle();
          final pane = t.getRect(find.byType(KModalScrim));
          if (mobile) {
            expect(pane.width, size.width);
          } else {
            expect(
              pane.overlaps(t.getRect(workspaceKey('workspace-search'))),
              isFalse,
            );
          }
          final dialog = find.descendant(
            of: find.byType(KConfirmation),
            matching: find.byType(KGlassSurface),
          );
          final safeCenter =
              pane.center.dx +
              (mobile ? (padding.left - padding.right) / 2 : 0);
          expect(t.getCenter(dialog).dx, closeTo(safeCenter, 0.01));
        });
      }
    }
  });

  group('macOS 桌面透明标题栏与交通灯安全避让', () {
    testWidgets('解锁页与新建库在最小窗口及 1.3 倍字号下背景全铺且不重叠交通灯', (t) async {
      const size = Size(KWindow.minWidth, KWindow.minHeight);
      await mountShell(
        t,
        size: size,
        platform: TargetPlatform.macOS,
        phase: AccessPhase.locked,
        textScale: 1.3,
      );
      expect(t.takeException(), isNull);
      expectEdgeToEdge(t, find.byType(KAmbientCanvas), size, '解锁页背景');
      expectClearOfTrafficLights(
        t,
        find.byKey(const Key('vault-trigger')),
        '库选择器',
      );
      expectClearOfTrafficLights(t, find.byKey(const Key('password')), '主密码框');
      expectClearOfTrafficLights(t, find.byKey(const Key('unlock')), '解锁按钮');

      await t.tap(find.byKey(const Key('vault-trigger')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('create-menu')));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expectEdgeToEdge(t, find.byType(KAmbientCanvas), size, '新建库背景');
      expectClearOfTrafficLights(
        t,
        find.byKey(const Key('create-name')),
        '新建库名称',
      );
      await t.ensureVisible(find.byKey(const Key('create-submit')));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    });

    testWidgets('工作区展开侧栏、收起图标栏、列表、阅读与编辑避开交通灯且无溢出', (t) async {
      const large = Size(1280, 800);
      await mountShell(
        t,
        size: large,
        platform: TargetPlatform.macOS,
        phase: AccessPhase.unlocked,
      );
      expectEdgeToEdge(t, find.byType(KAmbientCanvas), large, '工作区背景');
      expectClearOfTrafficLights(
        t,
        workspaceKey('workspace-vault-heading'),
        '侧栏库身份',
      );
      expectClearOfTrafficLights(
        t,
        workspaceKey('workspace-library-info'),
        '库信息按钮',
      );
      expectClearOfTrafficLights(t, workspaceKey('workspace-drawer'), '侧栏切换按钮');
      expectClearOfTrafficLights(
        t,
        workspaceKey('workspace-new-entry'),
        '新建条目按钮',
      );
      expectClearOfTrafficLights(t, workspaceKey('workspace-search'), '搜索框');

      await tapWorkspace(t, 'entry-synthetic');
      expectClearOfTrafficLights(
        t,
        workspaceKey('workspace-edit-entry'),
        '阅读编辑按钮',
      );
      expectClearOfTrafficLights(
        t,
        workspaceKey('workspace-favorite'),
        '阅读收藏按钮',
      );
      expectClearOfTrafficLights(
        t,
        workspaceKey('workspace-entry-actions'),
        '阅读菜单按钮',
      );

      await tapWorkspace(t, 'workspace-edit-entry');
      expectClearOfTrafficLights(
        t,
        workspaceKey('workspace-draft-title'),
        '编辑标题',
      );
      expectClearOfTrafficLights(
        t,
        workspaceKey('workspace-draft-group'),
        '编辑分组选择',
      );
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();

      api.resetDraft();
      const minimum = Size(KWindow.minWidth, KWindow.minHeight);
      await mountShell(
        t,
        size: minimum,
        platform: TargetPlatform.macOS,
        phase: AccessPhase.unlocked,
        textScale: 1.3,
      );
      expect(t.takeException(), isNull);
      expectEdgeToEdge(t, find.byType(KAmbientCanvas), minimum, '最小窗口背景');
      expectClearOfTrafficLights(
        t,
        workspaceKey('workspace-vault-heading'),
        '最小窗口图标栏库身份',
      );
      expectClearOfTrafficLights(
        t,
        workspaceKey('workspace-library-info'),
        '最小窗口库信息按钮',
      );
      expectClearOfTrafficLights(
        t,
        workspaceKey('workspace-drawer'),
        '最小窗口侧栏切换按钮',
      );
      expectClearOfTrafficLights(
        t,
        workspaceKey('workspace-new-entry'),
        '最小窗口新建条目按钮',
      );

      await tapWorkspace(t, 'entry-synthetic');
      expect(t.takeException(), isNull);
      expectClearOfTrafficLights(
        t,
        workspaceKey('workspace-back'),
        '最小窗口阅读返回按钮',
      );
      expectClearOfTrafficLights(
        t,
        workspaceKey('workspace-edit-entry'),
        '最小窗口阅读编辑按钮',
      );

      await tapWorkspace(t, 'workspace-edit-entry');
      expect(t.takeException(), isNull);
      expectClearOfTrafficLights(
        t,
        workspaceKey('workspace-draft-title'),
        '最小窗口编辑标题',
      );
      expectClearOfTrafficLights(
        t,
        workspaceKey('workspace-draft-cancel'),
        '最小窗口编辑取消按钮',
      );
      expectClearOfTrafficLights(
        t,
        workspaceKey('workspace-draft-save'),
        '最小窗口编辑保存按钮',
      );
    });

    testWidgets('设置窗口在最小尺寸与 1.3 倍字号下背景全铺、避开交通灯且不溢出', (t) async {
      const minSize = Size(KWindow.settingsMinWidth, KWindow.settingsMinHeight);
      await mountSettingsWindow(t, size: minSize, textScale: 1.3);
      expect(t.takeException(), isNull);
      expectEdgeToEdge(t, find.byType(KAmbientCanvas), minSize, '设置窗口背景');
      expectClearOfTrafficLights(
        t,
        workspaceKey('settings-category-appearance'),
        '设置分类首项',
      );
      expectClearOfTrafficLights(
        t,
        workspaceKey('settings-detail-appearance'),
        '设置详情标题',
      );

      final credentials = workspaceKey('settings-category-credentials');
      final firstCategory = workspaceKey('settings-category-appearance');
      await t.sendEventToBinding(
        PointerScrollEvent(
          position: t.getCenter(firstCategory),
          scrollDelta: Offset(0, t.getSize(firstCategory).height * 2),
        ),
      );
      await t.pumpAndSettle();
      expect(credentials.hitTestable(), findsOneWidget);
      await t.tap(credentials);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expectClearOfTrafficLights(
        t,
        workspaceKey('settings-detail-credentials'),
        '库凭据标题',
      );
    });
  });

  group('移动端状态栏与底部手势安全区及状态栏亮度', () {
    const mobileSize = Size(390, 844);
    const mobilePadding = FakeViewPadding(top: 44, bottom: 34);

    testWidgets('解锁页与新建页背景全铺、避让顶部状态栏与底部手势区并同步状态栏图标亮度', (t) async {
      for (final brightness in Brightness.values) {
        await mountShell(
          t,
          size: mobileSize,
          platform: TargetPlatform.iOS,
          phase: AccessPhase.locked,
          textScale: 1.3,
          brightness: brightness,
          padding: mobilePadding,
        );
        expect(t.takeException(), isNull);
        expectEdgeToEdge(t, find.byType(KAmbientCanvas), mobileSize, '手机解锁页背景');
        final settings = t.getRect(workspaceKey('app-settings'));
        final generator = t.getRect(workspaceKey('app-generator'));
        expect(settings.top, greaterThanOrEqualTo(mobilePadding.top));
        expect(generator.top, greaterThanOrEqualTo(mobilePadding.top));
        expect(generator.right, lessThanOrEqualTo(settings.left));
        expect(generator.overlaps(settings), isFalse);
        final region = t.widget<AnnotatedRegion<SystemUiOverlayStyle>>(
          find.byType(AnnotatedRegion<SystemUiOverlayStyle>).last,
        );
        expect(region.value.statusBarBrightness, brightness);
        expect(
          region.value.statusBarIconBrightness,
          brightness == Brightness.dark ? Brightness.light : Brightness.dark,
        );
        expect(SystemChrome.latestStyle?.statusBarBrightness, brightness);
      }

      await t.tap(find.byKey(const Key('vault-trigger')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('create-menu')));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expectEdgeToEdge(t, find.byType(KAmbientCanvas), mobileSize, '手机新建页背景');
      final createName = t.getRect(find.byKey(const Key('create-name')));
      expect(createName.top, greaterThanOrEqualTo(mobilePadding.top));
      await t.ensureVisible(find.byKey(const Key('create-cancel')));
      await t.pumpAndSettle();
      final cancel = t.getRect(find.byKey(const Key('create-cancel')));
      expect(
        cancel.bottom,
        lessThanOrEqualTo(mobileSize.height - mobilePadding.bottom),
      );
    });

    testWidgets('手机工作区列表、抽屉、详情、编辑及设置避让状态栏和手势条且背景全铺', (t) async {
      api.browseReply = (_) => workspacePage(
        entries: [
          workspaceRows.first,
          for (var i = 1; i < 40; i++)
            browseEntry(
              id: 'e-$i',
              groupId: 'root',
              groupName: '个人',
              title: '条目 $i',
              username: 'user$i@example.com',
              titleSection: 'T',
            ),
        ],
        totalEntries: 40,
        favoriteEntries: 0,
      );

      await mountShell(
        t,
        size: mobileSize,
        platform: TargetPlatform.iOS,
        phase: AccessPhase.unlocked,
        textScale: 1.3,
        padding: mobilePadding,
      );
      expect(t.takeException(), isNull);
      expectEdgeToEdge(t, find.byType(KAmbientCanvas), mobileSize, '手机工作区背景');
      expect(
        t.getRect(workspaceKey('workspace-drawer')).top,
        greaterThanOrEqualTo(mobilePadding.top),
      );
      expect(
        t.getRect(workspaceKey('workspace-new-entry')).top,
        greaterThanOrEqualTo(mobilePadding.top),
      );
      final list = find
          .descendant(
            of: find.byType(Workspace),
            matching: find.byType(Scrollable),
          )
          .last;
      await t.scrollUntilVisible(
        workspaceKey('entry-e-39'),
        240,
        scrollable: list,
      );
      await t.pumpAndSettle();
      final lastEntry = t.getRect(workspaceKey('entry-e-39'));
      expect(lastEntry.top, greaterThanOrEqualTo(mobilePadding.top));
      expect(
        lastEntry.bottom,
        lessThanOrEqualTo(mobileSize.height - mobilePadding.bottom),
      );
      await t.scrollUntilVisible(
        workspaceKey('entry-synthetic'),
        -240,
        scrollable: list,
      );
      await t.pumpAndSettle();

      // 打开抽屉：背景铺满 0..844，顶部信息与底部锁定按钮避开安全区。
      await tapWorkspace(t, 'workspace-drawer');
      expect(t.takeException(), isNull);
      final drawer = t.getRect(find.byType(Drawer));
      expect(drawer.top, 0);
      expect(drawer.bottom, mobileSize.height);
      expect(
        t.getRect(workspaceKey('workspace-vault-heading')).top,
        greaterThanOrEqualTo(mobilePadding.top),
      );
      expect(
        t.getRect(workspaceKey('lock')).bottom,
        lessThanOrEqualTo(mobileSize.height - mobilePadding.bottom),
      );

      // 从抽屉进入设置页：状态栏亮度、顶部关闭/返回、底部滚动避让。
      await t.tap(workspaceKey('workspace-settings'));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.byType(AppSettingsPage), findsOneWidget);
      expect(
        t.getRect(workspaceKey('settings-return')).top,
        greaterThanOrEqualTo(mobilePadding.top),
      );
      await t.tap(workspaceKey('settings-category-credentials'));
      await t.pumpAndSettle();
      expect(
        t.getRect(workspaceKey('settings-back')).top,
        greaterThanOrEqualTo(mobilePadding.top),
      );
      await t.ensureVisible(workspaceKey('library-credentials-save'));
      await t.pumpAndSettle();
      expect(
        t.getRect(workspaceKey('library-credentials-save')).bottom,
        lessThanOrEqualTo(mobileSize.height - mobilePadding.bottom),
      );
      await t.tap(workspaceKey('settings-back'));
      await t.pumpAndSettle();
      await t.tap(workspaceKey('settings-return'));
      await t.pumpAndSettle();

      // 进入条目详情和编辑页。
      api.browseReply = null;
      await tapWorkspace(t, 'entry-synthetic');
      expect(t.takeException(), isNull);
      expect(
        t.getRect(workspaceKey('workspace-back')).top,
        greaterThanOrEqualTo(mobilePadding.top),
      );
      expect(
        t.getRect(workspaceKey('workspace-edit-entry')).top,
        greaterThanOrEqualTo(mobilePadding.top),
      );

      await tapWorkspace(t, 'workspace-edit-entry');
      expect(t.takeException(), isNull);
      expect(
        t.getRect(workspaceKey('workspace-draft-cancel')).top,
        greaterThanOrEqualTo(mobilePadding.top),
      );
      expect(
        t.getRect(workspaceKey('workspace-draft-save')).top,
        greaterThanOrEqualTo(mobilePadding.top),
      );
      final attach = workspaceKey('workspace-draft-add-attachment');
      await t.scrollUntilVisible(
        attach,
        240,
        scrollable: find
            .descendant(
              of: workspaceKey('workspace-draft-editor'),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await t.pumpAndSettle();
      expect(
        t.getRect(attach).bottom,
        lessThanOrEqualTo(mobileSize.height - mobilePadding.bottom),
      );
    });

    testWidgets('底部 KStatusToast 在手势条与软键盘场景均保持安全边距', (t) async {
      await mountShell(
        t,
        size: mobileSize,
        platform: TargetPlatform.iOS,
        phase: AccessPhase.locked,
        padding: mobilePadding,
      );
      final context = t.element(find.byKey(const Key('unlock')));
      KStatusToast.show(context, '已保存');
      await t.pump();
      final aboveGestureBar = t.getRect(find.byKey(const Key('k-toast')));
      expect(
        aboveGestureBar.bottom,
        closeTo(mobileSize.height - mobilePadding.bottom - KSpace.lg, 1),
      );

      t.view.viewInsets = const FakeViewPadding(bottom: 300);
      await t.pump();
      final aboveKeyboard = t.getRect(find.byKey(const Key('k-toast')));
      expect(
        aboveKeyboard.bottom,
        closeTo(mobileSize.height - 300 - KSpace.lg, 1),
      );
      KStatusToast.dismiss(context);
      await t.pump();
    });

    testWidgets('软键盘弹起时解锁页与设置页的 KAmbientCanvas 保持全屏且设置图标不遮挡内容', (t) async {
      await mountShell(
        t,
        size: mobileSize,
        platform: TargetPlatform.android,
        phase: AccessPhase.locked,
        padding: mobilePadding,
        viewInsets: const FakeViewPadding(bottom: 300),
      );
      expect(t.takeException(), isNull);
      expectEdgeToEdge(t, find.byType(KAmbientCanvas), mobileSize, '软键盘解锁页背景');
      final settingsRect = t.getRect(workspaceKey('app-settings'));
      final generatorRect = t.getRect(workspaceKey('app-generator'));
      final headingRect = t.getRect(find.text('解锁密码库'));
      final passwordRect = t.getRect(find.byKey(const Key('password')));
      final unlockRect = t.getRect(find.byKey(const Key('unlock')));
      expect(settingsRect.top, greaterThanOrEqualTo(mobilePadding.top));
      expect(generatorRect.top, greaterThanOrEqualTo(mobilePadding.top));
      expect(generatorRect.overlaps(settingsRect), isFalse);
      expect(
        find.byWidgetPredicate(
          (w) => w is KGlassSurface && w.kind == KGlassKind.card,
        ),
        findsNothing,
      );
      expect(
        headingRect.overlaps(settingsRect),
        isFalse,
        reason: '软键盘弹起时标题不应滑到右上设置按钮下方',
      );
      expect(
        headingRect.overlaps(generatorRect),
        isFalse,
        reason: '软键盘弹起时标题不应滑到右上生成密码按钮下方',
      );
      expect(passwordRect.bottom, lessThanOrEqualTo(mobileSize.height - 300));
      expect(unlockRect.bottom, lessThanOrEqualTo(mobileSize.height - 300));

      t.view.resetViewInsets();
      await t.pumpAndSettle();
      await t.tap(workspaceKey('app-settings'));
      await t.pumpAndSettle();
      t.view.viewInsets = const FakeViewPadding(bottom: 300);
      await t.pump();
      expect(t.takeException(), isNull);
      expectEdgeToEdge(t, find.byType(KAmbientCanvas), mobileSize, '软键盘设置页背景');
    });
  });

  group('正式页面空白区拖动、双击与异步推送竞态', () {
    Future<void> mouseDrag(WidgetTester t, Offset from, Offset to) async {
      final g = await t.createGesture(
        kind: PointerDeviceKind.mouse,
        buttons: kPrimaryMouseButton,
      );
      await g.down(from);
      await g.moveTo(to);
      await g.up();
      await t.pump();
    }

    Future<void> mouseDoubleClick(WidgetTester t, Offset at) async {
      final g = await t.createGesture(
        kind: PointerDeviceKind.mouse,
        buttons: kPrimaryMouseButton,
      );
      await g.down(at);
      await g.up();
      await t.pump(const Duration(milliseconds: 40));
      await g.down(at);
      await g.up();
      await t.pump();
    }

    testWidgets('正式设置页两侧面板顶栏空白区（含 ColoredBox 上方）可拖动与双击，推送优先于过期查询', (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      t.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(
          KWindow.settingsWidth,
          KWindow.settingsHeight,
        )
        ..padding = FakeViewPadding.zero
        ..viewInsets = FakeViewPadding.zero;
      addTearDown(t.view.reset);

      const row = VaultSummary(
        sourceKind: VaultSourceKindView.local,
        id: 'vault-1',
        displayName: '个人密码库',
        fileName: 'vault.kdbx',
        directory: '/synthetic',
        kdbxMinor: 1,
        readOnly: false,
        canRevealInFileManager: true,
      );
      api
        ..recent = const [row]
        ..startup = row.id
        ..phase = AccessPhase.unlocked
        ..settingsMode = AppearanceModeView.light;

      final calls = <String>[];
      final staleQuery = Completer<Map<Object?, Object?>>();
      var initialQuery = true;
      const methodChannel = MethodChannel('keelune/platform');
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(methodChannel, (
        call,
      ) async {
        if (call.method == 'startWindowDrag' ||
            call.method == 'performTitlebarDoubleClick') {
          calls.add(call.method);
        }
        if (call.method == 'windowInsets') {
          if (initialQuery) {
            initialQuery = false;
            return {
              'topInset': macTitlebarHeight,
              'extendsIntoTitlebar': true,
              'controlRects': [
                {'x': 14.0, 'y': 12.0, 'width': 14.0, 'height': 14.0},
                {'x': 34.0, 'y': 12.0, 'width': 14.0, 'height': 14.0},
                {'x': 54.0, 'y': 12.0, 'width': 14.0, 'height': 14.0},
              ],
            };
          }
          return staleQuery.future;
        }
        return null;
      });
      addTearDown(
        () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          methodChannel,
          null,
        ),
      );
      MockStreamHandlerEventSink? eventSink;
      t.binding.defaultBinaryMessenger.setMockStreamHandler(
        const EventChannel('keelune/platform/events'),
        MockStreamHandler.inline(
          onListen: (_, sink) {
            eventSink = sink;
          },
          onCancel: (_) {
            eventSink = null;
          },
        ),
      );

      const channel = PlatformChannel();
      final host = EffectHost(channel, observeSystemEvents: false);
      addTearDown(host.dispose);
      await t.pumpWidget(KeeluneApp.settings(host: host, platform: channel));
      await t.pumpAndSettle();

      calls.clear();
      // 1. 左侧边栏顶部空白区（处于 KGlassSurface.sidebar / ColoredBox 上方）
      await mouseDrag(t, const Offset(140, 18), const Offset(165, 20));
      expect(calls, ['startWindowDrag']);

      // 2. 右侧详情顶部空白区（处于 ColoredBox 上方、且覆盖编辑最大宽度之外空白）
      await mouseDrag(t, const Offset(720, 18), const Offset(745, 20));
      await mouseDoubleClick(t, const Offset(720, 18));
      expect(calls, [
        'startWindowDrag',
        'startWindowDrag',
        'performTitlebarDoubleClick',
      ]);

      // 3. 交通灯矩形与标题栏下方不触发
      await mouseDrag(t, const Offset(20, 18), const Offset(40, 20));
      await mouseDrag(t, const Offset(500, 120), const Offset(530, 120));
      expect(calls, [
        'startWindowDrag',
        'startWindowDrag',
        'performTitlebarDoubleClick',
      ]);

      // 4. 恢复窗口触发一次过期查询，在它返回前先收到全屏推送；过期响应不得覆盖最新推送
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pump();
      eventSink?.success({
        'event': 'windowInsetsChanged',
        'insets': {
          'topInset': 0.0,
          'extendsIntoTitlebar': false,
          'controlRects': [],
        },
      });
      await t.pump();
      staleQuery.complete({
        'topInset': macTitlebarHeight,
        'extendsIntoTitlebar': true,
        'controlRects': [
          {'x': 14.0, 'y': 12.0, 'width': 14.0, 'height': 14.0},
        ],
      });
      await t.pumpAndSettle();

      final ctx = t.element(find.byType(AppSettingsPage));
      expect(KWindowChrome.insetsOf(ctx), WindowInsets.zero);
    });

    testWidgets('正式解锁页与工作区各面板顶部空白区（含 ColoredBox 上方）可拖动', (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      t.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(KWindow.width, KWindow.height)
        ..padding = FakeViewPadding.zero
        ..viewInsets = FakeViewPadding.zero;
      addTearDown(t.view.reset);

      const row = VaultSummary(
        sourceKind: VaultSourceKindView.local,
        id: 'vault-1',
        displayName: '个人密码库',
        fileName: 'vault.kdbx',
        directory: '/synthetic',
        kdbxMinor: 1,
        readOnly: false,
        canRevealInFileManager: true,
      );
      api
        ..recent = const [row]
        ..startup = row.id
        ..phase = AccessPhase.locked
        ..settingsMode = AppearanceModeView.light;

      final calls = <String>[];
      const methodChannel = MethodChannel('keelune/platform');
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(methodChannel, (
        call,
      ) async {
        if (call.method == 'startWindowDrag' ||
            call.method == 'performTitlebarDoubleClick') {
          calls.add(call.method);
        }
        if (call.method == 'windowInsets') {
          return {
            'topInset': macTitlebarHeight,
            'extendsIntoTitlebar': true,
            'controlRects': [
              {'x': 14.0, 'y': 12.0, 'width': 14.0, 'height': 14.0},
              {'x': 34.0, 'y': 12.0, 'width': 14.0, 'height': 14.0},
              {'x': 54.0, 'y': 12.0, 'width': 14.0, 'height': 14.0},
            ],
          };
        }
        return null;
      });
      addTearDown(
        () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          methodChannel,
          null,
        ),
      );
      t.binding.defaultBinaryMessenger.setMockStreamHandler(
        const EventChannel('keelune/platform/events'),
        MockStreamHandler.inline(onListen: (_, _) {}),
      );

      const channel = PlatformChannel();
      final host = EffectHost(channel, observeSystemEvents: false);
      addTearDown(host.dispose);
      await t.pumpWidget(KeeluneApp(host: host, platform: channel));
      await t.pumpAndSettle();

      calls.clear();
      await mouseDrag(t, const Offset(500, 18), const Offset(525, 20));
      expect(calls, ['startWindowDrag']);

      // 切换到工作区并验证侧栏、条目列表、空白详情三个面板的顶部空白区。
      api.phase = AccessPhase.unlocked;
      await t.enterText(find.byKey(const Key('password')), 'synthetic');
      await t.tap(find.byKey(const Key('unlock')));
      await t.pumpAndSettle();

      calls.clear();
      await mouseDrag(t, const Offset(130, 18), const Offset(155, 20));
      await mouseDrag(t, const Offset(360, 18), const Offset(385, 20));
      await mouseDrag(t, const Offset(820, 18), const Offset(845, 20));
      expect(calls, ['startWindowDrag', 'startWindowDrag', 'startWindowDrag']);
    });

    testWidgets('Windows 沉浸式标题栏渲染最小化最大化关闭按钮并分发控制动作', (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      t.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(1120, 760)
        ..padding = FakeViewPadding.zero
        ..viewInsets = FakeViewPadding.zero;
      addTearDown(t.view.reset);

      var isMaximized = false;
      final actions = <String>[];
      final drags = <String>[];
      const methodChannel = MethodChannel('keelune/platform');
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(methodChannel, (
        call,
      ) async {
        if (call.method == 'windowInsets') {
          return {
            'topInset': 32.0,
            'extendsIntoTitlebar': true,
            'isMaximized': isMaximized,
            'controlRects': [
              {'x': 982.0, 'y': 0.0, 'width': 138.0, 'height': 32.0},
            ],
          };
        }
        if (call.method == 'performWindowControl') {
          final args = call.arguments as Map<Object?, Object?>;
          actions.add(args['action']! as String);
        }
        if (call.method == 'startWindowDrag') {
          drags.add(call.method);
        }
        return null;
      });
      addTearDown(
        () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          methodChannel,
          null,
        ),
      );
      t.binding.defaultBinaryMessenger.setMockStreamHandler(
        const EventChannel('keelune/platform/events'),
        MockStreamHandler.inline(onListen: (_, _) {}),
      );

      api
        ..recent = const []
        ..startup = null
        ..phase = AccessPhase.welcome
        ..settingsMode = AppearanceModeView.light;

      const channel = PlatformChannel();
      final host = EffectHost(channel, observeSystemEvents: false);
      addTearDown(host.dispose);
      await t.pumpWidget(KeeluneApp(host: host, platform: channel));
      await t.pumpAndSettle();

      expect(find.byKey(const Key('window-control-minimize')), findsOneWidget);
      expect(find.byKey(const Key('window-control-maximize')), findsOneWidget);
      expect(find.byKey(const Key('window-control-close')), findsOneWidget);
      expect(find.bySemanticsLabel('最大化'), findsOneWidget);

      await t.tap(find.byKey(const Key('window-control-minimize')));
      await t.tap(find.byKey(const Key('window-control-maximize')));
      await t.tap(find.byKey(const Key('window-control-close')));
      await t.pumpAndSettle();
      expect(actions, ['minimize', 'maximize', 'close']);
      expect(drags, isEmpty);

      isMaximized = true;
      await t.pumpWidget(
        MaterialApp(
          theme: keeluneTheme(
            brightness: Brightness.light,
            platform: TargetPlatform.windows,
          ),
          home: KWindowChrome.host(
            insets: const WindowInsets(
              topInset: 32,
              extendsIntoTitlebar: true,
              isMaximized: true,
              controlRects: [Rect.fromLTWH(982, 0, 138, 32)],
            ),
            onWindowControl: actions.add,
            child: const SizedBox.expand(),
          ),
        ),
      );
      expect(find.bySemanticsLabel('还原'), findsOneWidget);
    });
  });
}
