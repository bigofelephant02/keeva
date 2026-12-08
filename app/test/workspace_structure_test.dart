import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:material_ui/material_ui.dart' show Size, Key, Text, Row;

import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kSecondaryMouseButton;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/src/rust/api/workspace.dart';
import 'package:keelune/src/rust/api/workspace_save.dart';
import 'package:keelune/src/rust/api/workspace_structure.dart';
import 'package:keelune/src/rust/frb_generated.dart';
import 'package:keelune/theme/theme.dart'
    show KBreakpoint, KSpace, KControlMetrics, KControlShared, KPopover;
import 'package:keelune/ui/ui.dart'
    show KButton, KConfirmation, KDialogShell, KGlassSurface, KMenuRow, KUi;

import 'support/structure_fixture.dart';
import 'support/workspace_fixture.dart';
import 'support/workspace_harness.dart';

class _StructureFixture extends WorkspaceStructureFixture {
  bool recycleEnabled = true;
  bool failDestination = false;

  @override
  StructureDestinationPageView
  crateApiWorkspaceStructureWorkspaceStructureDestinations({
    required String session,
    required BigInt reference,
    String? parent,
  }) {
    if (failDestination) {
      throw const StructureIssueView(
        kind: StructureIssueKindView.illegalDestination,
      );
    }
    return super.crateApiWorkspaceStructureWorkspaceStructureDestinations(
      session: session,
      reference: reference,
      parent: parent,
    );
  }

  @override
  LibrarySettingsView crateApiWorkspaceSaveWorkspaceLibrarySettings({
    required String session,
  }) => recycleEnabled
      ? super.crateApiWorkspaceSaveWorkspaceLibrarySettings(session: session)
      : const LibrarySettingsView(historyEnabled: true, recycleEnabled: false);

  @override
  StructurePreviewView crateApiWorkspaceStructureWorkspacePreviewStructure({
    required String session,
    required StructureIntentView intent,
  }) {
    final preview = super.crateApiWorkspaceStructureWorkspacePreviewStructure(
      session: session,
      intent: intent,
    );
    if (intent.kind != StructureIntentKindView.remove ||
        intent.object?.id != 'retired') {
      return preview;
    }
    return StructurePreviewView(
      reference: preview.reference,
      action: StructureActionView.deletePermanently,
      needsConfirmation: true,
      destination: StructureDestinationKindView.none,
      name: recycledWorkspaceEntry.title,
    );
  }
}

