import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/src/rust/api/session_views.dart';
import 'package:keeva/src/rust/api/ui.dart';
import 'package:keeva/src/rust/frb_generated.dart';
import 'package:keeva/theme/theme.dart';
import 'package:material_ui/material_ui.dart';

import '../test/support/structure_fixture.dart';
import '../test/support/workspace_harness.dart';
import 'workspace_shots_test.dart'
    show appearance, capture, destination, loadFonts;

void main() {
  final api = _ToastShotFixture();
  RustLib.initMock(api: api);
  setUpAll(() {
    if (destination.isEmpty) throw StateError('请用 make shots 运行');
    Directory(destination).createSync(recursive: true);
  });
  setUp(api.resetStructure);

  for (final brightness in Brightness.values) {
    for (final material in KSurfaceMaterial.values) {
      for (final contrast in [false, true]) {
        final name =
            '${material.name}-${brightness.name}${contrast ? '-hc' : ''}';
        testWidgets('工作区复制倒计时、操作失败和撤销 / $name', (t) async {
          t.platformDispatcher.accessibilityFeaturesTestValue =
              FakeAccessibilityFeatures(highContrast: contrast);
          addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
          await t.runAsync(loadFonts);
          final boundary = await mountWorkspace(
            t,
            api,
            size: contrast ? const Size(390, 760) : const Size(1280, 800),
            theme: appearance(
              brightness,
              contrast,
              KColorStyle.ocean,
              material: material,
            ),
          );
          await tapWorkspace(t, 'entry-synthetic');
          api.copyEvent = EventView.clipboardCopied(
            source: ClipboardSourceView.entry,
            field: const ClipboardFieldView.password(),
            clearAfterMs: BigInt.from(30000),
          );
          await tapWorkspace(t, 'copy-Password');
          await t.pump(const Duration(seconds: 1));
          final toast = workspaceKey('k-toast');
          expect(
            find.descendant(of: toast, matching: find.text('已复制密码')),
            findsOneWidget,
          );
          expect(
            find.descendant(of: toast, matching: find.text('29 秒后清除')),
            findsOneWidget,
          );
          await capture(t, boundary, 'copy-$name', prefix: 'toast-');

          api.copyEvent = const EventView.clipboardCopyFailed();
          await tapWorkspace(t, 'copy-Password');
          expect(
            find.descendant(of: toast, matching: find.text('复制失败，请重试')),
            findsOneWidget,
          );
          await capture(t, boundary, 'failure-$name', prefix: 'toast-');
          await tapWorkspace(t, 'k-toast-close');

          await tapWorkspace(t, 'workspace-entry-actions');
          await tapWorkspace(t, 'workspace-entry-remove');
          expect(
            find.descendant(of: toast, matching: find.text('撤销')),
            findsOneWidget,
          );
          await capture(t, boundary, 'undo-$name', prefix: 'toast-');
          await t.pumpWidget(const SizedBox.shrink());
        });
      }
    }
  }
}

class _ToastShotFixture extends WorkspaceStructureFixture {
  late EventView copyEvent;

  @override
  CommandResultView crateApiWorkspaceWorkspaceCopy({
    required String session,
    required String id,
    required String key,
  }) => CommandResultView(
    stateSeq: BigInt.zero,
    changed: false,
    events: [copyEvent],
  );
}
