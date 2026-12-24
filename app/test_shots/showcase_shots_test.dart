// Headless promotional screenshot renderer for open-source documentation.
// Uses strictly synthetic .example data and never requests revealed values.
// Run via `make showcase` (or `make shots` with SHOTS_DIR set).
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart'
    show EventChannel, FontLoader, MethodChannel, rootBundle;
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show PlatformInt64Util;
import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/pages/unlock_page.dart';
import 'package:keeva/src/rust/api/access.dart';
import 'package:keeva/src/rust/api/generator.dart';
import 'package:keeva/src/rust/api/remote.dart';
import 'package:keeva/src/rust/api/session_views.dart';
import 'package:keeva/src/rust/api/ui.dart';
import 'package:keeva/src/rust/api/totp.dart';
import 'package:keeva/src/rust/api/vault.dart';
import 'package:keeva/src/rust/api/workspace.dart';
import 'package:keeva/src/rust/frb_generated.dart';
import 'package:keeva/theme/theme.dart';
import 'package:keeva/ui/ui.dart' show KAmbientCanvas, KFocusVisibility;
import 'package:material_ui/material_ui.dart';

import '../test/support/credentials_fixture.dart';
import '../test/support/remote_fixture.dart';
import '../test/support/remote_harness.dart';
import '../test/support/workspace_harness.dart';

import 'package:keeva/host/effect_host.dart';
import 'package:keeva/pages/app_shell.dart';

const _destination = String.fromEnvironment('SHOTS_DIR');
const _latinFont = String.fromEnvironment('FONT_LATIN');
const _hanFont = String.fromEnvironment('FONT_HAN');

