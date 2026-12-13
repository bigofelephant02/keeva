import 'dart:async';
import 'dart:ui' show Tristate;

import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kSecondaryMouseButton;
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart' show LogicalKeyboardKey, MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/pages/app_shell.dart';
import 'package:keelune/src/rust/api/menu.dart';
import 'package:keelune/src/rust/api/session.dart';
import 'package:keelune/src/rust/api/session_views.dart';
import 'package:keelune/src/rust/api/vault.dart';
import 'package:keelune/src/rust/api/workspace.dart';
import 'package:keelune/src/rust/api/workspace_draft.dart';
import 'package:keelune/src/rust/api/workspace_save.dart';
import 'package:keelune/src/rust/frb_generated.dart';
import 'package:keelune/theme/theme.dart';
import 'package:keelune/ui/ui.dart';
import 'package:keelune/ui/glyphs.dart';
import 'package:material_ui/material_ui.dart';

import 'support/access_fixture.dart' show unchanged;
import 'support/draft_fixture.dart';
import 'support/workspace_fixture.dart';
import 'support/workspace_harness.dart';

class _OrderedFieldsFixture extends WorkspaceDraftFixture {
  bool withCustomFields = false;
  EntryDetailView? savedEntry;
  GroupNodeView? customRoot;

  @override
  void resetDraft() {
    super.resetDraft();
    withCustomFields = false;
    savedEntry = null;
    customRoot = null;
  }

  @override
  WorkspaceStartView crateApiWorkspaceWorkspaceStart({int? navigationDepth}) {
    final start = super.crateApiWorkspaceWorkspaceStart(
      navigationDepth: navigationDepth,
    );
    final root = customRoot;
    if (root == null) return start;
    return WorkspaceStartView(
      session: start.session,
      groups: root,
      recycleGroups: start.recycleGroups,
      tags: start.tags,
      scope: start.scope,
      writeRestriction: start.writeRestriction,
      totalEntries: start.totalEntries,
      favoriteEntries: start.favoriteEntries,
    );
  }

  @override
  List<DraftGroupView> crateApiWorkspaceWorkspaceDraftGroups({
    required String session,
  }) => flattenDraftGroups(customRoot ?? workspaceGroupsRoot);

  @override
  EntryDetailView crateApiWorkspaceWorkspaceEntry({
    required String session,
    required String id,
  }) {
    if (savedEntry case final entry? when entry.id == id) return entry;
    final detail = super.crateApiWorkspaceWorkspaceEntry(
      session: session,
      id: id,
    );
    if (!withCustomFields) return detail;
    return EntryDetailView(
      id: detail.id,
      fields: [
        ...detail.fields.take(4),
        fieldView(key: 'Alpha', value: '合成字段一'),
        fieldView(key: 'Zulu', value: '合成字段二'),
        ...detail.fields.skip(4),
      ],
      notes: detail.notes,
      tags: detail.tags,
    );
  }

  @override
  DraftView crateApiWorkspaceDraftWorkspaceBeginDraft({
    required String session,
    String? entryId,
    String? groupId,
  }) {
    final draft = super.crateApiWorkspaceDraftWorkspaceBeginDraft(
      session: session,
      entryId: entryId,
      groupId: groupId,
    );
    if (!withCustomFields) return draft;
    final standard = draft.fields.where((field) => field.fixedName).toList();
    return current = draftProjection(
      draft,
      fields: [
        ...standard.take(4),
        draftField('Alpha', '合成字段一', fixed: false),
        draftField('Zulu', '合成字段二', fixed: false),
        ...standard.skip(4),
      ],
    );
  }
}

