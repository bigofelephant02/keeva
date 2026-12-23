import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/src/rust/api/vault.dart';
import 'package:keeva/src/rust/api/workspace_draft.dart';
import 'package:keeva/src/rust/frb_generated.dart';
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

  for (final (name, brightness, contrast, style) in variants.take(4)) {
    testWidgets('草稿历史和字段 / $name', (t) async {
      await t.runAsync(loadFonts);
      final theme = appearance(brightness, contrast, style);
      for (final (surface, size) in const [
        ('desktop', Size(1280, 800)),
        ('phone', Size(390, 844)),
      ]) {
        api.resetDraft();
        api.projectUpdate = (_, reply, change) => switch (change.kind) {
          DraftChangeKindView.removeField => draftProjection(
            reply,
            removed: const [
              DraftRemovedFieldView(
                index: 2,
                name: 'Password',
                role: FieldRoleView.password,
                fixedName: true,
                templateFieldKind: TemplateFieldKindView.password,
              ),
            ],
            available: const [DraftStandardFieldView.password],
          ),
          DraftChangeKindView.undo => draftProjection(
            reply,
            canUndo: true,
            canRedo: true,
            fields: [
              draftField('Title', 'Atlas 工作空间'),
              ...reply.fields.skip(1),
            ],
          ),
          _ => reply,
        };
        final boundary = await mountWorkspace(t, api, size: size, theme: theme);
        await tapWorkspace(t, 'entry-synthetic');
        await tapWorkspace(t, 'workspace-edit-entry');
        await clickVisible(t, 'draft-field-menu-UserName');
        await clickVisible(t, 'draft-protect-UserName');
        final title = find.descendant(
          of: workspaceKey('workspace-draft-title'),
          matching: find.byType(EditableText),
        );
        await t.enterText(title, '合成评审账号');
        await t.pumpAndSettle();
        await capture(t, boundary, 'draft-history-$surface-$name');
        await clickVisible(t, 'draft-field-menu-Password');
        await clickVisible(t, 'draft-remove-Password');
        await capture(t, boundary, 'draft-field-removed-$surface-$name');
        await clickVisible(t, 'workspace-draft-add-field');
        await capture(t, boundary, 'draft-add-standard-$surface-$name');
        await clickVisible(t, 'draft-add-custom');
        await t.enterText(workspaceKey('draft-custom-name'), '别名');
        await t.pumpAndSettle();
        await capture(t, boundary, 'draft-inline-custom-$surface-$name');
        await t.pumpWidget(const SizedBox.shrink());
      }
    });
  }
}

Future<void> clickVisible(WidgetTester t, String name) async {
  final target = workspaceKey(name);
  if (target.hitTestable().evaluate().isEmpty) {
    await t.ensureVisible(target);
    await t.pumpAndSettle();
  }
  await t.tap(target);
  await t.pumpAndSettle();
}
