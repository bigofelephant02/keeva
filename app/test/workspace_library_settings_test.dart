import 'package:flutter_test/flutter_test.dart';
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

void main() {
  final api = WorkspaceStructureFixture();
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

  testWidgets('只读库不显示当前库设置入口', (tester) async {
    api.workspaceWriteRestriction =
        WriteRestrictionView.safePublicationUnavailable;
    await mountWorkspace(tester, api);
    await tapWorkspace(tester, 'workspace-library-info');
    expect(workspaceKey('workspace-library-settings'), findsNothing);
  });
}
