// Permanent UI, optical alignment, overlay, and state invariant tests.
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show PlatformInt64Util;
import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/pages/access_feedback.dart';
import 'package:keeva/pages/access_recovery_card.dart';
import 'package:keeva/pages/app_shell_feedback.dart';
import 'package:keeva/pages/unlock_page.dart';
import 'package:keeva/pages/workspace_list_header.dart';
import 'package:keeva/pages/workspace_models.dart';
import 'package:keeva/pages/workspace_reader_reveals.dart';
import 'package:keeva/pages/workspace_totp_list.dart';
import 'package:keeva/src/rust/api/access.dart';
import 'package:keeva/src/rust/api/remote.dart';
import 'package:keeva/src/rust/api/session_views.dart';
import 'package:keeva/src/rust/api/totp.dart';
import 'package:keeva/src/rust/api/vault.dart';
import 'package:keeva/src/rust/api/workspace.dart';
import 'package:keeva/src/rust/frb_generated.dart';
import 'package:keeva/theme/theme.dart';
import 'package:keeva/ui/glyphs.dart';
import 'package:keeva/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

import 'support/access_fixture.dart';

Widget _app({
  required Widget home,
  TargetPlatform platform = TargetPlatform.iOS,
  Brightness brightness = Brightness.light,
  KSurfaceMaterial material = KSurfaceMaterial.liquid,
  bool highContrast = false,
  KIconPack iconPack = KIconPack.mingcute,
}) => MaterialApp(
  theme: keevaTheme(
    brightness: brightness,
    surfaceMaterial: material,
    highContrast: highContrast,
    iconPack: iconPack,
  ).copyWith(platform: platform),
  themeAnimationDuration: Duration.zero,
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(highContrast: highContrast),
    child: KFocusVisibility(child: child!),
  ),
  home: home,
);

Future<Uint8List> _renderWidgetPng(WidgetTester tester, GlobalKey key) async {
  await tester.pump();
  final bytes = await tester.runAsync(() async {
    final render =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await render.toImage(pixelRatio: 2);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      return data!.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  });
  return bytes!;
}

