import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/application/vault_workspace_layout.dart';
import 'package:keeplune/application/window_navigation.dart';
import 'package:keeplune/keelune_theme.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

const sidebar = Key('test-sidebar');
const entries = Key('test-entries');
const detail = Key('test-detail');

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('shared panes fit their constraints in ${brightness.name}', (
      tester,
    ) async {
      Future<void> show(
        double width, {
        NavigationPane pane = NavigationPane.entries,
        bool editor = false,
      }) async {
        await tester.pumpWidget(MaterialApp(
          theme: KeepluneTheme.create(brightness),
          home: Builder(builder: (context) {
            final layout = VaultWorkspaceLayout(width, sidebarWidth: 300);
            final visible = layout.visiblePanes(
              WindowNavigation(pane: pane, mediumSidebarRequested: true),
              hasSelection: true,
              editorOpen: editor,
            );
            return Theme(
              data: KeepluneTheme.workspace(context),
              child: Center(
                child: SizedBox(
                  width: width,
                  height: 450,
                  child: VaultWorkspacePanes(
                    layout: layout,
                    sidebar: visible.sidebar ? const SizedBox(key: sidebar) : null,
                    entries: visible.entries ? const SizedBox(key: entries) : null,
                    detail: visible.detail ? const SizedBox(key: detail) : null,
                  ),
                ),
              ),
            );
          }),
        ));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      tester.view.physicalSize = const Size(1200, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await show(600, pane: NavigationPane.groups);
      expect(tester.getSize(find.byKey(sidebar)).width, 600);
      expect(find.byKey(entries), findsNothing);
      await show(600, pane: NavigationPane.detail);
      expect(tester.getSize(find.byKey(detail)).width, 600);

      await show(850);
      expect(find.byKey(detail), findsNothing);
      expect(tester.getSize(find.byKey(entries)).width, 544);
      await show(850, editor: true);
      expect(find.byKey(sidebar), findsNothing);
      expect(tester.getSize(find.byKey(detail)).width, 532);

      await show(1100);
      expect(tester.getSize(find.byKey(sidebar)).width, 300);
      expect(tester.getSize(find.byKey(entries)).width, 312);
      expect(tester.getSize(find.byKey(detail)).width, 476);
      final theme = KDesign.of(tester.element(find.byKey(detail)));
      expect(theme.colorway, KColorway.slateDraft);
      expect(theme.brightness, brightness);
    });
  }
}
