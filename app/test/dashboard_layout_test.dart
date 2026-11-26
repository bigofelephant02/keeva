// Dashboard 布局（里程碑 2 B）：只用合成数据，不接 Rust。

import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/pages/dashboard/dashboard_page.dart';
import 'package:keelune/pages/dashboard/synthetic.dart';
import 'package:keelune/theme/theme.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _pump(
  WidgetTester t, {
  DashboardAccess access = DashboardAccess.write,
}) async {
  t.view.physicalSize = const Size(1600, 1000);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      theme: keeluneTheme(brightness: Brightness.light),
      home: DashboardPage(vault: kSyntheticVault, access: access),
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
    for (final k in ['add-field', 'editor-save']) {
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
}
