import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart'
    show LogicalKeyboardKey, MethodCall, MethodChannel, MissingPluginException;
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/pages/app_shell.dart';
import 'package:keelune/pages/native_menu.dart';
import 'package:keelune/src/rust/api/access.dart';
import 'package:keelune/src/rust/api/menu.dart';
import 'package:keelune/src/rust/api/session.dart';
import 'package:keelune/src/rust/api/workspace.dart';
import 'package:keelune/src/rust/api/workspace_structure.dart';
import 'package:keelune/src/rust/frb_generated.dart';
import 'package:material_ui/material_ui.dart';

import 'support/access_fixture.dart';
import 'support/structure_fixture.dart';
import 'support/workspace_fixture.dart';
import 'support/workspace_harness.dart';

void main() {
  final api = WorkspaceStructureFixture();
  RustLib.initMock(api: api);
  setUp(api.resetStructure);
  const channel = MethodChannel('keelune/platform');
  late List<Map<Object?, Object?>> reports;
  late MockStreamHandlerEventSink events;
  late List<MethodCall> calls;

  Future<void> setupMenu(
    WidgetTester t, {
    TargetPlatform platform = TargetPlatform.macOS,
    bool windowUnavailable = false,
    Completer<void>? savePanel,
  }) async {
    debugDefaultTargetPlatformOverride = platform;
    reports = [];
    calls = [];
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
      calls.add(call);
      if (windowUnavailable && call.method == 'openWindow') {
        throw MissingPluginException();
      }
      if (call.method == 'setMenuItems') reports.add(call.arguments as Map);
      if (call.method == 'pickSaveFile') {
        await savePanel?.future;
        return {
          'token': 'grant-new',
          'displayName': 'New.kdbx',
          'directory': '/synthetic',
        };
      }
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      debugDefaultTargetPlatformOverride = null;
    });
    await mountWorkspace(
      t,
      api,
      inputPlatform: platform,
      onNativeEvents: (sink) => events = sink,
    );
  }

  Future<void> select(WidgetTester t, String reference) async {
    events.success({'event': 'menuSelected', 'item': reference});
    await t.pumpAndSettle();
  }

  Future<String> openItem(WidgetTester t, String id) async {
    await select(t, 'menuOpened');
    final items = (reports.last['items'] as List).cast<Map>();
    return items.singleWhere((item) => item['id'] == id)['reference'] as String;
  }

  Finder field(String key) => find.descendant(
    of: workspaceKey(key),
    matching: find.byType(EditableText),
  );

  testWidgets('菜单原样发布 Rust 引用，设置入口传入当前库分类', (t) async {
    api.menuItems = const [
      BoundMenuItemView(id: 'appSettings', enabled: true, reference: 'R-41'),
      BoundMenuItemView(id: 'vaultSettings', enabled: true, reference: 'R-16'),
    ];
    api.menuResults['R-41'] = () =>
        const MenuResultView(action: 'appSettings', reply: unchanged);
    api.menuResults['R-16'] = () =>
        const MenuResultView(action: 'vaultSettings', reply: unchanged);
    await setupMenu(t);
    await tapWorkspace(t, 'workspace-settings');
    await select(t, await openItem(t, 'appSettings'));
    await select(t, await openItem(t, 'vaultSettings'));
    expect(reports.last['items'], [
      {'id': 'appSettings', 'enabled': true, 'reference': 'R-41'},
      {'id': 'vaultSettings', 'enabled': true, 'reference': 'R-16'},
    ]);
    expect(api.menuExecutions.map((e) => e.reference), ['R-41', 'R-16']);
    const window = {'main': 'settingsMain', 'id': 'settings', 'title': '设置'};
    expect(
      calls.where((c) => c.method == 'openWindow').map((c) => c.arguments),
      [
        window,
        window,
        {...window, 'argument': 'vault-general'},
      ],
    );
  });

  testWidgets('排序菜单不阻塞设置，设置命令先关闭浮层', (t) async {
    api.menuItems = const [
      BoundMenuItemView(
        id: 'appSettings',
        enabled: true,
        reference: 'R-settings',
      ),
    ];
    api.menuResults['R-settings'] = () =>
        const MenuResultView(action: 'appSettings', reply: unchanged);
    await setupMenu(t);
    await tapWorkspace(t, 'workspace-sort');
    await select(t, 'menuOpened');
    expect(api.menuContexts.last.modal, isFalse);
    final focus = FocusManager.instance.primaryFocus!.context!;
    final menu = MenuController.maybeOf(focus)!;
    expect(menu.isOpen, isTrue);
    await select(t, 'R-settings');
    expect(menu.isOpen, isFalse);
    expect(calls.where((c) => c.method == 'openWindow').single.arguments, {
      'main': 'settingsMain',
      'id': 'settings',
      'title': '设置',
    });
  });

  for (final platform in [TargetPlatform.windows, TargetPlatform.linux]) {
    testWidgets('$platform 保留工作区设置入口', (t) async {
      await setupMenu(t, platform: platform);
      await tapWorkspace(t, 'workspace-settings');
      expect(calls.where((c) => c.method == 'openWindow').single.arguments, {
        'main': 'settingsMain',
        'id': 'settings',
        'title': '设置',
      });
      expect(api.menuContexts, isEmpty);
      expect(reports, isEmpty);
    });
  }

  testWidgets('桌面窗口端口缺失时报告失败，保留工作区', (t) async {
    await setupMenu(
      t,
      platform: TargetPlatform.windows,
      windowUnavailable: true,
    );
    await tapWorkspace(t, 'workspace-settings');
    expect(find.text('此平台暂不支持设置窗口'), findsOneWidget);
    expect(workspaceKey('entry-synthetic').hitTestable(), findsOneWidget);
  });

  testWidgets('隐藏的 macOS 窗口收到锁定后立即排帧', (t) async {
    await setupMenu(t);
    final host = t.widget<AppShell>(find.byType(AppShell)).host;
    addTearDown(() {
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    expect(t.binding.framesEnabled, isFalse);
    await host.run(api.crateApiSessionLock());
    expect(t.binding.hasScheduledFrame, isTrue);
    await t.pump();
    expect(workspaceKey('entry-synthetic'), findsNothing);
  });

  testWidgets('移动端锁定时移除当前设置页', (t) async {
    await setupMenu(t, platform: TargetPlatform.iOS);
    final host = t.widget<AppShell>(find.byType(AppShell)).host;
    await tapWorkspace(t, 'workspace-settings');
    expect(workspaceKey('settings-return'), findsOneWidget);
    expect(calls.where((c) => c.method == 'openWindow'), isEmpty);
    await host.run(api.crateApiSessionLock());
    await t.pumpAndSettle();
    expect(workspaceKey('settings-return'), findsNothing);
    expect(workspaceKey('password'), findsOneWidget);
  });

  testWidgets('旧条目引用携带新选择，新引用编辑当前条目', (t) async {
    api.menuItems = const [
      BoundMenuItemView(id: 'editEntry', enabled: true, reference: 'R-17'),
    ];
    await setupMenu(t);
    await tapWorkspace(t, 'group-work');
    await tapWorkspace(t, 'entry-synthetic');
    final old = await openItem(t, 'editEntry');
    final initial = api.menuContexts.last;
    expect(
      (initial.window, initial.session, initial.entry, initial.group),
      ('main', 'fixture-session', 'synthetic', 'work'),
    );
    await tapWorkspace(t, 'entry-aurora');
    await select(t, old);
    expect(api.menuExecutions.single.reference, 'R-17');
    expect(api.menuExecutions.single.context.entry, 'aurora');
    expect(api.began, isEmpty);
    api.menuItems = const [
      BoundMenuItemView(id: 'editEntry', enabled: true, reference: 'R-74'),
    ];
    api.menuResults['R-74'] = () =>
        const MenuResultView(action: 'editEntry', reply: unchanged);
    await select(t, await openItem(t, 'editEntry'));
    expect(api.began.single.entryId, 'aurora');
    expect(workspaceKey('workspace-draft-editor'), findsOneWidget);
  });

  testWidgets('回收站菜单带回当前范围与选择', (t) async {
    api.initialWorkspaceScope = const BrowseScopeView(
      kind: ScopeKindView.recycle,
    );
    api.browseReply = (_) =>
        workspacePage(entries: [recycledWorkspaceEntry], inRecycle: true);
    await setupMenu(t);
    await tapWorkspace(t, 'entry-${recycledWorkspaceEntry.id}');
    await select(t, 'menuOpened');
    final context = api.menuContexts.last;
    expect(context.inRecycle, isTrue);
    expect(context.entry, recycledWorkspaceEntry.id);
  });

  testWidgets('无帧时合并原生菜单刷新', (t) async {
    await setupMenu(t);
    final menu = t.state<NativeMenuHostState>(find.byType(NativeMenuHost));
    reports.clear();
    menu.queueRefresh();
    menu.queueRefresh();
    await t.idle();
    expect(reports, hasLength(1));
  });

  testWidgets('无帧时同步其他窗口的锁定状态，随后打开生成器', (t) async {
    await setupMenu(t);
    expect(api.menuContexts.last.session, isNotNull);
    reports.clear();
    api.phase = AccessPhase.locked;
    api.menuItems = const [
      BoundMenuItemView(id: 'generator', enabled: true, reference: 'R-24'),
    ];
    api.menuResults['R-24'] = () => const MenuResultView(
      action: 'generator',
      reply: ReplyView(
        changed: false,
        effects: [EffectView.activateWindow()],
        events: [],
      ),
    );
    events.success({'event': 'stateChanged'});
    await t.idle();
    expect(reports, isNotEmpty);
    expect(api.menuContexts.last.session, isNull);
    final item = (reports.last['items'] as List).cast<Map>().single;
    expect(item['enabled'], isTrue);
    events.success({'event': 'menuSelected', 'item': item['reference']});
    await t.idle();
    expect(calls.where((c) => c.method == 'activateWindow'), hasLength(1));
    expect(api.menuExecutions.single.context.session, isNull);
    await t.pumpAndSettle();
    expect(workspaceKey('generator-close').hitTestable(), findsOneWidget);
  });

  testWidgets('前台生成器阻止后台命令，锁定后释放面板和选择', (t) async {
    api.menuItems = const [
      BoundMenuItemView(id: 'generator', enabled: true, reference: 'R-34'),
      BoundMenuItemView(id: 'editEntry', enabled: true, reference: 'R-63'),
    ];
    api.menuResults['R-34'] = () =>
        const MenuResultView(action: 'generator', reply: unchanged);
    await setupMenu(t);
    await tapWorkspace(t, 'entry-synthetic');
    final old = await openItem(t, 'editEntry');
    await select(t, await openItem(t, 'generator'));
    expect(workspaceKey('generator-close').hitTestable(), findsOneWidget);
    await select(t, old);
    expect(api.menuExecutions.last.context.modal, isTrue);
    expect(api.began, isEmpty);
    final host = t.widget<AppShell>(find.byType(AppShell)).host;
    await host.run(api.crateApiSessionLock());
    await t.idle();
    expect(api.menuContexts.last.modal, isFalse);
    expect(api.menuContexts.last.session, isNull);
    await t.pumpAndSettle();
    expect(workspaceKey('generator-close'), findsNothing);
    expect(workspaceKey('password'), findsOneWidget);
    await select(t, old);
    final locked = api.menuExecutions.last.context;
    expect(
      (locked.modal, locked.session, locked.entry, locked.group),
      (false, null, null, null),
    );
    expect(api.began, isEmpty);
  });

  testWidgets('新建密码库接收锁定结果，创建后清除工作区和表单', (t) async {
    api.menuItems = const [
      BoundMenuItemView(id: 'newVault', enabled: true, reference: 'R-65'),
    ];
    api.menuResults['R-65'] = () {
      api.phase = AccessPhase.locked;
      return const MenuResultView(
        action: 'newVault',
        reply: ReplyView(
          changed: true,
          effects: [],
          events: [EventView.locked(reason: LockReasonView.switched)],
        ),
      );
    };
    final savePanel = Completer<void>();
    await setupMenu(t, savePanel: savePanel);
    await tapWorkspace(t, 'entry-synthetic');
    await select(t, await openItem(t, 'newVault'));
    expect(workspaceKey('entry-synthetic'), findsNothing);
    expect(workspaceKey('create-name'), findsOneWidget);
    await t.enterText(workspaceKey('create-name'), 'New');
    await t.enterText(workspaceKey('create-password'), 'synthetic');
    await t.enterText(workspaceKey('create-confirm'), 'synthetic');
    await t.tap(workspaceKey('create-submit'));
    await t.pump();
    events.success({'event': 'menuSelected', 'item': 'menuOpened'});
    await t.pump();
    expect(api.menuContexts.last.busy, isTrue);
    savePanel.complete();
    await t.pumpAndSettle();
    expect(api.created.last, ('grant-new', 'New'));
    expect(workspaceKey('create-password'), findsNothing);
    expect(workspaceKey('password'), findsOneWidget);
    expect(
      t.widget<EditableText>(field('password')).controller.text.isEmpty,
      isTrue,
    );
    await select(t, 'menuOpened');
    expect(api.menuContexts.last.busy, isFalse);
    expect(
      (api.menuContexts.last.session, api.menuContexts.last.entry),
      (null, null),
    );
  });

  testWidgets('安全输入框选区禁止拷贝和剪切', (t) async {
    api.menuItems = const [
      BoundMenuItemView(id: 'lock', enabled: true, reference: 'R-45'),
    ];
    api.menuResults['R-45'] = () =>
        MenuResultView(reply: api.crateApiSessionLock());
    await setupMenu(t);
    await select(t, await openItem(t, 'lock'));
    final password = field('password');
    await t.enterText(password, 'synthetic');
    final input = t.widget<EditableText>(password);
    input.controller.selection = const TextSelection(
      baseOffset: 0,
      extentOffset: 4,
    );
    await select(t, 'menuOpened');
    final context = api.menuContexts.last;
    expect(context.focus, isNotNull);
    expect(context.textActions, contains('delete'));
    expect(context.textActions, isNot(contains('copy')));
    expect(context.textActions, isNot(contains('cut')));
  });

  testWidgets('文本撤销和重做只修改当前字段，离开字段后拒绝旧引用', (t) async {
    api.undoAvailable = true;
    api.menuItems = const [
      BoundMenuItemView(id: 'undo', enabled: true, reference: 'R-31'),
      BoundMenuItemView(id: 'redo', enabled: true, reference: 'R-88'),
    ];
    api.menuResults['R-31'] = () =>
        const MenuResultView(action: 'textUndo', reply: unchanged);
    api.menuResults['R-88'] = () =>
        const MenuResultView(action: 'textRedo', reply: unchanged);
    await setupMenu(t);
    final search = field('workspace-search');
    await t.enterText(search, 'a');
    await t.pump(const Duration(milliseconds: 600));
    await t.enterText(search, 'atlas');
    await t.pump(const Duration(milliseconds: 600));
    final undo = await openItem(t, 'undo');
    expect(api.menuContexts.last.textActions, contains('undo'));
    await select(t, undo);
    final input = t.widget<EditableText>(search);
    expect(input.controller.text, 'a');
    await select(t, await openItem(t, 'redo'));
    expect(input.controller.text, 'atlas');
    api.menuItems = const [
      BoundMenuItemView(id: 'undo', enabled: true, reference: 'R-52'),
    ];
    final old = await openItem(t, 'undo');
    expect(api.menuContexts.last.focus, isNotNull);
    input.focusNode.unfocus();
    await t.pumpAndSettle();
    await select(t, old);
    expect(api.menuExecutions.last.reference, old);
    expect(api.menuExecutions.last.context.focus, isNull);
    expect(api.undoRequests, isEmpty);
    // AppKit sends the bound reference for Command-Z. A Flutter key event
    // cannot execute structure history independently of that reference.
    await tapWorkspace(t, 'entry-aurora');
    await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await t.pumpAndSettle();
    expect(api.undoRequests, isEmpty);
    api.menuItems = const [
      BoundMenuItemView(id: 'undo', enabled: true, reference: 'R-96'),
    ];
    api.menuResults['R-96'] = () =>
        const MenuResultView(action: 'undo', reply: unchanged);
    await select(t, await openItem(t, 'undo'));
    expect(api.undoRequests.single, (
      BigInt.from(84),
      StructureUndoDirectionView.undo,
    ));
  });
}
