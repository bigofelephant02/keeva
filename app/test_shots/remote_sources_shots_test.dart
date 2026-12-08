// Review screenshots (docs/testing.md §2). Render the production AppShell
// without a window. Synthetic projections never request a revealed value.
// Run make shots SHOTS_DIR=<repo>/target/remote_shots. PNGs are review evidence,
// not pixel baselines, and remain outside version control.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/host/effect_host.dart';
import 'package:keelune/pages/app_settings.dart';
import 'package:keelune/src/rust/api/access.dart';
import 'package:keelune/src/rust/api/remote.dart';
import 'package:keelune/src/rust/api/session.dart';
import 'package:keelune/src/rust/api/vault.dart';
import 'package:keelune/src/rust/api/workspace.dart';
import 'package:keelune/src/rust/frb_generated.dart';
import 'package:keelune/theme/theme.dart';
import 'package:keelune/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

import '../test/support/remote_fixture.dart';
import '../test/support/remote_harness.dart';

const _destination = String.fromEnvironment('SHOTS_DIR');
const _modes = [
  ('light', Brightness.light, false),
  ('dark', Brightness.dark, false),
  ('hc-light', Brightness.light, true),
  ('hc-dark', Brightness.dark, true),
];
const _surfaces = [('desktop', Size(1280, 800)), ('phone', Size(390, 844))];

