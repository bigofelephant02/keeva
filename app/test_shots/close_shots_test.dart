// Component review of the production confirmation over a synthetic draft.
// The close-flow tests cover close requests and save outcomes with fixtures.
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/host/close_flow.dart';
import 'package:keeva/pages/app_shell.dart';
import 'package:keeva/src/rust/api/close.dart';
import 'package:keeva/src/rust/api/session_views.dart';
import 'package:keeva/src/rust/api/ui.dart';
import 'package:keeva/src/rust/api/workspace_save.dart';
import 'package:keeva/src/rust/frb_generated.dart';
import 'package:keeva/theme/theme.dart' show KDurations;
import 'package:material_ui/material_ui.dart';

import '../test/support/draft_fixture.dart';
import '../test/support/workspace_harness.dart';
import 'workspace_shots_test.dart'
    show appearance, capture, destination, loadFonts, variants;

void main() {
  final api = WorkspaceDraftFixture();
  RustLib.initMock(api: api);
  setUpAll(() {
    if (destination.isEmpty) throw StateError('请用 make shots 运行');
    Directory(destination).createSync(recursive: true);
  });

  Finder titleField() => find.descendant(
    of: workspaceKey('workspace-draft-title'),
    matching: find.byType(EditableText),
  );

  CommandResultView failedWith(DraftSaveIssueView issue) => CommandResultView(
    stateSeq: BigInt.zero,
    changed: false,
    events: [EventView.save(event: SaveEventView.failed(issue: issue))],
  );

  Future<GlobalKey> mountDirtyDraft(
    WidgetTester t,
    Size size,
    ThemeData theme,
  ) async {
    api.resetDraft();
    final boundary = await mountWorkspace(t, api, size: size, theme: theme);
    await tapWorkspace(t, 'entry-synthetic');
    await tapWorkspace(t, 'workspace-edit-entry');
    await t.enterText(titleField(), '合成评审账号');
    await t.pumpAndSettle();
    return boundary;
  }

  for (final (name, brightness, contrast, style) in variants.take(4)) {
    testWidgets('关闭未保存的草稿 / $name', (t) async {
      await t.runAsync(loadFonts);
      final theme = appearance(brightness, contrast, style);
      for (final (surface, size) in const [
        ('desktop', Size(1280, 800)),
        ('phone', Size(390, 844)),
      ]) {
        final boundary = await mountDirtyDraft(t, size, theme);
        final context = t.element(find.byType(AppShell));
        unawaited(
          Navigator.of(context).push(
            closeConfirmationRoute(
              context,
              scope: CloseScopeView.window,
              canSave: true,
            ),
          ),
        );
        await t.pumpAndSettle();
        await capture(t, boundary, 'close-confirm-$surface-$name');
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await t.pumpAndSettle();

        api.saveBlock = SaveBlockKindView.externalModification;
        api.saveReply = (_) async => CommandResultView(
          stateSeq: BigInt.zero,
          changed: true,
          events: const [
            EventView.save(
              event: SaveEventView.failed(
                issue: DraftSaveIssueView.externalModification,
              ),
            ),
          ],
        );
        await tapWorkspace(t, 'workspace-draft-save');
        await t.pumpAndSettle();
        await capture(t, boundary, 'external-modification-$surface-$name');
        await t.pumpWidget(const SizedBox.shrink());

        final failedDraft = await mountDirtyDraft(t, size, theme);
        api.saveReply = (_) async => failedWith(DraftSaveIssueView.writeFailed);
        await tapWorkspace(t, 'workspace-draft-save');
        await capture(t, failedDraft, 'draft-save-failed-$surface-$name');
        await t.pump(KDurations.toast);

        api.saveReply = (_) async =>
            failedWith(DraftSaveIssueView.titleRequired);
        await t.enterText(titleField(), '');
        await t.pumpAndSettle();
        await tapWorkspace(t, 'workspace-draft-save');
        await capture(t, failedDraft, 'draft-title-required-$surface-$name');
        await t.pumpWidget(const SizedBox.shrink());
      }
    });
  }
}