Future<void> _loadFonts() async {
  if (_latinFont.isEmpty || _hanFont.isEmpty) {
    throw StateError('FONT_LATIN / FONT_HAN 未设置；请用 make showcase 运行。');
  }
  for (final (family, path) in [
    ('ShotLatin', _latinFont),
    ('ShotHan', _hanFont),
    ('Menlo', '/System/Library/Fonts/Menlo.ttc'),
  ]) {
    final bytes = await File(path).readAsBytes();
    await (FontLoader(
      family,
    )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
  }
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

ThemeData _appearance(
  KColorStyle style,
  Brightness brightness, {
  TargetPlatform platform = TargetPlatform.macOS,
}) {
  final isMobile = platform == TargetPlatform.android;
  return keevaTheme(
    brightness: brightness,
    highContrast: false,
    style: style,
    surfaceMaterial: KSurfaceMaterial.liquid,
    iconPack: KIconPack.mingcute,
    fontFamily: isMobile ? kBundledLatinFontFamily : 'ShotLatin',
    fontFamilyFallback: isMobile
        ? const [kBundledFontFamily, 'ShotHan']
        : const ['ShotHan', kBundledFontFamily],
    platform: platform,
  );
}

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
      await File('$_destination/showcase-$name.png')
          .writeAsBytes(png!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}

Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pumpAndSettle();
}

Future<GlobalKey> _mountUnlock(
  WidgetTester tester, {
  required Size size,
  required ThemeData theme,
  required AccessView view,
  String? passwordText,
}) async {
  tester.view
    ..devicePixelRatio = 2
    ..physicalSize = size * 2;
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
              child: UnlockPage(view: view, onIntent: (_) {}, onCreate: () {}),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  if (passwordText != null) {
    await tester.enterText(find.byKey(const Key('password')), passwordText);
    await tester.pumpAndSettle();
  }
  return boundary;
}

const _showcaseGroups = GroupNodeView(
  id: 'root',
  name: '个人密码库',
  entryCount: 0,
  removeMenu: RemoveMenuKindView.moveToRecycle,
  children: [
    GroupNodeView(
      id: 'work',
      name: '工作',
      entryCount: 1,
      removeMenu: RemoveMenuKindView.moveToRecycle,
      children: [],
    ),
    GroupNodeView(
      id: 'dev',
      name: '开发',
      entryCount: 1,
      removeMenu: RemoveMenuKindView.moveToRecycle,
      children: [
        GroupNodeView(
          id: 'infra',
          name: '基础设施',
          entryCount: 2,
          removeMenu: RemoveMenuKindView.moveToRecycle,
          children: [],
        ),
      ],
    ),
    GroupNodeView(
      id: 'home',
      name: '个人',
      entryCount: 2,
      removeMenu: RemoveMenuKindView.moveToRecycle,
      children: [],
    ),
    GroupNodeView(
      id: 'finance',
      name: '财务',
      entryCount: 1,
      removeMenu: RemoveMenuKindView.moveToRecycle,
      children: [],
    ),
  ],
);

const _showcaseEntries = [
  BrowseEntryView(
    id: 'github',
    iconId: 30,
    title: 'GitHub',
    username: 'alex@dev.example',
    groupId: 'dev',
    groupName: '开发',
    modifiedAt: 1794355200,
    favorite: true,
    recycled: false,
    safeNote: false,
    titleSection: 'G',
    glyph: EntryGlyphKindView.terminal,
    toneSlot: 0,
    removeMenu: RemoveMenuKindView.moveToRecycle,
  ),
  BrowseEntryView(
    id: 'cloudflare',
    iconId: 0,
    title: 'Cloudflare 控制台',
    username: 'ops@atlas.example',
    groupId: 'infra',
    groupName: '基础设施',
    modifiedAt: 1794268800,
    favorite: true,
    recycled: false,
    safeNote: false,
    titleSection: 'C',
    glyph: EntryGlyphKindView.key,
    toneSlot: 1,
    removeMenu: RemoveMenuKindView.moveToRecycle,
  ),
  BrowseEntryView(
    id: 'linear',
    iconId: 19,
    title: 'Linear 工作空间',
    username: 'alex@studio.example',
    groupId: 'work',
    groupName: '工作',
    modifiedAt: 1794182400,
    favorite: true,
    recycled: false,
    safeNote: false,
    titleSection: 'L',
    glyph: EntryGlyphKindView.key,
    toneSlot: 2,
    removeMenu: RemoveMenuKindView.moveToRecycle,
  ),
  BrowseEntryView(
    id: 'stripe',
    iconId: 37,
    title: 'Stripe 结算后台',
    username: 'billing@studio.example',
    groupId: 'finance',
    groupName: '财务',
    modifiedAt: 1794096000,
    favorite: false,
    recycled: false,
    safeNote: false,
    titleSection: 'S',
    glyph: EntryGlyphKindView.card,
    toneSlot: 0,
    removeMenu: RemoveMenuKindView.moveToRecycle,
  ),
  BrowseEntryView(
    id: 'ssh-prod',
    iconId: 23,
    title: '生产集群 SSH',
    username: 'deploy@node-01.example',
    groupId: 'infra',
    groupName: '基础设施',
    modifiedAt: 1794009600,
    favorite: false,
    recycled: false,
    safeNote: false,
    titleSection: 'S',
    glyph: EntryGlyphKindView.terminal,
    toneSlot: 1,
    removeMenu: RemoveMenuKindView.moveToRecycle,
  ),
  BrowseEntryView(
    id: 'home-wifi',
    iconId: 8,
    title: '家庭 Wi-Fi 6E',
    username: 'Studio-5G',
    groupId: 'home',
    groupName: '个人',
    modifiedAt: 1793923200,
    favorite: false,
    recycled: false,
    safeNote: false,
    titleSection: 'J',
    glyph: EntryGlyphKindView.wifi,
    toneSlot: 2,
    removeMenu: RemoveMenuKindView.moveToRecycle,
  ),
  BrowseEntryView(
    id: 'recovery-note',
    iconId: 44,
    title: '离线恢复备忘',
    groupId: 'home',
    groupName: '个人',
    modifiedAt: 1793836800,
    favorite: false,
    recycled: false,
    safeNote: true,
    titleSection: 'L',
    glyph: EntryGlyphKindView.note,
    toneSlot: 0,
    removeMenu: RemoveMenuKindView.moveToRecycle,
  ),
];

const _orderedShowcaseEntries = [
  // Cloudflare, GitHub, 家庭 Wi-Fi 6E (J), Linear, 离线恢复备忘 (L), 生产集群 SSH (S), Stripe (S)
  // Using stable indexes directly from _showcaseEntries.
  1, 0, 5, 2, 6, 4, 3,
];

const _totpShowcaseEntries = [
  BrowseEntryView(
    id: 'github',
    iconId: 30,
    title: 'GitHub',
    username: 'alex@dev.example',
    groupId: 'dev',
    groupName: '开发',
    modifiedAt: 1794355200,
    favorite: true,
    recycled: false,
    safeNote: false,
    titleSection: 'G',
    glyph: EntryGlyphKindView.terminal,
    toneSlot: 0,
    removeMenu: RemoveMenuKindView.moveToRecycle,
  ),
  BrowseEntryView(
    id: 'cloudflare',
    iconId: 0,
    title: 'Cloudflare 控制台',
    username: 'ops@atlas.example',
    groupId: 'infra',
    groupName: '基础设施',
    modifiedAt: 1794268800,
    favorite: true,
    recycled: false,
    safeNote: false,
    titleSection: 'C',
    glyph: EntryGlyphKindView.key,
    toneSlot: 1,
    removeMenu: RemoveMenuKindView.moveToRecycle,
  ),
  BrowseEntryView(
    id: 'aws-console',
    iconId: 23,
    title: 'AWS 控制台',
    username: 'admin@cloud.example',
    groupId: 'infra',
    groupName: '基础设施',
    modifiedAt: 1794182400,
    favorite: false,
    recycled: false,
    safeNote: false,
    titleSection: 'A',
    glyph: EntryGlyphKindView.terminal,
    toneSlot: 2,
    removeMenu: RemoveMenuKindView.moveToRecycle,
  ),
  BrowseEntryView(
    id: 'npm-registry',
    iconId: 19,
    title: 'npm Registry',
    groupId: 'dev',
    groupName: '开发',
    modifiedAt: 1794096000,
    favorite: false,
    recycled: false,
    safeNote: false,
    titleSection: 'N',
    glyph: EntryGlyphKindView.key,
    toneSlot: 0,
    removeMenu: RemoveMenuKindView.moveToRecycle,
  ),
];

class _ShowcaseWorkspaceApi extends CredentialsFixture {
  _ShowcaseWorkspaceApi(this._remote);

  final _ShowcaseRemoteApi _remote;
  int _genSerial = 0;
  bool totpMode = false;

  @override
  List<ConnectionSummaryView> crateApiRemoteListConnections() =>
      _remote.crateApiRemoteListConnections();

  @override
  RemoteBrowseView? crateApiRemoteRemoteBrowse() =>
      _remote.crateApiRemoteRemoteBrowse();

  @override
  Future<CommandResultView> crateApiRemoteBrowseRemoteFolder({
    required String connectionId,
    required String folderPath,
  }) => _remote.crateApiRemoteBrowseRemoteFolder(
    connectionId: connectionId,
    folderPath: folderPath,
  );

  @override
  RemoteSubmitOutcomeView crateApiRemoteResolveRemoteSubmit({
    required RemoteSubmitKindView kind,
    required List<EventView> events,
  }) => _remote.crateApiRemoteResolveRemoteSubmit(kind: kind, events: events);

  @override
  RemoteErrorView crateApiRemoteRemoteErrorForUnavailable({
    required UnavailableReasonView reason,
  }) => _remote.crateApiRemoteRemoteErrorForUnavailable(reason: reason);

  @override
  Future<CommandResultView> crateApiRemoteOpenRemoteVault({
    required String connectionId,
    required String path,
    String? fileId,
    required BigInt nowMs,
  }) => _remote.crateApiRemoteOpenRemoteVault(
    connectionId: connectionId,
    path: path,
    fileId: fileId,
    nowMs: nowMs,
  );

  @override
  WorkspaceStartView crateApiWorkspaceWorkspaceStart({int? navigationDepth}) =>
      WorkspaceStartView(
        totpEntries: _totpShowcaseEntries.length,
        session: 'showcase-session',
        groups: _showcaseGroups,
        recycleGroups: const [],
        tags: const ['开发', '通行密钥', '运维', '团队'],
        scope: totpMode
            ? const BrowseScopeView(kind: ScopeKindView.totp)
            : const BrowseScopeView(kind: ScopeKindView.all),
        writeRestriction: null,
        totalEntries: _showcaseEntries.length,
        favoriteEntries: 3,
      );

  @override
  BrowsePageView crateApiWorkspaceWorkspaceBrowse({
    required String session,
    required BrowseScopeView scope,
    required String query,
    required BrowseOrderView order,
    required bool descending,
    String? selectedId,
  }) {
    final isTotp = scope.kind == ScopeKindView.totp;
    final list = isTotp
        ? _totpShowcaseEntries
        : [for (final idx in _orderedShowcaseEntries) _showcaseEntries[idx]];
    return BrowsePageView(
      totpEntries: _totpShowcaseEntries.length,
      inRecycle: false,
      groups: const [],
      entries: list,
      total: list.length,
      selectedMatches:
          selectedId != null && list.any((e) => e.id == selectedId),
      totalEntries: _showcaseEntries.length,
      favoriteEntries: 3,
      showSections: !isTotp,
      removeMenu: RemoveMenuKindView.moveToRecycle,
    );
  }

  @override
  EntryDetailView crateApiWorkspaceWorkspaceEntry({
    required String session,
    required String id,
  }) {
    if (id == 'github') {
      return const EntryDetailView(
        totpOnly: false,
        id: 'github',
        fields: [
          FieldViewDto(
            key: 'Title',
            role: FieldRoleView.title,
            protected: false,
            value: 'GitHub',
          ),
          FieldViewDto(
            key: 'UserName',
            role: FieldRoleView.username,
            protected: false,
            value: 'alex@dev.example',
          ),
          FieldViewDto(
            key: 'Password',
            role: FieldRoleView.password,
            protected: true,
          ),
          FieldViewDto(
            key: 'URL',
            role: FieldRoleView.url,
            protected: false,
            value: 'https://github.example',
          ),
        ],
        tags: ['开发', '通行密钥'],
        passkey: PasskeySummaryView(
          rpId: 'github.example',
          username: 'alex@dev.example',
          userDisplayName: 'Alex Chen',
          credentialId: 'pk-demo-github-01',
        ),
        modifiedAt: 1794355200,
      );
    }
    if (id == 'npm-registry') {
      return const EntryDetailView(
        totpOnly: true,
        id: 'npm-registry',
        fields: [
          FieldViewDto(
            key: 'Title',
            role: FieldRoleView.title,
            protected: false,
            value: 'npm Registry',
          ),
        ],
        tags: ['仅验证码'],
        modifiedAt: 1794096000,
      );
    }
    if (id == 'aws-console') {
      return const EntryDetailView(
        totpOnly: false,
        id: 'aws-console',
        fields: [
          FieldViewDto(
            key: 'Title',
            role: FieldRoleView.title,
            protected: false,
            value: 'AWS 控制台',
          ),
          FieldViewDto(
            key: 'UserName',
            role: FieldRoleView.username,
            protected: false,
            value: 'admin@cloud.example',
          ),
          FieldViewDto(
            key: 'Password',
            role: FieldRoleView.password,
            protected: true,
          ),
          FieldViewDto(
            key: 'URL',
            role: FieldRoleView.url,
            protected: false,
            value: 'https://aws.example',
          ),
        ],
        tags: ['运维'],
        modifiedAt: 1794182400,
      );
    }
    final row = _showcaseEntries.firstWhere(
      (e) => e.id == id,
      orElse: () => _showcaseEntries.first,
    );
    return EntryDetailView(
      totpOnly: false,
      id: row.id,
      fields: [
        FieldViewDto(
          key: 'Title',
          role: FieldRoleView.title,
          protected: false,
          value: row.title,
        ),
        if (!row.safeNote) ...[
          FieldViewDto(
            key: 'UserName',
            role: FieldRoleView.username,
            protected: false,
            value: row.username,
          ),
          const FieldViewDto(
            key: 'Password',
            role: FieldRoleView.password,
            protected: true,
          ),
        ],
        const FieldViewDto(
          key: 'Notes',
          role: FieldRoleView.notes,
          protected: false,
          value: '仅用于开源界面演示的示例条目。',
        ),
      ],
      notes: '仅用于开源界面演示的示例条目。',
      tags: const ['团队'],
      modifiedAt: row.modifiedAt,
    );
  }

  TotpCodeView? _totpCodeFor(String id) {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    return switch (id) {
      'github' => TotpCodeView(
        digits: 8,
        period: 30,
        code: '48291304',
        validUntilMs: PlatformInt64Util.from(nowMs + 19800),
      ),
      'cloudflare' => TotpCodeView(
        digits: 6,
        period: 30,
        code: '917304',
        validUntilMs: PlatformInt64Util.from(nowMs + 12800),
      ),
      'aws-console' => TotpCodeView(
        digits: 6,
        period: 30,
        code: '205841',
        validUntilMs: PlatformInt64Util.from(nowMs + 3800),
      ),
      'npm-registry' => TotpCodeView(
        digits: 6,
        period: 30,
        code: '751028',
        validUntilMs: PlatformInt64Util.from(nowMs + 24800),
      ),
      _ => null,
    };
  }

  @override
  TotpCodeView? crateApiTotpWorkspaceReadTotp({
    required String session,
    required String id,
  }) => totpMode
      ? _totpCodeFor(id)
      : (id == 'github'
            ? TotpCodeView(
                digits: 6,
                period: 30,
                code: '482619',
                validUntilMs: PlatformInt64Util.from(
                  DateTime.now().millisecondsSinceEpoch + 19000,
                ),
              )
            : null);

  @override
  List<EntryTotpCodeView> crateApiTotpWorkspaceReadTotpCodes({
    required String session,
    required List<String> ids,
  }) => [
    for (final id in ids)
      if (_totpCodeFor(id) case final code?)
        EntryTotpCodeView(id: id, code: code),
  ];

  @override
  GeneratorCandidateView crateApiGeneratorGeneratorGenerateRandom({
    String? session,
    required int length,
    required int classes,
    required bool excludeSimilar,
    required String excluded,
  }) => GeneratorCandidateView(
    id: BigInt.from(++_genSerial),
    value: r'V7#kP2$mN9@xR4!qL8&wZ5*c',
    entropyBits: 148,
  );

  @override
  GeneratorCandidateView crateApiGeneratorGeneratorGeneratePhrase({
    String? session,
    required int words,
    required GeneratorSeparatorView separator,
  }) => GeneratorCandidateView(
    id: BigInt.from(++_genSerial),
    value: 'amber-cobalt-harbor-lantern-quartz-voyage',
    entropyBits: 78,
  );
}

const _nextcloudWebdav = ConnectionSummaryView(
  id: 'nextcloud-webdav',
  kind: ConnectionKindView.webDav,
  displayName: 'Nextcloud WebDAV',
);

const _dropboxConnection = ConnectionSummaryView(
  id: 'dropbox-demo',
  kind: ConnectionKindView.dropbox,
  displayName: 'Dropbox',
);

class _ShowcaseRemoteApi extends RemoteFixture {
  void resetShowcaseRemote() {
    resetRemote();
    connections = const [_nextcloudWebdav, _dropboxConnection];
    recent = const [];
    startup = null;
    folder = null;
  }

  @override
  Future<CommandResultView> crateApiRemoteBrowseRemoteFolder({
    required String connectionId,
    required String folderPath,
  }) async {
    folderRequests.add((connectionId: connectionId, folderPath: folderPath));
    folder = RemoteBrowseView(
      connectionId: connectionId,
      folderPath: folderPath,
      entries: folderPath == '/'
          ? const [
              RemoteEntryView(
                path: '/团队',
                displayName: '团队',
                kind: RemoteEntryKindView.folder,
              ),
              RemoteEntryView(
                path: '/Personal.kdbx',
                displayName: 'Personal.kdbx',
                kind: RemoteEntryKindView.vault,
                fileId: 'demo-personal-kdbx',
              ),
            ]
          : const [
              RemoteEntryView(
                path: '/团队/归档',
                displayName: '归档',
                kind: RemoteEntryKindView.folder,
              ),
              RemoteEntryView(
                path: '/团队/Personal.kdbx',
                displayName: 'Personal.kdbx',
                kind: RemoteEntryKindView.vault,
                fileId: 'demo-team-personal-kdbx',
              ),
              RemoteEntryView(
                path: '/团队/Team-Infra.kdbx',
                displayName: 'Team-Infra.kdbx',
                kind: RemoteEntryKindView.vault,
                fileId: 'demo-team-infra-kdbx',
              ),
            ],
    );
    return remoteEvents([const EventView.remoteBrowseChanged()]);
  }
}

void main() {
  final remoteApi = _ShowcaseRemoteApi();
  final workspaceApi = _ShowcaseWorkspaceApi(remoteApi);
  RustLib.initMock(api: workspaceApi);

  setUpAll(() {
    if (_destination.isEmpty) {
      throw StateError('请用 make showcase 运行');
    }
    Directory(_destination).createSync(recursive: true);
  });

  setUp(() {
    workspaceApi.resetCredentials();
    workspaceApi.workspaceWriteRestriction = null;
    workspaceApi.totpMode = false;
    remoteApi.resetShowcaseRemote();
  });

  testWidgets('桌面端 Hero 主图（浅色与深色）', (t) async {
    await t.runAsync(_loadFonts);
    for (final (name, brightness) in const [
      ('desktop-ocean-light', Brightness.light),
      ('desktop-ocean-dark', Brightness.dark),
    ]) {
      final boundary = await mountWorkspace(
        t,
        workspaceApi,
        size: const Size(1280, 800),
        theme: _appearance(KColorStyle.ocean, brightness),
      );
      await tapWorkspace(t, 'entry-github');
      await t.ensureVisible(workspaceKey('workspace-copy-totp'));
      await t.pumpAndSettle();
      await _capture(t, boundary, name);
      await _unmount(t);
    }
  });

  testWidgets('移动端阅读、列表与生物识别解锁', (t) async {
    await t.runAsync(_loadFonts);
    addTearDown(() {
      t.binding.defaultBinaryMessenger.setMockStreamHandler(
        const EventChannel('keeva/ui/events'),
        null,
      );
    });
    for (final (name, brightness) in const [
      ('phone-reader-light', Brightness.light),
      ('phone-reader-dark', Brightness.dark),
    ]) {
      final boundary = await mountWorkspace(
        t,
        workspaceApi,
        size: const Size(390, 844),
        inputPlatform: TargetPlatform.android,
        theme: _appearance(
          KColorStyle.ocean,
          brightness,
          platform: TargetPlatform.android,
        ),
      );
      await tapWorkspace(t, 'entry-github');
      await t.pumpAndSettle();
      await _capture(t, boundary, name);
      await _unmount(t);
    }

    final listBoundary = await mountWorkspace(
      t,
      workspaceApi,
      size: const Size(390, 844),
      inputPlatform: TargetPlatform.android,
      theme: _appearance(
        KColorStyle.emerald,
        Brightness.light,
        platform: TargetPlatform.android,
      ),
    );
    await _capture(t, listBoundary, 'phone-list-light');
    await _unmount(t);

    const mobileVault = VaultSummary(
      sourceKind: VaultSourceKindView.local,
      id: 'demo-mobile-vault',
      displayName: '个人密码库',
      fileName: 'Personal.kdbx',
      directory: '内部存储 / 密码库',
      kdbxMinor: 1,
      readOnly: false,
      canRevealInFileManager: false,
    );
    const mobileAccess = AccessView(
      phase: AccessPhase.locked,
      biometric: BiometricMethod.fingerprint,
      target: mobileVault,
      recent: [mobileVault],
      actions: [
        AccessAction(kind: AccessIntentKind.openFile, enabled: true),
        AccessAction(
          kind: AccessIntentKind.selectRecent,
          id: 'demo-mobile-vault',
          enabled: true,
        ),
        AccessAction(
          kind: AccessIntentKind.chooseKeyFile,
          id: 'demo-mobile-vault',
          enabled: true,
        ),
        AccessAction(
          kind: AccessIntentKind.unlockWithPassword,
          id: 'demo-mobile-vault',
          enabled: true,
        ),
        AccessAction(
          kind: AccessIntentKind.quickUnlock,
          id: 'demo-mobile-vault',
          enabled: true,
        ),
      ],
      autoQuickUnlockReady: false,
    );
    final unlockBoundary = await _mountUnlock(
      t,
      size: const Size(390, 844),
      theme: _appearance(
        KColorStyle.ocean,
        Brightness.light,
        platform: TargetPlatform.android,
      ),
      view: mobileAccess,
      passwordText: 'demo-only-password',
    );
    await _capture(t, unlockBoundary, 'phone-unlock-light');
    await _unmount(t);
  });

  testWidgets('六套液态玻璃主题预览', (t) async {
    await t.runAsync(_loadFonts);
    const presets = [
      ('theme-ocean-light', KColorStyle.ocean, Brightness.light),
      ('theme-violet-dark', KColorStyle.violet, Brightness.dark),
      ('theme-emerald-light', KColorStyle.emerald, Brightness.light),
      ('theme-terracotta-dark', KColorStyle.terracotta, Brightness.dark),
      ('theme-amber-light', KColorStyle.amber, Brightness.light),
      ('theme-berry-dark', KColorStyle.berry, Brightness.dark),
    ];
    for (final (name, style, brightness) in presets) {
      final boundary = await mountWorkspace(
        t,
        workspaceApi,
        size: const Size(1220, 760),
        theme: _appearance(style, brightness),
      );
      await tapWorkspace(t, 'entry-github');
      await t.ensureVisible(workspaceKey('workspace-copy-totp'));
      await t.pumpAndSettle();
      await _capture(t, boundary, name);
      await _unmount(t);
    }
  });

  testWidgets('核心工作流：解锁、远端浏览与密码生成器', (t) async {
    await t.runAsync(_loadFonts);
    const platformChannel = MethodChannel('keeva/ui');
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      platformChannel,
      (_) async => null,
    );
    addTearDown(() {
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        platformChannel,
        null,
      );
    });

    // 1. Desktop quick unlock with recent local + remote vaults and keyfile.
    const primaryVault = VaultSummary(
      sourceKind: VaultSourceKindView.local,
      id: 'demo-local',
      displayName: '个人密码库',
      fileName: 'Personal.kdbx',
      directory: '文稿 / 密码库',
      kdbxMinor: 1,
      readOnly: false,
      canRevealInFileManager: true,
    );
    const webdavVault = VaultSummary(
      sourceKind: VaultSourceKindView.webDav,
      sourceLabel: 'Nextcloud WebDAV',
      connectionId: 'nextcloud-webdav',
      id: 'demo-webdav',
      displayName: '团队库',
      fileName: 'Team-Infra.kdbx',
      directory: '/团队',
      kdbxMinor: 1,
      readOnly: false,
      canRevealInFileManager: false,
    );
    const dropboxVault = VaultSummary(
      sourceKind: VaultSourceKindView.dropbox,
      sourceLabel: 'Dropbox',
      connectionId: 'dropbox-demo',
      id: 'demo-dropbox',
      displayName: '归档备份',
      fileName: 'Archive.kdbx',
      directory: '/备份',
      kdbxMinor: 0,
      readOnly: true,
      canRevealInFileManager: false,
    );
    const unlockView = AccessView(
      phase: AccessPhase.locked,
      biometric: BiometricMethod.touchId,
      target: primaryVault,
      recent: [primaryVault, webdavVault, dropboxVault],
      actions: [
        AccessAction(kind: AccessIntentKind.openFile, enabled: true),
        AccessAction(
          kind: AccessIntentKind.selectRecent,
          id: 'demo-local',
          enabled: true,
        ),
        AccessAction(
          kind: AccessIntentKind.selectRecent,
          id: 'demo-webdav',
          enabled: true,
        ),
        AccessAction(
          kind: AccessIntentKind.selectRecent,
          id: 'demo-dropbox',
          enabled: true,
        ),
        AccessAction(
          kind: AccessIntentKind.chooseKeyFile,
          id: 'demo-local',
          enabled: true,
        ),
        AccessAction(
          kind: AccessIntentKind.unlockWithPassword,
          id: 'demo-local',
          enabled: true,
        ),
        AccessAction(
          kind: AccessIntentKind.quickUnlock,
          id: 'demo-local',
          enabled: true,
        ),
      ],
      autoQuickUnlockReady: false,
    );
    final unlockBoundary = await _mountUnlock(
      t,
      size: const Size(960, 660),
      theme: _appearance(KColorStyle.ocean, Brightness.dark),
      view: unlockView,
      passwordText: 'demo-only-master-pass',
    );
    await _capture(t, unlockBoundary, 'unlock-dark');
    await _unmount(t);

    // 2. Built-in CSPRNG password generator modal on dark workspace.
    final genBoundary = await mountWorkspace(
      t,
      workspaceApi,
      size: const Size(960, 660),
      theme: _appearance(KColorStyle.ocean, Brightness.dark),
    );
    await tapWorkspace(t, 'workspace-generator');
    await _capture(t, genBoundary, 'generator-dark');
    await _unmount(t);

    // 3. Remote WebDAV & Dropbox browser view.
    workspaceApi
      ..recent = const []
      ..startup = null
      ..phase = AccessPhase.welcome;
    t.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(960, 660);
    addTearDown(t.view.reset);
    const platform = RemoteTestPlatform();
    final host = EffectHost(platform, clock: () => BigInt.from(424242));
    addTearDown(host.dispose);
    final remoteBoundary = GlobalKey();
    await t.pumpWidget(
      RepaintBoundary(
        key: remoteBoundary,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: _appearance(KColorStyle.ocean, Brightness.light),
          builder: (context, child) => KFocusVisibility(child: child!),
          home: AppShell(host: host, platform: platform),
        ),
      ),
    );
    await t.pumpAndSettle();
    await tapRemote(t, 'open');
    await tapRemote(t, 'connection-${_nextcloudWebdav.id}');
    await tapRemote(t, 'remote-entry-/团队');
    await _capture(t, remoteBoundary, 'remote-light');
    await _unmount(t);
  });

  testWidgets('独立 TOTP 验证码视图预览（桌面与移动）', (t) async {
    await t.runAsync(_loadFonts);
    addTearDown(() {
      t.binding.defaultBinaryMessenger.setMockStreamHandler(
        const EventChannel('keeva/ui/events'),
        null,
      );
    });
    workspaceApi.totpMode = true;

    final desktopBoundary = await mountWorkspace(
      t,
      workspaceApi,
      size: const Size(1280, 800),
      theme: _appearance(KColorStyle.ocean, Brightness.dark),
    );
    await tapWorkspace(t, 'entry-github');
    await t.pumpAndSettle();
    await _capture(t, desktopBoundary, 'totp-desktop-dark');
    await _unmount(t);

    final phoneBoundary = await mountWorkspace(
      t,
      workspaceApi,
      size: const Size(390, 844),
      inputPlatform: TargetPlatform.android,
      theme: _appearance(
        KColorStyle.ocean,
        Brightness.light,
        platform: TargetPlatform.android,
      ),
    );
    await _capture(t, phoneBoundary, 'totp-phone-light');
    await _unmount(t);
  });
}
