import 'package:keelune/src/rust/api/remote.dart';

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart'
    show EventChannel, FontLoader, MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/host/effect_host.dart';
import 'package:keelune/main.dart' show KeeluneApp;
import 'package:keelune/platform/platform_channel.dart';
import 'package:keelune/src/rust/api/access.dart';
import 'package:keelune/src/rust/api/vault.dart';
import 'package:keelune/theme/theme.dart';
import 'package:material_ui/material_ui.dart';

import '../test/support/credentials_fixture.dart';
import '../test/support/workspace_harness.dart';

const settingsWindowSize = Size(KWindow.settingsWidth, KWindow.settingsHeight);
const minimumSettingsWindowSize = Size(
  KWindow.settingsMinWidth,
  KWindow.settingsMinHeight,
);

// Flutter's headless macOS text theme requests this family. Load PingFang
// under the same name so the production theme can render Chinese in screenshots.
Future<void>? _font;
Future<void> _loadWindowFont() async {
  final bytes = await File(const String.fromEnvironment('FONT_HAN'))
      .readAsBytes();
  await (FontLoader(
    '.AppleSystemUIFont',
  )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
}

Future<GlobalKey> mountSettingsShot(
  WidgetTester tester,
  CredentialsFixture api, {
  Size size = settingsWindowSize,
  bool mobile = false,
  double textScale = 1,
  Brightness brightness = Brightness.light,
  bool highContrast = false,
  KColorStyle style = KColorStyle.ocean,
  SurfaceMaterialView material = SurfaceMaterialView.liquid,
  IconPackView pack = IconPackView.mingcute,
  AccessPhase phase = AccessPhase.unlocked,
  bool biometricAvailable = true,
}) async {
  const platformChannel = MethodChannel('keelune/platform');
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    platformChannel,
    (call) async => null,
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      platformChannel,
      null,
    ),
  );
  api
    ..workspaceWriteRestriction = null
    ..settingsStyle = ColorStyleView.values.byName(style.name)
    ..settingsMode = brightness == Brightness.light
        ? AppearanceModeView.light
        : AppearanceModeView.dark
    ..settingsMaterial = material
    ..settingsPack = pack
    ..quick = biometricAvailable
    ..biometric = biometricAvailable
        ? (mobile ? BiometricMethod.faceId : BiometricMethod.touchId)
        : null;
  if (mobile) {
    final boundary = await mountWorkspace(
      tester,
      api,
      size: size,
      inputPlatform: TargetPlatform.iOS,
      textScale: textScale,
      theme: keeluneTheme(
        brightness: brightness,
        highContrast: highContrast,
        style: style,
        surfaceMaterial: KSurfaceMaterial.values.byName(material.name),
        iconPack: KIconPack.values.byName(pack.name),
        fontFamily: 'ShotLatin',
        fontFamilyFallback: const ['ShotHan'],
      ),
    );
    if (size.width < KBreakpoint.medium) {
      await tapWorkspace(tester, 'workspace-drawer');
    }
    await tapWorkspace(tester, 'workspace-settings');
    return boundary;
  }

  await tester.runAsync(() => _font ??= _loadWindowFont());
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size;
  addTearDown(tester.view.reset);
  const vault = VaultSummary(
    sourceKind: VaultSourceKindView.local,
    id: 'workspace-a',
    displayName: '个人密码库',
    fileName: 'workspace.kdbx',
    directory: '/synthetic',
    kdbxMinor: 1,
    readOnly: false,
  );
  api
    ..recent = phase == AccessPhase.welcome ? [] : [vault]
    ..startup = phase == AccessPhase.welcome ? null : vault.id
    ..phase = phase;
  tester.binding.defaultBinaryMessenger.setMockStreamHandler(
    const EventChannel('keelune/platform/events'),
    MockStreamHandler.inline(onListen: (_, _) {}),
  );
  const platform = PlatformChannel();
  final host = EffectHost(platform, observeSystemEvents: false);
  addTearDown(host.dispose);
  final boundary = GlobalKey();
  await tester.pumpWidget(
    RepaintBoundary(
      key: boundary,
      child: MediaQuery(
        data: MediaQueryData.fromView(tester.view).copyWith(
          highContrast: highContrast,
          textScaler: TextScaler.linear(textScale),
        ),
        child: KeeluneApp.settings(host: host, platform: platform),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return boundary;
}

Future<void> selectSettingsCategory(
  WidgetTester tester,
  String category,
) async {
  if (workspaceKey('settings-back').evaluate().isNotEmpty &&
      workspaceKey('settings-category-$category').evaluate().isEmpty) {
    await tapWorkspace(tester, 'settings-back');
  }
  if (workspaceKey('settings-category-$category').evaluate().isEmpty) {
    if (category == 'history') {
      await tapWorkspace(tester, 'settings-category-general');
      return;
    }
    if (category == 'security' || category == 'clipboard') {
      await tester.ensureVisible(
        workspaceKey(
          category == 'security' ? 'settings-idle' : 'settings-clipboard-time',
        ),
      );
      await tester.pumpAndSettle();
      return;
    }
  }
  await tapWorkspace(tester, 'settings-category-$category');
}
