import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart'
    show EventChannel, LogicalKeyboardKey, MethodCall, MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/host/effect_host.dart';
import 'package:keeva/pages/native_menu.dart';
import 'package:keeva/pages/workspace_totp_setup_views.dart';
import 'package:keeva/pages/workspace_view.dart';
import 'package:keeva/platform/platform_channel.dart';
import 'package:keeva/src/rust/api/access.dart';
import 'package:keeva/src/rust/api/menu.dart';
import 'package:keeva/src/rust/api/session_views.dart';
import 'package:keeva/src/rust/api/workspace_draft.dart';
import 'package:keeva/src/rust/api/workspace_save.dart';
import 'package:keeva/src/rust/frb_generated.dart';
import 'package:keeva/theme/theme.dart';
import 'package:material_ui/material_ui.dart';

import 'support/access_fixture.dart';
import 'support/structure_fixture.dart';
import 'support/workspace_harness.dart';

class WindowsMenuFixture extends WorkspaceStructureFixture {
  @override
  MenuSnapshotView crateApiMenuMenuSnapshot({
    required MenuContextView context,
  }) {
    final snapshot = super.crateApiMenuMenuSnapshot(context: context);
    return MenuSnapshotView(
      items: snapshot.items,
      reply: ReplyView(
        changed: false,
        effects: [
          EffectView.setStatusItem(
            item: StatusItemView(
              primaryReference: 'R-primary',
              header: 'synthetic',
              actions: [
                for (final item in snapshot.items)
                  StatusItemActionView(
                    separatorBefore: false,
                    id: item.id,
                    title: item.id,
                    enabled: item.enabled,
                    reference: item.reference,
                  ),
              ],
            ),
          ),
        ],
        events: const [],
      ),
    );
  }
}

