import 'dart:async';
import 'dart:ui' show Tristate;

import 'package:flutter/services.dart' show LogicalKeyboardKey, TextInputAction;
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/src/rust/api/session.dart';
import 'package:keelune/src/rust/api/workspace.dart';
import 'package:keelune/src/rust/api/workspace_save.dart';
import 'package:keelune/src/rust/frb_generated.dart';
import 'package:material_ui/material_ui.dart' show EditableText, Size;

import 'support/structure_fixture.dart';
import 'support/workspace_harness.dart';

Future<void> edit(WidgetTester tester, String field, String text) async {
  final target = find.descendant(
    of: workspaceKey(field),
    matching: find.byType(EditableText),
  );
  await tester.ensureVisible(target);
  await tester.enterText(target, text);
  await tester.pumpAndSettle();
}

class _SettingsFixture extends WorkspaceStructureFixture {
  Future<void>? saveBarrier;

  @override
  void resetStructure() {
    super.resetStructure();
    saveBarrier = null;
  }

  @override
  Future<ReplyView> crateApiWorkspaceSaveWorkspaceSaveLibrarySettings({
    required String session,
    required BigInt reference,
    required bool confirmed,
  }) async {
    await saveBarrier;
    return super.crateApiWorkspaceSaveWorkspaceSaveLibrarySettings(
      session: session,
      reference: reference,
      confirmed: confirmed,
    );
  }
}

void main() {
  final api = _SettingsFixture();
  RustLib.initMock(api: api);
  setUp(api.resetStructure);

  testWidgets('手机缩减历史须确认，取消保留表单修改', (tester) async {
    await mountWorkspace(tester, api, size: const Size(390, 844));
    await tapWorkspace(tester, 'workspace-drawer');
    await tapWorkspace(tester, 'workspace-library-info');
    await tapWorkspace(tester, 'workspace-library-settings');
    await edit(tester, 'library-settings-history-count', '1');
    await tapWorkspace(tester, 'library-settings-save');
    expect(find.text('将永久删除 2 个条目的 3 个版本。'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(api.settingsCommits, isEmpty);
    expect(api.settingsCancelled, [BigInt.from(85)]);
    await tapWorkspace(tester, 'library-settings-save');
    expect(api.settingsEdits.last.historyMaxItems, 1);
    await tester.tap(find.text('删除并保存'));
    await tester.pumpAndSettle();
    expect(api.settingsCommits, [(BigInt.from(85), true)]);
    expect(find.text('已保存库设置'), findsOneWidget);
  });

  testWidgets('读回未定时用同一命令核对，不重新预览', (tester) async {
    api.nextSettingsIssue = DraftSaveIssueView.readbackUnavailable;
    await mountWorkspace(tester, api);
    await tapWorkspace(tester, 'workspace-library-info');
    await tapWorkspace(tester, 'workspace-library-settings');
    await edit(tester, 'library-settings-name', '合成库');
    await tapWorkspace(tester, 'library-settings-save');
    expect(find.text('重新核对'), findsOneWidget);
    await tapWorkspace(tester, 'library-settings-save');
    expect(api.settingsEdits.single.name, '合成库');
    expect(api.settingsCommits, [
      (BigInt.from(85), false),
      (BigInt.from(85), true),
    ]);
    expect(find.text('已保存库设置'), findsOneWidget);
  });

  testWidgets('关闭再打开会核对原设置保存，不取消也不重新预览', (tester) async {
    api.nextSettingsIssue = DraftSaveIssueView.readbackUnavailable;
    await mountWorkspace(tester, api);
    await tapWorkspace(tester, 'workspace-library-info');
    await tapWorkspace(tester, 'workspace-library-settings');
    await edit(tester, 'library-settings-name', '合成库');
    await tapWorkspace(tester, 'library-settings-save');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(workspaceKey('library-settings-name'), findsNothing);
    expect(api.settingsCancelled, isEmpty);
    await tapWorkspace(tester, 'workspace-library-info');
    await tapWorkspace(tester, 'workspace-library-settings');
    await tapWorkspace(tester, 'library-settings-save');
    expect(api.settingsEdits.single.name, '合成库');
    expect(api.settingsCommits, [
      (BigInt.from(85), false),
      (BigInt.from(85), true),
    ]);
  });

  testWidgets('取消放弃确认后保留未提交的库名', (tester) async {
    await mountWorkspace(tester, api);
    await tapWorkspace(tester, 'workspace-library-info');
    await tapWorkspace(tester, 'workspace-library-settings');
    await edit(tester, 'library-settings-name', '合成库');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(workspaceKey('library-settings-name'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tapWorkspace(tester, 'library-settings-save');
    expect(api.settingsEdits.single.name, '合成库');
  });

  testWidgets('库设置保存期间关闭按钮不可用', (tester) async {
    final barrier = Completer<void>();
    api.saveBarrier = barrier.future;
    final semantics = tester.ensureSemantics();
    await mountWorkspace(tester, api);
    await tapWorkspace(tester, 'workspace-library-info');
    await tapWorkspace(tester, 'workspace-library-settings');
    await edit(tester, 'library-settings-name', '合成库');
    await tester.tap(workspaceKey('library-settings-save'));
    await tester.pump();
    final close = find.semantics.byLabel('关闭');
    final enabled = close.evaluate().single.flagsCollection.isEnabled;
    semantics.dispose();
    expect(enabled, Tristate.isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(workspaceKey('library-settings-name'), findsOneWidget);
    barrier.complete();
    await tester.pumpAndSettle();
    expect(api.settingsCommits, [(BigInt.from(85), false)]);
  });

  testWidgets('库设置聚焦库名，提交输入推进到历史上限', (tester) async {
    await mountWorkspace(tester, api);
    await tapWorkspace(tester, 'workspace-library-info');
    await tapWorkspace(tester, 'workspace-library-settings');
    EditableText field(String key) => tester.widget<EditableText>(
      find.descendant(
        of: workspaceKey(key),
        matching: find.byType(EditableText),
      ),
    );
    expect(field('library-settings-name').focusNode.hasFocus, isTrue);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(field('library-settings-history-count').focusNode.hasFocus, isTrue);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(field('library-settings-history-size').focusNode.hasFocus, isTrue);
    expect(api.settingsEdits, isEmpty);
  });

  testWidgets('只读库不显示当前库设置入口', (tester) async {
    api.workspaceWriteRestriction =
        WriteRestrictionView.safePublicationUnavailable;
    await mountWorkspace(tester, api);
    await tapWorkspace(tester, 'workspace-library-info');
    expect(workspaceKey('workspace-library-settings'), findsNothing);
  });
}
