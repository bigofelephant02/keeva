import 'package:keelune/src/rust/api/remote.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/host/effect_host.dart';
import 'package:keelune/pages/app_settings.dart';
import 'package:keelune/platform/platform_channel.dart';
import 'package:keelune/src/rust/api/access.dart';
import 'package:keelune/src/rust/api/workspace.dart';
import 'package:keelune/theme/theme.dart';
import 'package:keelune/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

import 'structure_fixture.dart';

Finder settingsKey(String name) => find.byKey(Key(name));

Future<void> tapSettings(WidgetTester tester, String name) async {
  final target = settingsKey(name);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> selectLibrarySection(WidgetTester tester, String section) async {
  if (settingsKey('settings-back').evaluate().isNotEmpty) {
    await tapSettings(tester, 'settings-back');
  }
  final target = settingsKey('settings-category-$section');
  if (target.evaluate().isEmpty && section == 'history') {
    await tapSettings(tester, 'settings-category-general');
    return;
  }
  await tapSettings(tester, 'settings-category-$section');
}

Future<EffectHost> mountLibrarySettings(
  WidgetTester tester,
  WorkspaceStructureFixture api, {
  Size size = const Size(900, 700),
  double textScale = 1,
  PlatformChannel? platform,
  String section = 'general',
  bool readOnly = false,
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size;
  addTearDown(tester.view.reset);
  final vault = VaultSummary(
    sourceKind: VaultSourceKindView.local,
    id: 'workspace-a',
    displayName: '个人密码库',
    fileName: 'workspace.kdbx',
    directory: '/synthetic',
    kdbxMinor: 1,
    readOnly: readOnly,
  );
  api
    ..workspaceWriteRestriction = readOnly
        ? WriteRestrictionView.filePermission
        : null
    ..recent = [vault]
    ..startup = vault.id
    ..phase = AccessPhase.unlocked;
  final host = EffectHost(
    platform ?? const PlatformChannel(),
    observeSystemEvents: false,
  );
  addTearDown(host.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: keeluneTheme(brightness: Brightness.light, highContrast: false),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: KFocusVisibility(child: child!),
      ),
      home: AppSettingsPage(host: host),
    ),
  );
  await tester.pumpAndSettle();
  await selectLibrarySection(tester, section);
  return host;
}