void main() {
  final api = _StructureFixture();
  RustLib.initMock(api: api);
  setUp(api.resetStructure);

  Future<void> rightClick(WidgetTester t, String key) async {
    final row = workspaceKey(key);
    await t.ensureVisible(row);
    await t.tap(
      row,
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await t.pumpAndSettle();
  }

  for (final size in [const Size(320, 844), const Size(1280, 800)]) {
    testWidgets('可写分组在 $size 的顶栏或浮动新建布局正确', (t) async {
      await mountWorkspace(t, api, size: size, textScale: 1.3);
      if (size.width == 320) await tapWorkspace(t, 'workspace-drawer');
      await tapWorkspace(t, 'group-work');
      final actions = t.getRect(workspaceKey('workspace-group-actions'));
      final create = t.getRect(workspaceKey('workspace-new-entry'));
      if (size.width >= KBreakpoint.medium) {
        expect(create.left - actions.right, KSpace.sm);
      } else {
        expect(create.bottom, greaterThan(actions.bottom));
        expect(create.right, lessThanOrEqualTo(size.width));
        expect(create.height, greaterThanOrEqualTo(KControlShared.fabHeight));
      }
    });
  }

  testWidgets('右键菜单用被点击条目，保留当前阅读，并复用移动预览', (t) async {
    await mountWorkspace(t, api);
    await tapWorkspace(t, 'entry-synthetic');
    await rightClick(t, 'entry-aurora');
    expect(api.previews, isEmpty);
    final move = workspaceKey('workspace-entry-move');
    final menu = find
        .ancestor(of: move, matching: find.byType(KGlassSurface))
        .first;
    expect(t.getSize(move).height, KPopover.contextRow);
    expect(t.getSize(menu).width, KPopover.contextWidth);
    await tapWorkspace(t, 'workspace-entry-move');
    expect(api.previews.single.object?.id, 'aurora');
    expect(api.previews.single.kind, StructureIntentKindView.move);
    await tapWorkspace(t, 'workspace-structure-cancel');
    await tapWorkspace(t, 'copy-Password');
    expect(api.copiedFields.single, ('synthetic', 'Password'));
    await tapWorkspace(t, 'workspace-entry-actions');
    await tapWorkspace(t, 'workspace-entry-move');
    expect(api.previews.last.object?.id, 'synthetic');
    expect(api.previews.last.kind, StructureIntentKindView.move);
  });

  testWidgets('关闭回收站后，条目和分组菜单显示永久删除', (t) async {
    api.recycleEnabled = false;
    addTearDown(() => api.recycleEnabled = true);
    api.browseReply = (_) => workspacePage(groups: workspaceRoot.children);
    await mountWorkspace(t, api);
    await rightClick(t, 'entry-synthetic');
    expect(find.text('永久删除…').hitTestable(), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    await rightClick(t, 'workspace-child-work');
    expect(find.text('永久删除…').hitTestable(), findsOneWidget);
    expect(api.previews, isEmpty);
    expect(api.committed, isEmpty);
  });

  testWidgets('分组右键同样把该分组引用交给 Rust', (t) async {
    api.browseReply = (_) => workspacePage(groups: workspaceRoot.children);
    await mountWorkspace(t, api);
    await rightClick(t, 'workspace-child-work');
    await t.tap(find.text('移动分组'));
    await t.pumpAndSettle();
    expect(api.previews.single.object?.kind, StructureObjectKindView.group);
    expect(api.previews.single.object?.id, 'work');
  });

  testWidgets('收起侧栏保留新建分组，输入名称后才可创建', (t) async {
    await mountWorkspace(t, api, size: const Size(1120, 760));
    expect(workspaceKey('workspace-vault-read-only'), findsNothing);
    expect(
      t.getCenter(workspaceKey('workspace-new-group')).dx,
      t.getCenter(workspaceKey('group-all')).dx,
    );
    await tapWorkspace(t, 'workspace-new-group');
    expect(
      t.widget<KDialogShell>(find.byType(KDialogShell)).showClose,
      isFalse,
    );
    final create = find.widgetWithText(KButton, '创建');
    expect(t.widget<KButton>(create).onPressed, isNull);
    expect(
      t.getTopLeft(create).dy -
          t.getBottomLeft(workspaceKey('workspace-structure-name')).dy,
      KSpace.lg,
    );
    await t.enterText(workspaceKey('workspace-structure-name'), '合成分组');
    await t.pumpAndSettle();
    await t.tap(create);
    await t.pumpAndSettle();
    expect(api.previews.single.kind, StructureIntentKindView.createGroup);
    expect(api.previews.single.name, '合成分组');
    expect(api.committed, hasLength(1));
  });

  testWidgets('永久删除前单独显示对象名称和后果', (t) async {
    api.initialWorkspaceScope = const BrowseScopeView(
      kind: ScopeKindView.recycle,
    );
    api.browseReply = (_) =>
        workspacePage(entries: [recycledWorkspaceEntry], inRecycle: true);
    await mountWorkspace(t, api);
    await rightClick(t, 'entry-retired');
    final remove = t.widget<KMenuRow>(workspaceKey('workspace-entry-remove'));
    expect(remove.label, '永久删除…');
    expect(remove.destructive, isTrue);
    await tapWorkspace(t, 'workspace-entry-remove');
    final confirm = t.widget<KConfirmation>(find.byType(KConfirmation));
    expect(confirm.title, '永久删除？');
    expect(confirm.subject, recycledWorkspaceEntry.title);
    expect(confirm.detail, contains('此操作无法撤销'));
    expect(api.committed, isEmpty);
    await t.tap(find.widgetWithText(KButton, '取消'));
    await t.pumpAndSettle();
    expect(api.cancelled, [BigInt.from(27)]);
  });

  testWidgets('永久删除确认框随左右安全区变化', (t) async {
    const size = Size(390, 844);
    api.initialWorkspaceScope = const BrowseScopeView(
      kind: ScopeKindView.recycle,
    );
    api.browseReply = (_) =>
        workspacePage(entries: [recycledWorkspaceEntry], inRecycle: true);
    await mountWorkspace(t, api, size: size);
    await tapWorkspace(t, 'entry-retired');
    await tapWorkspace(t, 'workspace-entry-actions');
    await tapWorkspace(t, 'workspace-entry-remove');
    final panel = find.descendant(
      of: find.byType(KConfirmation),
      matching: find.byType(KGlassSurface),
    );
    for (final padding in [
      const FakeViewPadding(left: 60),
      const FakeViewPadding(right: 60),
    ]) {
      t.view
        ..padding = padding
        ..viewPadding = padding;
      await t.pumpAndSettle();
      final bounds = t.getRect(panel);
      expect(bounds.left, padding.left + KSpace.xl);
      expect(size.width - bounds.right, padding.right + KSpace.xl);
      expect(
        find.widgetWithText(KButton, '永久删除').hitTestable(),
        findsOneWidget,
      );
    }
    await t.tap(find.widgetWithText(KButton, '取消'));
    await t.pumpAndSettle();
    expect(api.cancelled, [BigInt.from(27)]);
    expect(api.committed, isEmpty);
  });

  testWidgets('恢复成功后提示 Rust 已确认的原分组', (t) async {
    api.restoreDestination = const StructureDestinationChoiceView(
      id: 'original',
      name: '已确认原分组',
      isRoot: false,
      canSelect: true,
      hasChildren: false,
    );
    api.initialWorkspaceScope = const BrowseScopeView(
      kind: ScopeKindView.recycle,
    );
    api.browseReply = (_) =>
        workspacePage(entries: [recycledWorkspaceEntry], inRecycle: true);
    await mountWorkspace(t, api);
    await tapWorkspace(t, 'entry-retired');
    await tapWorkspace(t, 'workspace-entry-restore');
    expect(api.committed.single.decision.destination, isNull);
    expect(find.text('已恢复到「已确认原分组」'), findsOneWidget);
  });

  testWidgets('原分组不可用时只提示已经确认的新位置', (t) async {
    api.initialWorkspaceScope = const BrowseScopeView(
      kind: ScopeKindView.recycle,
    );
    api.browseReply = (_) =>
        workspacePage(entries: [recycledWorkspaceEntry], inRecycle: true);
    await mountWorkspace(t, api);
    await tapWorkspace(t, 'entry-retired');
    await tapWorkspace(t, 'workspace-entry-restore');
    expect(api.committed, isEmpty);
    await tapWorkspace(t, 'workspace-structure-target-work');
    expect(api.committed, isEmpty);
    await tapWorkspace(t, 'workspace-structure-select');
    expect(api.committed.single.decision.destination, 'work');
    expect(find.text('已恢复到「工作」'), findsOneWidget);
  });

  testWidgets('Windows 整理菜单和快捷键使用同一结构历史', (t) async {
    await mountWorkspace(t, api, inputPlatform: TargetPlatform.windows);
    await rightClick(t, 'entry-synthetic');
    await tapWorkspace(t, 'workspace-entry-remove');
    await tapWorkspace(t, 'workspace-structure-history');
    await tapWorkspace(t, 'workspace-structure-undo');
    expect(api.undoRequests.single, (
      BigInt.from(84),
      StructureUndoDirectionView.undo,
    ));
    await tapWorkspace(t, 'workspace-structure-history');
    await tapWorkspace(t, 'workspace-structure-redo');
    expect(api.undoRequests.last, (
      BigInt.from(84),
      StructureUndoDirectionView.redo,
    ));

    await searchWorkspace(t, 'atlas');
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pumpAndSettle();
    expect(api.undoRequests, hasLength(2));
    await tapWorkspace(t, 'entry-aurora');
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pumpAndSettle();
    expect(api.undoRequests.last, (
      BigInt.from(84),
      StructureUndoDirectionView.undo,
    ));
    expect(api.undoRequests, hasLength(3));
  }, variant: const TargetPlatformVariant({TargetPlatform.windows}));

  testWidgets('搜索范围变化会关闭旧行菜单，不能继续提交选项', (t) async {
    api.browseReply = (call) => workspacePage(
      entries: call.query.isEmpty ? workspaceRows : [workspaceRows[1]],
    );
    await mountWorkspace(t, api);
    await rightClick(t, 'entry-synthetic');
    expect(workspaceKey('workspace-entry-move'), findsOneWidget);
    await searchWorkspace(t, 'aurora');
    expect(workspaceKey('workspace-entry-move'), findsNothing);
    expect(api.previews, isEmpty);
    await rightClick(t, 'entry-aurora');
    await tapWorkspace(t, 'workspace-entry-move');
    expect(api.previews.single.object?.id, 'aurora');
  });

  testWidgets('手机从条目打开移动目标，取消时归还原命令', (t) async {
    await mountWorkspace(t, api, size: const Size(390, 844));
    await tapWorkspace(t, 'entry-synthetic');
    await tapWorkspace(t, 'workspace-entry-actions');
    await tapWorkspace(t, 'workspace-entry-move');
    expect(find.text('移动条目'), findsOneWidget);
    expect(
      t.getSize(workspaceKey('workspace-structure-target-ops')).height,
      KControlMetrics.touch.target,
    );
    final current = find.text('工作').hitTestable();
    expect(
      t.getCenter(workspaceKey('workspace-structure-parent')).dy,
      closeTo(t.getCenter(current).dy, 1),
    );
    final picker = t.widget<KDialogShell>(find.byType(KDialogShell));
    expect(picker.trailing?.key, const Key('workspace-structure-cancel'));
    expect(picker.footer?.key, const Key('workspace-structure-select'));
    expect(api.destinationRequests, [null]);
    expect(
      t.widget<KButton>(workspaceKey('workspace-structure-select')).onPressed,
      isNull,
    );
    await tapWorkspace(t, 'workspace-structure-cancel');
    expect(api.previews.single.object?.id, 'synthetic');
    expect(api.previews.single.kind, StructureIntentKindView.move);
    expect(api.cancelled, [BigInt.from(27)]);
    expect(workspaceKey('copy-Password'), findsOneWidget);
  });

  for (final insidePicker in [false, true]) {
    testWidgets('移动位置提示采用触控错误样式（已打开选择器=$insidePicker）', (t) async {
      await mountWorkspace(t, api, size: const Size(390, 844));
      await tapWorkspace(t, 'entry-synthetic');
      await tapWorkspace(t, 'workspace-entry-actions');
      api.failDestination = !insidePicker;
      addTearDown(() => api.failDestination = false);
      await tapWorkspace(t, 'workspace-entry-move');
      if (insidePicker) {
        api.failDestination = true;
        await tapWorkspace(t, 'workspace-structure-parent');
      }
      final issue = find.text('请选择可用的目标分组');
      final ui = KUi.of(t.element(issue));
      final style = t.widget<Text>(issue).style;
      expect(style?.color, ui.colors.error);
      expect(style?.fontSize, ui.type.caption.size);
      if (!insidePicker) {
        expect(find.text('操作失败'), findsOneWidget);
        api.failDestination = false;
        await t.tap(find.text('重试读取分组'));
        await t.pumpAndSettle();
        expect(workspaceKey('workspace-structure-select'), findsOneWidget);
      }
    });
  }

  testWidgets('桌面移动条目提交 Rust 返回的目标和命令引用', (t) async {
    await mountWorkspace(t, api);
    await tapWorkspace(t, 'entry-synthetic');
    await tapWorkspace(t, 'workspace-entry-actions');
    await tapWorkspace(t, 'workspace-entry-move');
    await tapWorkspace(t, 'workspace-structure-parent');
    expect(api.destinationRequests, [null, 'root']);
    final root = t.getRect(find.text('密码库根目录'));
    final group = workspaceKey('workspace-structure-target-work');
    final header = t.getRect(
      find.ancestor(of: find.text('密码库根目录'), matching: find.byType(Row)).first,
    );
    expect(root.left, t.getTopLeft(group).dx);
    expect(header.height, KControlMetrics.touch.target);
    expect(t.getSize(group).height, KControlShared.moveGroupRow);
    expect(t.getTopLeft(group).dy - header.bottom, KSpace.xs);
    await tapWorkspace(t, 'workspace-structure-target-work');
    await tapWorkspace(t, 'workspace-structure-target-ops');
    await tapWorkspace(t, 'workspace-structure-select');
    expect(api.committed.single.reference, BigInt.from(27));
    expect(api.committed.single.decision.destination, 'ops');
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
    await rightClick(t, 'entry-synthetic');
    expect(workspaceKey('workspace-entry-move'), findsNothing);
    await tapWorkspace(t, 'entry-synthetic');
    expect(workspaceKey('workspace-new-group'), findsNothing);
    expect(workspaceKey('workspace-entry-actions'), findsNothing);
    await tapWorkspace(t, 'workspace-history');
    expect(workspaceKey('workspace-history-actions'), findsNothing);
  });

  testWidgets('展开侧栏在分组列表末尾显示「新建分组」行并打开新建弹窗', (t) async {
    await mountWorkspace(t, api, size: const Size(1280, 800));
    final newGroup = workspaceKey('workspace-new-group');
    expect(newGroup, findsOneWidget);
    expect(
      find.descendant(of: newGroup, matching: find.text('新建分组')),
      findsOneWidget,
    );
    final lastGroup = workspaceKey('group-finance');
    expect(
      t.getTopLeft(newGroup).dy,
      greaterThanOrEqualTo(t.getBottomLeft(lastGroup).dy),
    );
    await tapWorkspace(t, 'workspace-new-group');
    expect(workspaceKey('workspace-structure-name'), findsOneWidget);
  });
}
