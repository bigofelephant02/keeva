import 'dart:async';

import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/pages/app_shell.dart';
import 'package:keelune/src/rust/api/session.dart';
import 'package:keelune/src/rust/api/workspace.dart';
import 'package:keelune/src/rust/api/workspace_draft.dart';
import 'package:keelune/src/rust/api/workspace_save.dart';
import 'package:keelune/src/rust/frb_generated.dart';
import 'package:keelune/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

import 'support/draft_fixture.dart';
import 'support/workspace_fixture.dart';
import 'support/workspace_harness.dart';

void main() {
  final api = WorkspaceDraftFixture();
  RustLib.initMock(api: api);
  setUp(api.resetDraft);

  Finder field(String name) => find.descendant(
    of: workspaceKey(name),
    matching: find.byType(EditableText),
  );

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
    t.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: '组合',
        selection: TextSelection.collapsed(offset: 2),
      ),
    );
    await t.pumpAndSettle();
    expect(api.updates.single.change.text, '组合');
    api.rejectNext = true;
    await t.enterText(finder, '未接受');
    await t.pumpAndSettle();
    expect(t.widget<EditableText>(finder).controller.text, '未接受');
    expect(api.current!.fields.first.value, '组合');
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
    await tapWorkspace(t, 'draft-protect-新字段名称');
    expect(api.updates.last.change.field, '新字段名称');
    expect(api.updates.last.change.flag, isTrue);
    expect(t.takeException(), isNull);
  });

  testWidgets('从分组新建携带预选，勾选标签立即更新草稿', (t) async {
    await mountWorkspace(t, api);
    await tapWorkspace(t, 'group-work');
    await tapWorkspace(t, 'workspace-new-entry');
    expect(api.began.single.groupId, 'work');
    await tapWorkspace(t, 'workspace-draft-tags');
    await tapWorkspace(t, 'draft-tag-工作');
    expect(api.updates.single.change.tags, ['团队', '工作']);
    await t.tap(find.text('完成'));
    await t.pumpAndSettle();
    expect(workspaceKey('workspace-draft-editor'), findsOneWidget);
  });

  testWidgets('新建时按 Rust 返回的模板显示验证码设置', (t) async {
    await mountWorkspace(t, api, size: const Size(1280, 1200));
    await tapWorkspace(t, 'workspace-new-entry');
    final totp = workspaceKey('workspace-draft-totp');
    expect(totp, findsOneWidget);
    await t.tap(find.widgetWithText(KButton, '登录账号'));
    await t.pumpAndSettle();
    await t.tap(find.text('安全笔记'));
    await t.pumpAndSettle();
    expect(api.updates.single.change.template, DraftTemplateView.secureNote);
    expect(totp, findsNothing);
  });

  testWidgets('非登录草稿可以更换已有验证码', (t) async {
    api.current = DraftView(
      draftId: 'fixture-draft',
      revision: 'fixture-revision-0',
      entryId: 'synthetic',
      groupId: 'work',
      template: DraftTemplateView.secureNote,
      fields: [draftField('Title', '合成笔记')],
      tags: const [],
      hasTotp: true,
      attachments: const [],
      dirty: false,
    );
    await mountWorkspace(t, api);
    await tapWorkspace(t, 'workspace-draft-totp');
    expect(workspaceKey('workspace-draft-prompt-input'), findsOneWidget);
  });

  testWidgets('等待实际保存回执，重复快捷键不提交，失败时保留输入', (t) async {
    final request = Completer<DraftSaveReplyView>();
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
      const DraftSaveReplyView(
        events: [
          DraftSaveEventView(
            kind: DraftSaveEventKindView.failed,
            issue: DraftSaveIssueView.writeFailed,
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
    api.saveReply = (_) async => const DraftSaveReplyView(
      effects: [],
      events: [
        DraftSaveEventView(
          kind: DraftSaveEventKindView.failed,
          issue: DraftSaveIssueView.titleRequired,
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
    api.saveReply = (_) async => const DraftSaveReplyView(
      events: [
        DraftSaveEventView(
          kind: DraftSaveEventKindView.saved,
          entryId: 'synthetic',
          groupId: 'work',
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

  testWidgets('保存后用 Rust 所选页，长列表也将新条目滚入视野', (t) async {
    api.saveReply = (_) async => const DraftSaveReplyView(
      effects: [],
      events: [
        DraftSaveEventView(
          kind: DraftSaveEventKindView.saved,
          entryId: 'synthetic',
          groupId: 'work',
        ),
      ],
    );
    api.browseReply = (call) {
      if (call.scope.value != 'work') return workspacePage();
      return BrowsePageView(
        groups: [],
        entries: call.page == 0
            ? []
            : [
                for (var i = 0; i < 35; i++)
                  BrowseEntryView(
                    id: 'earlier-$i',
                    title: '合成条目 $i',
                    groupId: 'work',
                    groupName: '工作',
                    favorite: false,
                    recycled: false,
                    safeNote: true,
                    titleSection: 'A',
                  ),
                workspaceRows.first,
              ],
        total: 86,
        pages: 2,
        page: call.page,
        selectedMatches: true,
        selectedPage: 1,
        inRecycle: false,
        scopeName: '工作',
      );
    };
    await mountWorkspace(t, api, size: const Size(390, 844));
    await tapWorkspace(t, 'workspace-new-entry');
    await t.enterText(field('workspace-draft-title'), '合成后排标题');
    await t.pumpAndSettle();
    await tapWorkspace(t, 'workspace-draft-save');
    expect(api.workspaceQueries.last.page, 1);
    expect(workspaceKey('entry-synthetic').hitTestable(), findsOneWidget);
  });
}
