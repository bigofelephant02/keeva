// Dashboard 布局（里程碑 2 B）：只用合成数据，不接 Rust。

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/pages/dashboard/dashboard_page.dart';
import 'package:keelune/pages/dashboard/synthetic.dart';
import 'package:keelune/theme/theme.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _pump(
  WidgetTester t, {
  DashboardAccess access = DashboardAccess.write,
  Size size = const Size(1600, 1000),
  DashboardSection section = DashboardSection.all,
  int? entry = 1,
}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      theme: keeluneTheme(brightness: Brightness.light),
      home: DashboardPage(
        vault: kSyntheticVault,
        access: access,
        initialSection: section,
        initialEntry: entry,
      ),
    ),
  );
  await t.pumpAndSettle();
}

void main() {
  testWidgets('侧栏显示导航、标签入口和分组', (t) async {
    await _pump(t);
    final sidebar = find.byKey(const Key('dashboard-sidebar'));
    expect(sidebar, findsOneWidget);
    for (final label in ['全部', '收藏', '标签', '分组', '回收站']) {
      expect(
        find.descendant(of: sidebar, matching: find.text(label)),
        findsWidgets,
      );
    }
    for (final g in kSyntheticVault.groups) {
      expect(
        find.descendant(of: sidebar, matching: find.text(g.name)),
        findsOneWidget,
      );
    }
  });

  testWidgets('列表显示合成条目', (t) async {
    await _pump(t);
    final list = find.byKey(const Key('dashboard-list'));
    expect(
      find.descendant(of: list, matching: find.text('Atlas 账号')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: list, matching: find.text('Beacon 邮箱')),
      findsOneWidget,
    );
  });

  testWidgets('点条目显示详情', (t) async {
    await _pump(t);
    await t.tap(find.byKey(const Key('entry-row-3')));
    await t.pumpAndSettle();
    final detail = find.byKey(const Key('entry-detail'));
    expect(
      find.descendant(of: detail, matching: find.text('Beacon 邮箱')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: detail, matching: find.text('用户名')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: detail, matching: find.text('••••••••••')),
      findsOneWidget,
    );
  });

  testWidgets('编辑态显示表单，取消回到详情', (t) async {
    await _pump(t);
    await t.tap(find.byKey(const Key('edit-entry')));
    await t.pumpAndSettle();
    final editor = find.byKey(const Key('entry-editor'));
    expect(editor, findsOneWidget);
    expect(
      find.descendant(of: editor, matching: find.byType(TextField)),
      findsAtLeastNWidgets(4),
    );
    expect(find.byKey(const Key('editor-save')), findsOneWidget);
    await t.tap(find.byKey(const Key('editor-cancel')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('entry-editor')), findsNothing);
    expect(find.byKey(const Key('entry-detail')), findsOneWidget);
  });

  testWidgets('未接入入口被禁用并带 tooltip「未接入」', (t) async {
    await _pump(t);
    for (final k in [
      'new-entry',
      'vault-generator',
      'lock-vault',
      'entry-more',
      'copy-field-username',
    ]) {
      final f = find.byKey(Key(k));
      expect(f, findsOneWidget, reason: k);
      expect(isUnwired(t.widget(f)), isTrue, reason: k);
      expect(
        find.ancestor(
          of: f,
          matching: find.byWidgetPredicate(
            (w) => w is Tooltip && w.message == kUnwired,
          ),
        ),
        findsOneWidget,
        reason: k,
      );
    }
    await t.tap(find.byKey(const Key('edit-entry')));
    await t.pumpAndSettle();
    for (final k in ['editor-save']) {
      expect(isUnwired(t.widget(find.byKey(Key(k)))), isTrue, reason: k);
    }
  });

  testWidgets('只读访问不显示编辑入口', (t) async {
    await _pump(t, access: DashboardAccess.read);
    expect(find.byKey(const Key('edit-entry')), findsNothing);
    expect(find.byKey(const Key('entry-more')), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(const Key('dashboard-sidebar')),
        matching: find.text('只读'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('侧栏入口可点：收藏、标签、分组、回收站进入本地视图', (t) async {
    await _pump(t);
    final handle = t.ensureSemantics();
    final list = find.byKey(const Key('dashboard-list'));
    Set<String> shown() => {
      for (final e in kSyntheticVault.everything)
        if (find
            .descendant(of: list, matching: find.text(e.title))
            .evaluate()
            .isNotEmpty)
          e.title,
    };
    final keys = [
      'nav-favorite',
      'nav-tags',
      for (final g in kSyntheticVault.groups) 'nav-group-${g.id}',
      'nav-recycle',
    ];
    for (final k in keys) {
      expect(
        t.getSemantics(find.byKey(Key(k))),
        isSemantics(
          isButton: true,
          hasEnabledState: true,
          isEnabled: true,
          hasTapAction: true,
        ),
        reason: k,
      );
    }

    // 收藏：只显示已收藏的合成条目。
    await t.tap(find.byKey(const Key('nav-favorite')));
    await t.pumpAndSettle();
    expect(shown(), {
      for (final e in kSyntheticVault.entries)
        if (e.favorite) e.title,
    });
    expect(
      t.getSemantics(find.byKey(const Key('nav-favorite'))),
      isSemantics(isSelected: true),
    );

    // 标签：打开「按标签筛选」，点选立即筛选并关闭。
    await t.tap(find.byKey(const Key('nav-tags')));
    await t.pumpAndSettle();
    final dialog = find.byKey(const Key('tag-filter-dialog'));
    expect(dialog, findsOneWidget);
    expect(
      find.descendant(of: dialog, matching: find.text('按标签筛选')),
      findsOneWidget,
    );
    expect(find.byKey(const Key('filter-tag-clear')), findsNothing);
    await t.tap(find.byKey(const Key('filter-tag-工作')));
    await t.pumpAndSettle();
    expect(dialog, findsNothing);
    expect(shown(), {
      for (final e in kSyntheticVault.entries)
        if (e.tags.contains('工作')) e.title,
    });
    // 再次打开：当前项有标记，可取消筛选。
    await t.tap(find.byKey(const Key('nav-tags')));
    await t.pumpAndSettle();
    expect(
      t.getSemantics(find.byKey(const Key('filter-tag-工作'))),
      isSemantics(isSelected: true),
    );
    await t.tap(find.byKey(const Key('filter-tag-clear')));
    await t.pumpAndSettle();
    expect(shown(), {for (final e in kSyntheticVault.entries) e.title});
    // 关闭按钮不改变筛选。
    await t.tap(find.byKey(const Key('nav-tags')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('tag-filter-close')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('tag-filter-dialog')), findsNothing);

    // 分组：只显示该分组的合成条目。
    for (final g in kSyntheticVault.groups) {
      await t.tap(find.byKey(Key('nav-group-${g.id}')));
      await t.pumpAndSettle();
      expect(shown(), {
        for (final e in kSyntheticVault.entries)
          if (e.group == g.id) e.title,
      }, reason: g.id);
    }

    // 回收站：进入已有的回收站视图。
    await t.tap(find.byKey(const Key('nav-recycle')));
    await t.pumpAndSettle();
    expect(shown(), {for (final e in kSyntheticVault.recycled) e.title});

    // 全部：回到完整列表。
    await t.tap(find.byKey(const Key('nav-all')));
    await t.pumpAndSettle();
    expect(shown(), {for (final e in kSyntheticVault.entries) e.title});
    handle.dispose();
  });

  testWidgets('图标栏模式：收起侧栏后只显示图标，再点恢复', (t) async {
    await _pump(t);
    final sidebar = find.byKey(const Key('dashboard-sidebar'));
    expect(t.getSize(sidebar).width, 240);
    await t.tap(find.byKey(const Key('toggle-sidebar')));
    await t.pumpAndSettle();
    expect(t.getSize(sidebar).width, 76);
    expect(
      find.descendant(of: sidebar, matching: find.text('全部')),
      findsNothing,
    );
    expect(find.byKey(const Key('nav-favorite')), findsOneWidget);
    await t.tap(find.byKey(const Key('toggle-sidebar')));
    await t.pumpAndSettle();
    expect(t.getSize(sidebar).width, 240);
  });

  testWidgets('中屏断点（621–930）：侧栏自动为 76 图标栏，列表 310', (t) async {
    await _pump(t, size: const Size(900, 800));
    expect(t.getSize(find.byKey(const Key('dashboard-sidebar'))).width, 76);
    expect(t.getSize(find.byKey(const Key('dashboard-list'))).width, 310);
    expect(find.byKey(const Key('entry-detail')), findsOneWidget);
  });

  testWidgets('窄屏断点（≤620）：侧栏 64，列表与详情互斥，返回回到列表', (t) async {
    await _pump(t, size: const Size(480, 800));
    expect(t.getSize(find.byKey(const Key('dashboard-sidebar'))).width, 64);
    expect(find.byKey(const Key('toggle-sidebar')), findsNothing);
    expect(find.byKey(const Key('dashboard-list')), findsOneWidget);
    expect(find.byKey(const Key('entry-detail')), findsNothing);
    await t.tap(find.byKey(const Key('entry-row-3')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('dashboard-list')), findsNothing);
    expect(find.byKey(const Key('dashboard-sidebar')), findsNothing);
    expect(find.byKey(const Key('entry-detail')), findsOneWidget);
    await t.tap(find.byKey(const Key('mobile-back')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('dashboard-list')), findsOneWidget);
    expect(find.byKey(const Key('entry-detail')), findsNothing);
  });

  testWidgets('回收站视图：标题、已删除条目、操作未接入，侧栏入口选中', (t) async {
    await _pump(t, section: DashboardSection.recycle, entry: 10);
    final list = find.byKey(const Key('dashboard-list'));
    expect(
      find.descendant(of: list, matching: find.text('回收站')),
      findsOneWidget,
    );
    for (final e in kSyntheticVault.recycled) {
      expect(
        find.descendant(of: list, matching: find.text(e.title)),
        findsOneWidget,
        reason: e.title,
      );
    }
    expect(
      find.descendant(of: list, matching: find.text('Atlas 账号')),
      findsNothing,
    );
    expect(find.byKey(const Key('new-entry')), findsNothing);
    final detail = find.byKey(const Key('entry-detail'));
    expect(
      find.descendant(of: detail, matching: find.text('旧项目账号')),
      findsOneWidget,
    );
    expect(find.byKey(const Key('edit-entry')), findsNothing);
    for (final k in ['empty-recycle', 'restore-entry', 'delete-forever']) {
      final f = find.byKey(Key(k));
      expect(f, findsOneWidget, reason: k);
      expect(isUnwired(t.widget(f)), isTrue, reason: k);
    }
    final handle = t.ensureSemantics();
    expect(
      t.getSemantics(find.byKey(const Key('nav-recycle'))),
      isSemantics(isEnabled: true, isSelected: true),
    );
    handle.dispose();
  });

  testWidgets('添加字段浮窗：打开后列出可添加项，选项未接入，Esc 关闭', (t) async {
    await _pump(t);
    await t.tap(find.byKey(const Key('edit-entry')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('field-popover')), findsNothing);
    await t.tap(find.byKey(const Key('add-field')));
    await t.pumpAndSettle();
    final pop = find.byKey(const Key('field-popover'));
    expect(pop, findsOneWidget);
    expect(
      find.descendant(of: pop, matching: find.text('自定义字段')),
      findsOneWidget,
    );
    final option = find.byKey(const Key('add-field-custom'));
    expect(isUnwired(t.widget(option)), isTrue);
    expect(
      find.ancestor(
        of: option,
        matching: find.byWidgetPredicate(
          (w) => w is Tooltip && w.message == kUnwired,
        ),
      ),
      findsOneWidget,
    );
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(find.byKey(const Key('field-popover')), findsNothing);
  });

  testWidgets('标签对话框：编辑页打开选择标签，勾选为本地状态，完成未接入，关闭返回', (t) async {
    await _pump(t);
    await t.tap(find.byKey(const Key('edit-entry')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('editor-tags')));
    await t.pumpAndSettle();
    final dialog = find.byKey(const Key('tag-dialog'));
    expect(dialog, findsOneWidget);
    expect(
      find.descendant(of: dialog, matching: find.text('选择标签')),
      findsOneWidget,
    );
    final work = find.byKey(const Key('tag-option-工作'));
    final personal = find.byKey(const Key('tag-option-个人'));
    expect(work, findsOneWidget);
    expect(personal, findsOneWidget);
    expect(t.widget<CheckboxListTile>(personal).value, isTrue);
    expect(t.widget<CheckboxListTile>(work).value, isFalse);
    await t.tap(work);
    await t.pumpAndSettle();
    expect(t.widget<CheckboxListTile>(work).value, isTrue);
    final apply = find.byKey(const Key('tag-dialog-apply'));
    expect(isUnwired(t.widget(apply)), isTrue);
    await t.tap(find.byKey(const Key('tag-dialog-close')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('tag-dialog')), findsNothing);
  });
}
