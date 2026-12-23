import 'dart:ui' show Tristate;

import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/src/rust/api/vault.dart';
import 'package:keeva/src/rust/api/workspace.dart';
import 'package:keeva/src/rust/api/workspace_draft.dart';
import 'package:keeva/src/rust/api/workspace_media.dart';
import 'package:keeva/ui/glyphs.dart';
import 'package:keeva/src/rust/frb_generated.dart';
import 'package:keeva/theme/theme.dart';
import 'package:keeva/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

import 'support/access_fixture.dart';
import 'support/structure_fixture.dart';
import 'support/workspace_fixture.dart';
import 'support/workspace_harness.dart';

void main() {
  final api = AccessFixture();
  RustLib.initMock(api: api);

  testWidgets('读屏区分收藏状态与当前浏览条目', (t) async {
    await mountWorkspace(t, api);
    final favorite = workspaceKey('entry-synthetic');
    final other = workspaceKey('entry-aurora');
    await tapWorkspace(t, 'entry-aurora');
    expect(t.getSemantics(favorite).label, contains('已收藏'));
    expect(
      t.getSemantics(favorite).flagsCollection.isSelected,
      Tristate.isFalse,
    );
    expect(t.getSemantics(other).label, isNot(contains('已收藏')));
    expect(t.getSemantics(other).flagsCollection.isSelected, Tristate.isTrue);
    final button = workspaceKey('workspace-favorite');
    expect(t.getSemantics(button).flagsCollection.isSelected, Tristate.isFalse);
    await tapWorkspace(t, 'entry-synthetic');
    expect(t.getSemantics(button).flagsCollection.isSelected, Tristate.isTrue);
  });

  for (final (label, size, scale, metrics) in [
    ('窄屏', const Size(320, 844), 1.3, KControlMetrics.touch),
    ('桌面', const Size(1280, 800), 1.3, KControlMetrics.pointer),
  ]) {
    testWidgets('$label标题和列表遵循工作区间距', (t) async {
      api.browseReply = (call) => call.scope.value == 'work'
          ? workspacePage(entries: [workspaceRows.first], scopeName: '工作')
          : workspacePage();
      await mountWorkspace(t, api, size: size, textScale: scale);
      if (label == '窄屏') await tapWorkspace(t, 'workspace-drawer');
      final navigation = t.getRect(workspaceKey('workspace-vault-heading'));
      final all = t.getRect(workspaceKey('group-all'));
      final favorites = t.getRect(workspaceKey('workspace-favorites'));
      final settings = t.getRect(workspaceKey('workspace-settings'));
      final lock = t.getRect(workspaceKey('lock'));
      final rule = t.getRect(workspaceKey('workspace-navigation-footer-rule'));
      expect(navigation.top, KSpace.lg);
      expect(navigation.left, label == '窄屏' ? KSpace.lg : KSpace.md);
      expect(navigation.height, greaterThanOrEqualTo(metrics.settingsRow));
      expect(all.top - navigation.bottom, label == '窄屏' ? 0 : KSpace.lg);
      expect(favorites.top - all.bottom, label == '窄屏' ? 0 : KSpace.xs);
      expect(settings.top - rule.bottom, KSpace.sm);
      expect(lock.top - settings.bottom, KSpace.xs);

      if (label == '窄屏') {
        for (final key in [
          'group-all',
          'group-work',
          'workspace-generator',
          'lock',
        ]) {
          expect(
            t.getSize(workspaceKey(key)).height,
            greaterThanOrEqualTo(KControlMetrics.pointer.settingsRow),
          );
        }
        final lastGroup = t.getRect(workspaceKey('group-finance'));
        final generator = t.getRect(workspaceKey('workspace-generator'));
        final divider = t.getRect(
          workspaceKey('workspace-drawer-generator-rule'),
        );
        expect(divider.top - lastGroup.bottom, 0);
        expect(generator.top - divider.bottom, 0);
      }
      if (label == '桌面') {
        final tags = t.getRect(workspaceKey('workspace-tags'));
        final generator = t.getRect(workspaceKey('workspace-generator'));
        final work = t.getRect(workspaceKey('group-work'));
        final child = t.getRect(workspaceKey('group-ops'));
        expect(all.height, metrics.field);
        expect(work.height, metrics.target);
        expect(generator.top - tags.bottom, KSpace.sm);
        expect(
          t.getTopLeft(find.text('分组')).dy - generator.bottom,
          KSpace.listSectionTop,
        );
        expect(child.top - work.bottom, 0);
      }
      await tapWorkspace(t, 'group-work');
      final heading = t.getRect(workspaceKey('workspace-list-heading'));
      final search = t.getRect(workspaceKey('workspace-search'));
      final row = t.getRect(workspaceKey('entry-synthetic'));
      expect(
        heading.height,
        closeTo(
          KUi.of(t.element(workspaceKey('workspace-list-heading')))
              .actionExtent,
          0.01,
        ),
      );
      expect(search.top - heading.bottom, KSpace.lg);
      expect(row.top - search.bottom, KSpace.sm + KStroke.border);
      final sort = t.getRect(workspaceKey('workspace-sort'));
      expect(sort.left - search.right, KSpace.sm);
      expect(sort.height, search.height);
      expect(heading.left, search.left);
      expect(search.left, row.left);
      if (label == '窄屏') {
        expect(find.textContaining('个条目'), findsNothing);
        expect(heading.left, KSpace.lg);
        expect(heading.right, size.width - KSpace.lg);
      } else {
        expect(heading.left, KLayout.sidebar + KStroke.border + KSpace.lg);
        expect(heading.top, navigation.top);
        expect(workspaceKey('workspace-back'), findsNothing);
        final drawer = t.getRect(workspaceKey('workspace-drawer'));
        final groupTitle = t.getRect(
          find.descendant(
            of: workspaceKey('workspace-list-heading'),
            matching: find.text('工作'),
          ),
        );
        expect(drawer.right, lessThan(groupTitle.left));
      }

      await tapWorkspace(t, 'entry-synthetic');
      final reader = t.getRect(workspaceKey('workspace-reader-title'));
      if (label == '桌面') expect(reader.top, heading.top);
      expect(reader.left, greaterThanOrEqualTo(heading.left));
      expect(t.takeException(), isNull);
    });
  }

  for (final material in KSurfaceMaterial.values) {
    testWidgets('工作区使用 $material 材质并区分列表与详情空态', (t) async {
      api.browseReply = (_) => workspacePage(entries: []);
      await mountWorkspace(
        t,
        api,
        theme: keevaTheme(
          brightness: Brightness.light,
          surfaceMaterial: material,
        ),
      );
      final emptyReader = find.text('尚未选择条目');
      final emptyList = find.text('暂无条目');
      final ui = KUi.of(t.element(emptyReader));
      final listColor = ui.liquid
          ? ui.colors.surface.withValues(alpha: ui.liquidTone.workspaceList)
          : ui.colors.surface;
      final stageColor = ui.liquid
          ? ui.colors.surface.withValues(alpha: ui.liquidTone.workspaceStage)
          : ui.colors.container;
      Finder pane(Finder label, Color color) => find.ancestor(
        of: label,
        matching: find.byWidgetPredicate(
          (w) => w is ColoredBox && w.color == color,
        ),
      );
      final emptyIcon = find.byWidgetPredicate(
        (w) => w is GlyphIcon && w.glyph == Glyph.empty,
      );
      final emptyBadge = find.ancestor(
        of: emptyIcon,
        matching: find.byType(Container),
      );
      expect(
        t.getTopLeft(emptyList).dy - t.getBottomLeft(emptyBadge.first).dy,
        KSpace.md,
      );
      expect(t.widget<Text>(emptyList).style?.fontSize, ui.type.rowTitle.size);
      expect(t.widget<Text>(emptyReader).style?.fontSize, ui.type.caption.size);
      expect(pane(emptyList, listColor), findsWidgets);
      expect(pane(emptyReader, stageColor), findsWidgets);
      expect(
        find.byWidgetPredicate((w) => w is GlyphIcon && w.glyph == Glyph.empty),
        findsOneWidget,
      );
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is IdentityGlyphIcon &&
              w.glyph == IdentityGlyph.vault &&
              w.size == KIconSize.emptyMarkArt,
        ),
        findsOneWidget,
      );
    });
  }

  testWidgets('分组范围保留文件夹在前和 Rust 顺序，隐藏分段标题', (t) async {
    const child = GroupNodeView(
      id: 'ops',
      name: '运维',
      entryCount: 1,
      children: [],
      removeMenu: RemoveMenuKindView.moveToRecycle,
    );
    api.browseReply = (call) => call.scope.value == 'work'
        ? workspacePage(
            groups: [child],
            entries: [workspaceRows[2], workspaceRows.first],
            scopeName: '工作',
          )
        : workspacePage(entries: [workspaceRows.first, workspaceRows[2]]);
    await mountWorkspace(t, api);
    final firstSection = t.getRect(workspaceKey('workspace-section-A'));
    final nextSection = t.getRect(workspaceKey('workspace-section-B'));
    final search = t.getRect(workspaceKey('workspace-search'));
    final firstEntry = t.getRect(workspaceKey('entry-synthetic'));
    expect(
      firstSection.top - search.bottom,
      KSpace.sm + KStroke.border + KSpace.md,
    );
    expect(nextSection.top - firstEntry.bottom, KSpace.sm + KSpace.md);
    final count = t.getRect(find.text('2 个条目'));
    expect(count.left, firstSection.left);
    expect(
      count.bottom,
      t.view.physicalSize.height / t.view.devicePixelRatio - KSpace.md,
    );
    await tapWorkspace(t, 'group-work');
    expect(workspaceKey('workspace-section-A'), findsNothing);
    expect(workspaceKey('workspace-section-B'), findsNothing);
    final folder = workspaceKey('workspace-child-ops');
    final first = workspaceKey('entry-beacon');
    final second = workspaceKey('entry-synthetic');
    expect(t.getSize(folder).height, t.getSize(first).height);
    expect(
      t.getSize(
        find.descendant(of: first, matching: workspaceKey('entry-identity')),
      ),
      const Size.square(KIconSize.listBadge),
    );
    final star = find.descendant(
      of: first,
      matching: find.byWidgetPredicate(
        (w) => w is IdentityGlyphIcon && w.glyph == IdentityGlyph.star,
      ),
    );
    expect(t.widget<IdentityGlyphIcon>(star).size, KIconSize.md);
    expect(t.getTopLeft(folder).dy, lessThan(t.getTopLeft(first).dy));
    expect(t.getTopLeft(first).dy, lessThan(t.getTopLeft(second).dy));
    final titleInset =
        t
            .getTopLeft(
              find.descendant(
                of: first,
                matching: find.text(workspaceRows[2].title!),
              ),
            )
            .dx -
        t.getTopLeft(first).dx;
    final separators = find.byWidgetPredicate(
      (w) => w is Divider && w.indent == titleInset,
    );
    expect(separators, findsNWidgets(2));
    await tapWorkspace(t, 'entry-beacon');
    expect(separators, findsNothing);
    final mark = t.widget<Container>(
      find.descendant(of: first, matching: workspaceKey('entry-identity')),
    );
    final decoration = mark.decoration! as BoxDecoration;
    expect(decoration.color, KUi.of(t.element(first)).colors.surface);
    expect(decoration.border, isNotNull);
  });

  testWidgets('范围计数使用全库投影，搜索后收藏更新计数', (t) async {
    api.favoriteRequests.clear();
    api.browseReply = (call) => workspacePage(
      entries: [workspaceRows.first],
      selectedMatches: call.selectedId != null,
      totalEntries: 123,
      favoriteEntries: api.favoriteRequests.isEmpty ? 7 : 6,
    );
    await mountWorkspace(t, api);
    Finder count(String row, String value) =>
        find.descendant(of: workspaceKey(row), matching: find.text(value));
    expect(count('group-all', '123'), findsOneWidget);
    expect(count('workspace-favorites', '7'), findsNothing);
    await searchWorkspace(t, 'atlas');
    expect(count('group-all', '123'), findsOneWidget);
    await tapWorkspace(t, 'entry-synthetic');
    await tapWorkspace(t, 'workspace-favorite');
    expect(count('workspace-favorites', '6'), findsNothing);
  });

  testWidgets('回收站子分组在同一标题行标明范围', (t) async {
    const recycle = BrowseScopeView(kind: ScopeKindView.recycle);
    const archive = GroupNodeView(
      id: 'archive',
      name: '归档项目',
      entryCount: 0,
      children: [],
      removeMenu: RemoveMenuKindView.deletePermanently,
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
      glyph: EntryGlyphKindView.note,
      toneSlot: 0,
      removeMenu: RemoveMenuKindView.moveToRecycle,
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
    final selected = find.widgetWithText(KMenuRow, '标题');
    final direction = find.descendant(
      of: selected,
      matching: find.byWidgetPredicate(
        (w) => w is GlyphIcon && w.glyph == Glyph.chevron,
      ),
    );
    final ui = KUi.of(t.element(direction));
    expect(t.widget<GlyphIcon>(direction).color, ui.colors.onPrimaryContainer);
    expect(
      t.getCenter(direction).dx,
      greaterThan(t.getTopRight(find.text('标题')).dx),
    );
    final rotation = find.ancestor(
      of: direction,
      matching: find.byType(RotatedBox),
    );
    expect(t.widget<RotatedBox>(rotation).quarterTurns, 2);
    final mark = find.descendant(
      of: selected,
      matching: find.byWidgetPredicate(
        (w) => w is GlyphIcon && w.glyph == Glyph.check,
      ),
    );
    expect(t.getCenter(mark).dx, lessThan(t.getTopLeft(find.text('标题')).dx));
    final menu = find
        .ancestor(of: selected, matching: find.byType(KGlassSurface))
        .first;
    expect(t.getSize(menu).width, KPopover.sortWidth);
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
    api.historyReply = (id) => id == 'synthetic'
        ? [
            WorkspaceHistoryVersionView(
              id: 'newer',
              modifiedAt: 1794355200,
              attachmentCount: BigInt.zero,
            ),
          ]
        : const [];
    addTearDown(() => api.historyReply = null);
    await mountWorkspace(t, api);
    await tapWorkspace(t, 'entry-synthetic');
    final modified = find.textContaining('最近修改 · ');
    final history = workspaceKey('workspace-history');
    expect(t.getTopLeft(modified).dy, greaterThan(t.getBottomLeft(history).dy));
    await tapWorkspace(t, 'entry-aurora');
    expect(modified, findsNothing);
    expect(history, findsNothing);
  });

  testWidgets('手机标签筛选使用底部面板并处于安全区内，选择后保留搜索词', (t) async {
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
    final shell = find.ancestor(of: panel, matching: find.byType(KDialogShell));
    final surface = find
        .descendant(of: shell, matching: find.byType(KGlassSurface))
        .first;
    final bounds = t.getRect(surface);
    expect(bounds.width, closeTo(size.width, 1));
    expect(bounds.bottom, closeTo(size.height, 1));
    expect(bounds.top, greaterThan(padding.top));
    expect(
      find.descendant(of: shell, matching: find.text('标签')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: shell,
        matching: find.byWidgetPredicate(
          (w) => w is KIconAction && w.glyph == Glyph.close,
        ),
      ),
      findsOneWidget,
    );
    await tapWorkspace(t, 'workspace-tag-团队');
    expect(api.workspaceQueries.last.query, 'atlas');
    expect(
      api.workspaceQueries.last.scope,
      const BrowseScopeView(kind: ScopeKindView.tag, value: '团队'),
    );
    expect(panel, findsNothing);
    await tapWorkspace(t, 'workspace-drawer');
    await tapWorkspace(t, 'workspace-tags');
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(panel, findsNothing);
    expect(api.workspaceQueries.last.scope.value, '团队');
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
    api.browseReply = (_) =>
        workspacePage(groups: workspaceRoot.children, entries: []);
    await tapWorkspace(t, 'workspace-drawer');
    await tapWorkspace(t, 'group-work');
    expect(
      t.getSize(workspaceKey('workspace-child-work')).height,
      KControlShared.compactSingleRow,
    );
  });

  testWidgets('模板优先于标准索引；旧条目保留类型图，无标题登录用钥匙', (t) async {
    final cases = <(DraftTemplateView?, int?, String?, IdentityGlyph)>[
      (DraftTemplateView.bankCard, 0, '银行卡', IdentityGlyph.card),
      (DraftTemplateView.server, null, '服务器', IdentityGlyph.terminal),
      (DraftTemplateView.identity, 44, '身份', IdentityGlyph.identity),
      (DraftTemplateView.secureNote, null, '笔记', IdentityGlyph.note),
      (null, 8, '无线网络', IdentityGlyph.wifi),
      (DraftTemplateView.login, null, null, IdentityGlyph.key),
    ];
    api.browseReply = (_) => workspacePage(
      entries: [
        for (final (i, sample) in cases.indexed)
          browseEntry(
            id: 'sample-$i',
            title: sample.$3,
            groupId: 'work',
            groupName: '工作',
            iconId: sample.$2,
            template: sample.$1,
            titleSection: '#',
            glyph: entryGlyphFor(template: sample.$1, iconId: sample.$2),
          ),
      ],
    );
    await mountWorkspace(t, api);
    for (final (i, sample) in cases.indexed) {
      final mark = find.descendant(
        of: workspaceKey('entry-sample-$i'),
        matching: workspaceKey('entry-identity'),
      );
      expect(
        find.descendant(
          of: mark,
          matching: find.byWidgetPredicate(
            (w) => w is IdentityGlyphIcon && w.glyph == sample.$4,
          ),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: mark, matching: find.byType(Text)),
        findsNothing,
      );
    }
  });

  testWidgets('默认条目按身份稳定分配三组配色，详情图标采用 56 dp，条目计数跟随列表', (t) async {
    final entries = [
      workspaceRows.first,
      for (final (index, id) in ['e-0', 'e-1', 'e-2', 'e-3', 'e-4'].indexed)
        browseEntry(
          id: id,
          iconId: 0,
          title: '条目 $id',
          username: 'user@example.com',
          groupId: 'root',
          groupName: '根群组',
          titleSection: 'T',
          toneSlot: index % 3,
        ),
    ];
    api.browseReply = (_) => workspacePage(entries: entries);
    await mountWorkspace(t, api, readOnly: true, size: const Size(1120, 760));
    final ctx = t.element(workspaceKey('entry-e-0'));
    final c = KeevaTokens.of(ctx).colors;
    final palette = {c.roseC, c.tealC, c.orangeC};
    final used = <Color>{};
    for (final entry in entries) {
      final box = t.widget<Container>(
        find
            .descendant(
              of: workspaceKey('entry-${entry.id}'),
              matching: find.byType(Container),
            )
            .first,
      );
      final color = (box.decoration! as BoxDecoration).color;
      expect(palette, contains(color));
      used.add(color!);
    }
    expect(used.length, greaterThan(1), reason: '默认登录条目应跨多组配色分布');

    final listRect = t.getRect(find.byType(ListView).last);
    final footerRect = t.getRect(find.textContaining('个条目'));
    expect(footerRect.top, greaterThanOrEqualTo(listRect.bottom));

    await tapWorkspace(t, 'entry-synthetic');
    final detailSlot = find.byWidgetPredicate(
      (w) =>
          w is Container &&
          w.constraints?.minWidth == KIconSize.entrySlotDetail &&
          w.constraints?.minHeight == KIconSize.entrySlotDetail,
    );
    expect(detailSlot, findsOneWidget);
    expect(workspaceKey('password-mask'), findsOneWidget);
  });

  testWidgets('单栏阅读页贴底滚动并通过底部内边距避让系统手势条', (t) async {
    t.view.padding = const FakeViewPadding(top: 32, bottom: 24);
    addTearDown(t.view.resetPadding);
    await mountWorkspace(
      t,
      api,
      size: const Size(393, 851),
      inputPlatform: TargetPlatform.android,
    );
    await tapWorkspace(t, 'entry-synthetic');
    final listFinder = find.byKey(const PageStorageKey('reader-synthetic'));
    final listRect = t.getRect(listFinder);
    expect(listRect.bottom, closeTo(851, 0.5));
    final listPadding =
        t.widget<ListView>(listFinder).padding! as EdgeInsetsDirectional;
    expect(listPadding.bottom, greaterThanOrEqualTo(24));
  });

  testWidgets('手机抽屉打开库信息呈现底部面板且系统返回关闭面板', (t) async {
    const size = Size(390, 844);
    await mountWorkspace(
      t,
      api,
      size: size,
      inputPlatform: TargetPlatform.android,
    );
    await tapWorkspace(t, 'workspace-drawer');
    await tapWorkspace(t, 'workspace-library-info');
    final panel = workspaceKey('vault-info-panel');
    final shell = find.ancestor(of: panel, matching: find.byType(KDialogShell));
    final surface = find
        .descendant(of: shell, matching: find.byType(KGlassSurface))
        .first;
    final rect = t.getRect(surface);
    expect(rect.width, closeTo(size.width, 1));
    expect(rect.bottom, closeTo(size.height, 1));
    expect(
      find.descendant(of: shell, matching: workspaceKey('vault-info-close')),
      findsOneWidget,
    );
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(panel, findsNothing);
    expect(workspaceKey('workspace-library-info'), findsOneWidget);
  });

  for (final (label, size) in [
    ('桌面', const Size(1280, 800)),
    ('窄屏', const Size(390, 844)),
  ]) {
    testWidgets('$label回收站隐藏搜索栏和排序，清空按钮在标题行', (t) async {
      final structApi = WorkspaceStructureFixture()..resetStructure();
      structApi.initialWorkspaceScope = const BrowseScopeView(
        kind: ScopeKindView.recycle,
      );
      structApi.browseReply = (_) =>
          workspacePage(entries: [recycledWorkspaceEntry], inRecycle: true);
      RustLib.dispose();
      RustLib.initMock(api: structApi);
      addTearDown(() {
        RustLib.dispose();
        RustLib.initMock(api: api);
      });
      await mountWorkspace(t, structApi, size: size, textScale: 1.3);

      expect(workspaceKey('workspace-search'), findsNothing);
      expect(workspaceKey('workspace-sort'), findsNothing);
      final headingFinder = workspaceKey('workspace-list-heading');
      final emptyFinder = workspaceKey('workspace-empty-recycle');
      expect(
        find.descendant(of: headingFinder, matching: emptyFinder),
        findsOneWidget,
      );
      final headingRect = t.getRect(headingFinder);
      final emptyRect = t.getRect(emptyFinder);
      expect(emptyRect.top, greaterThanOrEqualTo(headingRect.top));
      expect(emptyRect.bottom, lessThanOrEqualTo(headingRect.bottom));
      final emptyButton = t.widget<KButton>(emptyFinder);
      expect(emptyButton.kind, KButtonKind.danger);
      expect(emptyButton.layout, KButtonLayout.compact);
      expect(emptyButton.capsule, isTrue);

      expect(t.takeException(), isNull);
    });
  }

  GroupNodeView chain(int from, int to) => GroupNodeView(
    id: 'l$from',
    name: 'L$from',
    entryCount: 0,
    removeMenu: RemoveMenuKindView.moveToRecycle,
    children: from == to ? const [] : [chain(from + 1, to)],
  );

  GroupNodeView rootOf(List<GroupNodeView> children) => GroupNodeView(
    id: 'root',
    name: '合成密码库',
    entryCount: 0,
    removeMenu: RemoveMenuKindView.moveToRecycle,
    children: children,
  );

  testWidgets('桌面侧栏是可折叠的 7 层树，缩进封顶，深层有引导线和完整路径', (t) async {
    api.workspaceGroupsRoot = rootOf([chain(1, 7)]);
    addTearDown(() => api.workspaceGroupsRoot = workspaceRoot);
    await mountWorkspace(t, api);
    expect(workspaceKey('group-l1'), findsOneWidget);
    expect(workspaceKey('group-l2'), findsOneWidget);
    expect(workspaceKey('group-l3'), findsNothing);
    expect(workspaceKey('workspace-back'), findsNothing);
    final queries = api.workspaceQueries.length;
    for (var n = 2; n <= 6; n++) {
      await tapWorkspace(t, 'group-toggle-l$n');
    }
    expect(workspaceKey('group-l7'), findsOneWidget);
    expect(api.workspaceQueries.length, queries);
    double labelLeft(int n) => t
        .getTopLeft(
          find.descendant(
            of: workspaceKey('group-l$n'),
            matching: find.text('L$n'),
          ),
        )
        .dx;
    expect(labelLeft(5), lessThan(labelLeft(6)));
    expect(labelLeft(6), labelLeft(7));
    expect(
      find.descendant(
        of: workspaceKey('group-l7'),
        matching: workspaceKey('group-depth-guide'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: workspaceKey('group-l6'),
        matching: workspaceKey('group-depth-guide'),
      ),
      findsNothing,
    );
    expect(
      find.byWidgetPredicate(
        (w) => w is KTooltip && w.message == 'L1 / L2 / L3 / L4 / L5 / L6 / L7',
      ),
      findsOneWidget,
    );
    await tapWorkspace(t, 'group-toggle-l2');
    expect(workspaceKey('group-l3'), findsNothing);
  });

  testWidgets('从起始范围进入深层分组时，侧栏自动展开祖先', (t) async {
    api.workspaceGroupsRoot = rootOf([chain(1, 7)]);
    api.initialWorkspaceScope = const BrowseScopeView(
      kind: ScopeKindView.group,
      value: 'l7',
    );
    addTearDown(() {
      api.workspaceGroupsRoot = workspaceRoot;
      api.initialWorkspaceScope = const BrowseScopeView(
        kind: ScopeKindView.all,
      );
    });
    await mountWorkspace(t, api);
    expect(workspaceKey('group-l7'), findsOneWidget);
    expect(workspaceKey('workspace-back'), findsNothing);
  });

  testWidgets('回收站在侧栏折叠展开已删除分组，顶栏没有返回和排序', (t) async {
    const nested = GroupNodeView(
      id: 'nested',
      name: '旧子组',
      entryCount: 0,
      removeMenu: RemoveMenuKindView.deletePermanently,
      children: [],
    );
    api.workspaceRecycleGroups = const [
      GroupNodeView(
        id: 'old',
        name: '旧项目',
        entryCount: 0,
        removeMenu: RemoveMenuKindView.deletePermanently,
        children: [nested],
      ),
    ];
    api.browseReply = (call) => workspacePage(
      entries: [],
      inRecycle: call.scope.kind != ScopeKindView.all,
      scopeName: call.scope.value == 'old' ? '旧项目' : null,
    );
    addTearDown(() {
      api.workspaceRecycleGroups = const [];
      api.browseReply = null;
    });
    await mountWorkspace(t, api);
    expect(workspaceKey('workspace-recycle-toggle'), findsOneWidget);
    expect(workspaceKey('group-old'), findsNothing);
    await tapWorkspace(t, 'workspace-recycle-toggle');
    expect(workspaceKey('group-old'), findsOneWidget);
    expect(workspaceKey('group-nested'), findsNothing);
    expect(api.workspaceQueries.last.scope.kind, ScopeKindView.all);
    await tapWorkspace(t, 'group-old');
    expect(api.workspaceQueries.last.scope.value, 'old');
    expect(workspaceKey('workspace-back'), findsNothing);
    expect(workspaceKey('workspace-sort'), findsNothing);
    await tapWorkspace(t, 'group-toggle-old');
    expect(workspaceKey('group-nested'), findsOneWidget);
  });

  testWidgets('标题行图标按钮统一透明底，悬停才有底色', (t) async {
    await t.pumpWidget(
      MaterialApp(
        theme: keevaTheme(brightness: Brightness.light),
        home: Scaffold(
          body: Row(
            children: [
              for (final glyph in [Glyph.sidebar, Glyph.undo, Glyph.more])
                KIconAction(
                  key: Key('icon-${glyph.name}'),
                  glyph: glyph,
                  label: glyph.name,
                  onPressed: () {},
                ),
            ],
          ),
        ),
      ),
    );
    for (final glyph in [Glyph.sidebar, Glyph.undo, Glyph.more]) {
      final surface = find.descendant(
        of: find.byKey(Key('icon-${glyph.name}')),
        matching: find.byKey(const Key('k-action-surface')),
      );
      final decoration =
          t.widget<DecoratedBox>(surface).decoration as BoxDecoration;
      expect(decoration.color!.a, 0, reason: glyph.name);
    }
  });

  testWidgets('离开回收站范围后侧栏自动收起回收站，手点箭头可再展开', (t) async {
    api.workspaceRecycleGroups = const [
      GroupNodeView(
        id: 'old',
        name: '旧项目',
        entryCount: 0,
        removeMenu: RemoveMenuKindView.deletePermanently,
        children: [],
      ),
    ];
    api.initialWorkspaceScope = const BrowseScopeView(
      kind: ScopeKindView.group,
      value: 'old',
    );
    api.browseReply = (call) =>
        workspacePage(entries: [], inRecycle: call.scope.value == 'old');
    addTearDown(() {
      api.workspaceRecycleGroups = const [];
      api.initialWorkspaceScope = const BrowseScopeView(
        kind: ScopeKindView.all,
      );
      api.browseReply = null;
    });
    await mountWorkspace(t, api);
    expect(workspaceKey('group-old'), findsOneWidget);
    await tapWorkspace(t, 'group-all');
    expect(workspaceKey('group-old'), findsNothing);
    await tapWorkspace(t, 'workspace-recycle-toggle');
    expect(workspaceKey('group-old'), findsOneWidget);
    expect(api.workspaceQueries.last.scope.kind, ScopeKindView.all);
  });
}
