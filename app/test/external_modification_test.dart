import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/src/rust/api/session_views.dart';
import 'package:keeva/src/rust/api/ui.dart';
import 'package:keeva/src/rust/api/workspace_save.dart';
import 'package:keeva/src/rust/frb_generated.dart';
import 'package:keeva/theme/theme.dart' show KSpace;
import 'package:keeva/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

import 'support/draft_fixture.dart';
import 'support/workspace_harness.dart';

void main() {
  final api = WorkspaceDraftFixture();
  RustLib.initMock(api: api);
  setUp(api.resetDraft);

  for (final (kind, issue, message) in [
    (
      SaveBlockKindView.externalModification,
      DraftSaveIssueView.externalModification,
      '密码库已被其他应用修改',
    ),
    (
      SaveBlockKindView.outcomeUncertain,
      DraftSaveIssueView.outcomeUncertain,
      '无法确认上次保存是否成功',
    ),
  ]) {
    for (final reload in [true, false]) {
      testWidgets('$kind 保留草稿，可${reload ? '重新加载' : '放弃修改'}', (t) async {
        api.saveReply = (_) async {
          api.saveBlock = kind;
          return CommandResultView(
            stateSeq: BigInt.zero,
            changed: true,
            events: [EventView.save(event: SaveEventView.failed(issue: issue))],
          );
        };
        await mountWorkspace(t, api);
        await tapWorkspace(t, 'entry-synthetic');
        await tapWorkspace(t, 'workspace-edit-entry');
        final title = find.descendant(
          of: workspaceKey('workspace-draft-title'),
          matching: find.byType(EditableText),
        );
        await t.enterText(title, '保留合成草稿');
        await t.pumpAndSettle();
        final barriers = find.byType(ModalBarrier).evaluate().length;
        await tapWorkspace(t, 'workspace-draft-save');
        final banner = workspaceKey('workspace-save-block');
        expect(
          find.descendant(of: banner, matching: find.textContaining(message)),
          findsOneWidget,
        );
        expect(find.textContaining('重新加载将放弃当前草稿'), findsOneWidget);
        final field = t.widget<EditableText>(title);
        expect(field.controller.text, '保留合成草稿');
        expect(field.enableInteractiveSelection, isTrue);
        expect(
          t.widget<KButton>(workspaceKey('workspace-draft-save')).onPressed,
          isNull,
        );
        expect(find.byType(ModalBarrier), findsNWidgets(barriers));
        final action = find.descendant(
          of: banner,
          matching: find.text(reload ? '加载最新版' : '放弃修改'),
        );
        await t.ensureVisible(action);
        await t.tap(action);
        await t.pumpAndSettle();
        expect(workspaceKey('workspace-draft-editor'), findsOneWidget);
        expect(api.reloaded, isEmpty);
        expect(api.discarded, isEmpty);
        await t.tap(find.widgetWithText(KButton, '继续编辑'));
        await t.pumpAndSettle();
        expect(t.widget<EditableText>(title).controller.text, '保留合成草稿');
        await t.tap(action);
        await t.pumpAndSettle();
        await t.tap(
          find.descendant(
            of: find.byType(KConfirmation),
            matching: find.widgetWithText(KButton, reload ? '重新加载' : '放弃修改'),
          ),
        );
        await t.pumpAndSettle();
        expect(workspaceKey('workspace-draft-editor'), findsNothing);
        if (reload) {
          expect(api.reloaded, hasLength(1));
          expect(api.discarded, isEmpty);
        } else {
          expect(api.discarded, hasLength(1));
          expect(api.reloaded, isEmpty);
          expect(find.text('重新加载'), findsOneWidget);
          final rect = t.getRect(banner);
          expect(rect.top, KSpace.md);
          expect(rect.left, KSpace.md);
          expect(t.view.physicalSize.width - rect.right, KSpace.md);
          expect(t.widget<KNotice>(banner).tone, KNoticeTone.warning);
          expect(
            t
                .widget<Padding>(
                  find
                      .descendant(of: banner, matching: find.byType(Padding))
                      .first,
                )
                .padding,
            const EdgeInsets.symmetric(
              horizontal: KSpace.md,
              vertical: KSpace.sm,
            ),
          );
        }
      });
    }
  }
}