Future<void> _loadFonts() async {
  for (final (family, path) in const [
    ('ShotLatin', String.fromEnvironment('FONT_LATIN')),
    ('ShotHan', String.fromEnvironment('FONT_HAN')),
    ('Menlo', '/System/Library/Fonts/Menlo.ttc'),
  ]) {
    if (path.isEmpty) {
      throw StateError('FONT_LATIN / FONT_HAN 未设置；请用 make shots 运行。');
    }
    final bytes = await File(path).readAsBytes();
    await (FontLoader(
      family,
    )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
  }
  await (FontLoader(
    'MaterialIcons',
  )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  const dir = 'assets/fonts/misans_10k';
  await (FontLoader(kBundledFontFamily)
        ..addFont(rootBundle.load('$dir/MiSans_Regular.ttf'))
        ..addFont(rootBundle.load('$dir/MiSans_Medium.ttf'))
        ..addFont(rootBundle.load('$dir/MiSans_Semibold.ttf')))
      .load();
}

ThemeData _appearance(
  KColorStyle style,
  Brightness brightness,
  bool contrast,
) => keeluneTheme(
  brightness: brightness,
  highContrast: contrast,
  style: style,
  surfaceMaterial: KSurfaceMaterial.liquid,
  iconPack: KIconPack.mingcute,
  fontFamily: 'ShotLatin',
  fontFamilyFallback: const ['ShotHan', kBundledFontFamily],
);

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
      await File('$_destination/remote-$name.png')
          .writeAsBytes(png!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}

Future<void> _enterSyntheticText(
  WidgetTester tester,
  String key,
  String value,
) async {
  final input = find.descendant(
    of: remoteKey(key),
    matching: find.byType(EditableText),
  );
  await tester.ensureVisible(input);
  await tester.enterText(input, value);
  await tester.pumpAndSettle();
}

VaultSummary _localVault(String id, String name) => VaultSummary(
  id: id,
  sourceKind: VaultSourceKindView.local,
  displayName: name,
  fileName: '$name.kdbx',
  directory: '/synthetic',
  kdbxMinor: 1,
  readOnly: false,
);

Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pumpAndSettle();
}

void main() {
  final api = RemoteFixture();
  RustLib.initMock(api: api);
  setUpAll(() {
    if (_destination.isEmpty) {
      throw StateError('SHOTS_DIR 未设置；请用 make shots 运行。');
    }
    Directory(_destination).createSync(recursive: true);
  });
  setUp(() {
    api.resetRemote();
    api.workspaceWriteRestriction = null;
    api.browseReply = null;
    api.entryError = null;
    api.totpReply = null;
  });

  for (final style in KColorStyle.values) {
    for (final (mode, brightness, contrast) in _modes) {
      for (final (surface, size) in _surfaces) {
        final name = '$surface-${style.name}-$mode';
        final theme = _appearance(style, brightness, contrast);

        testWidgets('远端连接、表单与浏览 / $name', (tester) async {
          await tester.runAsync(_loadFonts);
          final shell = await mountRemoteShell(
            tester,
            api,
            size: size,
            theme: theme,
          );
          await tapRemote(tester, 'open-remote');
          await _capture(tester, shell.boundary, 'manager-$name');
          await tapRemote(tester, 'remote-add-menu');
          await _capture(tester, shell.boundary, 'manager-add-menu-$name');
          await tapRemote(tester, 'add-webdav');
          await _enterSyntheticText(tester, 'webdav-name', '合成工作连接');
          await _enterSyntheticText(
            tester,
            'webdav-url',
            'https://dav.example.test/vaults/',
          );
          await _enterSyntheticText(
            tester,
            'webdav-username',
            'synthetic-user',
          );
          await _enterSyntheticText(
            tester,
            'webdav-password',
            'synthetic-credential',
          );
          await _capture(tester, shell.boundary, 'webdav-form-$name');
          await tapRemote(tester, 'webdav-cancel');
          await tapRemote(tester, 'more-${syntheticWebdav.id}');
          await _capture(tester, shell.boundary, 'manager-row-menu-$name');
          await tapRemote(tester, 'browse-${syntheticWebdav.id}');
          await tapRemote(tester, 'remote-entry-/团队');
          await _capture(tester, shell.boundary, 'browser-$name');
          await tapRemote(tester, 'remote-entry-/团队/Synthetic.kdbx');
          await _capture(tester, shell.boundary, 'unlock-$name');
          await tapRemote(tester, 'vault-trigger');
          await _capture(tester, shell.boundary, 'unlock-chooser-$name');
          await _unmount(tester);
        });

        testWidgets('远端授权与网络恢复 / $name', (tester) async {
          await tester.runAsync(_loadFonts);
          api.recent = [
            remoteVault(
              sourceKind: VaultSourceKindView.webDav,
              reason: UnavailableReasonView.authExpired,
            ),
          ];
          api.recovery = [
            AccessIntentKind.reauthorize,
            AccessIntentKind.openOfflineCache,
          ];
          final webdav = await mountRemoteShell(
            tester,
            api,
            size: size,
            theme: theme,
          );
          await _capture(tester, webdav.boundary, 'auth-webdav-$name');
          await tapRemote(tester, 'reauthorize');
          await _capture(tester, webdav.boundary, 'reauth-webdav-$name');
          await _unmount(tester);

          api.resetRemote();
          api.recent = [remoteVault(reason: UnavailableReasonView.authExpired)];
          api.recovery = [
            AccessIntentKind.reauthorize,
            AccessIntentKind.openOfflineCache,
          ];
          final dropbox = await mountRemoteShell(
            tester,
            api,
            size: size,
            theme: theme,
          );
          await _capture(tester, dropbox.boundary, 'auth-dropbox-$name');
          await _unmount(tester);

          api.resetRemote();
          api.recent = [
            remoteVault(reason: UnavailableReasonView.networkUnavailable),
          ];
          api.recovery = [
            AccessIntentKind.retry,
            AccessIntentKind.openOfflineCache,
          ];
          final network = await mountRemoteShell(
            tester,
            api,
            size: size,
            theme: theme,
          );
          await _capture(tester, network.boundary, 'network-$name');
          await _unmount(tester);
        });

        testWidgets('远端离线只读工作区 / $name', (tester) async {
          await tester.runAsync(_loadFonts);
          api.recent = [remoteVault(readOnly: true)];
          api.workspaceWriteRestriction = WriteRestrictionView.offlineCache;
          final workspace = await mountRemoteShell(
            tester,
            api,
            size: size,
            theme: theme,
            unlocked: true,
          );
          await _capture(tester, workspace.boundary, 'offline-workspace-$name');
          await tapRemote(tester, 'entry-synthetic');
          await _capture(tester, workspace.boundary, 'offline-reader-$name');
          await _unmount(tester);

          // A fresh shell returns to the list without changing the remote
          // target. The workspace-only harness would replace it with a local
          // target, so the remote harness must own both offline captures.
          final info = await mountRemoteShell(
            tester,
            api,
            size: size,
            theme: theme,
            unlocked: true,
          );
          if (surface == 'phone') {
            await tapRemote(tester, 'workspace-drawer');
          }
          await tapRemote(tester, 'workspace-library-info');
          await _capture(tester, info.boundary, 'offline-info-$name');
          await _unmount(tester);
        });
      }
    }
  }

  for (final (mode, brightness, contrast) in const [
    ('light', Brightness.light, false),
    ('dark', Brightness.dark, false),
  ]) {
    for (final (surface, size) in _surfaces) {
      final theme = _appearance(KColorStyle.ocean, brightness, contrast);

      testWidgets('远端入口：解锁页与选择器 / $surface-ocean-$mode', (tester) async {
        await tester.runAsync(_loadFonts);
        final suffix = '$surface-ocean-$mode';

        // Local vault: no source mark, no standalone remote button.
        api.recent = [
          _localVault('local-a', '个人密码库'),
          _localVault('local-b', '工作密码库'),
        ];
        final local = await mountRemoteShell(
          tester,
          api,
          size: size,
          theme: theme,
        );
        await _capture(tester, local.boundary, 'unlock-local-$suffix');
        await _unmount(tester);

        // Chooser menu with mixed local and remote vaults.
        api.resetRemote();
        api.recent = [
          remoteVault(sourceKind: VaultSourceKindView.webDav),
          _localVault('local-a', '个人密码库'),
          _localVault('local-b', '工作密码库'),
        ];
        final mixed = await mountRemoteShell(
          tester,
          api,
          size: size,
          theme: theme,
        );
        await _capture(tester, mixed.boundary, 'unlock-remote-$suffix');
        await tapRemote(tester, 'vault-trigger');
        await _capture(tester, mixed.boundary, 'chooser-mixed-$suffix');
        await _unmount(tester);

        // Welcome with the quiet remote entry.
        api.resetRemote();
        final welcome = await mountRemoteShell(
          tester,
          api,
          size: size,
          theme: theme,
        );
        await _capture(tester, welcome.boundary, 'welcome-$suffix');
        await _unmount(tester);

        // Dropbox off, no connection: direct WebDAV form.
        api.resetRemote();
        api.dropboxEnabled = false;
        api.connections = [];
        final direct = await mountRemoteShell(
          tester,
          api,
          size: size,
          theme: theme,
        );
        await tapRemote(tester, 'open-remote');
        await _capture(tester, direct.boundary, 'picker-webdav-direct-$suffix');
        await _unmount(tester);

        // Dropbox on, no connection: clean provider group.
        api.resetRemote();
        api.connections = [];
        final clean = await mountRemoteShell(
          tester,
          api,
          size: size,
          theme: theme,
        );
        await tapRemote(tester, 'open-remote');
        await _capture(tester, clean.boundary, 'picker-empty-$suffix');
        await _unmount(tester);

        // One connection: browser opens directly.
        api.resetRemote();
        api.connections = [syntheticWebdav];
        final single = await mountRemoteShell(
          tester,
          api,
          size: size,
          theme: theme,
        );
        await tapRemote(tester, 'open-remote');
        await _capture(tester, single.boundary, 'picker-browse-direct-$suffix');
        await _unmount(tester);
      });

      testWidgets('远端设置、空目录新建与存储位置 / $surface-ocean-$mode', (tester) async {
        await tester.runAsync(_loadFonts);

        Future<GlobalKey> mountSettings() async {
          tester.view
            ..devicePixelRatio = 1
            ..physicalSize = size;
          addTearDown(tester.view.reset);
          const platform = RemoteTestPlatform();
          final host = EffectHost(platform, clock: () => BigInt.from(424242));
          addTearDown(host.dispose);
          final boundary = GlobalKey();
          await tester.pumpWidget(
            RepaintBoundary(
              key: boundary,
              child: MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: theme.copyWith(
                  platform: size.width < KBreakpoint.medium
                      ? TargetPlatform.iOS
                      : TargetPlatform.macOS,
                ),
                builder: (context, child) => KFocusVisibility(child: child!),
                home: AppSettingsPage(host: host, platform: platform),
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tapRemote(tester, 'settings-category-remote');
          return boundary;
        }

        api.dropboxEnabled = false;
        api.dropboxAppKey = '';
        final settingsOff = await mountSettings();
        await _capture(
          tester,
          settingsOff,
          'settings-remote-off-$surface-ocean-$mode',
        );
        await _unmount(tester);

        api.resetRemote();
        api.dropboxEnabled = true;
        api.dropboxAppKey = 'synthetic-app-key';
        final settingsOn = await mountSettings();
        await _capture(
          tester,
          settingsOn,
          'settings-remote-on-$surface-ocean-$mode',
        );
        await tapRemote(tester, 'settings-dropbox-edit');
        await _capture(
          tester,
          settingsOn,
          'settings-remote-edit-$surface-ocean-$mode',
        );
        await _unmount(tester);

        api.resetRemote();
        api.dropboxEnabled = false;
        final dropboxOff = await mountRemoteShell(
          tester,
          api,
          size: size,
          theme: theme,
        );
        await tapRemote(tester, 'open-remote');
        await tapRemote(tester, 'remote-back');
        await _capture(
          tester,
          dropboxOff.boundary,
          'manager-dropbox-off-$surface-ocean-$mode',
        );
        await _unmount(tester);

        api.resetRemote();
        api.connections = const [
          ConnectionSummaryView(
            id: 'dropbox-synthetic',
            kind: ConnectionKindView.dropbox,
            displayName: 'Dropbox',
          ),
        ];
        final dropboxRoot = await mountRemoteShell(
          tester,
          api,
          size: size,
          theme: theme,
        );
        await tapRemote(tester, 'open-remote');
        await _capture(
          tester,
          dropboxRoot.boundary,
          'dropbox-root-$surface-ocean-$mode',
        );
        await _unmount(tester);

        api.resetRemote();
        api.browseReplyRemote = (folderPath) {
          api.folder = RemoteBrowseView(
            connectionId: 'dav-synthetic',
            folderPath: folderPath,
            entries: const [],
          );
          return remoteEvents([const EventView.remoteBrowseChanged()]);
        };
        final emptyCreate = await mountRemoteShell(
          tester,
          api,
          size: size,
          theme: theme,
        );
        await tapRemote(tester, 'open-remote');
        await tapRemote(tester, 'connection-dav-synthetic');
        await _capture(
          tester,
          emptyCreate.boundary,
          'empty-create-$surface-ocean-$mode',
        );
        await _unmount(tester);

        api.resetRemote();
        final createMenu = await mountRemoteShell(
          tester,
          api,
          size: size,
          theme: theme,
        );
        await tapRemote(tester, 'create');
        await tapRemote(tester, 'create-location-trigger');
        await _capture(
          tester,
          createMenu.boundary,
          'create-location-menu-$surface-ocean-$mode',
        );
        await _unmount(tester);
      });
    }
  }

  testWidgets('远端添加与读取 loading 状态 / desktop-ocean-light', (tester) async {
    await tester.runAsync(_loadFonts);
    const size = Size(1280, 800);
    final theme = _appearance(KColorStyle.ocean, Brightness.light, false);

    // 1. Settings -> 连接 Dropbox 等待态
    api.resetRemote();
    api.dropboxEnabled = true;
    api.dropboxAppKey = 'synthetic-app-key';
    final settingsDropboxPending = Completer<ReplyView>();
    api.dropboxReply = () => settingsDropboxPending.future;
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = size;
    addTearDown(tester.view.reset);
    const platform = RemoteTestPlatform();
    final host = EffectHost(platform, clock: () => BigInt.from(424242));
    addTearDown(host.dispose);
    final settingsBoundary = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: settingsBoundary,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: theme.copyWith(platform: TargetPlatform.macOS),
          builder: (context, child) => KFocusVisibility(child: child!),
          home: AppSettingsPage(host: host, platform: platform),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tapRemote(tester, 'settings-category-remote');
    await tester.tap(remoteKey('settings-add-dropbox'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await _capture(
      tester,
      settingsBoundary,
      'loading-settings-dropbox-liquid-ocean-light',
    );
    settingsDropboxPending.complete(
      remoteEvents([const EventView.dropboxAuthCancelled()]),
    );
    await tester.pumpAndSettle();
    await _unmount(tester);

    // 2. 打开远端密码库 -> 0 连接点击 Dropbox 等待态
    api.resetRemote();
    api.connections = [];
    final pickerDropboxPending = Completer<ReplyView>();
    api.dropboxReply = () => pickerDropboxPending.future;
    final pickerDropbox = await mountRemoteShell(
      tester,
      api,
      size: size,
      theme: theme,
    );
    await tapRemote(tester, 'open-remote');
    await tester.tap(remoteKey('add-dropbox'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await _capture(
      tester,
      pickerDropbox.boundary,
      'loading-picker-dropbox-liquid-ocean-light',
    );
    pickerDropboxPending.complete(
      remoteEvents([const EventView.dropboxAuthCancelled()]),
    );
    await tester.pumpAndSettle();
    await _unmount(tester);

    // 3. WebDAV 表单提交等待态
    api.resetRemote();
    final webdavPending = Completer<ReplyView>();
    api.addReply = () => webdavPending.future;
    final webdavSubmit = await mountRemoteShell(
      tester,
      api,
      size: size,
      theme: theme,
    );
    await tapRemote(tester, 'open-remote');
    await tapRemote(tester, 'remote-add-menu');
    await tapRemote(tester, 'add-webdav');
    await _enterSyntheticText(tester, 'webdav-name', '合成工作库');
    await _enterSyntheticText(
      tester,
      'webdav-url',
      'https://dav.example.test/vaults/',
    );
    await _enterSyntheticText(tester, 'webdav-username', 'synthetic-user');
    await _enterSyntheticText(
      tester,
      'webdav-password',
      'synthetic-credential',
    );
    await tester.ensureVisible(remoteKey('webdav-submit'));
    await tester.tap(remoteKey('webdav-submit'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await _capture(
      tester,
      webdavSubmit.boundary,
      'loading-webdav-submit-liquid-ocean-light',
    );
    webdavPending.complete(
      remoteEvents([
        const EventView.connectionFailed(error: RemoteErrorView.invalidUrl),
      ]),
    );
    await tester.pumpAndSettle();
    await _unmount(tester);

    // 4. 远端目录浏览读取等待态
    api.resetRemote();
    final browserPending = Completer<ReplyView>();
    api.browseReplyRemote = (_) => browserPending.future;
    final browserLoading = await mountRemoteShell(
      tester,
      api,
      size: size,
      theme: theme,
    );
    await tapRemote(tester, 'open-remote');
    await tester.tap(remoteKey('connection-dav-synthetic'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await _capture(
      tester,
      browserLoading.boundary,
      'loading-browser-liquid-ocean-light',
    );
    browserPending.complete(
      remoteEvents([
        const EventView.remoteBrowseFailed(
          error: RemoteErrorView.networkUnavailable,
        ),
      ]),
    );
    await tester.pumpAndSettle();
    await _unmount(tester);
  });
}
