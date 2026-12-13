import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart'
    show EventChannel, FontLoader, rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/pages/unlock_page.dart';
import 'package:keelune/src/rust/api/access.dart';
import 'package:keelune/src/rust/api/remote.dart';
import 'package:keelune/src/rust/frb_generated.dart';
import 'package:keelune/theme/theme.dart';
import 'package:keelune/ui/ui.dart' show KAmbientCanvas, KFocusVisibility;
import 'package:material_ui/material_ui.dart';

import '../test/support/credentials_fixture.dart';
import '../test/support/workspace_harness.dart';

const _shotsDir = String.fromEnvironment('SHOTS_DIR');
const _latin = String.fromEnvironment('FONT_LATIN');
const _han = String.fromEnvironment('FONT_HAN');
const _size = Size(1036, 690);

Future<void> _loadFonts() async {
  if (_latin.isEmpty || _han.isEmpty) {
    throw StateError('FONT_LATIN / FONT_HAN 未设置；请用 make shots 运行。');
  }
  for (final (family, path) in [
    ('ShotLatin', _latin),
    ('ShotHan', _han),
    ('Menlo', '/System/Library/Fonts/Menlo.ttc'),
  ]) {
    final bytes = await File(path).readAsBytes();
    await (FontLoader(
      family,
    )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
  }
  await (FontLoader(
    'MaterialIcons',
  )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  const latinDir = 'assets/fonts/misans_latin';
  await (FontLoader(kBundledLatinFontFamily)
        ..addFont(rootBundle.load('$latinDir/MiSansLatin_Regular.ttf'))
        ..addFont(rootBundle.load('$latinDir/MiSansLatin_Medium.ttf'))
        ..addFont(rootBundle.load('$latinDir/MiSansLatin_Semibold.ttf')))
      .load();
  const hanDir = 'assets/fonts/misans_10k';
  await (FontLoader(kBundledFontFamily)
        ..addFont(rootBundle.load('$hanDir/MiSans_Regular.ttf'))
        ..addFont(rootBundle.load('$hanDir/MiSans_Medium.ttf'))
        ..addFont(rootBundle.load('$hanDir/MiSans_Semibold.ttf')))
      .load();
}

ThemeData _appearance(KColorStyle style, Brightness brightness) => keeluneTheme(
  brightness: brightness,
  highContrast: false,
  style: style,
  surfaceMaterial: KSurfaceMaterial.liquid,
  fontFamily: 'ShotLatin',
  fontFamilyFallback: const ['ShotHan'],
).copyWith(platform: TargetPlatform.macOS);

Future<void> _capture(
  WidgetTester tester,
  GlobalKey boundary,
  String name,
) async {
  await tester.runAsync(() async {
    for (final element in find.byType(Image).evaluate()) {
      await precacheImage((element.widget as Image).image, element);
    }
  });
  await tester.pump();
  await tester.runAsync(() async {
    final render =
        boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await render.toImage(pixelRatio: 2);
    try {
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      await File('$_shotsDir/$name.png').writeAsBytes(
        png!.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
      );
    } finally {
      image.dispose();
    }
  });
}

const _vaultId = 'liquid-synthetic';
const _vault = VaultSummary(
  sourceKind: VaultSourceKindView.local,
  id: _vaultId,
  displayName: '个人密码库',
  fileName: 'Synthetic.kdbx',
  directory: '/synthetic',
  kdbxMinor: 1,
  readOnly: false,
  canRevealInFileManager: true,
);

const _access = AccessView(
  phase: AccessPhase.locked,
  biometric: BiometricMethod.touchId,
  target: _vault,
  recent: [_vault],
  actions: [
    AccessAction(kind: AccessIntentKind.openFile, enabled: true),
    AccessAction(
      kind: AccessIntentKind.selectRecent,
      id: _vaultId,
      enabled: true,
    ),
    AccessAction(
      kind: AccessIntentKind.chooseKeyFile,
      id: _vaultId,
      enabled: true,
    ),
    AccessAction(
      kind: AccessIntentKind.unlockWithPassword,
      id: _vaultId,
      enabled: true,
    ),
    AccessAction(
      kind: AccessIntentKind.quickUnlock,
      id: _vaultId,
      enabled: true,
    ),
  ],
);

Future<GlobalKey> _mountUnlock(WidgetTester tester, ThemeData theme) async {
  tester.view
    ..devicePixelRatio = 2
    ..physicalSize = _size * 2;
  addTearDown(tester.view.reset);
  final boundary = GlobalKey();
  await tester.pumpWidget(
    RepaintBoundary(
      key: boundary,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: theme,
        builder: (context, child) => KFocusVisibility(child: child!),
        home: Scaffold(
          body: KAmbientCanvas(
            child: SafeArea(
              child: UnlockPage(
                view: _access,
                onIntent: (_) {},
                onCreate: () {},
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const Key('password')), 'synthetic-only');
  await tester.pumpAndSettle();
  return boundary;
}

void main() {
  final api = CredentialsFixture();
  RustLib.initMock(api: api);
  setUpAll(() {
    if (_shotsDir.isEmpty) {
      throw StateError('SHOTS_DIR 未设置；请用 make shots 运行。');
    }
    Directory(_shotsDir).createSync(recursive: true);
  });
  setUp(() {
    api.resetCredentials();
    api.resetReaderMedia();
    api.showMedia = false;
    api.workspaceWriteRestriction = null;
  });

  for (final style in KColorStyle.values) {
    for (final brightness in Brightness.values) {
      final variant = '${style.name}-${brightness.name}';
      testWidgets('液态主题正式解锁页与工作区 / $variant', (tester) async {
        await tester.runAsync(_loadFonts);
        final theme = _appearance(style, brightness);
        final unlock = await _mountUnlock(tester, theme);
        expect(find.byKey(const Key('vault-trigger')), findsOneWidget);
        expect(
          find.byKey(const Key('choose-key-file')).hitTestable(),
          findsOneWidget,
        );
        expect(find.byKey(const Key('unlock')).hitTestable(), findsOneWidget);
        await _capture(tester, unlock, 'liquid-unlock-$variant');
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();

        addTearDown(() {
          tester.binding.defaultBinaryMessenger.setMockStreamHandler(
            const EventChannel('keelune/platform/events'),
            null,
          );
        });
        final workspace = await mountWorkspace(
          tester,
          api,
          size: _size,
          theme: theme,
        );
        tester.view
          ..devicePixelRatio = 2
          ..physicalSize = _size * 2;
        await tester.pumpAndSettle();
        await tapWorkspace(tester, 'entry-synthetic');
        await _capture(tester, workspace, 'liquid-workspace-$variant');
        expect(api.fieldRequests, isEmpty);
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
      });
    }
  }
}
