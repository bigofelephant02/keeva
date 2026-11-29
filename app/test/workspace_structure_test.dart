import 'package:material_ui/material_ui.dart' show Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/src/rust/api/workspace.dart';
import 'package:keelune/src/rust/api/workspace_structure.dart';
import 'package:keelune/src/rust/frb_generated.dart';

import 'support/structure_fixture.dart';
import 'support/workspace_harness.dart';

void main() {
  final api = WorkspaceStructureFixture();
  RustLib.initMock(api: api);
  setUp(api.resetStructure);

  testWidgets('手机从条目打开移动目标，取消时归还原命令', (t) async {
    await mountWorkspace(t, api, size: const Size(390, 844));
    await tapWorkspace(t, 'entry-synthetic');
    await tapWorkspace(t, 'workspace-entry-actions');
    await tapWorkspace(t, 'workspace-entry-move');
    expect(find.text('移动条目'), findsOneWidget);
    expect(find.text('工作'), findsOneWidget);
    await tapWorkspace(t, 'workspace-structure-cancel');
    expect(api.previews.single.object?.id, 'synthetic');
    expect(api.previews.single.kind, StructureIntentKindView.move);
    expect(api.cancelled, [BigInt.from(27)]);
    expect(workspaceKey('copy-Password'), findsOneWidget);
  });

  testWidgets('桌面移动条目提交 Rust 返回的目标和命令引用', (t) async {
    await mountWorkspace(t, api);
    await tapWorkspace(t, 'entry-synthetic');
    await tapWorkspace(t, 'workspace-entry-actions');
    await tapWorkspace(t, 'workspace-entry-move');
    await tapWorkspace(t, 'workspace-structure-target-work');
    await tapWorkspace(t, 'workspace-structure-select');
    expect(api.committed.single.reference, BigInt.from(27));
    expect(api.committed.single.decision.destination, 'work');
    expect(api.cancelled, isEmpty);
    expect(find.text('已移动'), findsOneWidget);
  });

  testWidgets('永久删除历史版本需要确认，并且只提交所选版本', (t) async {
    await mountWorkspace(t, api);
    await tapWorkspace(t, 'entry-synthetic');
    await tapWorkspace(t, 'workspace-history');
    await tapWorkspace(t, 'history-version-1');
    await tapWorkspace(t, 'workspace-history-actions');
    await tapWorkspace(t, 'workspace-history-delete');
    expect(api.deleted, isEmpty);
    expect(find.text('永久删除此历史版本？'), findsOneWidget);
    await t.tap(find.text('永久删除'));
    await t.pumpAndSettle();
    expect(api.deleted.single, ('synthetic', 'older', true));
    expect(workspaceKey('history-version-1'), findsNothing);
    expect(workspaceKey('history-version-0'), findsOneWidget);
  });

  testWidgets('移入回收站后，通知使用对应的 Rust 撤销引用', (t) async {
    await mountWorkspace(t, api, size: const Size(390, 844));
    await tapWorkspace(t, 'entry-synthetic');
    await tapWorkspace(t, 'workspace-entry-actions');
    await tapWorkspace(t, 'workspace-entry-remove');
    expect(workspaceKey('entry-synthetic'), findsNothing);
    await t.tap(find.text('撤销'));
    await t.pumpAndSettle();
    expect(api.undoRequests, [
      (BigInt.from(84), StructureUndoDirectionView.undo),
    ]);
    expect(workspaceKey('entry-synthetic'), findsOneWidget);
  });

  testWidgets('不支持条件发布时，整理和历史删除保持隐藏', (t) async {
    api.workspaceWriteRestriction =
        WriteRestrictionView.safePublicationUnavailable;
    await mountWorkspace(t, api);
    await tapWorkspace(t, 'entry-synthetic');
    expect(workspaceKey('workspace-new-group'), findsNothing);
    expect(workspaceKey('workspace-entry-actions'), findsNothing);
    await tapWorkspace(t, 'workspace-history');
    expect(workspaceKey('workspace-history-actions'), findsNothing);
  });
}
