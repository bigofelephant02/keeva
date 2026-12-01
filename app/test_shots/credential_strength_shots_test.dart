import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/src/rust/frb_generated.dart';
import 'package:material_ui/material_ui.dart';

import '../test/support/credentials_fixture.dart';
import '../test/support/workspace_harness.dart';
import 'workspace_shots_test.dart'
    show appearance, capture, destination, loadFonts, variants;

void main() {
  final api = CredentialsFixture();
  RustLib.initMock(api: api);
  setUpAll(() {
    if (destination.isEmpty) throw StateError('请用 make shots 运行');
    Directory(destination).createSync(recursive: true);
  });
  for (final (name, brightness, contrast, style) in variants) {
    testWidgets('改密强度反馈 / $name', (t) async {
      await t.runAsync(loadFonts);
      for (final (surface, size) in const [
        ('desktop', Size(1280, 800)),
        ('phone', Size(390, 844)),
      ]) {
        api.resetCredentials();
        final boundary = await mountWorkspace(
          t,
          api,
          size: size,
          theme: appearance(brightness, contrast, style),
        );
        if (surface == 'phone') await tapWorkspace(t, 'workspace-drawer');
        await tapWorkspace(t, 'workspace-library-info');
        await tapWorkspace(t, 'workspace-library-settings');
        await tapWorkspace(t, 'library-credentials-open');
        await t.enterText(workspaceKey('library-new-password'), 'synthetic');
        await t.pumpAndSettle();
        await capture(t, boundary, 'credential-strength-$surface-$name');
        await t.pumpWidget(const SizedBox());
        await t.pumpAndSettle();
      }
    });
  }
}
