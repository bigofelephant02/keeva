import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/src/rust/frb_generated.dart';
import 'package:material_ui/material_ui.dart';

import '../test/support/credentials_fixture.dart';
import '../test/support/workspace_harness.dart';
import 'settings_harness.dart';
import 'workspace_shots_test.dart'
    show capture, destination, loadFonts, variants;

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
        ('desktop', settingsWindowSize),
        ('phone', Size(390, 844)),
      ]) {
        api.resetCredentials();
        final boundary = await mountSettingsShot(
          t,
          api,
          size: size,
          mobile: surface == 'phone',
          brightness: brightness,
          highContrast: contrast,
          style: style,
        );
        await selectSettingsCategory(t, 'credentials');
        await t.ensureVisible(workspaceKey('library-new-password'));
        await t.enterText(workspaceKey('library-new-password'), 'synthetic');
        await t.pumpAndSettle();
        await capture(t, boundary, 'credential-strength-$surface-$name');
        await t.pumpWidget(const SizedBox());
        await t.pumpAndSettle();
      }
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
  }
}
