import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart'
    show MethodCall, MethodChannel, MissingPluginException;
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/pages/app_shell.dart';
import 'package:keelune/src/rust/api/access.dart';
import 'package:keelune/src/rust/api/workspace_structure.dart';
import 'package:keelune/src/rust/frb_generated.dart';
import 'package:material_ui/material_ui.dart';

import 'support/structure_fixture.dart';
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
      onNativeEvents: (sink) {
        events = sink;
      },
    );
  }

  Future<void> selectMenuItem(WidgetTester t, String item) async {
    events.success({'event': 'menuSelected', 'item': item});
    await t.pumpAndSettle();
  }

  for (final platform in [
    TargetPlatform.macOS,
    TargetPlatform.windows,
    TargetPlatform.linux,
  ]) {
    testWidgets('$platform 菜单和工作区设置入口请求同一个原生窗口', (t) async {
      await setupMenu(t, platform: platform);
      await tapWorkspace(t, 'workspace-settings');
      await selectMenuItem(t, 'appSettings');
      const window = {'main': 'settingsMain', 'id': 'settings', 'title': '设置'};
      expect(
        calls.where((c) => c.method == 'openWindow').map((c) => c.arguments),
        [window, window],
      );
      expect(workspaceKey('entry-synthetic').hitTestable(), findsOneWidget);
      expect(
        Navigator.canPop(t.element(workspaceKey('entry-synthetic'))),
        isFalse,
      );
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

  testWidgets('移动端重复请求只打开一个设置页，锁定时移除设置页', (t) async {
    await setupMenu(t, platform: TargetPlatform.iOS);
    final host = t.widget<AppShell>(find.byType(AppShell)).host;
    await tapWorkspace(t, 'workspace-settings');
    await selectMenuItem(t, 'appSettings');
    expect(workspaceKey('settings-return'), findsOneWidget);
    expect(calls.where((c) => c.method == 'openWindow'), isEmpty);
    api.phase = AccessPhase.locked;
    await host.notifyChanged();
    await t.pumpAndSettle();
    expect(workspaceKey('settings-return'), findsNothing);
    expect(workspaceKey('password'), findsOneWidget);
    expect(Navigator.canPop(t.element(workspaceKey('password'))), isFalse);
  });

  testWidgets('原生编辑菜单投影 Rust 撤销状态，点击复用同一命令', (t) async {
    await setupMenu(t);
    expect(reports.last, {'undo': false, 'redo': false});
    api.undoAvailable = true;
    await selectMenuItem(t, 'editMenuOpened');
    expect(reports.last, {'undo': true, 'redo': false});
    await selectMenuItem(t, 'undo');
    expect(api.undoRequests.single, (
      BigInt.from(84),
      StructureUndoDirectionView.undo,
    ));
    expect(reports.last, {'undo': false, 'redo': true});
    await selectMenuItem(t, 'redo');
    expect(api.undoRequests.last, (
      BigInt.from(84),
      StructureUndoDirectionView.redo,
    ));
    expect(reports.last, {'undo': true, 'redo': false});
  });

  testWidgets('文本焦点由组件撤销和重做，菜单状态根据文本历史刷新', (t) async {
    api.undoAvailable = true;
    await setupMenu(t);
    final text = find.descendant(
      of: workspaceKey('workspace-search'),
      matching: find.byType(EditableText),
    );
    await t.tap(text);
    await t.pumpAndSettle();
    expect(reports.last, {'undo': false, 'redo': false});
    await selectMenuItem(t, 'undo');
    expect(api.undoRequests, isEmpty);
    await t.enterText(text, 'a');
    await t.pump(const Duration(milliseconds: 600));
    await t.enterText(text, 'atlas');
    await t.pump(const Duration(milliseconds: 600));
    expect(reports.last, {'undo': true, 'redo': false});
    await selectMenuItem(t, 'undo');
    final editable = t.widget<EditableText>(text);
    expect(editable.controller.text, 'a');
    expect(api.undoRequests, isEmpty);
    expect(reports.last['redo'], true);
    await selectMenuItem(t, 'redo');
    expect(editable.controller.text, 'atlas');
    expect(api.undoRequests, isEmpty);
    editable.focusNode.unfocus();
    await t.pumpAndSettle();
    expect(reports.last, {'undo': true, 'redo': false});
  });
}
