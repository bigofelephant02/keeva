import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/src/rust/api/vault.dart';
import 'package:keeva/src/rust/api/workspace.dart';
import 'package:keeva/src/rust/frb_generated.dart';
import 'package:keeva/theme/theme.dart';
import 'package:keeva/ui/ui.dart';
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

  testWidgets('列表标题和导航使用分级字重，计数使用等宽数字', (t) async {
    api.browseReply = (_) => BrowsePageView(
      totpEntries: 0,
      inRecycle: false,
      groups: const [],
      entries: [workspaceRows.first],
      total: 83,
      selectedMatches: false,
      totalEntries: 83,
      favoriteEntries: 3,
      showSections: true,
      removeMenu: RemoveMenuKindView.moveToRecycle,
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
      ui.style(KTypeTokens.settingsSection, color: ui.colors.onSurfaceVariant),
    );
    expect(
      style(_inside('group-all', find.text('全部'))).fontWeight,
      FontWeight.w500,
    );
    expect(style(find.text('收藏')).fontWeight, ui.type.navigation.weight);
    expect(style(find.text('锁定')).fontWeight, FontWeight.w500);
    expect(_inside('workspace-favorites', find.text('3')), findsNothing);
    for (final label in ['83', '83 个条目']) {
      expect(
        style(find.text(label)).fontFeatures,
        contains(const FontFeature.tabularFigures()),
      );
    }
    expect(
      style(_inside('entry-synthetic', find.text('A'))).fontWeight,
      KTypeTokens.workspaceHeading.weight,
    );
    await tapWorkspace(t, 'workspace-drawer');
    expect(
      style(_inside('group-work', find.text('工'))).fontWeight,
      FontWeight.w600,
    );
  });

  testWidgets('回收站子分组：窄屏有范围前缀，桌面只显示分组名', (t) async {
    const group = GroupNodeView(
      id: 'archive',
      name: '归档项目',
      entryCount: 0,
      children: [],
      removeMenu: RemoveMenuKindView.deletePermanently,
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
    await mountWorkspace(t, api, size: const Size(390, 844));
    await tapWorkspace(t, 'workspace-drawer');
    await tapWorkspace(t, 'workspace-recycle');
    await tapWorkspace(t, 'workspace-child-archive');
    final compactTitle = _inside(
      'workspace-list-heading',
      find.text(group.name),
    );
    final compactUi = KUi.of(t.element(compactTitle));
    expect(
      t.widget<Text>(compactTitle).style,
      compactUi.style(KTypeTokens.dialogTitle),
    );
    expect(
      t.widget<Text>(find.text('回收站 ›')).style,
      compactUi
          .style(
            compactUi.type.caption,
            color: compactUi.colors.onSurfaceVariant,
          )
          .copyWith(fontWeight: FontWeight.w500),
    );

    await mountWorkspace(t, api);
    await tapWorkspace(t, 'workspace-recycle');
    await tapWorkspace(t, 'workspace-child-archive');
    final title = _inside('workspace-list-heading', find.text(group.name));
    final ui = KUi.of(t.element(title));
    expect(find.text('回收站 ›'), findsNothing);
    expect(
      t.widget<Text>(title).style,
      ui.style(ui.type.title).copyWith(fontWeight: KTypeTokens.semibold),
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
        .copyWith(fontWeight: KTypeTokens.medium, fontFeatures: digits);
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
      ui.style(ui.type.control).copyWith(fontWeight: KTypeTokens.medium),
    );
    await tapWorkspace(t, 'history-version-1');
    expect(style(firstDate), normal);
    expect(style(firstCount).color, ui.colors.onSurfaceVariant);
    expect(style(secondDate), chosen);
  });
}
