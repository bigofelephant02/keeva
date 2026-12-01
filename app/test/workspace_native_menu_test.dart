import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart' show MethodCall, MethodChannel;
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
  late List<String> calls;

  Future<void> setupMenu(WidgetTester t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    reports = [];
    calls = [];
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
      calls.add(call.method);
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
      onNativeEvents: (sink) {
        events = sink;
      },
    );
  }

  Future<void> selectMenuItem(WidgetTester t, String item) async {
    events.success({'event': 'menuSelected', 'item': item});
    await t.pumpAndSettle();
  }

  testWidgets('桌面设置不重复入栈，锁定后不可返回旧工作区', (t) async {
    await setupMenu(t);
    final host = t.widget<AppShell>(find.byType(AppShell)).host;
    api.undoAvailable = true;
    await selectMenuItem(t, 'appSettings');
    expect(workspaceKey('settings-category-sidebar'), findsOneWidget);
    await selectMenuItem(t, 'appSettings');
    await selectMenuItem(t, 'undo');
    expect(api.undoRequests, isEmpty);
    await tapWorkspace(t, 'settings-return');
    expect(workspaceKey('entry-synthetic'), findsOneWidget);
    expect(calls, isNot(contains('openWindow')));
    await selectMenuItem(t, 'appSettings');
    api.phase = AccessPhase.locked;
    await host.notifyChanged();
    await t.pumpAndSettle();
    expect(workspaceKey('settings-return'), findsNothing);
    expect(workspaceKey('password'), findsOneWidget);
    expect(workspaceKey('entry-synthetic'), findsNothing);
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
