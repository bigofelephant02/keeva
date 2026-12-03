import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/src/rust/api/vault.dart';
import 'package:keelune/src/rust/api/workspace.dart';
import 'package:keelune/src/rust/frb_generated.dart';
import 'package:keelune/theme/theme.dart';
import 'package:keelune/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

import 'support/structure_fixture.dart';
import 'support/workspace_fixture.dart';
import 'support/workspace_harness.dart';

Finder _inside(String key, Finder child) =>
    find.descendant(of: workspaceKey(key), matching: child);

void main() {
  final api = WorkspaceStructureFixture();
  RustLib.initMock(api: api);
  setUp(() {
    api.resetStructure();
    api.resetReaderMedia();
    api.browseReply = null;
  });

  testWidgets('列表标题和导航使用分级字重，计数与页码使用等宽数字', (t) async {
    api.browseReply = (call) => BrowsePageView(
      inRecycle: false,
      groups: const [],
      entries: [workspaceRows.first],
      total: 83,
      pages: 2,
      page: call.page,
      selectedMatches: false,
      totalEntries: 83,
      favoriteEntries: 3,
    );
    await mountWorkspace(t, api);
    TextStyle style(Finder finder) => t.widget<Text>(finder).style!;
    final heading = _inside('workspace-list-heading', find.text('全部'));
    final ui = KUi.of(t.element(heading));
    expect(
      style(heading),
      ui.style(ui.type.title).copyWith(fontWeight: FontWeight.w600),
    );
    expect(
      style(workspaceKey('workspace-section-A')),
      ui.style(
        KTypeTokens.workspaceListSection,
        color: ui.colors.onSurfaceVariant,
      ),
    );
    expect(
      style(find.text('分组')),
      ui.style(ui.type.caption).copyWith(fontWeight: FontWeight.w600),
    );
    expect(
      style(_inside('group-all', find.text('全部'))).fontWeight,
      FontWeight.w500,
    );
    expect(style(find.text('收藏')).fontWeight, ui.type.navigation.weight);
    expect(style(find.text('锁定密码库')).fontWeight, FontWeight.w500);
    for (final label in ['83', '3', '83 个条目', '1 / 2']) {
      expect(
        style(find.text(label)).fontFeatures,
        contains(const FontFeature.tabularFigures()),
      );
    }
    expect(
      style(_inside('entry-synthetic', find.text('A'))).fontWeight,
      FontWeight.w600,
    );
    await tapWorkspace(t, 'workspace-drawer');
    expect(
      style(_inside('group-work', find.text('工'))).fontWeight,
      FontWeight.w600,
    );
  });

  testWidgets('回收站子分组标题与范围前缀分别使用对应角色', (t) async {
    const group = GroupNodeView(
      id: 'archive',
      name: '归档项目',
      entryCount: 0,
      children: [],
    );
    api.browseReply = (call) => switch (call.scope.kind) {
      ScopeKindView.recycle => workspacePage(
        groups: [group],
        entries: [],
        inRecycle: true,
      ),
      ScopeKindView.group => workspacePage(
        scopeName: group.name,
        inRecycle: true,
        entries: [],
      ),
      _ => workspacePage(),
    };
    await mountWorkspace(t, api);
    await tapWorkspace(t, 'workspace-recycle');
    await tapWorkspace(t, 'workspace-child-archive');
    final title = _inside('workspace-list-heading', find.text(group.name));
    final ui = KUi.of(t.element(title));
    expect(t.widget<Text>(title).style, ui.style(KTypeTokens.dialogTitle));
    expect(
      t.widget<Text>(find.text('回收站 ›')).style,
      ui
          .style(ui.type.caption, color: ui.colors.onSurfaceVariant)
          .copyWith(fontWeight: FontWeight.w500),
    );
  });

  testWidgets('显示受保护值时使用平台等宽字体', (t) async {
    await mountWorkspace(t, api);
    await tapWorkspace(t, 'entry-synthetic');
    expect(workspaceKey('password-mask'), findsOneWidget);
    await tapWorkspace(t, 'reveal-Password');
    final field = _inside('field-Password', find.text(api.revealedValue));
    final ui = KUi.of(t.element(field));
    expect(t.widget<Text>(field).style, ui.monospace(ui.type.body));
    await tapWorkspace(t, 'reveal-Password');
    expect(workspaceKey('password-mask'), findsOneWidget);
  });

  testWidgets('历史日期使用等宽数字，选中版本配色随选择移动', (t) async {
    await mountWorkspace(t, api);
    await tapWorkspace(t, 'entry-synthetic');
    await tapWorkspace(t, 'workspace-history');
    final date = find.textContaining(RegExp(r'^\d{4}-\d{2}-\d{2} '));
    final firstDate = _inside('history-version-0', date);
    final firstCount = _inside('history-version-0', find.text('1 个附件'));
    final secondDate = _inside('history-version-1', date);
    final detailDate = _inside('newer', date);
    final ui = KUi.of(t.element(firstDate));
    TextStyle style(Finder finder) => t.widget<Text>(finder).style!;
    const digits = [FontFeature.tabularFigures()];
    final chosen = ui
        .style(ui.type.rowTitle, color: ui.colors.onPrimaryContainer)
        .copyWith(fontWeight: FontWeight.w600, fontFeatures: digits);
    final normal = ui.style(ui.type.rowTitle).copyWith(fontFeatures: digits);
    expect(style(firstDate), chosen);
    expect(style(firstCount).color, ui.colors.onPrimaryContainer);
    expect(style(secondDate), normal);
    expect(
      style(detailDate),
      ui.style(KTypeTokens.workspaceHeading).copyWith(fontFeatures: digits),
    );
    expect(
      style(_inside('workspace-history-detail', find.text('附件'))),
      ui.style(ui.type.control).copyWith(fontWeight: FontWeight.w600),
    );
    await tapWorkspace(t, 'history-version-1');
    expect(style(firstDate), normal);
    expect(style(firstCount).color, ui.colors.onSurfaceVariant);
    expect(style(secondDate), chosen);
  });
}