void main() {
  testWidgets('1. B1 嵌套叠层（无模糊时）必须实底 alpha == 1.0 防透穿', (t) async {
    await t.pumpWidget(
      _app(
        home: const Scaffold(
          body: KModalBlurScope(
            active: true,
            child: Column(
              children: [
                KGlassSurface(
                  key: Key('nested-menu'),
                  kind: KGlassKind.menu,
                  child: SizedBox(width: 120, height: 60),
                ),
                KGlassSurface(
                  key: Key('nested-dialog'),
                  kind: KGlassKind.dialog,
                  child: SizedBox(width: 120, height: 60),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    final uiCtx = KUi.of(t.element(find.byKey(const Key('nested-menu'))));
    for (final key in [const Key('nested-menu'), const Key('nested-dialog')]) {
      final surface = find.byKey(key);
      final coloredBoxes = t.widgetList<ColoredBox>(
        find.descendant(of: surface, matching: find.byType(ColoredBox)),
      );
      final decoratedBoxes = t.widgetList<DecoratedBox>(
        find.descendant(of: surface, matching: find.byType(DecoratedBox)),
      );
      final opaqueColors = [
        for (final cb in coloredBoxes) cb.color,
        for (final db in decoratedBoxes)
          if (db.decoration is BoxDecoration)
            ?(db.decoration as BoxDecoration).color,
      ];
      expect(
        opaqueColors.any(
          (color) => color.a == 1.0 && color == uiCtx.colors.surface,
        ),
        isTrue,
        reason: '$key inside KModalBlurScope must render opaque surface fill',
      );
    }
  });

  testWidgets('2. B1 底部面板内打开菜单不得推入第二个底部抽屉', (t) async {
    t.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(390, 844);
    addTearDown(t.view.reset);

    final observer = _SheetRouteCounter();
    await t.pumpWidget(
      MaterialApp(
        navigatorObservers: [observer],
        theme: keevaTheme(brightness: Brightness.light)
            .copyWith(platform: TargetPlatform.iOS),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: KButton(
                '打开面板',
                key: const Key('open-sheet'),
                onPressed: () => showKBottomSheet<void>(
                  context,
                  title: '打开密码库',
                  builder: (sheetCtx, _) => KMenuAnchor(
                    adaptiveSheet: true,
                    sheetTitle: '连接操作',
                    menuChildren: [
                      KMenuRow(label: '浏览文件', onPressed: () {}),
                      KMenuRow(
                        label: '删除连接',
                        destructive: true,
                        onPressed: () {},
                      ),
                    ],
                    builder: (_, menu) => KButton(
                      '更多',
                      key: const Key('open-nested-menu'),
                      onPressed: menu.open,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await t.tap(find.byKey(const Key('open-sheet')));
    await t.pumpAndSettle();
    expect(observer.sheetRoutes, 1);

    await t.tap(find.byKey(const Key('open-nested-menu')));
    await t.pumpAndSettle();
    expect(observer.sheetRoutes, 1, reason: '禁止抽屉套抽屉');
    expect(find.text('浏览文件'), findsOneWidget);
  });

  testWidgets('3. A1 顶栏滚动后正文启用顶部柔边羽化且无硬分隔线', (t) async {
    t.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(390, 844);
    addTearDown(t.view.reset);

    final controller = ScrollController();
    addTearDown(controller.dispose);
    await t.pumpWidget(
      _app(
        home: Scaffold(
          body: KScrollUnderBar(
            header: const SizedBox(height: 56, child: Text('全部')),
            body: ListView.builder(
              controller: controller,
              itemCount: 40,
              itemBuilder: (_, i) =>
                  SizedBox(height: 60, child: Text('Item $i')),
            ),
          ),
        ),
      ),
    );

    controller.jumpTo(80);
    await t.pumpAndSettle();

    final masks = t.widgetList<ShaderMask>(find.byType(ShaderMask));
    expect(
      masks.any((m) => m.blendMode == BlendMode.dstIn),
      isTrue,
      reason:
          'A1 scroll-under bar must apply dstIn feather mask on scrolled body',
    );
    final boxes = t.widgetList<AnimatedContainer>(
      find.byType(AnimatedContainer),
    );
    for (final box in boxes) {
      if (box.decoration is BoxDecoration) {
        final border = (box.decoration as BoxDecoration).border;
        if (border is Border) {
          expect(
            border.bottom.color.a,
            0.0,
            reason: 'A1 must have no hard bottom hairline',
          );
        }
      }
    }
  });

  testWidgets('4. C1 光学对齐：二级页裸 < 返回键与底部菜单左缘严格对齐 16dp', (t) async {
    t.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(390, 844);
    addTearDown(t.view.reset);

    await t.pumpWidget(
      _app(
        home: Scaffold(
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: KSpace.lg),
              child: KPageHeader(
                compact: true,
                title: '安全与剪贴板',
                leading: KIconAction(
                  key: const Key('header-back'),
                  glyph: Glyph.back,
                  label: '返回',
                  onPressed: () {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();

    final backButton = t.getRect(find.byKey(const Key('header-back')));
    final backGlyph = t.getRect(find.byType(GlyphIcon));
    final titleRect = t.getRect(find.text('安全与剪贴板'));
    expect(backButton.width, greaterThanOrEqualTo(44));
    expect(backButton.height, greaterThanOrEqualTo(44));
    expect(backGlyph.left, closeTo(KSpace.lg, 1.5), reason: '裸 < 可视边须对齐 16dp');
    expect(titleRect.center.dx, closeTo(195, 1.5), reason: '二级页标题须光学居中');

    // Bottom sheet option text must align strictly with sheet title on 16dp axis.
    await t.pumpWidget(
      _app(
        home: Scaffold(
          body: Builder(
            builder: (context) => KButton(
              'show',
              key: const Key('open'),
              onPressed: () => showKBottomSheet<void>(
                context,
                title: '排序方式',
                builder: (_, _) => Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    KMenuRow(label: '标题', selected: true, onPressed: () {}),
                    KMenuRow(label: '创建时间', onPressed: () {}),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.byKey(const Key('open')));
    await t.pumpAndSettle();
    final sheetTitle = t.getRect(find.text('排序方式'));
    final optionText = t.getRect(find.text('标题'));
    expect(
      (optionText.left - sheetTitle.left).abs(),
      lessThanOrEqualTo(1.0),
      reason: '菜单标题(${sheetTitle.left})与选项文字(${optionText.left})左缘须对齐',
    );
  });

  testWidgets('5. 窄屏长错误 Toast 关闭按钮 X 保持在首行右侧不掉行', (t) async {
    t.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(390, 844);
    addTearDown(t.view.reset);

    await t.pumpWidget(
      _app(
        home: Scaffold(
          body: Builder(
            builder: (context) => KButton(
              'err',
              key: const Key('err'),
              onPressed: () => KStatusToast.show(
                context,
                '无法连接远端同步服务，请检查网络设置或重新授权后重试本次保存操作',
                tone: KToastTone.error,
              ),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.byKey(const Key('err')));
    await t.pumpAndSettle();

    final textRect = t.getRect(find.byKey(const Key('k-toast-text')));
    final closeRect = t.getRect(find.byKey(const Key('k-toast-close')));
    final firstLineCenterY = textRect.top + KTypeScale.touch.control.line / 2;
    expect(closeRect.left, greaterThanOrEqualTo(textRect.right - 0.5));
    expect(
      (closeRect.center.dy - firstLineCenterY).abs(),
      lessThanOrEqualTo(10),
    );
  });

  test('6. ReaderRevealTracker 在 inactive 与 detached 时立即清除明文', () {
    var now = DateTime.fromMillisecondsSinceEpoch(1000);
    var changes = 0;
    final tracker = ReaderRevealTracker(
      clock: () => now,
      onChanged: () => changes++,
    );
    addTearDown(tracker.dispose);

    tracker.toggle('pw', () => (value: 'secret1', deadlineMs: 10000));
    expect(tracker.revealedValue('pw'), 'secret1');
    tracker.handleLifecycleState(AppLifecycleState.inactive);
    expect(tracker.revealedValue('pw'), isNull, reason: 'inactive 须立即遮蔽');

    tracker.toggle('pw', () => (value: 'secret2', deadlineMs: 20000));
    expect(tracker.revealedValue('pw'), 'secret2');
    tracker.handleLifecycleState(AppLifecycleState.detached);
    expect(tracker.revealedValue('pw'), isNull, reason: 'detached 须立即遮蔽');
    expect(changes, 4);
  });

  testWidgets('7. 按下按钮不抢输入框焦点，输入框内按键不触发全局焦点框', (t) async {
    final inputFocus = FocusNode();
    final inputController = TextEditingController();
    addTearDown(inputFocus.dispose);
    addTearDown(inputController.dispose);
    bool? keyboardAfterSpace;

    await t.pumpWidget(
      _app(
        platform: TargetPlatform.macOS,
        home: Scaffold(
          body: Builder(
            builder: (context) => Column(
              children: [
                KInputSurface(
                  key: const Key('field'),
                  controller: inputController,
                  focusNode: inputFocus,
                  hint: '输入测试',
                ),
                KButton('保存', key: const Key('btn'), onPressed: () {}),
                Builder(
                  builder: (inner) {
                    keyboardAfterSpace = KFocusVisibility.keyboardOf(inner);
                    return const SizedBox.shrink();
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await t.tap(find.byKey(const Key('field')));
    await t.pump();
    expect(inputFocus.hasFocus, isTrue);

    // Send space & arrow keys while EditableText owns focus.
    await t.sendKeyEvent(LogicalKeyboardKey.space);
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await t.pump();
    expect(keyboardAfterSpace, isFalse, reason: '输入框内空格/方向键不应激活全局焦点框');

    // Touch down on button (without releasing / drag cancel) must keep input focus.
    final gesture = await t.startGesture(
      t.getCenter(find.byKey(const Key('btn'))),
    );
    await t.pump();
    expect(inputFocus.hasFocus, isTrue, reason: 'onTapDown 不得抢走输入框焦点');
    await gesture.cancel();
  });

  testWidgets('8. SettingsRows 标准/高对比有边框，SettingsActionRow 窄栏零溢出', (t) async {
    t.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(640, 460);
    addTearDown(t.view.reset);

    for (final (material, hc) in [
      (KSurfaceMaterial.standard, false),
      (KSurfaceMaterial.liquid, true),
    ]) {
      await t.pumpWidget(
        _app(
          platform: TargetPlatform.macOS,
          material: material,
          highContrast: hc,
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 300,
                child: SettingsRows(
                  children: [
                    SettingsActionRow(
                      title: '同步与缓存操作',
                      subtitle: '测试窄面板三按钮不溢出',
                      actions: [
                        KButton('导出备份', onPressed: () {}),
                        KButton('检查连接', onPressed: () {}),
                        KButton('清理缓存', onPressed: () {}),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(t.takeException(), isNull, reason: '窄栏三按钮不应溢出');
      final box = t.widget<DecoratedBox>(
        find
            .descendant(
              of: find.byType(SettingsRows),
              matching: find.byType(DecoratedBox),
            )
            .first,
      );
      final border = (box.decoration as BoxDecoration).border;
      expect(border, isNotNull, reason: '$material hc=$hc 下卡片须有可见边框');
    }
  });

  testWidgets('9. KConfirmation 防双弹出；KMenuRow 破坏性红图标与 28px 徽标不挤压', (t) async {
    await t.pumpWidget(
      _app(
        platform: TargetPlatform.macOS,
        home: Scaffold(
          body: Column(
            children: [
              KMenuRow(
                key: const Key('trash-row'),
                destructive: true,
                leading: const GlyphIcon(Glyph.trash),
                label: '删除',
                onPressed: () {},
              ),
              KMenuRow(
                key: const Key('badge-row'),
                leading: const SizedBox.square(
                  dimension: 28,
                  key: Key('leading-badge'),
                ),
                label: '个人库',
                onPressed: () {},
              ),
              Builder(
                builder: (context) => KButton(
                  'ask',
                  key: const Key('ask'),
                  onPressed: () => Navigator.of(context).push(
                    confirmationRoute<bool>(
                      context,
                      cancelled: false,
                      builder: (close) => KConfirmation(
                        title: '删除条目？',
                        cancel: '取消',
                        action: '确认',
                        danger: true,
                        onCancel: () => close(false),
                        onAction: () => close(true),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    final uiCtx = KUi.of(t.element(find.byKey(const Key('trash-row'))));
    expect(
      t.getSize(find.byKey(const Key('leading-badge'))),
      const Size(28, 28),
    );

    final iconTheme = t.widget<IconTheme>(
      find
          .descendant(
            of: find.byKey(const Key('trash-row')),
            matching: find.byType(IconTheme),
          )
          .first,
    );
    expect(iconTheme.data.color, uiCtx.colors.error);

    // Rapid double-tap on KConfirmation must only pop confirmation, not home route.
    await t.tap(find.byKey(const Key('ask')));
    await t.pumpAndSettle();
    final confirmBtn = find.text('确认');
    await t.tap(confirmBtn);
    await t.tap(confirmBtn, warnIfMissed: false);
    await t.pumpAndSettle();
    expect(find.byKey(const Key('ask')), findsOneWidget, reason: '不得双弹出下层路由');
  });

  testWidgets('10. 全部 4 套图标包 Glyph.star 收藏与未收藏渲染像素不同', (t) async {
    for (final pack in KIconPack.values) {
      final outlineKey = GlobalKey();
      final filledKey = GlobalKey();
      await t.pumpWidget(
        _app(
          iconPack: pack,
          home: Scaffold(
            body: Row(
              children: [
                RepaintBoundary(
                  key: outlineKey,
                  child: const ColoredBox(
                    color: Colors.transparent,
                    child: GlyphIcon(Glyph.star, size: 24, filled: false),
                  ),
                ),
                RepaintBoundary(
                  key: filledKey,
                  child: const ColoredBox(
                    color: Colors.transparent,
                    child: GlyphIcon(Glyph.star, size: 24, filled: true),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      final a = await _renderWidgetPng(t, outlineKey);
      final b = await _renderWidgetPng(t, filledKey);
      expect(a, isNot(equals(b)), reason: '${pack.name} 图标包未收藏/已收藏星标渲染完全相同');
    }
  });

  testWidgets('11. 不可用恢复态单卡展示且抑制重复错误提示与红点', (t) async {
    const target = VaultSummary(
      sourceKind: VaultSourceKindView.dropbox,
      id: 'remote-offline',
      displayName: 'keepass',
      fileName: 'keepass.kdbx',
      directory: '/vaults',
      kdbxMinor: 1,
      readOnly: true,
      unavailableReason: UnavailableReasonView.networkUnavailable,
      canRevealInFileManager: false,
    );
    for (final reason in UnavailableReasonView.values) {
      expect(
        accessToastText(
          AccessIssue(serial: BigInt.one, kind: AccessIssueKind.unavailable),
          null,
          unavailableReason: reason,
        ),
        isNull,
        reason: '$reason 已由恢复卡展示，不得重复弹 toast',
      );
    }

    late BuildContext captured;
    await t.pumpWidget(
      _app(
        home: KAmbientCanvas.settings(
          child: Builder(
            builder: (context) {
              captured = context;
              return UnlockPage(
                view: AccessView(
                  phase: AccessPhase.locked,
                  target: target,
                  recent: const [target],
                  recovery: const AccessRecoveryView(
                    reason: UnavailableReasonView.networkUnavailable,
                    actions: [
                      RecoveryActionView(
                        kind: RecoveryActionKindView.retry(),
                        enabled: true,
                        isPrimary: true,
                      ),
                    ],
                  ),
                  actions: const [],
                  autoQuickUnlockReady: false,
                ),
                skipSplashHold: true,
                onIntent: (_) {},
                onCreate: () {},
              );
            },
          ),
        ),
      ),
    );
    await t.pumpAndSettle();

    expect(find.byType(KStatusChip), findsNothing);
    final trigger = t.widget<KSelectionTrigger>(
      find.byKey(const Key('vault-trigger')),
    );
    expect(trigger.leadingTone, isNull, reason: '恢复卡已在下方展示，标题旁不得再加红点');
    final card = find.byType(AccessRecoveryCard);
    expect(
      find.descendant(
        of: card,
        matching: find.byKey(const Key('unavailable-heading')),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: card,
        matching: find.byKey(const Key('unavailable-reason')),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: card, matching: find.text('无法连接远端')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: card, matching: find.text('请检查网络连接后重试')),
      findsOneWidget,
    );

    for (final error in const [
      RemoteErrorView.networkUnavailable,
      RemoteErrorView.authExpired,
    ]) {
      showShellEventToast(
        captured,
        EventView.connectionFailed(error: error),
        remoteTaskOpen: false,
        showCopyToast: false,
        showingRecovery: true,
      );
      await t.pump();
      expect(find.byType(KStatusToast), findsNothing);
    }
  });

  testWidgets('12. KNotice 警告/错误启用 liveRegion 且操作按钮位于框内', (t) async {
    await t.pumpWidget(
      _app(
        home: const Scaffold(
          body: Padding(
            padding: EdgeInsets.all(KSpace.lg),
            child: KNotice(
              key: Key('test-notice'),
              tone: KNoticeTone.warning,
              body: '密码库版本冲突，当前内容未被覆盖。',
              actions: [
                KButton(
                  '重新加载',
                  key: Key('test-notice-action'),
                  kind: KButtonKind.tonal,
                  layout: KButtonLayout.compact,
                  onPressed: null,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    final sem = find.descendant(
      of: find.byKey(const Key('test-notice')),
      matching: find.byWidgetPredicate(
        (w) => w is Semantics && w.properties.liveRegion == true,
      ),
    );
    expect(sem, findsOneWidget);
    final noticeRect = t.getRect(find.byKey(const Key('test-notice')));
    final actionRect = t.getRect(find.byKey(const Key('test-notice-action')));
    expect(actionRect.top, greaterThanOrEqualTo(noticeRect.top));
    expect(actionRect.bottom, lessThanOrEqualTo(noticeRect.bottom));
    expect(actionRect.left, greaterThanOrEqualTo(noticeRect.left));
    expect(actionRect.right, lessThanOrEqualTo(noticeRect.right));
  });

  testWidgets('13. 桌面端 TOTP 与全部栏目顶栏高度一致，无搜索框跳动', (t) async {
    Future<double> measureHeader(ScopeKindView kind) async {
      final ctrl = TextEditingController();
      final focus = FocusNode();
      final sortFocus = FocusNode();
      final drawerFocus = FocusNode();
      final newFocus = FocusNode();
      final scroll = ScrollController();
      try {
        await t.pumpWidget(
          _app(
            platform: TargetPlatform.macOS,
            home: Scaffold(
              body: SizedBox(
                width: 420,
                child: WorkspaceListHeader(
                  model: WorkspaceListModel(
                    session: null,
                    scope: BrowseScopeView(kind: kind),
                    order: BrowseOrderView.title,
                    descending: false,
                    canWrite: true,
                    compact: false,
                    single: false,
                    rail: false,
                    canAscend: false,
                    inRecycle: false,
                  ),
                  controls: WorkspaceListControls(
                    searchController: ctrl,
                    searchFocus: focus,
                    drawerFocus: drawerFocus,
                    newEntryFocus: newFocus,
                    scrollController: scroll,
                    savedEntryKey: GlobalKey(),
                  ),
                  actions: WorkspaceListActions(
                    onBack: () {},
                    onOpenDrawer: () {},
                    onToggleRail: () {},
                    onBeginNewEntry: () {},
                    onBeginNewTotp: () {},
                    onSortChanged: (_) {},
                    onQueryChanged: (_) {},
                    onClearQuery: () {},
                    onOpenStructure: (_) {},
                    onSubmitUndo: (_, _) {},
                    onRetry: () {},
                    onNavigateScope: (_, {drill = false}) {},
                    onSelectEntry: (_) {},
                  ),
                  scopeTitle: kind == ScopeKindView.totp ? '二次验证码' : '全部',
                  inRecycle: false,
                ),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        return t.getSize(find.byType(WorkspaceListHeader)).height;
      } finally {
        ctrl.dispose();
        focus.dispose();
        sortFocus.dispose();
        drawerFocus.dispose();
        newFocus.dispose();
        scroll.dispose();
      }
    }

    final allH = await measureHeader(ScopeKindView.all);
    final totpH = await measureHeader(ScopeKindView.totp);
    expect(totpH, allH);
  });

  testWidgets('14. 移动端 TOTP 卡片右箭头与倒计时环光学右轴对齐且收藏用实心星标', (t) async {
    final api = AccessFixture()
      ..totpBatchReply = (ids) => [
        for (final id in ids)
          EntryTotpCodeView(
            id: id,
            code: TotpCodeView(
              code: '482913',
              validUntilMs: PlatformInt64Util.from(
                DateTime.now().millisecondsSinceEpoch + 22000,
              ),
              period: 30,
              digits: 6,
            ),
          ),
      ];
    RustLib.initMock(api: api);
    final ctrl = TextEditingController();
    final focus = FocusNode();
    final drawerFocus = FocusNode();
    final newFocus = FocusNode();
    final scroll = ScrollController();
    try {
      await t.pumpWidget(
        _app(
          home: Scaffold(
            body: SizedBox(
              width: 390,
              height: 400,
              child: WorkspaceTotpList(
                model: const WorkspaceListModel(
                  session: 'invariant-session',
                  scope: BrowseScopeView(kind: ScopeKindView.totp),
                  order: BrowseOrderView.title,
                  descending: false,
                  canWrite: true,
                  compact: true,
                  single: true,
                  rail: false,
                  canAscend: false,
                  inRecycle: false,
                ),
                controls: WorkspaceListControls(
                  searchController: ctrl,
                  searchFocus: focus,
                  drawerFocus: drawerFocus,
                  newEntryFocus: newFocus,
                  scrollController: scroll,
                  savedEntryKey: GlobalKey(),
                ),
                actions: WorkspaceListActions(
                  onBack: () {},
                  onOpenDrawer: () {},
                  onToggleRail: () {},
                  onBeginNewEntry: () {},
                  onSortChanged: (_) {},
                  onQueryChanged: (_) {},
                  onClearQuery: () {},
                  onOpenStructure: (_) {},
                  onSubmitUndo: (_, _) {},
                  onRetry: () {},
                  onNavigateScope: (_, {drill = false}) {},
                  onSelectEntry: (_) {},
                ),
                entries: const [
                  BrowseEntryView(
                    id: 'fav',
                    groupId: 'root',
                    groupName: '',
                    titleSection: 'G',
                    title: 'GitHub',
                    username: 'dev@example.invalid',
                    favorite: true,
                    recycled: false,
                    safeNote: false,
                    glyph: EntryGlyphKindView.key,
                    toneSlot: 0,
                    removeMenu: RemoveMenuKindView.moveToRecycle,
                  ),
                ],
                query: '',
                padding: const EdgeInsets.all(KSpace.md),
              ),
            ),
          ),
        ),
      );
      await t.pump();
      final chevronCenter = t
          .getCenter(find.byKey(const Key('workspace-totp-detail-fav')))
          .dx;
      final ringCenter = t.getCenter(find.byType(KTotpRing)).dx;
      expect((chevronCenter - ringCenter).abs(), lessThanOrEqualTo(3.0));
      final star = t.widget<IdentityGlyphIcon>(
        find.byType(IdentityGlyphIcon).first,
      );
      expect(star.glyph, IdentityGlyph.star);
    } finally {
      ctrl.dispose();
      focus.dispose();
      drawerFocus.dispose();
      newFocus.dispose();
      scroll.dispose();
    }
  });
}

class _SheetRouteCounter extends NavigatorObserver {
  int sheetRoutes = 0;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is KModalRoute && route.sheetTransition) sheetRoutes++;
  }
}