void main() {
  final api = WindowsMenuFixture();
  RustLib.initMock(api: api);
  const channel = MethodChannel('keeva/platform');
  late List<MethodCall> calls;
  late MockStreamHandlerEventSink events;
  late List<MenuItemActionView> actions;

  setUp(() {
    api.resetStructure();
    calls = [];
    actions = [];
  });

  BoundMenuItemView item(
    MenuItemActionView action, {
    bool enabled = true,
    bool visible = true,
  }) => BoundMenuItemView(
    visible: visible,
    id: action.name,
    action: action,
    enabled: enabled,
    reference: 'R-${action.name}',
  );

  void resolve(MenuItemActionView action) {
    api.menuResults['R-${action.name}'] = () =>
        MenuResultView(command: action, reply: unchanged);
  }

  void channels(
    WidgetTester t, {
    TargetPlatform platform = TargetPlatform.windows,
  }) {
    debugDefaultTargetPlatformOverride = platform;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    messenger.setMockStreamHandler(
      const EventChannel('keeva/platform/events'),
      MockStreamHandler.inline(
        onListen: (_, sink) {
          events = sink;
        },
      ),
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  }

  Future<void> mount(
    WidgetTester t, {
    Widget? child,
    TargetPlatform platform = TargetPlatform.windows,
  }) async {
    channels(t, platform: platform);
    const native = PlatformChannel();
    final host = EffectHost(native, observeSystemEvents: false);
    addTearDown(host.dispose);
    await t.pumpWidget(
      MaterialApp(
        theme: keevaTheme(brightness: Brightness.light)
            .copyWith(platform: platform),
        home: Scaffold(
          body: NativeMenuHost(
            host: host,
            platform: native,
            contextForMenu: () => const NativeMenuContext(window: 'main'),
            onCommand: (action) async => actions.add(action),
            child:
                child ?? const Focus(autofocus: true, child: SizedBox.expand()),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> shortcut(
    WidgetTester t,
    LogicalKeyboardKey key, {
    bool shift = false,
    bool alt = false,
  }) async {
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    if (shift) await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    if (alt) await t.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await t.sendKeyEvent(key);
    if (alt) await t.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    if (shift) await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pumpAndSettle();
  }

  testWidgets('Windows 发布常驻菜单引用但不调用系统菜单栏', (t) async {
    api.menuItems = [item(MenuItemActionView.appSettings)];
    resolve(MenuItemActionView.appSettings);
    await mount(t);
    final status = calls.where((c) => c.method == 'setStatusItem').last;
    expect((status.arguments as Map)['actions'], [
      {
        'id': 'appSettings',
        'title': 'appSettings',
        'enabled': true,
        'reference': 'R-appSettings',
        'separatorBefore': false,
      },
    ]);
    expect(calls.where((c) => c.method == 'setMenuItems'), isEmpty);
    events.success({'event': 'menuSelected', 'item': 'R-appSettings'});
    await t.pumpAndSettle();
    expect(api.menuExecutions.single.reference, 'R-appSettings');
    expect(actions, [MenuItemActionView.appSettings]);
  });

  testWidgets('仅可见性变化也重发 macOS 菜单', (t) async {
    api.menuItems = [item(MenuItemActionView.save)];
    await mount(t, platform: TargetPlatform.macOS);
    final before = calls.where((call) => call.method == 'setMenuItems').length;
    api.menuItems = [item(MenuItemActionView.save, visible: false)];
    events.success({'event': 'menuSelected', 'item': 'menuOpened'});
    await t.pumpAndSettle();
    final published = calls.where((call) => call.method == 'setMenuItems');
    expect(published.length, before + 1);
    expect((published.last.arguments as Map)['items'], [
      {'id': 'save', 'enabled': true, 'visible': false, 'reference': 'R-save'},
    ]);
  });

  testWidgets('Windows 快捷键每次读取最新引用并只执行一次', (t) async {
    const shortcuts = [
      (LogicalKeyboardKey.comma, false, false, MenuItemActionView.appSettings),
      (LogicalKeyboardKey.keyN, true, false, MenuItemActionView.newVault),
      (LogicalKeyboardKey.keyO, false, false, MenuItemActionView.openVault),
      (LogicalKeyboardKey.keyW, false, false, MenuItemActionView.closeWindow),
      (LogicalKeyboardKey.keyQ, false, false, MenuItemActionView.quit),
      (LogicalKeyboardKey.keyL, false, false, MenuItemActionView.lock),
      (LogicalKeyboardKey.keyN, false, false, MenuItemActionView.newEntry),
      (LogicalKeyboardKey.keyE, false, false, MenuItemActionView.editEntry),
      (LogicalKeyboardKey.keyS, false, false, MenuItemActionView.save),
      (LogicalKeyboardKey.keyF, false, false, MenuItemActionView.search),
      (LogicalKeyboardKey.keyS, false, true, MenuItemActionView.toggleSidebar),
      (LogicalKeyboardKey.keyZ, false, false, MenuItemActionView.undo),
      (LogicalKeyboardKey.keyZ, true, false, MenuItemActionView.redo),
      (LogicalKeyboardKey.keyY, false, false, MenuItemActionView.redo),
    ];
    await mount(t);
    for (final (key, shift, alt, action) in shortcuts) {
      api.menuItems = [item(action)];
      resolve(action);
      final before = api.menuExecutions.length;
      await shortcut(t, key, shift: shift, alt: alt);
      expect(api.menuExecutions.length, before + 1, reason: action.name);
      expect(api.menuExecutions.last.reference, 'R-${action.name}');
    }
    expect(calls.where((c) => c.method == 'setMenuItems'), isEmpty);
  });

  testWidgets('禁用与过期命令接受 Rust 拒绝，不派发页面动作', (t) async {
    api.menuItems = [item(MenuItemActionView.newEntry, enabled: false)];
    await mount(t);
    await shortcut(t, LogicalKeyboardKey.keyN);
    expect(actions, isEmpty);
    expect(api.menuExecutions.single.reference, 'R-newEntry');
    events.success({'event': 'menuSelected', 'item': 'R-stale'});
    await t.pumpAndSettle();
    expect(api.menuExecutions.last.reference, 'R-stale');
    expect(actions, isEmpty);
  });

  testWidgets('文本历史和光标快捷键不执行工作区历史', (t) async {
    api.menuItems = [
      item(MenuItemActionView.undo),
      item(MenuItemActionView.redo),
    ];
    resolve(MenuItemActionView.undo);
    resolve(MenuItemActionView.redo);
    final controller = TextEditingController();
    final history = UndoHistoryController();
    addTearDown(controller.dispose);
    addTearDown(history.dispose);
    await mount(
      t,
      child: TextField(
        controller: controller,
        undoController: history,
        autofocus: true,
      ),
    );
    await t.enterText(find.byType(EditableText), 'a');
    await t.pump(const Duration(milliseconds: 600));
    await t.enterText(find.byType(EditableText), 'atlas');
    await t.pump(const Duration(milliseconds: 600));
    expect(history.value.canUndo, isTrue);
    await shortcut(t, LogicalKeyboardKey.keyZ);
    expect(controller.text, 'a');
    await shortcut(t, LogicalKeyboardKey.keyZ, shift: true);
    expect(controller.text, 'atlas');
    await shortcut(t, LogicalKeyboardKey.keyZ);
    expect(controller.text, 'a');
    await shortcut(t, LogicalKeyboardKey.keyY);
    expect(controller.text, 'atlas');
    final selection = controller.selection;
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pumpAndSettle();
    expect(controller.selection.baseOffset, lessThan(selection.baseOffset));
    expect(api.menuExecutions, isEmpty);
    expect(api.undoRequests, isEmpty);
  });

  testWidgets('嵌套草稿让出保存快捷键，只提交一次', (t) async {
    channels(t);
    api.menuItems = [item(MenuItemActionView.newEntry)];
    resolve(MenuItemActionView.newEntry);
    await mountWorkspace(t, api, inputPlatform: TargetPlatform.windows);
    await tapWorkspace(t, 'entry-synthetic');
    await shortcut(t, LogicalKeyboardKey.keyN);
    expect(api.began, hasLength(1));
    final title = find.descendant(
      of: workspaceKey('workspace-draft-title'),
      matching: find.byType(EditableText),
    );
    await t.enterText(title, 'Synthetic title');
    await t.pumpAndSettle();
    api.menuItems = [item(MenuItemActionView.save)];
    resolve(MenuItemActionView.save);
    api.saveReply = (_) async => const ReplyView(
      changed: false,
      effects: [],
      events: [
        EventView.save(
          event: SaveEventView.failed(issue: DraftSaveIssueView.writeFailed),
        ),
      ],
    );
    await shortcut(t, LogicalKeyboardKey.keyS);
    expect(api.menuExecutions.map((e) => e.reference), [
      'R-newEntry',
      'R-save',
    ]);
    expect(api.saved, hasLength(1));
  });

  Future<void> mountStandalone(WidgetTester t, TargetPlatform platform) async {
    channels(t, platform: platform);
    t.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(1280, 800);
    addTearDown(t.view.reset);
    api.phase = AccessPhase.unlocked;
    api.undoAvailable = true;
    final host = EffectHost(
      const PlatformChannel(),
      observeSystemEvents: false,
    );
    addTearDown(host.dispose);
    await t.pumpWidget(
      MaterialApp(
        theme: keevaTheme(brightness: Brightness.light)
            .copyWith(platform: platform),
        home: Workspace(host: host, onLock: () {}),
      ),
    );
    await t.pumpAndSettle();
    await tapWorkspace(t, 'entry-synthetic');
  }

  for (final platform in [TargetPlatform.windows, TargetPlatform.android]) {
    testWidgets('$platform 独立工作区保留查找快捷键', (t) async {
      await mountStandalone(t, platform);
      await shortcut(t, LogicalKeyboardKey.keyF);
      final search = find.descendant(
        of: workspaceKey('workspace-search'),
        matching: find.byType(EditableText),
      );
      expect(t.widget<EditableText>(search).focusNode.hasFocus, isTrue);
      expect(api.menuExecutions, isEmpty);
    });

    testWidgets('$platform 独立工作区保留历史快捷键', (t) async {
      await mountStandalone(t, platform);
      await shortcut(t, LogicalKeyboardKey.keyZ);
      await shortcut(t, LogicalKeyboardKey.keyY);
      expect(api.undoRequests, hasLength(2));
      expect(api.menuExecutions, isEmpty);
    });
  }

  testWidgets('嵌套工作区让出查找与历史快捷键', (t) async {
    channels(t);
    api.undoAvailable = true;
    api.menuItems = [
      item(MenuItemActionView.search),
      item(MenuItemActionView.undo),
      item(MenuItemActionView.redo),
    ];
    for (final action in [
      MenuItemActionView.search,
      MenuItemActionView.undo,
      MenuItemActionView.redo,
    ]) {
      resolve(action);
    }
    await mountWorkspace(t, api, inputPlatform: TargetPlatform.windows);
    await tapWorkspace(t, 'entry-synthetic');
    await shortcut(t, LogicalKeyboardKey.keyZ);
    expect(api.menuExecutions.map((e) => e.reference), ['R-undo']);
    await shortcut(t, LogicalKeyboardKey.keyY);
    expect(api.menuExecutions.map((e) => e.reference), ['R-undo', 'R-redo']);
    await shortcut(t, LogicalKeyboardKey.keyF);
    expect(api.menuExecutions.map((e) => e.reference), [
      'R-undo',
      'R-redo',
      'R-search',
    ]);
  });

  testWidgets('Windows 支持 Ctrl+Backspace 回收条目并在输入焦点时让出', (t) async {
    api.menuItems = [item(MenuItemActionView.recycleEntry)];
    resolve(MenuItemActionView.recycleEntry);
    final controller = TextEditingController(text: 'hello');
    final focusNode = FocusNode();
    addTearDown(() {
      controller.dispose();
      focusNode.dispose();
    });
    await mount(
      t,
      child: Focus(
        autofocus: true,
        child: Center(
          child: EditableText(
            controller: controller,
            focusNode: focusNode,
            style: const TextStyle(color: Color(0xFF000000)),
            cursorColor: const Color(0xFF000000),
            backgroundCursorColor: const Color(0xFFCCCCCC),
          ),
        ),
      ),
    );
    await shortcut(t, LogicalKeyboardKey.backspace);
    expect(actions, [MenuItemActionView.recycleEntry]);

    focusNode.requestFocus();
    await t.pump();
    await shortcut(t, LogicalKeyboardKey.backspace);
    expect(actions, [MenuItemActionView.recycleEntry]);
  });

  test('Windows 屏幕截屏权限错误文案不提示 macOS 屏幕录制设置', () {
    final winCopy = totpSetupErrorText(
      TotpSetupErrorView.screenPermissionDenied,
      TotpSetupSourceView.screenCapture,
      TargetPlatform.windows,
    );
    final macCopy = totpSetupErrorText(
      TotpSetupErrorView.screenPermissionDenied,
      TotpSetupSourceView.screenCapture,
      TargetPlatform.macOS,
    );
    expect(winCopy, isNot(contains('屏幕录制权限')));
    expect(macCopy, contains('屏幕录制权限'));
  });
}
