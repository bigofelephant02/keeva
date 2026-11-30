import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/src/rust/api/vault.dart';
import 'package:keelune/src/rust/api/workspace.dart';
import 'package:keelune/src/rust/frb_generated.dart';
import 'package:keelune/theme/theme.dart';
import 'package:keelune/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

import 'support/access_fixture.dart';
import 'support/workspace_fixture.dart';
import 'support/workspace_harness.dart';

void main() {
  final api = AccessFixture();
  RustLib.initMock(api: api);

  testWidgets('回收站子分组在同一标题行标明范围', (t) async {
    const recycle = BrowseScopeView(kind: ScopeKindView.recycle);
    const archive = GroupNodeView(
      id: 'archive',
      name: '归档项目',
      entryCount: 0,
      children: [],
    );
    api.browseReply = (call) => switch (call.scope) {
      BrowseScopeView(kind: ScopeKindView.recycle) => workspacePage(
        groups: [archive],
        entries: [],
        inRecycle: true,
      ),
      BrowseScopeView(kind: ScopeKindView.group, value: 'archive') =>
        workspacePage(
          entries: [],
          inRecycle: true,
          scopeName: archive.name,
          parentScope: recycle,
        ),
      _ => workspacePage(),
    };

    await mountWorkspace(t, api, size: const Size(390, 844), textScale: 1.3);
    await tapWorkspace(t, 'workspace-drawer');
    await tapWorkspace(t, 'workspace-recycle');
    final prefix = find.text('回收站 ›');
    expect(prefix, findsNothing);
    await tapWorkspace(t, 'workspace-child-archive');
    final label = t.getRect(prefix);
    final title = t.getRect(find.text(archive.name));
    expect(label.right, lessThan(title.left));
    expect(label.bottom, greaterThan(title.top));
    expect(label.top, lessThan(title.bottom));

    await tapWorkspace(t, 'workspace-back');
    expect(api.workspaceQueries.last.scope, recycle);
    expect(prefix, findsNothing);
  });

  testWidgets('搜索给账号保留分组信息，安全笔记保持单行标题', (t) async {
    const note = BrowseEntryView(
      id: 'atlas-note',
      iconId: 44,
      title: 'Atlas 备忘',
      groupId: 'prod',
      groupName: '生产',
      favorite: false,
      recycled: false,
      safeNote: true,
      titleSection: 'A',
    );
    api.browseReply = (call) => workspacePage(
      entries: call.query.isEmpty ? workspaceRows : [workspaceRows.first, note],
    );

    await mountWorkspace(t, api);
    await searchWorkspace(t, 'atlas');
    Finder textInRow(String id, String value) => find.descendant(
      of: workspaceKey('entry-$id'),
      matching: find.text(value, findRichText: true),
    );
    expect(textInRow('atlas-note', 'Atlas 备忘'), findsOneWidget);
    expect(textInRow('atlas-note', '生产'), findsNothing);
    expect(textInRow('synthetic', '· 工作'), findsOneWidget);
  });

  testWidgets('排序菜单在按钮下方，向列表内展开', (t) async {
    api.browseReply = null;
    await mountWorkspace(t, api);
    final button = t.getRect(workspaceKey('workspace-sort'));
    await tapWorkspace(t, 'workspace-sort');
    final modified = find.widgetWithText(KMenuRow, '修改时间');
    final option = t.getRect(modified);
    expect(
      t.getTopLeft(find.widgetWithText(KMenuRow, '标题')).dy,
      greaterThan(button.bottom),
    );
    expect(option.right, lessThanOrEqualTo(button.right));
    await t.tap(modified);
    await t.pumpAndSettle();
    expect(api.workspaceQueries.last.order, BrowseOrderView.modified);
  });

  testWidgets('详情在条目历史下方显示当前条目的修改日期', (t) async {
    api.browseReply = null;
    await mountWorkspace(t, api);
    await tapWorkspace(t, 'entry-synthetic');
    final modified = find.textContaining('最近修改 · ');
    final history = workspaceKey('workspace-history');
    expect(t.getTopLeft(modified).dy, greaterThan(t.getBottomLeft(history).dy));
    await tapWorkspace(t, 'entry-aurora');
    expect(modified, findsNothing);
    expect(history, findsOneWidget);
  });

  testWidgets('手机标签筛选在安全区居中，选择后保留搜索词', (t) async {
    api.browseReply = null;
    const size = Size(390, 700);
    const padding = FakeViewPadding(top: 44, bottom: 34);
    await mountWorkspace(t, api, size: size, textScale: 1.3);
    t.view.padding = padding;
    await t.pumpAndSettle();
    await searchWorkspace(t, 'atlas');
    await tapWorkspace(t, 'workspace-drawer');
    await tapWorkspace(t, 'workspace-tags');
    final panel = find.byWidgetPredicate(
      (widget) =>
          widget is Semantics &&
          widget.properties.namesRoute == true &&
          widget.properties.label == '标签',
    );
    final bounds = t.getRect(panel);
    expect(bounds.top, greaterThan(padding.top));
    expect(bounds.bottom, lessThan(size.height - padding.bottom));
    expect(
      bounds.center.dy,
      closeTo((size.height + padding.top - padding.bottom) / 2, 1),
    );
    await tapWorkspace(t, 'workspace-tag-团队');
    expect(api.workspaceQueries.last.query, 'atlas');
    expect(
      api.workspaceQueries.last.scope,
      const BrowseScopeView(kind: ScopeKindView.tag, value: '团队'),
    );
    expect(panel, findsNothing);
  });

  testWidgets('同宽布局中的条目采用对应输入方式的行高', (t) async {
    api.browseReply = (_) => workspacePage(entries: [workspaceRows[3]]);
    const size = Size(390, 700);
    final note = workspaceKey('entry-brief');
    await mountWorkspace(
      t,
      api,
      size: size,
      inputPlatform: TargetPlatform.macOS,
    );
    final pointerRow = t.getSize(note).height;
    expect(pointerRow, greaterThanOrEqualTo(KControlMetrics.pointer.row));
    await mountWorkspace(t, api, size: size, inputPlatform: TargetPlatform.iOS);
    final touchRow = t.getSize(note).height;
    expect(touchRow, greaterThan(pointerRow));
    expect(touchRow, greaterThanOrEqualTo(KControlMetrics.touch.row));
  });
}
