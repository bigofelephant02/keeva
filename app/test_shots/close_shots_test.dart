// Component review of the production confirmation over a synthetic draft.
// The close-flow tests cover close requests and save outcomes with fixtures.
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/host/close_flow.dart'
    show showExternalModificationConflict;
import 'package:keelune/pages/app_shell.dart';
import 'package:keelune/src/rust/frb_generated.dart';
import 'package:keelune/ui/ui.dart';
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
    testWidgets('关闭未保存的草稿 / $name', (t) async {
      await t.runAsync(loadFonts);
      final theme = appearance(brightness, contrast, style);
      for (final (surface, size) in const [
        ('desktop', Size(1280, 800)),
        ('phone', Size(390, 844)),
      ]) {
        api.resetDraft();
        final boundary = await mountWorkspace(t, api, size: size, theme: theme);
        await tapWorkspace(t, 'entry-synthetic');
        await tapWorkspace(t, 'workspace-edit-entry');
        final title = find.descendant(
          of: workspaceKey('workspace-draft-title'),
          matching: find.byType(EditableText),
        );
        await t.enterText(title, '合成评审账号');
        await t.pumpAndSettle();

        unawaited(
          confirmClose(
            t.element(find.byType(AppShell)),
            title: '关闭窗口前保存修改？',
            cancel: '继续编辑',
            discard: '放弃并关闭',
            save: '保存并关闭',
          ),
        );
        await t.pumpAndSettle();
        await capture(t, boundary, 'close-confirm-$surface-$name');
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await t.pumpAndSettle();

        unawaited(
          showExternalModificationConflict(
            t.element(find.byType(AppShell)),
            acknowledge: () => false,
            requestTermination: () async {},
          ),
        );
        await t.pumpAndSettle();
        await capture(t, boundary, 'external-modification-$surface-$name');
        await t.pumpWidget(const SizedBox.shrink());
      }
    });
  }
}
