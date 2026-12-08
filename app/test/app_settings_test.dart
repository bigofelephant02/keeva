import 'package:keelune/src/rust/api/remote.dart';

import 'dart:async';
import 'dart:ui' show CheckedState, Tristate;

// 应用设置页交互测试（product.md §11、§2.5）。
// 验证布局变化与焦点，以及 Rust 设置状态在界面中的呈现。

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/services.dart'
    show EventChannel, LogicalKeyboardKey, SystemChannels;
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/host/effect_host.dart';
import 'package:keelune/pages/app_settings.dart';
import 'package:keelune/platform/platform_channel.dart';
import 'package:keelune/src/rust/api/access.dart';
import 'package:keelune/src/rust/api/diagnostics.dart';
import 'package:keelune/src/rust/api/session.dart';
import 'package:keelune/src/rust/api/vault.dart';
import 'package:keelune/src/rust/api/workspace.dart';
import 'package:keelune/src/rust/api/workspace_save.dart';
import 'package:keelune/src/rust/frb_generated.dart';
import 'package:keelune/theme/theme.dart';
import 'package:keelune/ui/glyphs.dart';
import 'package:keelune/ui/settings_section.dart';
import 'package:keelune/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

class _FakeApi implements RustLibApi {
  ColorStyleView style = ColorStyleView.ocean;
  AppearanceModeView mode = AppearanceModeView.system;
  SurfaceMaterialView material = SurfaceMaterialView.liquid;
  IconPackView pack = IconPackView.mingcute;
  bool screenLock = true, writeSucceeds = true;
  int screenLockWrites = 0;
  IdleTimeoutView idle = IdleTimeoutView.fiveMinutes;
  ClipboardTimeoutView clipboard = ClipboardTimeoutView.thirtySeconds;
  bool dropboxEnabled = false;
  String dropboxAppKey = '';
  bool canDisableDropbox = true;
  DropboxSupportErrorView? dropboxError;
  final dropboxCalls = <({bool enabled, String? appKey})>[];
  List<ConnectionSummaryView> connections = [];
  int beginAuthCalls = 0;
  Completer<ReplyView>? authReply;
  final reauthorizedIds = <String>[];
  final deletedIds = <String>[];

  @override
  List<ConnectionSummaryView> crateApiRemoteListConnections() =>
      List.of(connections);

  @override
  Future<ReplyView> crateApiRemoteBeginDropboxAuth() async {
    beginAuthCalls++;
    if (authReply case final pending?) return pending.future;
    return const ReplyView(
      changed: true,
      effects: [],
      events: [EventView.dropboxAuthCancelled()],
    );
  }

  @override
  Future<ReplyView> crateApiRemoteReauthorizeDropboxConnection({
    required String connectionId,
  }) async {
    reauthorizedIds.add(connectionId);
    if (authReply case final pending?) return pending.future;
    return const ReplyView(
      changed: true,
      effects: [],
      events: [EventView.connectionsChanged()],
    );
  }