void main() {
  final api = _OrderedFieldsFixture();
  RustLib.initMock(api: api);
  setUp(api.resetDraft);

  Finder field(String name) => find.descendant(
    of: workspaceKey(name),
    matching: find.byType(EditableText),
  );

  Finder inside(Finder parent, Finder child) =>
      find.descendant(of: parent, matching: child);
  Finder mark(Finder parent) => inside(parent, workspaceKey('entry-identity'));
  Finder glyph(IdentityGlyph glyph) =>
      find.byWidgetPredicate((w) => w is IdentityGlyphIcon && w.glyph == glyph);

  for (final (layout, size, scale) in [
    ('窄屏', const Size(320, 844), 1.3),
    ('中宽', const Size(760, 800), 1.3),
    ('桌面', const Size(1280, 800), 1.0),
  ]) {
    testWidgets('$layout从阅读切换到编辑时保留字段卡和徽标的对齐', (t) async {
      await mountWorkspace(t, api, size: size, textScale: scale);
      await tapWorkspace(t, 'entry-synthetic');
      final reader = find.byKey(const PageStorageKey('reader-synthetic'));
      final card = workspaceKey('workspace-field-card');
      final readingCard = t.getRect(inside(reader, card));
      final readerBounds = t.getRect(reader);
      expect(readingCard.left, greaterThan(readerBounds.left));
      expect(
        readingCard.left - readerBounds.left,
        closeTo(readerBounds.right - readingCard.right, 1),
      );
      final username = workspaceKey('field-UserName');
      expect(
        t.getCenter(inside(username, find.text('lin@atlas.example'))).dy,
        closeTo(t.getCenter(workspaceKey('copy-UserName')).dy, 1),
      );
      final readingBadge = t.getTopLeft(mark(reader));
      final readerTitle = workspaceKey('workspace-reader-title');
      final readingTitle = t.getTopLeft(readerTitle);
      final readingStyle = t.widget<Text>(readerTitle).style;
      const firstGlyph = TextSelection(baseOffset: 0, extentOffset: 1);
      final paragraph = t.renderObject<RenderParagraph>(readerTitle);
      final readingGlyph = paragraph.localToGlobal(
        paragraph.getBoxesForSelection(firstGlyph).single.toRect().topLeft,
      );
      const icons = {
        'UserName': IdentityGlyph.identity,
        'Password': IdentityGlyph.lock,
      };
      double fieldAxis(String row, IdentityGlyph icon) =>
          t.getTopLeft(inside(workspaceKey(row), glyph(icon))).dx;
      final readingAxes = {
        for (final entry in icons.entries)
          entry.key: fieldAxis('field-${entry.key}', entry.value),
      };

      await t.tap(workspaceKey('workspace-edit-entry'));
      await t.pumpAndSettle();
      final editor = workspaceKey('workspace-draft-editor');
      final editingBadge = t.getTopLeft(mark(editor));
      final verticalShift = editingBadge.dy - readingBadge.dy;
      expect(editingBadge.dx, readingBadge.dx, reason: '标题徽标左边缘');
      if (layout == '中宽') {
        expect(verticalShift, lessThan(0), reason: '删除空工具栏后内容上移');
      } else {
        expect(verticalShift, closeTo(0, 1), reason: '保留工具栏的布局不变');
      }
      final editingCard = t.getRect(inside(editor, card));
      expect(editingCard.left, readingCard.left, reason: '字段卡左边缘');
      expect(editingCard.right, readingCard.right, reason: '字段卡右边缘');
      expect(
        editingCard.top - editingBadge.dy,
        closeTo(readingCard.top - readingBadge.dy, 1),
        reason: '字段卡与标题徽标的相对间距',
      );
      final nameRow = workspaceKey('draft-field-UserName');
      final nameLabels = inside(nameRow, find.text('用户名'));
      expect(nameLabels, findsOneWidget);
      final nameBadge = find
          .ancestor(
            of: inside(nameRow, glyph(IdentityGlyph.identity)),
            matching: find.byType(Container),
          )
          .first;
      final nameInput = inside(nameRow, find.byType(KInputSurface));
      expect(
        t.getTopLeft(nameInput).dx,
        closeTo(t.getTopLeft(nameBadge).dx, 1),
        reason: '字段输入左缘与阅读轴对齐',
      );
      final editingTitle = field('workspace-draft-title');
      final editingOrigin = t.getTopLeft(editingTitle);
      expect(editingOrigin.dx, readingTitle.dx, reason: '标题文字左边缘');
      expect(
        editingOrigin.dy,
        closeTo(readingTitle.dy + verticalShift, 1),
        reason: '标题与徽标共同移动',
      );
      final editable = t.state<EditableTextState>(editingTitle).renderEditable;
      final editingGlyph = editable.localToGlobal(
        editable.getBoxesForSelection(firstGlyph).single.toRect().topLeft,
      );
      expect(editingGlyph.dx, closeTo(readingGlyph.dx, 1), reason: '首字横坐标');
      expect(
        editingGlyph.dy,
        closeTo(readingGlyph.dy + verticalShift, 1),
        reason: '首字与徽标共同移动',
      );
      final editingStyle = t.widget<EditableText>(editingTitle).style;
      expect(editingStyle.fontSize, readingStyle?.fontSize);
      expect(editingStyle.fontWeight, readingStyle?.fontWeight);
      expect(editingStyle.height, readingStyle?.height);
      for (final entry in icons.entries) {
        expect(
          fieldAxis('draft-field-${entry.key}', entry.value),
          readingAxes[entry.key],
          reason: '${entry.key} 徽标左边缘',
        );
      }
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('单栏阅读顶栏保留顶距，切到编辑时控件高度不变', (t) async {
    await mountWorkspace(t, api, size: const Size(390, 844));
    await tapWorkspace(t, 'entry-synthetic');
    final back = workspaceKey('workspace-back');
    final readerBounds = t.getRect(back);
    final toolbar = find
        .ancestor(of: back, matching: find.byType(SafeArea))
        .first;
    expect(readerBounds.top - t.getTopLeft(toolbar).dy, greaterThan(0));
    await tapWorkspace(t, 'workspace-edit-entry');
    final cancel = t.getRect(workspaceKey('workspace-draft-cancel'));
    expect(cancel.top, closeTo(readerBounds.top, 1));
    expect(cancel.bottom, closeTo(readerBounds.bottom, 1));
  });

  testWidgets('宽屏编辑底栏贴齐字段卡，普通字段两侧留白相等', (t) async {
    await mountWorkspace(t, api, size: const Size(1760, 920));
    await tapWorkspace(t, 'entry-synthetic');
    await tapWorkspace(t, 'workspace-edit-entry');
    final card = workspaceKey('workspace-field-card');
    final save = workspaceKey('workspace-draft-save');
    expect(t.getTopRight(save).dx, closeTo(t.getTopRight(card).dx, 1));
    final cancel = t.getRect(workspaceKey('workspace-draft-cancel'));
    final saveBounds = t.getRect(save);
    expect(cancel.center.dy, closeTo(saveBounds.center.dy, 1));
    expect(cancel.right, lessThan(saveBounds.left));
    expect(
      saveBounds.bottom,
      lessThan(t.getRect(workspaceKey('workspace-draft-editor')).bottom),
    );

    final totp = workspaceKey('workspace-draft-totp');
    final tags = workspaceKey('workspace-draft-tags');
    expect(t.getRect(totp).top, greaterThan(t.getRect(tags).bottom));
    final row = workspaceKey('draft-field-UserName');
    final input = t.getRect(inside(row, find.byType(KInputSurface)));
    final text = t.getRect(field('draft-field-UserName'));
    final left = text.left - input.left;
    expect(left, greaterThan(0));
    expect(input.right - text.right, closeTo(left, 1));
  });

  testWidgets('阅读和编辑按相同顺序显示字段，备注最后', (t) async {
    api.withCustomFields = true;
    await mountWorkspace(t, api, size: const Size(1280, 1500));
    await tapWorkspace(t, 'entry-synthetic');
    const order = ['UserName', 'Password', 'URL', 'Alpha', 'Zulu', 'Notes'];
    void expectOrder(String prefix) {
      final positions = [
        for (final name in order)
          t.getTopLeft(workspaceKey('$prefix-$name')).dy,
      ];
      expect(positions, orderedEquals([...positions]..sort()));
    }

    expectOrder('field');
    await tapWorkspace(t, 'workspace-edit-entry');
    expectOrder('draft-field');
  });

  testWidgets('窄屏阅读把返回、编辑和收藏放在标题上方', (t) async {
    await mountWorkspace(t, api, size: const Size(320, 844), textScale: 1.3);
    await tapWorkspace(t, 'entry-synthetic');
    final reader = find.byKey(const PageStorageKey('reader-synthetic'));
    final top = t.getTopLeft(mark(reader)).dy;
    final back = t.getCenter(workspaceKey('workspace-back'));
    for (final key in [
      'workspace-edit-entry',
      'workspace-favorite',
      'workspace-entry-actions',
    ]) {
      final action = workspaceKey(key);
      expect(t.getRect(action).bottom, lessThanOrEqualTo(top));
      expect(t.getCenter(action).dy, back.dy);
    }
    await tapWorkspace(t, 'workspace-favorite');
    expect(api.favoriteRequests.single, ('synthetic', false));
    await tapWorkspace(t, 'workspace-entry-actions');
    expect(workspaceKey('workspace-entry-remove'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    await tapWorkspace(t, 'workspace-edit-entry');
    expect(workspaceKey('workspace-draft-editor'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('分组和标签面板获焦，Escape 只关闭面板并归还焦点', (t) async {
    await mountWorkspace(t, api, size: const Size(1280, 1200));
    await tapWorkspace(t, 'entry-synthetic');
    await tapWorkspace(t, 'workspace-edit-entry');
    await t.enterText(field('workspace-draft-title'), '合成修改');
    await t.pump();
    for (final (trigger, panelAction) in [
      ('workspace-draft-group', '选定此分组'),
      ('workspace-draft-tags', '完成'),
    ]) {
      await tapWorkspace(t, trigger);
      final label = find.widgetWithText(KButton, panelAction);
      expect(label, findsOneWidget);
      final focused = FocusManager.instance.primaryFocus?.context;
      expect(
        focused?.findAncestorWidgetOfExactType<KIconAction>()?.label ??
            focused?.findAncestorWidgetOfExactType<KButton>()?.label,
        panelAction == '完成' ? '完成' : '关闭',
      );
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(label, findsNothing);
      expect(find.text('放弃修改？'), findsNothing);
      expect(workspaceKey('workspace-draft-editor'), findsOneWidget);
      final returned = FocusManager.instance.primaryFocus?.context;
      expect(
        returned?.findAncestorWidgetOfExactType<KListAction>()?.key,
        Key(trigger),
      );
    }
    expect(api.discarded, isEmpty);
  });

  testWidgets('窄屏任务面板的输入和动作避让键盘', (t) async {
    const size = Size(390, 844);
    const keyboard = 300.0;
    await mountWorkspace(t, api, size: size, textScale: 1.3);
    await tapWorkspace(t, 'entry-synthetic');
    await t.scrollUntilVisible(
      workspaceKey('workspace-attachment-preview'),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tapWorkspace(t, 'workspace-attachment-preview');
    final mediaClose = workspaceKey('workspace-media-close');
    final mediaContent = workspaceKey('workspace-attachment-content');
    t.view.viewInsets = const FakeViewPadding(bottom: keyboard);
    await t.pumpAndSettle();
    expect(t.getBottomRight(mediaContent).dy, lessThan(size.height - keyboard));
    expect(mediaClose.hitTestable(), findsOneWidget);
    t.view.resetViewInsets();
    await tapWorkspace(t, 'workspace-media-close');

    await tapWorkspace(t, 'workspace-edit-entry');
    await t.scrollUntilVisible(
      workspaceKey('workspace-draft-totp'),
      180,
      scrollable: inside(
        workspaceKey('workspace-draft-editor'),
        find.byType(Scrollable),
      ).first,
    );
    await tapWorkspace(t, 'workspace-draft-totp');
    await tapWorkspace(t, 'workspace-totp-manual');
    final input = field('workspace-draft-prompt-input');
    expect(t.widget<EditableText>(input).focusNode.hasFocus, isTrue);
    t.view.viewInsets = const FakeViewPadding(bottom: keyboard);
    await t.pumpAndSettle();
    final preview = workspaceKey('workspace-totp-manual-preview');
    expect(t.getBottomRight(input).dy, lessThan(size.height - keyboard));
    expect(t.getBottomRight(preview).dy, lessThan(size.height - keyboard));
    expect(preview.hitTestable(), findsOneWidget);
    api.totpManualPreview = () => throw TotpSetupErrorView.invalidConfig;
    await t.enterText(input, 'invalid-synthetic');
    await t.pump();
    await t.tap(preview);
    await t.pumpAndSettle();
    expect(t.widget<EditableText>(input).controller.text, 'invalid-synthetic');
    expect(t.widget<EditableText>(input).focusNode.hasFocus, isTrue);
    expect(preview.hitTestable(), findsOneWidget);
    expect(api.totpConfirmations, isEmpty);
    api.totpManualPreview = () => totpPreview();
    await t.tap(preview);
    await t.pumpAndSettle();
    final confirm = workspaceKey('workspace-totp-confirm');
    expect(t.getBottomRight(confirm).dy, lessThan(size.height - keyboard));
    expect(confirm.hitTestable(), findsOneWidget);
    await t.tap(confirm);
    await t.pumpAndSettle();
    expect(api.totpConfirmations, hasLength(1));
    expect(api.updates, isEmpty);
    expect(t.takeException(), isNull);
  });

  testWidgets('非保护标题和备注随内容增高', (t) async {
    await mountWorkspace(t, api, size: const Size(390, 844), textScale: 1.3);
    await tapWorkspace(t, 'entry-synthetic');
    await tapWorkspace(t, 'workspace-edit-entry');
    final title = field('workspace-draft-title');
    final titleHeight = t.getSize(title).height;
    await t.enterText(title, List.filled(4, '合成条目长标题').join());
    await t.pumpAndSettle();
    expect(t.getSize(title).height, greaterThan(titleHeight));

    final notes = field('draft-field-Notes');
    await t.scrollUntilVisible(
      notes,
      180,
      scrollable: inside(
        workspaceKey('workspace-draft-editor'),
        find.byType(Scrollable),
      ).first,
    );
    expect(t.widget<EditableText>(notes).minLines, 1);
    final notesHeight = t.getSize(notes).height;
    await t.enterText(notes, List.filled(6, '合成备注长内容').join('\n'));
    await t.pumpAndSettle();
    expect(t.getSize(notes).height, greaterThan(notesHeight));
    expect(t.takeException(), isNull);
  });

  testWidgets('登录条目在列表、阅读和编辑使用同一首字', (t) async {
    await mountWorkspace(t, api);
    final row = workspaceKey('entry-synthetic');
    expect(inside(mark(row), find.text('A')), findsOneWidget);
    await tapWorkspace(t, 'entry-synthetic');
    final reader = find.byKey(const PageStorageKey('reader-synthetic'));
    expect(inside(mark(reader), find.text('A')), findsOneWidget);
    await tapWorkspace(t, 'workspace-edit-entry');
    final editor = mark(workspaceKey('workspace-draft-editor'));
    expect(inside(editor, find.text('A')), findsOneWidget);
    await t.enterText(field('workspace-draft-title'), '「海图」');
    await t.pump();
    expect(inside(editor, find.text('海')), findsOneWidget);
    expect(inside(mark(row), find.text('A')), findsOneWidget);
  });

  testWidgets('自定义图在列表、阅读和编辑保留原色', (t) async {
    final image = find.byWidgetPredicate(
      (w) => w is Image && w.image is MemoryImage,
    );
    await mountWorkspace(t, api);
    final row = mark(workspaceKey('entry-aurora'));
    final original = t.widget<Image>(inside(row, image));
    expect(original.color, isNull);
    await tapWorkspace(t, 'entry-aurora');
    final reader = mark(find.byKey(const PageStorageKey('reader-aurora')));
    final reading = t.widget<Image>(inside(reader, image));
    expect(reading.image, original.image);
    expect(reading.color, isNull);
    await tapWorkspace(t, 'workspace-edit-entry');
    await t.enterText(field('workspace-draft-title'), '自定义标题');
    await t.pump();
    final editor = mark(workspaceKey('workspace-draft-editor'));
    final editing = t.widget<Image>(inside(editor, image));
    expect(editing.image, original.image);
    expect(editing.color, isNull);
    expect(inside(editor, find.text('自')), findsNothing);
  });

  Future<void> press(WidgetTester t, LogicalKeyboardKey key) async {
    await t.sendKeyEvent(key);
    await t.pumpAndSettle();
  }

  testWidgets('工作区菜单再次点击排序触发器关闭', (t) async {
    await mountWorkspace(t, api);
    await tapWorkspace(t, 'workspace-sort');
    expect(find.byType(KMenuRow), findsWidgets);
    await tapWorkspace(t, 'workspace-sort');
    expect(find.byType(KMenuRow), findsNothing);
  });

  testWidgets('工作区菜单点击空白归焦，点击搜索保留输入焦点', (t) async {
    await mountWorkspace(t, api);
    final sort = t
        .widget<KIconAction>(workspaceKey('workspace-sort'))
        .focusNode!;
    await tapWorkspace(t, 'workspace-sort');
    await t.tapAt(const Offset(1000, 720));
    await t.pumpAndSettle();
    expect(find.byType(KMenuRow), findsNothing);
    expect(sort.hasPrimaryFocus, isTrue);
    await tapWorkspace(t, 'workspace-sort');
    FocusManager.instance.primaryFocus!.unfocus();
    await t.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus, isA<FocusScopeNode>());
    await t.tapAt(const Offset(1000, 720));
    await t.pumpAndSettle();
    expect(sort.hasPrimaryFocus, isTrue);
    await tapWorkspace(t, 'workspace-sort');
    final search = field('workspace-search');
    await t.tap(search);
    await t.pumpAndSettle();
    expect(find.byType(KMenuRow), findsNothing);
    expect(t.widget<EditableText>(search).focusNode.hasPrimaryFocus, isTrue);
  });

  testWidgets('工作区菜单关闭后保留按钮和 Tab 焦点', (t) async {
    await mountWorkspace(t, api);
    final sort = t
        .widget<KIconAction>(workspaceKey('workspace-sort'))
        .focusNode!;
    sort.requestFocus();
    await t.pumpAndSettle();
    await press(t, LogicalKeyboardKey.tab);
    final next = FocusManager.instance.primaryFocus;
    expect(next, isNot(sort));
    await tapWorkspace(t, 'workspace-sort');
    await press(t, LogicalKeyboardKey.tab);
    expect(find.byType(KMenuRow), findsNothing);
    expect(FocusManager.instance.primaryFocus, same(next));
    await tapWorkspace(t, 'workspace-sort');
    await tapWorkspace(t, 'workspace-favorites');
    expect(find.byType(KMenuRow), findsNothing);
    expect(
      t
          .getSemantics(workspaceKey('workspace-favorites'))
          .flagsCollection
          .isFocused,
      Tristate.isTrue,
    );
  });

  testWidgets('工作区菜单标签空态可用 Escape 和 Tab 退出', (t) async {
    final original = api.workspaceTags;
    api.workspaceTags = const [];
    addTearDown(() => api.workspaceTags = original);
    await mountWorkspace(t, api);
    final trigger = t
        .widget<KListAction>(
          inside(workspaceKey('workspace-tags'), find.byType(KListAction)),
        )
        .focusNode!;
    trigger.requestFocus();
    await t.pumpAndSettle();
    await press(t, LogicalKeyboardKey.tab);
    final next = FocusManager.instance.primaryFocus;
    expect(next, isNot(trigger));
    await tapWorkspace(t, 'workspace-tags');
    expect(find.text('暂无标签'), findsOneWidget);
    await press(t, LogicalKeyboardKey.escape);
    expect(find.text('暂无标签'), findsNothing);
    expect(trigger.hasPrimaryFocus, isTrue);
    await press(t, LogicalKeyboardKey.enter);
    expect(find.text('暂无标签'), findsOneWidget);
    await press(t, LogicalKeyboardKey.tab);
    expect(find.text('暂无标签'), findsNothing);
    expect(FocusManager.instance.primaryFocus, same(next));
  });

  testWidgets('工作区菜单模板键盘导航和选中语义', (t) async {
    await mountWorkspace(t, api);
    await tapWorkspace(t, 'workspace-new-entry');
    await tapWorkspace(t, 'workspace-draft-template');
    final login = find.widgetWithText(KMenuRow, '登录账号');
    final note = find.widgetWithText(KMenuRow, '安全笔记');
    expect(t.getSemantics(login).flagsCollection.isSelected, Tristate.isTrue);
    expect(t.widget<KMenuRow>(login).focusNode?.hasPrimaryFocus, isTrue);
    await press(t, LogicalKeyboardKey.arrowDown);
    expect(t.widget<KMenuRow>(note).focusNode?.hasPrimaryFocus, isTrue);
    expect(t.getSemantics(note).flagsCollection.isSelected, Tristate.isFalse);
    await press(t, LogicalKeyboardKey.enter);
    expect(api.updates.last.change.template, DraftTemplateView.secureNote);
  });

  testWidgets('工作区菜单标签聚焦当前项并支持键盘筛选', (t) async {
    await mountWorkspace(t, api);
    await tapWorkspace(t, 'workspace-tags');
    final team = workspaceKey('workspace-tag-团队');
    final work = workspaceKey('workspace-tag-工作');
    expect(t.widget<KMenuRow>(team).focusNode?.hasPrimaryFocus, isTrue);
    await press(t, LogicalKeyboardKey.arrowDown);
    expect(t.widget<KMenuRow>(work).focusNode?.hasPrimaryFocus, isTrue);
    await press(t, LogicalKeyboardKey.enter);
    await tapWorkspace(t, 'workspace-tags');
    expect(t.widget<KMenuRow>(work).focusNode?.hasPrimaryFocus, isTrue);
    expect(t.getSemantics(work).flagsCollection.isSelected, Tristate.isTrue);
    await press(t, LogicalKeyboardKey.home);
    final cancel = find.widgetWithText(KMenuRow, '取消筛选');
    expect(t.widget<KMenuRow>(cancel).focusNode?.hasPrimaryFocus, isTrue);
    await press(t, LogicalKeyboardKey.end);
    expect(t.widget<KMenuRow>(work).focusNode?.hasPrimaryFocus, isTrue);
    await press(t, LogicalKeyboardKey.escape);
    expect(cancel, findsNothing);
    await press(t, LogicalKeyboardKey.enter);
    expect(cancel, findsOneWidget);
  });

  testWidgets('新建模板选择器在文字后显示箭头', (t) async {
    await mountWorkspace(t, api, size: const Size(320, 844), textScale: 1.3);
    await tapWorkspace(t, 'workspace-new-entry');
    final template = workspaceKey('workspace-draft-template');
    final label = inside(template, find.byType(Text));
    final arrow = inside(template, find.byType(GlyphIcon));
    final group = inside(
      workspaceKey('workspace-draft-group'),
      find.byType(Text),
    );
    final groupStyle = t.widget<Text>(group).style!;
    final templateStyle = t.widget<Text>(label).style!;
    expect(templateStyle.fontSize, groupStyle.fontSize);
    expect(templateStyle.height, groupStyle.height);
    expect(t.getBottomRight(label).dx, lessThan(t.getTopLeft(arrow).dx));
    expect(t.widget<GlyphIcon>(arrow).glyph, Glyph.chevron);
    await tapWorkspace(t, 'workspace-draft-template');
    expect(find.widgetWithText(KMenuRow, '安全笔记'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('新建草稿用当前标题首字，空标题不使用模板名称', (t) async {
    await mountWorkspace(t, api);
    await tapWorkspace(t, 'workspace-new-entry');
    final editor = mark(workspaceKey('workspace-draft-editor'));
    final title = field('workspace-draft-title');
    expect(inside(editor, glyph(IdentityGlyph.key)), findsOneWidget);
    expect(inside(editor, find.byType(Text)), findsNothing);
    await t.enterText(title, '  (a)');
    await t.pump();
    expect(inside(editor, find.text('A')), findsOneWidget);
    await t.enterText(title, '「」');
    await t.pump();
    expect(inside(editor, glyph(IdentityGlyph.key)), findsOneWidget);
    await t.tap(find.widgetWithText(KButton, '登录账号'));
    await t.pumpAndSettle();
    await t.tap(find.text('银行卡'));
    await t.pumpAndSettle();
    expect(inside(editor, glyph(IdentityGlyph.card)), findsOneWidget);
    await t.enterText(title, '测试卡');
    await t.pump();
    expect(inside(editor, glyph(IdentityGlyph.card)), findsOneWidget);
    expect(inside(editor, find.byType(Text)), findsNothing);
  });

  testWidgets('新建登录条目保存或换会话后保留草稿色组', (t) async {
    const phone = Size(390, 844);
    String? id;
    api.browseReply = (call) => workspacePage(
      entries: [
        if (id != null)
          browseEntry(
            id: id!,
            title: '测试',
            template: DraftTemplateView.login,
            groupId: 'root',
            groupName: '根分组',
            titleSection: 'C',
          ),
      ],
      selectedMatches: id != null && call.selectedId == id,
    );
    api.saveReply = (_) async {
      id = 'old-session/${api.current!.draftId}';
      api.savedEntry = EntryDetailView(
        id: id!,
        fields: const [],
        tags: const [],
      );
      api.current = null;
      return ReplyView(
        changed: false,
        effects: const [],
        events: [
          EventView.save(
            event: SaveEventView.saved(
              entryId: id!,
              groupId: 'root',
              newlyCreated: true,
              groupChanged: false,
              targetScope: const BrowseScopeView(
                kind: ScopeKindView.group,
                value: 'root',
              ),
              clearSearch: true,
              rememberScope: true,
            ),
          ),
        ],
      );
    };
    Color? tone(Finder scope) =>
        (t.widget<Container>(mark(scope)).decoration! as BoxDecoration).color;
    await mountWorkspace(t, api, size: phone);
    await tapWorkspace(t, 'workspace-new-entry');
    final uuid = api.current!.draftId;
    await t.enterText(field('workspace-draft-title'), '测试');
    await t.pumpAndSettle();
    final draftTone = tone(workspaceKey('workspace-draft-editor'));
    expect(draftTone, isNotNull);
    await tapWorkspace(t, 'workspace-draft-save');
    final savedRow = workspaceKey('entry-$id');
    expect(tone(savedRow), KUi.of(t.element(savedRow)).colors.surface);
    await tapWorkspace(t, 'entry-$id');
    expect(tone(find.byKey(PageStorageKey('reader-$id'))), draftTone);
    await t.pumpWidget(const SizedBox());
    id = 'new-session/$uuid';
    await mountWorkspace(t, api, size: phone);
    expect(tone(workspaceKey('entry-$id')), draftTone);
  });

  testWidgets('密码保护标记关闭后，显示密码仍使用敏感输入', (t) async {
    final draft = api.crateApiWorkspaceDraftWorkspaceBeginDraft(
      session: 'session',
      entryId: 'synthetic',
    );
    api.current = draftProjection(
      draft,
      fields: [draftField('Title', '合成标题'), draftField('Password', '合成密码')],
    );
    await mountWorkspace(t, api);
    KInputSurface input(String key) => t.widget<KInputSurface>(
      inside(workspaceKey(key), find.byType(KInputSurface)),
    );
    expect(input('workspace-draft-title').sensitive, isFalse);
    expect(input('draft-field-Password').sensitive, isTrue);
    await tapWorkspace(t, 'draft-reveal-Password');
    expect(input('draft-field-Password').obscure, isFalse);
    expect(input('draft-field-Password').sensitive, isTrue);
  });

  testWidgets('受保护的草稿标题不产生可见首字', (t) async {
    final draft = api.crateApiWorkspaceDraftWorkspaceBeginDraft(
      session: 'session',
      entryId: 'synthetic',
    );
    api.current = draftProjection(
      draft,
      fields: [draftField('Title', '合成标题', secret: true)],
    );
    await mountWorkspace(t, api);
    final editor = mark(workspaceKey('workspace-draft-editor'));
    expect(inside(editor, glyph(IdentityGlyph.key)), findsOneWidget);
    expect(inside(editor, find.byType(Text)), findsNothing);
    await t.enterText(field('workspace-draft-title'), '新的合成标题');
    await t.pump();
    expect(inside(editor, glyph(IdentityGlyph.key)), findsOneWidget);
    expect(inside(editor, find.byType(Text)), findsNothing);
  });

  testWidgets('草稿不显示历史按钮，无缺少字段时直接展开自定义字段', (t) async {
    await mountWorkspace(t, api);
    await tapWorkspace(t, 'entry-synthetic');
    await tapWorkspace(t, 'workspace-edit-entry');
    expect(workspaceKey('workspace-draft-undo'), findsNothing);
    expect(workspaceKey('workspace-draft-redo'), findsNothing);

    final card = workspaceKey('workspace-field-card');
    await tapWorkspace(t, 'workspace-draft-add-field');
    final custom = workspaceKey('workspace-draft-custom-field');
    expect(custom, findsOneWidget);
    expect(t.getTopLeft(custom).dy - t.getBottomLeft(card).dy, KSpace.sm);
    expect(workspaceKey('workspace-draft-editor'), findsOneWidget);
    expect(api.updates, isEmpty);
  });

  testWidgets('草稿原生菜单使用 Rust 的修订与文本焦点组', (t) async {
    const channel = MethodChannel('keelune/platform');
    final reports = <Map<Object?, Object?>>[];
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'setMenuItems') reports.add(call.arguments as Map);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    late MockStreamHandlerEventSink events;
    api.projectUpdate = (_, reply, change) => switch (change.kind) {
      DraftChangeKindView.undo => draftProjection(
        reply,
        fields: [draftField('Title', 'Atlas 工作空间'), ...reply.fields.skip(1)],
        canUndo: false,
        canRedo: true,
        dirty: false,
      ),
      DraftChangeKindView.redo => draftProjection(
        reply,
        fields: [draftField('Title', '接受的草稿标题'), ...reply.fields.skip(1)],
      ),
      _ => reply,
    };
    await mountWorkspace(t, api, onNativeEvents: (sink) => events = sink);
    await tapWorkspace(t, 'entry-synthetic');
    await tapWorkspace(t, 'workspace-edit-entry');
    final title = field('workspace-draft-title');
    await t.enterText(title, '接');
    await t.enterText(title, 'Atlas 工作空间');
    await t.enterText(title, '接受的草稿标题');
    await t.pumpAndSettle();
    final group = api.updates.first.change.editGroup;
    expect(group, isNotNull);
    expect(api.updates.last.change.editGroup, group);
    expect(workspaceKey('workspace-draft-undo'), findsNothing);
    expect(workspaceKey('workspace-draft-redo'), findsNothing);
    t.widget<EditableText>(title).focusNode.unfocus();
    await t.pumpAndSettle();

    Future<void> select(String id, String reference) async {
      final action = switch (id) {
        'undo' => MenuItemActionView.undo,
        'redo' => MenuItemActionView.redo,
        _ => throw ArgumentError(id),
      };
      api.menuItems = [
        BoundMenuItemView(
          visible: true,
          id: id,
          action: action,
          enabled: true,
          reference: reference,
        ),
      ];
      api.menuResults[reference] = () =>
          MenuResultView(action: id, command: action, reply: unchanged);
      events.success({'event': 'menuSelected', 'item': 'menuOpened'});
      await t.pumpAndSettle();
      final items = (reports.last['items'] as List).cast<Map>();
      events.success({
        'event': 'menuSelected',
        'item': items.single['reference'],
      });
      await t.pumpAndSettle();
      expect(api.menuExecutions.last.reference, reference);
      expect(api.menuExecutions.last.context.focus, isNull);
    }

    await select('undo', 'R-undo');
    expect(api.updates.last.change.kind, DraftChangeKindView.undo);
    expect(api.updates.last.revision, 'fixture-revision-3');
    expect(t.widget<EditableText>(title).controller.text, 'Atlas 工作空间');
    final acceptedCount = api.updates.length;
    await select('undo', 'R-disabled-undo');
    expect(api.updates, hasLength(acceptedCount));

    await select('redo', 'R-redo');
    expect(api.updates.last.change.kind, DraftChangeKindView.redo);
    expect(api.updates.last.revision, 'fixture-revision-4');
    expect(t.widget<EditableText>(title).controller.text, '接受的草稿标题');
    await t.enterText(title, '下一组输入');
    expect(api.updates.last.change.editGroup, isNot(group));
  }, variant: const TargetPlatformVariant({TargetPlatform.macOS}));

  testWidgets('草稿字段右键撤销和原生重做只编辑当前字段', (t) async {
    const channel = MethodChannel('keelune/platform');
    final reports = <Map<Object?, Object?>>[];
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'setMenuItems') reports.add(call.arguments as Map);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    late MockStreamHandlerEventSink events;
    await mountWorkspace(t, api, onNativeEvents: (sink) => events = sink);
    await tapWorkspace(t, 'entry-synthetic');
    await tapWorkspace(t, 'workspace-edit-entry');
    final title = field('workspace-draft-title');
    await t.enterText(title, '合成');
    await t.pump(const Duration(milliseconds: 600));
    await t.enterText(title, '合成标题');
    await t.pump(const Duration(milliseconds: 600));
    await t.tap(
      title,
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await t.pumpAndSettle();
    await t.tap(find.text('撤销'));
    await t.pumpAndSettle();
    expect(t.widget<EditableText>(title).controller.text, '合成');

    Future<void> select(String id, String reference, String action) async {
      final menuAction = switch (id) {
        'undo' => MenuItemActionView.undo,
        'redo' => MenuItemActionView.redo,
        _ => throw ArgumentError(id),
      };
      api.menuItems = [
        BoundMenuItemView(
          visible: true,
          id: id,
          action: menuAction,
          enabled: true,
          reference: reference,
        ),
      ];
      api.menuResults[reference] = () =>
          MenuResultView(action: action, command: menuAction, reply: unchanged);
      events.success({'event': 'menuSelected', 'item': 'menuOpened'});
      await t.pumpAndSettle();
      final items = (reports.last['items'] as List).cast<Map>();
      events.success({
        'event': 'menuSelected',
        'item': items.single['reference'],
      });
      await t.pumpAndSettle();
      expect(api.menuExecutions.last.reference, reference);
    }

    await select('redo', 'R-84', 'textRedo');
    expect(t.widget<EditableText>(title).controller.text, '合成标题');
    expect(
      api.updates.map((u) => u.change.kind),
      isNot(contains(DraftChangeKindView.undo)),
    );
    expect(
      api.updates.map((u) => u.change.kind),
      isNot(contains(DraftChangeKindView.redo)),
    );
    final titleFocus = api.menuExecutions.last.context.focus;
    expect(titleFocus, isNotNull);
    await tapWorkspace(t, 'workspace-draft-add-field');
    final custom = field('draft-custom-name');
    final acceptedCount = api.updates.length;
    await t.enterText(custom, '合成');
    await t.pump(const Duration(milliseconds: 600));
    await t.enterText(custom, '合成别名');
    await t.pump(const Duration(milliseconds: 600));
    await select('undo', 'R-25', 'textUndo');
    final context = api.menuExecutions.last.context;
    expect(context.modal, isTrue);
    expect(context.focus, isNotNull);
    expect(context.focus, isNot(titleFocus));
    expect(t.widget<EditableText>(custom).controller.text, '合成');
    expect(api.updates, hasLength(acceptedCount));
  }, variant: const TargetPlatformVariant({TargetPlatform.macOS}));

  testWidgets('焦点字段的撤销快捷键保留另一字段的改动', (t) async {
    await mountWorkspace(t, api, inputPlatform: TargetPlatform.windows);
    await tapWorkspace(t, 'entry-synthetic');
    await tapWorkspace(t, 'workspace-edit-entry');
    final title = field('workspace-draft-title');
    final username = find.descendant(
      of: find.byWidgetPredicate(
        (widget) => widget is KInputSurface && widget.semanticLabel == '用户名',
      ),
      matching: find.byType(EditableText),
    );
    await t.enterText(title, '第一版标题');
    await t.pump(const Duration(milliseconds: 600));
    await t.enterText(username, '保留账号');
    await t.pump(const Duration(milliseconds: 600));
    expect(
      api.updates[0].change.editGroup,
      isNot(api.updates[1].change.editGroup),
    );
    await t.enterText(title, '第二版标题');
    await t.pump(const Duration(milliseconds: 600));
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pumpAndSettle();
    expect(t.widget<EditableText>(title).controller.text, '第一版标题');
    expect(t.widget<EditableText>(username).controller.text, '保留账号');
    expect(
      api.updates.map((u) => u.change.kind),
      isNot(contains(DraftChangeKindView.undo)),
    );
  }, variant: const TargetPlatformVariant({TargetPlatform.windows}));

  testWidgets('补回标准字段和行内添加自定义字段均使用 Rust 投影', (t) async {
    api.initialStandardFields = const [DraftStandardFieldView.notes];
    final restoredNotes = draftField('Notes', '恢复的合成备注');
    final removedNotes = draftRemovedField(
      index: 4,
      name: 'Notes',
      fixedName: true,
    );
    api.projectUpdate = (_, reply, change) => switch (change.kind) {
      DraftChangeKindView.addStandardField ||
      DraftChangeKindView.restoreField => draftProjection(
        reply,
        fields: [
          ...reply.fields.take(4),
          restoredNotes,
          ...reply.fields.skip(4),
        ],
        available: const [],
        removed: const [],
      ),
      DraftChangeKindView.removeField => draftProjection(
        reply,
        available: const [DraftStandardFieldView.notes],
        removed: [removedNotes],
      ),
      _ => reply,
    };
    await mountWorkspace(t, api, size: const Size(390, 844));
    await tapWorkspace(t, 'entry-synthetic');
    await tapWorkspace(t, 'workspace-edit-entry');
    await tapWorkspace(t, 'workspace-draft-add-field');
    expect(workspaceKey('draft-add-Password'), findsNothing);
    await tapWorkspace(t, 'draft-add-Notes');
    expect(api.updates.last.change.standardField, DraftStandardFieldView.notes);
    final notes = inside(workspaceKey('draft-field-Notes'), find.text('备注'));
    final ui = KUi.of(t.element(notes));
    final fieldLabel = ui.style(
      ui.type.fieldLabel,
      color: ui.colors.onSurfaceVariant,
    );
    expect(t.widget<Text>(notes).style, fieldLabel);
    await tapWorkspace(t, 'draft-remove-Notes');
    final removed = inside(
      workspaceKey('draft-removed-Notes'),
      find.text('备注'),
    );
    expect(t.widget<Text>(removed).style, fieldLabel);
    expect(find.text('恢复的合成备注'), findsNothing);
    await tapWorkspace(t, 'draft-restore-Notes');
    expect(api.updates.last.change.kind, DraftChangeKindView.restoreField);
    expect(workspaceKey('draft-removed-Notes'), findsNothing);
    final restored = find.byWidgetPredicate(
      (widget) => widget is EditableText && widget.controller.text == '恢复的合成备注',
    );
    expect(t.widget<EditableText>(restored).focusNode.hasFocus, isTrue);

    await tapWorkspace(t, 'workspace-draft-add-field');
    final custom = field('draft-custom-name');
    await t.enterText(custom, '合成扩展字段');
    api.rejectNext = true;
    await tapWorkspace(t, 'draft-custom-apply');
    expect(find.text('字段内容无效'), findsOneWidget);
    expect(t.widget<EditableText>(custom).controller.text, '合成扩展字段');
    await tapWorkspace(t, 'draft-custom-apply');
    expect(api.updates.last.change.kind, DraftChangeKindView.addField);
    expect(api.updates.last.change.field, '合成扩展字段');
    expect(api.updates.last.change.flag, isTrue);
    expect(workspaceKey('workspace-draft-custom-field'), findsNothing);
  });

  testWidgets('禁止安全发布时，工作区只保留浏览入口', (t) async {
    api.workspaceWriteRestriction =
        WriteRestrictionView.safePublicationUnavailable;
    await mountWorkspace(t, api);
    await tapWorkspace(t, 'entry-synthetic');
    expect(workspaceKey('workspace-new-entry'), findsNothing);
    expect(workspaceKey('workspace-edit-entry'), findsNothing);
    expect(workspaceKey('copy-Password'), findsOneWidget);
    expect(api.resumed, isEmpty);
  });

  testWidgets('可写手机列表进入新建，取消还原查询，并可从详情编辑', (t) async {
    await mountWorkspace(t, api, size: const Size(390, 844));
    await searchWorkspace(t, 'atlas');
    await tapWorkspace(t, 'workspace-new-entry');
    expect(api.began.single.entryId, isNull);
    expect(api.began.single.groupId, isNull);
    await tapWorkspace(t, 'workspace-draft-cancel');
    expect(api.discarded.single, 'fixture-revision-0');
    expect(
      t.widget<EditableText>(field('workspace-search')).controller.text,
      'atlas',
    );
    await tapWorkspace(t, 'entry-synthetic');
    await tapWorkspace(t, 'workspace-edit-entry');
    expect(api.began.last.entryId, 'synthetic');
    expect(workspaceKey('workspace-draft-editor'), findsOneWidget);
  });

  testWidgets('草稿输入即提交修订，保留光标，放弃前确认', (t) async {
    await mountWorkspace(t, api);
    await tapWorkspace(t, 'entry-synthetic');
    await tapWorkspace(t, 'workspace-edit-entry');
    final title = field('workspace-draft-title');
    await t.enterText(title, '合成标题一');
    expect(api.updates.single.revision, 'fixture-revision-0');
    expect(api.updates.single.change.kind, DraftChangeKindView.setValue);
    expect(api.updates.single.change.field, 'Title');
    await t.pumpAndSettle();
    final editable = t.widget<EditableText>(title);
    expect(editable.focusNode.hasFocus, isTrue);
    expect(
      editable.controller.selection.baseOffset,
      editable.controller.text.length,
    );
    await t.enterText(title, '合成标题二');
    expect(api.updates.last.revision, 'fixture-revision-1');

    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    await t.tap(find.text('继续编辑'));
    await t.pumpAndSettle();
    expect(t.widget<EditableText>(title).controller.text, '合成标题二');
    expect(t.widget<EditableText>(title).focusNode.hasFocus, isTrue);
    await tapWorkspace(t, 'workspace-draft-cancel');
    await t.tap(find.text('放弃修改'));
    await t.pumpAndSettle();
    expect(api.discarded.single, 'fixture-revision-2');
    expect(workspaceKey('workspace-edit-entry'), findsOneWidget);
  });

  testWidgets('输入法组合结束才提交，锁定恢复最后一版已接受的草稿', (t) async {
    await mountWorkspace(t, api);
    await tapWorkspace(t, 'entry-synthetic');
    await tapWorkspace(t, 'workspace-edit-entry');
    final finder = field('workspace-draft-title');
    final shell = t.state<AppShellState>(find.byType(AppShell));
    expect(shell.canRequestClose, isTrue);
    await t.showKeyboard(finder);
    t.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: '组合',
        selection: TextSelection.collapsed(offset: 2),
        composing: TextRange(start: 0, end: 2),
      ),
    );
    await t.pump();
    expect(api.updates, isEmpty);
    expect(shell.canRequestClose, isFalse);
    expect(workspaceKey('workspace-draft-undo'), findsNothing);
    expect(workspaceKey('workspace-draft-redo'), findsNothing);
    t.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: '组合',
        selection: TextSelection.collapsed(offset: 2),
      ),
    );
    await t.pumpAndSettle();
    expect(api.updates.single.change.text, '组合');
    expect(shell.canRequestClose, isTrue);
    expect(shell.hasUnsubmittedInput, isFalse);
    api.rejectNext = true;
    await t.enterText(finder, '未接受');
    await t.pumpAndSettle();
    expect(t.widget<EditableText>(finder).controller.text, '未接受');
    expect(api.current!.fields.first.value, '组合');
    expect(shell.canRequestClose, isTrue);
    expect(shell.hasUnsubmittedInput, isTrue);
    final host = t.widget<AppShell>(find.byType(AppShell)).host;
    await host.run(lock());
    await t.pumpAndSettle();
    expect(workspaceKey('workspace-draft-editor'), findsNothing);

    await mountWorkspace(t, api);
    expect(t.widget<EditableText>(finder).controller.text, '组合');
  });

  testWidgets('字段密码生成器只回传候选引用，关闭后保留当前草稿', (t) async {
    await mountWorkspace(t, api);
    await tapWorkspace(t, 'entry-synthetic');
    await tapWorkspace(t, 'workspace-edit-entry');
    await tapWorkspace(t, 'draft-generate-password');
    await tapWorkspace(t, 'generator-use');
    expect(api.filled.single, isA<BigInt>());
    expect(workspaceKey('generator-use'), findsNothing);
    expect(workspaceKey('workspace-draft-editor'), findsOneWidget);
  });

  testWidgets('只有自定义字段可改名，改名后同一输入焦点和保护操作保留', (t) async {
    await mountWorkspace(t, api, size: const Size(390, 844), textScale: 1.3);
    await tapWorkspace(t, 'entry-synthetic');
    await tapWorkspace(t, 'workspace-edit-entry');
    final label = find.byWidgetPredicate(
      (widget) => widget is KInputSurface && widget.semanticLabel == '字段名称',
    );
    final name = find.descendant(
      of: label,
      matching: find.byType(EditableText),
    );
    expect(name, findsOneWidget);
    await t.ensureVisible(name);
    await t.pumpAndSettle();
    await t.enterText(name, '新字段名称');
    await t.pumpAndSettle();
    expect(t.widget<EditableText>(name).focusNode.hasFocus, isTrue);
    expect(api.updates.single.change.field, '项目别名');
    final protection = inside(
      workspaceKey('draft-protect-新字段名称'),
      find.text('保护'),
    );
    final colors = KUi.of(t.element(protection)).colors;
    expect(t.widget<Text>(protection).style?.color, colors.onSurfaceVariant);
    await tapWorkspace(t, 'draft-protect-新字段名称');
    expect(t.widget<Text>(protection).style?.color, colors.onSurface);
    expect(
      t.widget<Text>(protection).style?.fontWeight,
      KTypeTokens.protectionLabel.weight,
    );
    expect(api.updates.last.change.field, '新字段名称');
    expect(api.updates.last.change.flag, isTrue);
    expect(t.takeException(), isNull);
  });

  testWidgets('所属分组从草稿当前组打开，可改选同级组', (t) async {
    await mountWorkspace(t, api);
    await tapWorkspace(t, 'entry-synthetic');
    await tapWorkspace(t, 'workspace-edit-entry');
    await tapWorkspace(t, 'workspace-draft-group');
    final panel = find.byType(KDialogShell);
    expect(
      t
          .widget<KMenuRow>(inside(panel, workspaceKey('draft-group-work')))
          .selected,
      isTrue,
    );
    final leaf = inside(panel, workspaceKey('draft-group-home'));
    await t.ensureVisible(leaf);
    await t.tap(leaf);
    await t.pumpAndSettle();
    await t.tap(inside(panel, find.text('选定此分组')));
    await t.pumpAndSettle();
    expect(api.updates.single.change.kind, DraftChangeKindView.setGroup);
    expect(api.updates.single.change.text, 'home');
    await tapWorkspace(t, 'workspace-draft-group');
    expect(
      t
          .widget<KMenuRow>(inside(panel, workspaceKey('draft-group-home')))
          .selected,
      isTrue,
    );
  });

  testWidgets('窄屏大字号输入期间可点击保存', (t) async {
    api.saveReply = (_) async => throw DraftSaveIssueView.writeFailed;
    await mountWorkspace(t, api, size: const Size(320, 740), textScale: 1.8);
    await tapWorkspace(t, 'entry-synthetic');
    await tapWorkspace(t, 'workspace-edit-entry');
    final title = field('workspace-draft-title');
    await t.enterText(title, '合成修改');
    t.view.viewInsets = const FakeViewPadding(bottom: 320);
    await t.pumpAndSettle();
    expect(t.widget<EditableText>(title).focusNode.hasFocus, isTrue);
    final save = workspaceKey('workspace-draft-save');
    expect(save.hitTestable(), findsOneWidget);
    await t.tap(save);
    await t.pumpAndSettle();
    expect(api.saved, hasLength(1));
    expect(t.takeException(), isNull);
  });

  testWidgets('从分组新建携带预选，勾选标签立即更新草稿', (t) async {
    await mountWorkspace(t, api);
    await tapWorkspace(t, 'group-work');
    await tapWorkspace(t, 'workspace-new-entry');
    expect(api.began.single.groupId, 'work');
    await t.scrollUntilVisible(
      workspaceKey('workspace-draft-tags'),
      280,
      scrollable: inside(
        workspaceKey('workspace-draft-editor'),
        find.byType(Scrollable),
      ).first,
    );
    await tapWorkspace(t, 'workspace-draft-tags');
    final firstTag = workspaceKey('draft-tag-工作');
    final secondTag = workspaceKey('draft-tag-团队');
    final first = t.getRect(firstTag);
    final second = t.getRect(secondTag);
    final gap = first.top < second.top
        ? second.top - first.bottom
        : first.top - second.bottom;
    expect(gap, KSpace.xs);
    await tapWorkspace(t, 'draft-tag-工作');
    expect(api.updates.single.change.tags, ['团队', '工作']);
    await t.tap(find.widgetWithText(KButton, '新建标签'));
    await t.pumpAndSettle();
    final input = inside(find.byType(KDialogShell), find.byType(EditableText));
    expect(t.widget<EditableText>(input).focusNode.hasFocus, isTrue);
    final dialog = find.byType(KDialogShell);
    expect(
      t.getCenter(inside(dialog, find.widgetWithText(KButton, '添加'))).dy,
      closeTo(t.getCenter(inside(dialog, find.byType(KInputSurface))).dy, 1),
    );
    await t.enterText(input, '合成标签');
    await t.pump();
    await t.tap(inside(find.byType(KDialogShell), find.text('添加')));
    await t.pumpAndSettle();
    expect(api.updates.last.change.tags, ['团队', '工作', '合成标签']);
    await t.tap(find.text('完成'));
    await t.pumpAndSettle();
    expect(workspaceKey('workspace-draft-editor'), findsOneWidget);
  });

  testWidgets('更换模板会移除字段时，只在确认后提交', (t) async {
    api.projectUpdate = (_, reply, change) {
      if (change.kind == DraftChangeKindView.setTemplate &&
          change.flag != true) {
        throw const DraftIssueView(
          kind: DraftIssueKindView.templateWouldRemoveFields,
          fields: ['UserName'],
        );
      }
      return reply;
    };
    await mountWorkspace(t, api, size: const Size(1280, 1200));
    await tapWorkspace(t, 'workspace-new-entry');
    final totp = workspaceKey('workspace-draft-totp');
    expect(totp, findsOneWidget);
    await t.tap(find.widgetWithText(KButton, '登录账号'));
    await t.pumpAndSettle();
    await t.tap(find.text('安全笔记'));
    await t.pumpAndSettle();
    expect(api.updates.single.change.template, DraftTemplateView.secureNote);
    expect(api.current!.template, DraftTemplateView.login);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(api.updates, hasLength(1));
    expect(
      t
          .widget<KButton>(workspaceKey('workspace-draft-template'))
          .focusNode!
          .hasPrimaryFocus,
      isTrue,
    );
    expect(totp, findsOneWidget);
    await tapWorkspace(t, 'workspace-draft-template');
    await t.tap(find.text('安全笔记'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(KButton, '更换'));
    await t.pumpAndSettle();
    expect(api.updates.last.change.flag, isTrue);
    expect(api.current!.template, DraftTemplateView.secureNote);
    expect(totp, findsNothing);
  });

  testWidgets('非登录草稿可以更换已有验证码', (t) async {
    api.current = draftModel(
      entryId: 'synthetic',
      groupId: 'work',
      template: DraftTemplateView.secureNote,
      fields: [draftField('Title', '合成笔记')],
      hasTotp: true,
    );
    await mountWorkspace(t, api);
    await tapWorkspace(t, 'workspace-draft-totp');
    await tapWorkspace(t, 'workspace-totp-manual');
    final input = field('workspace-draft-prompt-input');
    await t.enterText(input, 'synthetic-replacement');
    await t.pump();
    await tapWorkspace(t, 'workspace-totp-manual-preview');
    expect(api.totpManualRequests, [
      (
        session: 'fixture-session',
        revision: 'fixture-revision-0',
        input: 'synthetic-replacement',
      ),
    ]);
    expect(api.totpConfirmations, isEmpty);
    await tapWorkspace(t, 'workspace-totp-confirm');
    expect(api.totpConfirmations, [
      (
        session: 'fixture-session',
        revision: 'fixture-revision-0',
        operation: BigInt.one,
        candidate: BigInt.parse('18446744073709551614'),
      ),
    ]);
    expect(api.updates, isEmpty);
    expect(api.current!.hasTotp, isTrue);
    expect(workspaceKey('workspace-draft-prompt-input'), findsNothing);
  });

  for (final (trigger, title) in [
    ('workspace-draft-group', '所属分组'),
    ('workspace-draft-totp', '设置验证码'),
  ]) {
    testWidgets('手机$title显示取消并允许外部取消，保留编辑草稿', (t) async {
      await mountWorkspace(t, api, size: const Size(390, 844));
      await tapWorkspace(t, 'entry-synthetic');
      await tapWorkspace(t, 'workspace-edit-entry');
      await t.enterText(field('workspace-draft-title'), '合成草稿');
      await t.pump();
      await t.scrollUntilVisible(
        workspaceKey(trigger),
        180,
        scrollable: inside(
          workspaceKey('workspace-draft-editor'),
          find.byType(Scrollable),
        ).first,
      );
      await tapWorkspace(t, trigger);
      expect(find.text(title), findsOneWidget);
      expect(find.widgetWithText(KButton, '取消').hitTestable(), findsOneWidget);
      await t.tapAt(const Offset(2, 2));
      await t.pumpAndSettle();
      expect(find.text(title), findsNothing);
      expect(workspaceKey('workspace-draft-editor'), findsOneWidget);
      await t.scrollUntilVisible(
        workspaceKey('workspace-draft-title'),
        -180,
        scrollable: inside(
          workspaceKey('workspace-draft-editor'),
          find.byType(Scrollable),
        ).first,
      );
      expect(
        t.widget<EditableText>(field('workspace-draft-title')).controller.text,
        '合成草稿',
      );
      expect(api.discarded, isEmpty);
      if (trigger == 'workspace-draft-totp') {
        expect(api.totpCancellations, hasLength(1));
      }
    });
  }

  testWidgets('保存忙碌时禁用分组、模板、验证码、附件移除和标签', (t) async {
    api.initialAttachments = [
      draftAttachment(
        name: 'synthetic.txt',
        size: BigInt.one,
        state: DraftAttachmentStateView.added,
      ),
    ];
    final request = Completer<ReplyView>();
    api.saveReply = (_) => request.future;
    await mountWorkspace(t, api, size: const Size(1280, 1500));
    await tapWorkspace(t, 'workspace-new-entry');
    await t.enterText(field('workspace-draft-title'), '合成登录');
    await t.pump();
    await tapWorkspace(t, 'workspace-draft-totp');
    await tapWorkspace(t, 'workspace-totp-manual');
    await t.enterText(field('workspace-draft-prompt-input'), 'synthetic-code');
    await tapWorkspace(t, 'workspace-totp-manual-preview');
    await tapWorkspace(t, 'workspace-totp-confirm');
    await t.tap(workspaceKey('workspace-draft-save'));
    await t.pump();
    expect(
      t.widget<KListAction>(workspaceKey('workspace-draft-group')).onPressed,
      isNull,
    );
    expect(
      t.widget<KListAction>(workspaceKey('workspace-draft-tags')).onPressed,
      isNull,
    );
    expect(
      t.widget<KButton>(workspaceKey('workspace-draft-template')).onPressed,
      isNull,
    );
    expect(
      t.widget<KButton>(workspaceKey('workspace-draft-totp')).onPressed,
      isNull,
    );
    for (final label in ['移除验证码', '移除synthetic.txt']) {
      expect(
        t
            .widget<KIconAction>(
              find.byWidgetPredicate(
                (w) => w is KIconAction && w.label == label,
              ),
            )
            .onPressed,
        isNull,
      );
    }
    request.complete(const ReplyView(changed: false, effects: [], events: []));
    await t.pumpAndSettle();
  });

  testWidgets('等待实际保存回执，重复快捷键不提交，失败时保留输入', (t) async {
    final request = Completer<ReplyView>();
    api.saveReply = (_) => request.future;
    await mountWorkspace(t, api);
    await tapWorkspace(t, 'entry-synthetic');
    await tapWorkspace(t, 'workspace-edit-entry');
    final title = field('workspace-draft-title');
    await t.enterText(title, '等待保存的标题');
    await t.pump();
    final button = workspaceKey('workspace-draft-save');
    final cancel = workspaceKey('workspace-draft-cancel');
    final form = find.descendant(
      of: workspaceKey('workspace-draft-editor'),
      matching: find.byType(ListView),
    );
    final saveBounds = t.getRect(button);
    final cancelBounds = t.getRect(cancel);
    final formBounds = t.getRect(form);
    await t.tap(button);
    await t.pump();
    await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyS);
    await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    expect(api.saved, ['fixture-revision-1']);
    expect(t.widget<EditableText>(title).readOnly, isTrue);
    request.complete(
      const ReplyView(
        changed: false,
        events: [
          EventView.save(
            event: SaveEventView.failed(issue: DraftSaveIssueView.writeFailed),
          ),
        ],
        effects: [],
      ),
    );
    await t.pumpAndSettle();
    expect(t.widget<EditableText>(title).controller.text, '等待保存的标题');
    expect(t.widget<KButton>(button).label, '重试保存');
    expect(t.widget<EditableText>(title).readOnly, isFalse);
    expect(t.getRect(form), formBounds);
    expect(t.getRect(button), saveBounds);
    expect(t.getRect(cancel), cancelBounds);
    expect(workspaceKey('k-toast'), findsOneWidget);
    await t.pump(const Duration(seconds: 4));
    expect(workspaceKey('k-toast'), findsNothing);
    expect(t.widget<KButton>(button).onPressed, isNotNull);
  });

  testWidgets('必填标题在原位显示错误，并把焦点交回标题', (t) async {
    api.saveReply = (_) async => const ReplyView(
      changed: false,
      effects: [],
      events: [
        EventView.save(
          event: SaveEventView.failed(issue: DraftSaveIssueView.titleRequired),
        ),
      ],
    );
    await mountWorkspace(t, api, size: const Size(390, 844), textScale: 1.3);
    await tapWorkspace(t, 'entry-synthetic');
    await tapWorkspace(t, 'workspace-edit-entry');
    final title = field('workspace-draft-title');
    await t.enterText(title, '');
    await t.pumpAndSettle();
    await tapWorkspace(t, 'workspace-draft-save');
    final issue = find.text('请输入条目标题');
    final group = workspaceKey('workspace-draft-group');
    expect(t.getTopLeft(issue).dy, greaterThan(t.getTopLeft(title).dy));
    expect(t.getBottomLeft(issue).dy, lessThan(t.getTopLeft(group).dy));
    expect(t.widget<EditableText>(title).focusNode.hasFocus, isTrue);
    expect(workspaceKey('k-toast'), findsNothing);
    await t.enterText(title, '补充合成标题');
    await t.pumpAndSettle();
    expect(issue, findsNothing);
  });

  testWidgets('手机新建保存成功后打开最终分组，清空原查询', (t) async {
    api.saveReply = (_) async => const ReplyView(
      changed: false,
      events: [
        EventView.save(
          event: SaveEventView.saved(
            entryId: 'synthetic',
            groupId: 'work',
            newlyCreated: true,
            groupChanged: false,
            targetScope: BrowseScopeView(
              kind: ScopeKindView.group,
              value: 'work',
            ),
            clearSearch: true,
            rememberScope: true,
          ),
        ),
      ],
      effects: [],
    );
    await mountWorkspace(t, api, size: const Size(390, 844));
    await searchWorkspace(t, 'atlas');
    await tapWorkspace(t, 'workspace-new-entry');
    await t.enterText(field('workspace-draft-title'), '合成新标题');
    await t.pumpAndSettle();
    await tapWorkspace(t, 'workspace-draft-save');
    expect(workspaceKey('workspace-draft-editor'), findsNothing);
    expect(
      api.workspaceQueries.last.scope,
      const BrowseScopeView(kind: ScopeKindView.group, value: 'work'),
    );
    expect(api.workspaceQueries.last.query, '');
    expect(api.workspaceQueries.last.selectedId, 'synthetic');
    expect(workspaceKey('entry-synthetic'), findsOneWidget);
    expect(workspaceKey('workspace-edit-entry'), findsNothing);
  });

  testWidgets('保存后只读一次完整列表，并将新条目滚入视野', (t) async {
    api.saveReply = (_) async => const ReplyView(
      changed: false,
      effects: [],
      events: [
        EventView.save(
          event: SaveEventView.saved(
            entryId: 'synthetic',
            groupId: 'work',
            newlyCreated: true,
            groupChanged: false,
            targetScope: BrowseScopeView(
              kind: ScopeKindView.group,
              value: 'work',
            ),
            clearSearch: true,
            rememberScope: true,
          ),
        ),
      ],
    );
    api.browseReply = (call) {
      if (call.scope.value != 'work') return workspacePage();
      return BrowsePageView(
        groups: const [],
        entries: [
          for (var i = 0; i < 85; i++)
            browseEntry(
              id: 'earlier-$i',
              title: '合成条目 $i',
              groupId: 'work',
              groupName: '工作',
              safeNote: true,
              titleSection: 'A',
            ),
          workspaceRows.first,
        ],
        total: 86,
        totalEntries: 86,
        favoriteEntries: 2,
        selectedMatches: call.selectedId == 'synthetic',
        inRecycle: false,
        scopeName: '工作',
        showSections: false,
        removeMenu: RemoveMenuKindView.moveToRecycle,
      );
    };
    await mountWorkspace(t, api, size: const Size(390, 844));
    await tapWorkspace(t, 'workspace-new-entry');
    await t.enterText(field('workspace-draft-title'), '合成后排标题');
    await t.pumpAndSettle();
    final queryCount = api.workspaceQueries.length;
    await tapWorkspace(t, 'workspace-draft-save');
    expect(api.workspaceQueries.length, queryCount + 1);
    expect(api.workspaceQueries.last.scope.value, 'work');
    expect(api.workspaceQueries.last.selectedId, 'synthetic');
    expect(workspaceKey('entry-synthetic').hitTestable(), findsOneWidget);
  });

  testWidgets('紧凑手机编辑页顶栏无锁库按钮且自定义字段名与值输入同宽', (t) async {
    await mountWorkspace(t, api, size: const Size(390, 844));
    await tapWorkspace(t, 'entry-synthetic');
    await tapWorkspace(t, 'workspace-edit-entry');

    expect(workspaceKey('workspace-draft-cancel'), findsOneWidget);
    expect(workspaceKey('workspace-draft-save'), findsOneWidget);
    expect(workspaceKey('workspace-draft-lock'), findsNothing);

    final nameSurface = find.byWidgetPredicate(
      (widget) => widget is KInputSurface && widget.semanticLabel == '字段名称',
    );
    final valueSurface = find.byWidgetPredicate(
      (widget) => widget is KInputSurface && widget.semanticLabel == '项目别名',
    );
    await t.ensureVisible(nameSurface);
    await t.pumpAndSettle();
    final nameRect = t.getRect(nameSurface);
    final valueRect = t.getRect(valueSurface);
    expect(nameRect.left, closeTo(valueRect.left, 1));
    expect(nameRect.width, closeTo(valueRect.width, 1));
    expect(t.takeException(), isNull);
  });

  testWidgets('草稿无修改时点击侧边栏或条目直接退出草稿并跳转', (t) async {
    await mountWorkspace(t, api);
    await tapWorkspace(t, 'workspace-new-entry');
    expect(workspaceKey('workspace-draft-editor'), findsOneWidget);

    await tapWorkspace(t, 'workspace-favorites');
    expect(find.text('放弃修改？'), findsNothing);
    expect(workspaceKey('workspace-draft-editor'), findsNothing);
    expect(api.discarded, hasLength(1));
    expect(api.workspaceQueries.last.scope.kind, ScopeKindView.favorites);

    await tapWorkspace(t, 'group-all');
    await tapWorkspace(t, 'workspace-new-entry');
    expect(workspaceKey('workspace-draft-editor'), findsOneWidget);
    await tapWorkspace(t, 'entry-synthetic');
    expect(find.text('放弃修改？'), findsNothing);
    expect(workspaceKey('workspace-draft-editor'), findsNothing);
    expect(workspaceKey('workspace-edit-entry'), findsOneWidget);
  });

  testWidgets('草稿有修改时点击侧边栏或条目先提示放弃，取消保留草稿，确认后再跳转', (t) async {
    await mountWorkspace(t, api);
    await tapWorkspace(t, 'workspace-new-entry');
    await t.enterText(field('workspace-draft-title'), '未保存标题');
    await t.pumpAndSettle();

    await tapWorkspace(t, 'workspace-favorites');
    expect(find.text('放弃修改？'), findsOneWidget);
    await t.tap(find.text('继续编辑'));
    await t.pumpAndSettle();
    expect(workspaceKey('workspace-draft-editor'), findsOneWidget);
    expect(api.discarded, isEmpty);
    expect(
      api.workspaceQueries.last.scope.kind,
      isNot(ScopeKindView.favorites),
    );

    await tapWorkspace(t, 'entry-synthetic');
    expect(find.text('放弃修改？'), findsOneWidget);
    await t.tap(find.text('放弃修改'));
    await t.pumpAndSettle();
    expect(workspaceKey('workspace-draft-editor'), findsNothing);
    expect(api.discarded, hasLength(1));
    expect(workspaceKey('workspace-edit-entry'), findsOneWidget);
  });

  testWidgets('根分组空名称时回退显示根目录，不显示空白标签', (t) async {
    api.customRoot = const GroupNodeView(
      id: 'root',
      name: '   ',
      entryCount: 1,
      children: [],
      removeMenu: RemoveMenuKindView.moveToRecycle,
    );
    api.browseReply = (_) => BrowsePageView(
      inRecycle: false,
      groups: const [],
      entries: const [
        BrowseEntryView(
          id: 'synthetic',
          title: '合成条目',
          groupId: 'root',
          groupName: '',
          favorite: false,
          recycled: false,
          safeNote: false,
          titleSection: 'H',
          glyph: EntryGlyphKindView.key,
          toneSlot: 0,
          removeMenu: RemoveMenuKindView.moveToRecycle,
        ),
      ],
      total: 1,
      selectedMatches: true,
      totalEntries: 1,
      favoriteEntries: 0,
      showSections: true,
      removeMenu: RemoveMenuKindView.moveToRecycle,
    );
    await mountWorkspace(t, api, size: const Size(390, 844));
    await tapWorkspace(t, 'entry-synthetic');
    await tapWorkspace(t, 'workspace-edit-entry');
    expect(
      inside(workspaceKey('workspace-draft-group'), find.text('密码库根目录')),
      findsOneWidget,
    );
  });

  testWidgets('窄屏阅读字段分两行左对齐且字段卡包含行间分隔线', (t) async {
    await mountWorkspace(t, api, size: const Size(390, 844));
    await tapWorkspace(t, 'entry-synthetic');
    final card = workspaceKey('workspace-field-card');
    expect(inside(card, find.byType(Divider)), findsWidgets);

    final row = workspaceKey('field-UserName');
    final badge = find
        .ancestor(
          of: inside(row, glyph(IdentityGlyph.identity)),
          matching: find.byType(Container),
        )
        .first;
    final label = inside(row, find.text('用户名'));
    final value = inside(row, find.text('lin@atlas.example'));
    expect(t.getCenter(label).dy, closeTo(t.getCenter(badge).dy, 1));
    expect(t.getTopLeft(value).dy, greaterThan(t.getBottomLeft(badge).dy));
    expect(t.getTopLeft(value).dx, closeTo(t.getTopLeft(badge).dx, 1));
  });

  testWidgets('移动端单栏紧凑编辑页顶栏提供草稿撤销与重做按钮且布局无重叠', (t) async {
    api.projectUpdate = (draft, reply, change) => switch (change.kind) {
      DraftChangeKindView.setValue => draftProjection(
        reply,
        canUndo: true,
        canRedo: false,
      ),
      DraftChangeKindView.undo => draftProjection(
        reply,
        canUndo: false,
        canRedo: true,
      ),
      DraftChangeKindView.redo => draftProjection(
        reply,
        canUndo: true,
        canRedo: false,
      ),
      _ => reply,
    };
    await mountWorkspace(
      t,
      api,
      size: const Size(390, 844),
      inputPlatform: TargetPlatform.android,
      textScale: 1.3,
    );
    await tapWorkspace(t, 'entry-synthetic');
    final readerBack = t.getRect(workspaceKey('workspace-back'));

    await tapWorkspace(t, 'workspace-edit-entry');
    final cancel = workspaceKey('workspace-draft-cancel');
    final undo = workspaceKey('workspace-draft-undo');
    final redo = workspaceKey('workspace-draft-redo');
    final save = workspaceKey('workspace-draft-save');

    expect(undo, findsOneWidget);
    expect(redo, findsOneWidget);
    expect(t.widget<KIconAction>(undo).onPressed, isNull);
    expect(t.widget<KIconAction>(redo).onPressed, isNull);

    final cancelRect = t.getRect(cancel);
    final undoRect = t.getRect(undo);
    final redoRect = t.getRect(redo);
    final saveRect = t.getRect(save);
    expect(cancelRect.top, closeTo(readerBack.top, 1));
    expect(cancelRect.bottom, closeTo(readerBack.bottom, 1));
    expect(undoRect.left, greaterThanOrEqualTo(cancelRect.right));
    expect(redoRect.left, greaterThanOrEqualTo(undoRect.right));
    expect(saveRect.left, greaterThanOrEqualTo(redoRect.right));
    expect(saveRect.right, lessThanOrEqualTo(390));
    expect(undoRect.overlaps(cancelRect), isFalse);
    expect(undoRect.overlaps(redoRect), isFalse);
    expect(redoRect.overlaps(saveRect), isFalse);

    await t.enterText(field('workspace-draft-title'), '触控撤销测试');
    await t.pumpAndSettle();
    expect(t.widget<KIconAction>(undo).onPressed, isNotNull);
    expect(t.widget<KIconAction>(redo).onPressed, isNull);

    await tapWorkspace(t, 'workspace-draft-undo');
    expect(api.updates.last.change.kind, DraftChangeKindView.undo);
    expect(t.widget<KIconAction>(undo).onPressed, isNull);
    expect(t.widget<KIconAction>(redo).onPressed, isNotNull);

    await tapWorkspace(t, 'workspace-draft-redo');
    expect(api.updates.last.change.kind, DraftChangeKindView.redo);
    expect(t.widget<KIconAction>(undo).onPressed, isNotNull);
    expect(t.widget<KIconAction>(redo).onPressed, isNull);
  });

  testWidgets('宽屏触控编辑页底栏提供草稿撤销与重做按钮且可触发撤销重做', (t) async {
    api.projectUpdate = (draft, reply, change) => switch (change.kind) {
      DraftChangeKindView.setValue => draftProjection(
        reply,
        canUndo: true,
        canRedo: false,
      ),
      DraftChangeKindView.undo => draftProjection(
        reply,
        canUndo: false,
        canRedo: true,
      ),
      DraftChangeKindView.redo => draftProjection(
        reply,
        canUndo: true,
        canRedo: false,
      ),
      _ => reply,
    };
    await mountWorkspace(
      t,
      api,
      size: const Size(1024, 768),
      inputPlatform: TargetPlatform.android,
    );
    await tapWorkspace(t, 'entry-synthetic');
    await tapWorkspace(t, 'workspace-edit-entry');

    final undo = workspaceKey('workspace-draft-undo');
    final redo = workspaceKey('workspace-draft-redo');
    final cancel = workspaceKey('workspace-draft-cancel');
    final save = workspaceKey('workspace-draft-save');
    expect(undo, findsOneWidget);
    expect(redo, findsOneWidget);
    expect(t.widget<KIconAction>(undo).onPressed, isNull);
    expect(t.widget<KIconAction>(redo).onPressed, isNull);
    expect(t.getRect(redo).right, lessThanOrEqualTo(t.getRect(cancel).left));
    expect(t.getRect(cancel).right, lessThanOrEqualTo(t.getRect(save).left));

    await t.enterText(field('workspace-draft-title'), '平板触控撤销测试');
    await t.pumpAndSettle();
    await tapWorkspace(t, 'workspace-draft-undo');
    expect(api.updates.last.change.kind, DraftChangeKindView.undo);
    await tapWorkspace(t, 'workspace-draft-redo');
    expect(api.updates.last.change.kind, DraftChangeKindView.redo);
  });
}