  @override
  Future<ReplyView> crateApiRemoteDeleteConnection({
    required String connectionId,
  }) async {
    deletedIds.add(connectionId);
    connections = [
      for (final item in connections)
        if (item.id != connectionId) item,
    ];
    return const ReplyView(
      changed: true,
      effects: [],
      events: [EventView.connectionsChanged()],
    );
  }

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
    dropboxEnabled: dropboxEnabled,
    dropboxAppKey: dropboxAppKey,
    canDisableDropbox: canDisableDropbox,
  );

  @override
  ReplyView crateApiVaultSetDropboxSupport({
    required bool enabled,
    String? appKey,
  }) {
    dropboxCalls.add((enabled: enabled, appKey: appKey));
    if (dropboxError case final error?) throw error;
    dropboxEnabled = enabled;
    if (appKey != null) dropboxAppKey = appKey;
    return const ReplyView(changed: true, effects: [], events: []);
  }

  @override
  bool crateApiVaultSetColorStyle({required ColorStyleView style}) {
    saved.add(style);
    if (writeSucceeds) this.style = style;
    return writeSucceeds;
  }

  @override
  bool crateApiVaultSetAppearanceMode({required AppearanceModeView mode}) {
    if (writeSucceeds) this.mode = mode;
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
    if (writeSucceeds) idle = timeout;
    return writeSucceeds;
  }

  @override
  bool crateApiVaultSetLockOnScreenSleep({required bool enabled}) {
    screenLockWrites++;
    if (writeSucceeds) screenLock = enabled;
    return writeSucceeds;
  }

  @override
  bool crateApiVaultSetClipboardTimeout({
    required ClipboardTimeoutView timeout,
  }) {
    if (writeSucceeds) clipboard = timeout;
    return writeSucceeds;
  }

  bool? unlocked;
  String session = 'session-a';
  int workspaceReads = 0;
  final settingsReads = <String>[];

  @override
  WorkspaceStartView crateApiWorkspaceWorkspaceStart({int? navigationDepth}) {
    workspaceReads++;
    return WorkspaceStartView(
      session: session,
      groups: const GroupNodeView(
        id: 'root',
        name: '合成库',
        entryCount: 0,
        children: [],
      ),
      tags: const [],
      scope: const BrowseScopeView(kind: ScopeKindView.all),
      totalEntries: 0,
      favoriteEntries: 0,
    );
  }

  @override
  LibrarySettingsView crateApiWorkspaceSaveWorkspaceLibrarySettings({
    required String session,
  }) {
    settingsReads.add(session);
    return const LibrarySettingsView(
      name: '合成库',
      historyEnabled: true,
      recycleEnabled: true,
    );
  }

  @override
  SaveBlockKindView? crateApiWorkspaceSaveSaveBlockKind() => null;

  BiometricMethod? biometric;
  bool configured = false;
  final enabled = <BigInt>[];
  final disabled = <String>[];
  EventView? enableEvent;

  @override
  AccessView crateApiAccessAccessView() {
    const vault = VaultSummary(
      sourceKind: VaultSourceKindView.local,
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
  DiagnosticStatusView crateApiDiagnosticsDiagnosticStatus() =>
      const DiagnosticStatusView(
        enabled: false,
        hasLogs: false,
        clearing: false,
        exportInProgress: false,
      );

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
    final target = keyed('settings-category-$category');
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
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
    WindowInsets insets = WindowInsets.zero,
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
            child: KWindowChrome.host(insets: insets, child: child!),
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
      ..workspaceReads = 0
      ..settingsReads.clear()
      ..session = 'session-a'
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
      ..screenLockWrites = 0
      ..screenLock = true
      ..writeSucceeds = true
      ..idle = IdleTimeoutView.fiveMinutes
      ..clipboard = ClipboardTimeoutView.thirtySeconds
      ..dropboxEnabled = false
      ..dropboxAppKey = ''
      ..canDisableDropbox = true
      ..dropboxError = null
      ..dropboxCalls.clear()
      ..connections = []
      ..beginAuthCalls = 0
      ..authReply = null
      ..reauthorizedIds.clear()
      ..deletedIds.clear()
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
      if (compact) {
        expect(
          tester.getTopLeft(keyed('settings-back')).dx,
          closeTo(cards.first.left, 1),
        );
      }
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

  testWidgets('双栏关闭按钮在详情标题右侧', (tester) async {
    const controls = Rect.fromLTWH(780, 0, 120, 48);
    await pump(
      tester,
      pushSettings: true,
      insets: const WindowInsets(
        topInset: 48,
        extendsIntoTitlebar: true,
        controlRects: [controls],
      ),
    );
    final back = keyed('settings-return');
    final heading = keyed('settings-detail-appearance');
    expect(tester.getCenter(back).dy, tester.getCenter(heading).dy);
    expect(
      tester.getTopLeft(back).dx,
      greaterThanOrEqualTo(tester.getTopRight(heading).dx),
    );
    expect(tester.getRect(back).overlaps(controls), isFalse);
    expect(tester.getRect(back).top, greaterThanOrEqualTo(controls.bottom));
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

  testWidgets('保存失败后保留原值并显示错误', (tester) async {
    api.writeSucceeds = false;
    var notified = 0;
    await pump(tester, onSettingsChanged: () => notified++);
    final dark = keyed('settings-mode-dark');
    await tester.tap(dark);
    await tester.pump();
    expect(
      tester.getSemantics(dark).flagsCollection.isChecked,
      CheckedState.isFalse,
    );
    expect(find.text('未能保存设置。'), findsOneWidget);
    expect(notified, 0);
  });

  testWidgets('材质和图标选择分别提交并通知窗口', (tester) async {
    var notified = 0;
    await pump(tester, onSettingsChanged: () => notified++);
    final standard = keyed('settings-material-standard');
    await tester.ensureVisible(standard);
    await tester.tap(standard);
    await tester.pumpAndSettle();
    expect(api.material, SurfaceMaterialView.standard);
    for (final pack in [
      IconPackView.solar,
      IconPackView.phosphor,
      IconPackView.hugeicons,
      IconPackView.mingcute,
    ]) {
      final choice = keyed('settings-pack-${pack.name}');
      await tester.ensureVisible(choice);
      await tester.tap(choice);
      await tester.pumpAndSettle();
      expect(api.pack, pack);
      expect(tester.widget<KChoice>(choice).selected, isTrue);
    }
    expect(notified, 5);
  });

  testWidgets('解锁时读取库设置，换会话和锁定时返回外观', (tester) async {
    await pump(tester);
    final host = tester
        .widget<AppSettingsPage>(find.byType(AppSettingsPage))
        .host;
    expect(api.workspaceReads, 0);
    expect(api.settingsReads, isEmpty);
    api.unlocked = true;
    host.notifyChanged();
    await tester.pumpAndSettle();
    expect(api.settingsReads, ['session-a']);
    await select(tester, 'credentials');
    final field = keyed('library-current-password');
    await tester.enterText(
      find.descendant(of: field, matching: find.byType(EditableText)),
      'fixture',
    );
    await select(tester, 'general');
    api.session = 'session-b';
    host.notifyChanged();
    await tester.pumpAndSettle();
    expect(keyed('settings-detail-appearance'), findsOneWidget);
    expect(api.settingsReads.last, 'session-b');
    await select(tester, 'credentials');
    expect(tester.widget<KInputSurface>(field).controller.text.isEmpty, isTrue);
    final reads = api.workspaceReads;
    api.unlocked = false;
    host.notifyChanged();
    await tester.pumpAndSettle();
    expect(api.workspaceReads, reads);
    expect(keyed('settings-detail-appearance'), findsOneWidget);
    expect(
      find.byKey(
        const Key('settings-category-credentials'),
        skipOffstage: false,
      ),
      findsNothing,
    );
  });

  testWidgets('手机离开设置前处理跨分类保留的凭据草稿', (tester) async {
    api.unlocked = true;
    await pump(
      tester,
      pushSettings: true,
      size: const Size(390, 650),
      platform: TargetPlatform.iOS,
    );
    await select(tester, 'credentials');
    final field = keyed('library-current-password');
    final card = tester.getRect(
      find.ancestor(of: field, matching: find.byType(SettingsRows)).first,
    );
    final label = tester.getRect(find.text('当前主密码'));
    expect(label.top - card.top, closeTo(label.left - card.left, 1));
    await tester.enterText(
      find.descendant(of: field, matching: find.byType(EditableText)),
      'fixture',
    );
    await tester.tap(keyed('settings-back'));
    await tester.pumpAndSettle();
    await select(tester, 'appearance');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      keyed('settings-return'),
      -200,
      scrollable: find.descendant(
        of: find.byKey(const PageStorageKey('settings-category-scroll')),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(keyed('settings-return'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('继续编辑'));
    await tester.pumpAndSettle();
    await select(tester, 'credentials');
    expect(
      tester.widget<KInputSurface>(field).controller.text.isNotEmpty,
      isTrue,
    );
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('放弃修改并关闭'));
    await tester.pumpAndSettle();
    expect(find.byType(AppSettingsPage), findsNothing);
  });

  testWidgets('桌面可用 Tab 从分类进入安全设置并返回', (tester) async {
    await pump(tester, openSecurity: true);
    final trigger = tester.widget<KSelectionTrigger>(
      find.descendant(
        of: keyed('settings-idle'),
        matching: find.byType(KSelectionTrigger),
      ),
    );
    final focus = FocusManager.instance;
    Future<void> tabUntil(bool Function() reached) async {
      final visited = <FocusNode?>{};
      while (!reached() && visited.add(focus.primaryFocus)) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
      }
      expect(reached(), isTrue, reason: 'Tab 应跨越分类与详情的边界');
    }

    await tabUntil(() => trigger.focusNode!.hasPrimaryFocus);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    try {
      await tabUntil(
        () =>
            focus.primaryFocus?.context
                ?.findAncestorWidgetOfExactType<KNavigationItem>() !=
            null,
      );
    } finally {
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    }
  });

  testWidgets('分类随宽度重排，保留详情、选择和焦点', (tester) async {
    await pump(tester, size: const Size(599, 600));
    expect(keyed('settings-category-list'), findsOneWidget);
    expect(keyed('settings-detail-appearance'), findsNothing);
    await select(tester, 'appearance');
    expect(keyed('settings-category-list'), findsNothing);
    expect(keyed('settings-detail-appearance'), findsOneWidget);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'settings-detail-heading',
    );

    await resize(tester, 600, 600);
    expect(keyed('settings-category-sidebar'), findsOneWidget);
    expect(keyed('settings-detail-appearance'), findsOneWidget);
    final category = keyed('settings-category-appearance');
    final focus = tester.widget<KNavigationItem>(category).focusNode!;
    focus.requestFocus();
    await tester.pump();

    await resize(tester, 840, 600);
    expect(keyed('settings-category-sidebar'), findsOneWidget);
    expect(tester.widget<KNavigationItem>(category).selected, isTrue);
    expect(focus.hasFocus, isTrue);

    await resize(tester, 560, 400);
    expect(keyed('settings-detail-appearance'), findsOneWidget);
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
    await select(tester, 'appearance');
    expect(keyed('settings-detail-appearance'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(keyed('settings-category-list'), findsOneWidget);
    expect(keyed('settings-detail-appearance'), findsNothing);
  });

  testWidgets('缩小窗口并放大文字后，滚动详情仍可辨认分类并返回', (tester) async {
    api.unlocked = true;
    await pump(tester, size: const Size(560, 400), textScale: 2);
    await select(tester, 'appearance');
    await resize(tester, 360, 320);
    final heading = keyed('settings-detail-appearance');
    final back = keyed('settings-back');
    final headingBefore = tester.getRect(heading);
    final lastOption = keyed('settings-pack-hugeicons');
    final optionBefore = tester.getTopLeft(lastOption);
    await tester.ensureVisible(lastOption);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(lastOption).dy, lessThan(optionBefore.dy));
    expect(tester.getRect(heading), headingBefore);
    expect(headingBefore.center.dy, tester.getCenter(back).dy);
    await tester.tap(lastOption);
    await tester.pumpAndSettle();
    expect(api.pack, IconPackView.hugeicons);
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
    await select(tester, 'appearance');
    await resize(tester, 390, 768);
    expect(keyed('settings-detail-appearance'), findsOneWidget);
    expect(keyed('settings-category-appearance'), findsNothing);
    await resize(tester, 768, 390);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(keyed('settings-category-list'), findsOneWidget);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'settings-category-appearance',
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

  for (final activation in [
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.space,
  ]) {
    testWidgets(
      '闲置时长菜单拦截方向键与 ${activation.keyLabel}',
      (tester) async {
        api.idle = IdleTimeoutView.fifteenMinutes;
        await pump(tester, openSecurity: true, platform: defaultTargetPlatform);
        final trigger = find.descendant(
          of: keyed('settings-idle'),
          matching: find.byType(KSelectionTrigger),
        );
        await tester.tap(trigger);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(activation);
        await tester.pumpAndSettle();
        expect(api.screenLockWrites, 0);
        expect(api.screenLock, isTrue);
        expect(api.idle, IdleTimeoutView.thirtyMinutes);
        expect(find.byType(KMenuRow), findsNothing);
        expect(
          Focus.of(tester.element(find.text('30 分钟'))).hasPrimaryFocus,
          isTrue,
        );
      },
      variant: TargetPlatformVariant({
        TargetPlatform.macOS,
        TargetPlatform.android,
      }),
    );
  }

  testWidgets('时长触发器支持上下键展开，取消后回焦', (t) async {
    api.idle = IdleTimeoutView.fifteenMinutes;
    await pump(t, openSecurity: true);
    final trigger = find.descendant(
      of: keyed('settings-idle'),
      matching: find.byType(KSelectionTrigger),
    );
    final focus = t.widget<KSelectionTrigger>(trigger).focusNode!;
    focus.requestFocus();
    await t.pumpAndSettle();
    for (final arrow in [
      LogicalKeyboardKey.arrowUp,
      LogicalKeyboardKey.arrowDown,
    ]) {
      await t.sendKeyEvent(arrow);
      await t.pumpAndSettle();
      expect(t.widget<KSelectionTrigger>(trigger).open, isTrue);
      final rows = find.byType(KMenuRow);
      expect(t.widget<KMenuRow>(rows.at(2)).focusNode!.hasPrimaryFocus, isTrue);
      expect(
        t.getSemantics(rows.at(2)).flagsCollection.isSelected,
        Tristate.isTrue,
      );
      expect(
        t.getSemantics(rows.first).flagsCollection.isSelected,
        Tristate.isFalse,
      );
      await t.sendKeyEvent(LogicalKeyboardKey.home);
      await t.pumpAndSettle();
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(rows, findsNothing);
      expect(focus.hasPrimaryFocus, isTrue);
      expect(api.idle, IdleTimeoutView.fifteenMinutes);
    }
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

  testWidgets('Esc 先关闭底部时长菜单，再从子页返回分类', (tester) async {
    await pump(tester, size: const Size(560, 400));
    await tester.tap(find.text('5 分钟'));
    await tester.pumpAndSettle();
    expect(find.text('15 分钟'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('15 分钟'), findsNothing);
    expect(keyed('settings-category-list'), findsOneWidget);

    await select(tester, 'appearance');
    expect(keyed('settings-detail-appearance'), findsOneWidget);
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

  testWidgets('手机设置首页拍平分组与实时摘要、内联安全与底部选择器', (tester) async {
    api.unlocked = true;
    await pump(
      tester,
      size: const Size(390, 844),
      platform: TargetPlatform.iOS,
    );
    expect(keyed('settings-category-list'), findsOneWidget);
    expect(keyed('settings-category-security'), findsNothing);
    expect(keyed('settings-category-clipboard'), findsNothing);
    expect(keyed('settings-category-history'), findsNothing);
    expect(find.text('安全与剪贴板'), findsOneWidget);
    expect(find.text('蔚蓝星海 · 跟随系统'), findsOneWidget);
    expect(find.text('常规与条目历史'), findsOneWidget);
    expect(keyed('settings-idle'), findsOneWidget);
    expect(keyed('settings-clipboard-time'), findsOneWidget);

    await tester.tap(find.text('5 分钟'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('15 分钟'));
    await tester.pumpAndSettle();
    expect(api.idle, IdleTimeoutView.fifteenMinutes);
  });

  testWidgets('手机设置二级详情页不重复关闭按钮，退回首页关闭前保留放弃确认', (tester) async {
    api.unlocked = true;
    await pump(
      tester,
      pushSettings: true,
      size: const Size(390, 844),
      platform: TargetPlatform.android,
    );
    await select(tester, 'credentials');
    expect(keyed('settings-detail-close'), findsNothing);

    await tester.enterText(
      find.descendant(
        of: keyed('library-current-password'),
        matching: find.byType(EditableText),
      ),
      'fixture',
    );
    await tester.tap(keyed('settings-back'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(keyed('settings-return'));
    await tester.pumpAndSettle();
    await tester.tap(keyed('settings-return'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('继续编辑'));
    await tester.pumpAndSettle();
    expect(find.byType(AppSettingsPage), findsOneWidget);

    await tester.tap(keyed('settings-return'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('放弃修改并关闭'));
    await tester.pumpAndSettle();
    expect(find.byType(AppSettingsPage), findsNothing);
  });

  testWidgets('紧凑宽度设置二级详情页使用图标返回且标题居中对称', (tester) async {
    api.unlocked = true;
    await pump(
      tester,
      pushSettings: true,
      size: const Size(390, 844),
      platform: TargetPlatform.android,
    );
    await select(tester, 'appearance');
    expect(keyed('settings-back'), findsOneWidget);
    expect(
      find.descendant(of: keyed('settings-back'), matching: find.text('返回')),
      findsNothing,
    );
    expect(keyed('settings-detail-close'), findsNothing);
    final title = tester.widget<Text>(
      find.descendant(
        of: keyed('settings-detail-appearance'),
        matching: find.byType(Text),
      ),
    );
    expect(title.textAlign, TextAlign.center);
  });

  testWidgets('远端存储分类位于剪贴板之后，默认关闭时隐藏 Dropbox 配置项', (tester) async {
    await pump(tester);
    final clipboardRect = tester.getRect(keyed('settings-category-clipboard'));
    final remoteRect = tester.getRect(keyed('settings-category-remote'));
    expect(remoteRect.top, greaterThan(clipboardRect.bottom));

    await select(tester, 'remote');
    expect(keyed('settings-detail-remote'), findsOneWidget);
    expect(
      tester.widget<KSwitchRow>(keyed('settings-dropbox-switch')).value,
      isFalse,
    );
    expect(keyed('settings-dropbox-app-key'), findsNothing);
    expect(keyed('settings-dropbox-redirect'), findsNothing);
  });

  testWidgets('开启 Dropbox 开关展示配置项，空 App Key 校验拦截，取消后收起', (tester) async {
    await pump(tester);
    await select(tester, 'remote');

    await tester.tap(keyed('settings-dropbox-switch'));
    await tester.pumpAndSettle();

    expect(keyed('settings-dropbox-app-key'), findsOneWidget);
    expect(keyed('settings-dropbox-redirect'), findsOneWidget);
    final redirect = tester.widget<KRemoteCopyBar>(
      keyed('settings-dropbox-redirect'),
    );
    expect(redirect.value, 'keelune://auth/dropbox');
    expect(redirect.helper, isNull);
    expect(find.text('保存并开启'), findsOneWidget);

    await tester.enterText(
      find.descendant(
        of: keyed('settings-dropbox-app-key'),
        matching: find.byType(EditableText),
      ),
      '   ',
    );
    await tester.tap(keyed('settings-dropbox-save'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<KInputSurface>(keyed('settings-dropbox-app-key')).error,
      isNotNull,
    );
    expect(api.dropboxCalls, isEmpty);

    await tester.tap(keyed('settings-dropbox-cancel'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<KSwitchRow>(keyed('settings-dropbox-switch')).value,
      isFalse,
    );
    expect(keyed('settings-dropbox-app-key'), findsNothing);
    expect(keyed('settings-dropbox-redirect'), findsNothing);
  });

  testWidgets('保存 Dropbox 后收起，修改可取消或再次保存', (tester) async {
    await pump(tester);
    await select(tester, 'remote');

    final field = keyed('settings-dropbox-app-key');
    Finder input() =>
        find.descendant(of: field, matching: find.byType(EditableText));
    await tester.tap(keyed('settings-dropbox-switch'));
    await tester.pumpAndSettle();
    await tester.enterText(input(), 'synthetic-app-key');
    await tester.tap(keyed('settings-dropbox-save'));
    await tester.pumpAndSettle();

    expect(api.dropboxCalls, [(enabled: true, appKey: 'synthetic-app-key')]);
    expect(field, findsNothing);
    expect(keyed('settings-dropbox-redirect'), findsNothing);
    expect(keyed('settings-dropbox-save'), findsNothing);
    expect(keyed('settings-dropbox-summary'), findsOneWidget);
    expect(
      tester.widget<KSwitchRow>(keyed('settings-dropbox-switch')).value,
      isTrue,
    );

    await tester.tap(keyed('settings-dropbox-edit'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<KInputSurface>(field).controller.text,
      'synthetic-app-key',
    );
    expect(tester.widget<EditableText>(input()).focusNode.hasFocus, isTrue);
    await tester.enterText(input(), 'discarded-key');
    await tester.tap(keyed('settings-dropbox-cancel'));
    await tester.pumpAndSettle();
    expect(api.dropboxCalls, [(enabled: true, appKey: 'synthetic-app-key')]);
    expect(field, findsNothing);

    await tester.tap(keyed('settings-dropbox-edit'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<KInputSurface>(field).controller.text,
      'synthetic-app-key',
    );
    await tester.enterText(input(), '   ');
    await tester.tap(keyed('settings-dropbox-save'));
    await tester.pumpAndSettle();
    expect(api.dropboxCalls, [(enabled: true, appKey: 'synthetic-app-key')]);
    expect(tester.widget<KInputSurface>(field).error, isNotNull);
    await tester.enterText(input(), 'replacement-key');
    await tester.tap(keyed('settings-dropbox-save'));
    await tester.pumpAndSettle();
    expect(api.dropboxCalls, [
      (enabled: true, appKey: 'synthetic-app-key'),
      (enabled: true, appKey: 'replacement-key'),
    ]);
    expect(field, findsNothing);
    expect(keyed('settings-dropbox-edit'), findsOneWidget);
  });

  testWidgets('Dropbox 修改草稿失焦后保留，窗口通知不会覆盖输入', (tester) async {
    api
      ..dropboxEnabled = true
      ..dropboxAppKey = 'synthetic-app-key';
    await pump(tester);
    await select(tester, 'remote');
    await tester.tap(keyed('settings-dropbox-edit'));
    await tester.pumpAndSettle();
    final field = keyed('settings-dropbox-app-key');
    final input = find.descendant(
      of: field,
      matching: find.byType(EditableText),
    );
    await tester.enterText(input, 'draft-app-key');
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(tester.widget<EditableText>(input).focusNode.hasFocus, isFalse);

    final host = tester
        .widget<AppSettingsPage>(find.byType(AppSettingsPage))
        .host;
    await host.notifyChanged();
    await tester.pumpAndSettle();
    expect(
      tester.widget<KInputSurface>(field).controller.text,
      'draft-app-key',
    );
    expect(api.dropboxCalls, isEmpty);

    await tester.tap(keyed('settings-dropbox-save'));
    await tester.pumpAndSettle();
    expect(api.dropboxCalls, [(enabled: true, appKey: 'draft-app-key')]);
    expect(field, findsNothing);
  });

  testWidgets('Dropbox 开启草稿失焦后保留，窗口通知后可继续提交', (tester) async {
    await pump(tester);
    await select(tester, 'remote');
    await tester.tap(keyed('settings-dropbox-switch'));
    await tester.pumpAndSettle();
    final field = keyed('settings-dropbox-app-key');
    final input = find.descendant(
      of: field,
      matching: find.byType(EditableText),
    );
    await tester.enterText(input, 'draft-app-key');
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(tester.widget<EditableText>(input).focusNode.hasFocus, isFalse);

    final host = tester
        .widget<AppSettingsPage>(find.byType(AppSettingsPage))
        .host;
    await host.notifyChanged();
    await tester.pumpAndSettle();
    expect(
      tester.widget<KInputSurface>(field).controller.text,
      'draft-app-key',
    );
    expect(api.dropboxCalls, isEmpty);
    expect(api.dropboxEnabled, isFalse);
    await tester.tap(keyed('settings-dropbox-save'));
    await tester.pumpAndSettle();
    expect(api.dropboxCalls, [(enabled: true, appKey: 'draft-app-key')]);
    expect(field, findsNothing);
  });

  for (final editing in [false, true]) {
    testWidgets('Dropbox 授权忙碌时禁止修改和切换（编辑 $editing）', (tester) async {
      final reply = Completer<ReplyView>();
      api
        ..dropboxEnabled = true
        ..dropboxAppKey = 'synthetic-app-key'
        ..authReply = reply;
      await pump(tester);
      await select(tester, 'remote');
      if (editing) {
        await tester.tap(keyed('settings-dropbox-edit'));
        await tester.pumpAndSettle();
      }
      await tester.tap(keyed('settings-add-dropbox'));
      await tester.pump();
      expect(api.beginAuthCalls, 1);
      expect(
        tester.widget<KSwitchRow>(keyed('settings-dropbox-switch')).onChanged,
        isNull,
      );
      if (editing) {
        expect(
          tester
              .widget<KInputSurface>(keyed('settings-dropbox-app-key'))
              .enabled,
          isFalse,
        );
        expect(
          tester.widget<KButton>(keyed('settings-dropbox-save')).onPressed,
          isNull,
        );
        expect(
          tester.widget<KButton>(keyed('settings-dropbox-cancel')).onPressed,
          isNull,
        );
      } else {
        expect(
          tester.widget<KButton>(keyed('settings-dropbox-edit')).onPressed,
          isNull,
        );
      }
      expect(api.dropboxCalls, isEmpty);
      reply.complete(
        const ReplyView(
          changed: false,
          effects: [],
          events: [EventView.dropboxAuthCancelled()],
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<KSwitchRow>(keyed('settings-dropbox-switch')).onChanged,
        isNotNull,
      );
    });
  }

  testWidgets('窄屏放大文字仍可修改并取消 Dropbox 配置', (tester) async {
    api
      ..dropboxEnabled = true
      ..dropboxAppKey = 'synthetic-app-key';
    await pump(
      tester,
      size: const Size(360, 650),
      textScale: 2,
      platform: TargetPlatform.android,
    );
    await select(tester, 'remote');
    await tester.ensureVisible(keyed('settings-dropbox-edit'));
    await tester.pumpAndSettle();
    await tester.tap(keyed('settings-dropbox-edit'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(keyed('settings-dropbox-cancel'));
    await tester.pumpAndSettle();
    await tester.tap(keyed('settings-dropbox-cancel'));
    await tester.pumpAndSettle();
    expect(keyed('settings-dropbox-app-key'), findsNothing);
    expect(keyed('settings-dropbox-edit'), findsOneWidget);
    expect(api.dropboxCalls, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('点击复制回调地址写入剪贴板并提示已复制', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map<Object?, Object?>)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    await pump(tester);
    await select(tester, 'remote');
    await tester.tap(keyed('settings-dropbox-switch'));
    await tester.pumpAndSettle();

    await tester.tap(keyed('settings-dropbox-copy-redirect'));
    await tester.pumpAndSettle();

    expect(copied, 'keelune://auth/dropbox');
    expect(find.text('已复制回调地址。'), findsOneWidget);
  });

  testWidgets('活动 Dropbox 密码库禁止关闭开关，可关闭时切回关闭调用 Rust', (tester) async {
    api
      ..dropboxEnabled = true
      ..dropboxAppKey = 'synthetic-app-key'
      ..canDisableDropbox = false;
    await pump(tester);
    await select(tester, 'remote');

    final blockedSwitch = tester.widget<KSwitchRow>(
      keyed('settings-dropbox-switch'),
    );
    expect(blockedSwitch.value, isTrue);
    expect(blockedSwitch.onChanged, isNull);
    expect(blockedSwitch.subtitle, '请先锁定当前 Dropbox 密码库');

    api.canDisableDropbox = true;
    final host = tester
        .widget<AppSettingsPage>(find.byType(AppSettingsPage))
        .host;
    await host.notifyChanged();
    await tester.pumpAndSettle();

    expect(
      tester.widget<KSwitchRow>(keyed('settings-dropbox-switch')).onChanged,
      isNotNull,
    );
    expect(
      tester.widget<KSwitchRow>(keyed('settings-dropbox-switch')).subtitle,
      isNull,
    );
    await tester.tap(keyed('settings-dropbox-edit'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: keyed('settings-dropbox-app-key'),
        matching: find.byType(EditableText),
      ),
      'discarded-key',
    );
    await tester.tap(keyed('settings-dropbox-switch'));
    await tester.pumpAndSettle();

    expect(api.dropboxCalls, [(enabled: false, appKey: null)]);
    expect(
      tester.widget<KSwitchRow>(keyed('settings-dropbox-switch')).value,
      isFalse,
    );
    expect(keyed('settings-dropbox-app-key'), findsNothing);
    expect(keyed('settings-dropbox-summary'), findsNothing);
    await tester.tap(keyed('settings-dropbox-switch'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<KInputSurface>(keyed('settings-dropbox-app-key'))
          .controller
          .text,
      'synthetic-app-key',
    );
  });

  testWidgets('无连接时可添加 WebDAV，Dropbox 入口随开关出现', (tester) async {
    await pump(tester);
    await select(tester, 'remote');
    expect(keyed('settings-add-webdav'), findsOneWidget);
    expect(
      tester.widget<KButton>(keyed('settings-add-webdav')).onPressed,
      isNotNull,
    );
    expect(keyed('settings-add-dropbox'), findsNothing);
  });

  testWidgets('开启 Dropbox 后显示连接 Dropbox 按钮', (tester) async {
    api
      ..dropboxEnabled = true
      ..dropboxAppKey = 'synthetic-app-key';
    await pump(tester);
    await select(tester, 'remote');
    expect(keyed('settings-add-webdav'), findsOneWidget);
    expect(keyed('settings-add-dropbox'), findsOneWidget);
    expect(find.text('连接 Dropbox'), findsOneWidget);
  });

  testWidgets('已连接的 WebDAV 与 Dropbox 行出现在设置里，同名不重复标注', (tester) async {
    api
      ..dropboxEnabled = true
      ..dropboxAppKey = 'synthetic-app-key'
      ..connections = const [
        ConnectionSummaryView(
          id: 'c-web',
          kind: ConnectionKindView.webDav,
          displayName: '合成 NAS',
        ),
        ConnectionSummaryView(
          id: 'c-box',
          kind: ConnectionKindView.dropbox,
          displayName: 'Dropbox',
        ),
      ];
    await pump(tester);
    await select(tester, 'remote');
    expect(keyed('settings-connections-empty'), findsNothing);
    expect(keyed('settings-connection-c-web'), findsOneWidget);
    expect(keyed('settings-connection-c-box'), findsOneWidget);
    expect(find.text('合成 NAS'), findsOneWidget);
    expect(
      find.descendant(
        of: keyed('settings-connection-c-box'),
        matching: find.text('Dropbox'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: keyed('settings-connection-c-web'),
        matching: find.text('WebDAV'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('删除连接经确认后移除该行，取消则保留', (tester) async {
    api.connections = const [
      ConnectionSummaryView(
        id: 'c-web',
        kind: ConnectionKindView.webDav,
        displayName: '合成 NAS',
      ),
    ];
    await pump(tester);
    await select(tester, 'remote');
    await tester.tap(keyed('settings-connection-more-c-web'));
    await tester.pumpAndSettle();
    await tester.tap(keyed('settings-connection-delete-c-web'));
    await tester.pumpAndSettle();
    expect(find.text('删除连接？'), findsOneWidget);
    await tester.tap(keyed('settings-delete-cancel'));
    await tester.pumpAndSettle();
    expect(api.deletedIds, isEmpty);
    expect(keyed('settings-connection-c-web'), findsOneWidget);

    await tester.tap(keyed('settings-connection-more-c-web'));
    await tester.pumpAndSettle();
    await tester.tap(keyed('settings-connection-delete-c-web'));
    await tester.pumpAndSettle();
    await tester.tap(keyed('settings-delete-confirm'));
    await tester.pumpAndSettle();
    expect(api.deletedIds, ['c-web']);
    expect(keyed('settings-connection-c-web'), findsNothing);
    expect(
      tester.widget<KButton>(keyed('settings-add-webdav')).onPressed,
      isNotNull,
    );
  });

  testWidgets('连接 Dropbox 调用 Rust 授权，重新授权调用对应连接', (tester) async {
    api
      ..dropboxEnabled = true
      ..dropboxAppKey = 'synthetic-app-key'
      ..connections = const [
        ConnectionSummaryView(
          id: 'c-box',
          kind: ConnectionKindView.dropbox,
          displayName: 'Dropbox',
        ),
      ];
    await pump(tester);
    await select(tester, 'remote');
    await tester.tap(keyed('settings-add-dropbox'));
    await tester.pumpAndSettle();
    expect(api.beginAuthCalls, 1);

    await tester.tap(keyed('settings-connection-more-c-box'));
    await tester.pumpAndSettle();
    await tester.tap(keyed('settings-connection-reauth-c-box'));
    await tester.pumpAndSettle();
    expect(api.reauthorizedIds, ['c-box']);
  });

  testWidgets('窄屏分类摘要显示已连接数量', (tester) async {
    api.connections = const [
      ConnectionSummaryView(
        id: 'c-web',
        kind: ConnectionKindView.webDav,
        displayName: '合成 NAS',
      ),
      ConnectionSummaryView(
        id: 'c-web-2',
        kind: ConnectionKindView.webDav,
        displayName: '合成 NAS 二',
      ),
    ];
    await pump(
      tester,
      size: const Size(390, 844),
      platform: TargetPlatform.android,
    );
    final item = keyed('settings-category-remote');
    await tester.ensureVisible(item);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: item, matching: find.text('已连接 2 个')),
      findsOneWidget,
    );
  });

  testWidgets('窄屏分类摘要在无连接时显示未连接', (tester) async {
    await pump(
      tester,
      size: const Size(390, 844),
      platform: TargetPlatform.android,
    );
    final item = keyed('settings-category-remote');
    await tester.ensureVisible(item);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: item, matching: find.text('未连接')),
      findsOneWidget,
    );
  });

  testWidgets('连接 Dropbox 等待时按钮转圈并显示连接中状态，完成后清除', (tester) async {
    final reply = Completer<ReplyView>();
    api
      ..dropboxEnabled = true
      ..dropboxAppKey = 'synthetic-app-key'
      ..authReply = reply;
    await pump(tester);
    await select(tester, 'remote');
    await tester.tap(keyed('settings-add-dropbox'));
    await tester.pump();
    expect(tester.widget<KButton>(keyed('settings-add-dropbox')).busy, isTrue);
    expect(tester.widget<KButton>(keyed('settings-add-webdav')).busy, isFalse);
    expect(keyed('settings-remote-loading'), findsOneWidget);
    expect(
      find.descendant(
        of: keyed('settings-remote-loading'),
        matching: find.text('正在连接 Dropbox…'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: keyed('settings-remote-loading'),
        matching: find.byType(CircularProgressIndicator),
      ),
      findsOneWidget,
    );
    reply.complete(
      const ReplyView(
        changed: true,
        effects: [],
        events: [EventView.dropboxAuthCancelled()],
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<KButton>(keyed('settings-add-dropbox')).busy, isFalse);
    expect(keyed('settings-remote-loading'), findsNothing);
  });

  testWidgets('设置页重新授权 Dropbox 等待时行尾显示转圈并展示状态条', (tester) async {
    final reply = Completer<ReplyView>();
    api
      ..dropboxEnabled = true
      ..dropboxAppKey = 'synthetic-app-key'
      ..connections = const [
        ConnectionSummaryView(
          id: 'c-box',
          kind: ConnectionKindView.dropbox,
          displayName: 'Dropbox',
        ),
      ]
      ..authReply = reply;
    await pump(tester);
    await select(tester, 'remote');
    await tester.tap(keyed('settings-connection-more-c-box'));
    await tester.pumpAndSettle();
    await tester.tap(keyed('settings-connection-reauth-c-box'));
    await tester.pump();
    expect(keyed('settings-connection-loading-c-box'), findsOneWidget);
    expect(keyed('settings-remote-loading'), findsOneWidget);
    expect(
      find.descendant(
        of: keyed('settings-remote-loading'),
        matching: find.text('正在重新授权 Dropbox…'),
      ),
      findsOneWidget,
    );
    reply.complete(
      const ReplyView(
        changed: true,
        effects: [],
        events: [EventView.connectionsChanged()],
      ),
    );
    await tester.pumpAndSettle();
    expect(keyed('settings-connection-loading-c-box'), findsNothing);
    expect(keyed('settings-remote-loading'), findsNothing);
  });
}
