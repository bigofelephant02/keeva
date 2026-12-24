// Real GPU integration screenshot capture for macOS and Android emulators.
// Uses strictly synthetic .example data and real AppShell / Liquid Glass shaders.
// Guarded by --dart-define=CAPTURE_SHOTS=true so `make test-ui` stays green.
import 'dart:io' show File, Platform;

import 'package:flutter/services.dart' show EventChannel;
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show PlatformInt64Util;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:keeva/host/effect_host.dart';
import 'package:keeva/pages/app_shell.dart';
import 'package:keeva/pages/unlock_page.dart';
import 'package:keeva/platform/platform_channel.dart';
import 'package:keeva/src/rust/api/access.dart';
import 'package:keeva/src/rust/api/generator.dart';
import 'package:keeva/src/rust/api/remote.dart';
import 'package:keeva/src/rust/api/session_views.dart';
import 'package:keeva/src/rust/api/totp.dart';
import 'package:keeva/src/rust/api/ui.dart';
import 'package:keeva/src/rust/api/vault.dart';
import 'package:keeva/src/rust/api/workspace.dart';
import 'package:keeva/src/rust/frb_generated.dart';
import 'package:keeva/theme/theme.dart';
import 'package:keeva/ui/ui.dart'
    show KAmbientCanvas, KFocusVisibility, KWindowChrome;
import 'package:material_ui/material_ui.dart';

import '../test/support/credentials_fixture.dart';
import '../test/support/remote_fixture.dart';
import 'support/shot_capture.dart';

const _groups = GroupNodeView(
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

const _entries = [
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

const _orderedIndexes = [1, 0, 5, 2, 6, 4, 3];

const _totpEntries = [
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

class _RealGpuShowcaseApi extends CredentialsFixture {
  final RemoteFixture remote = RemoteFixture();
  bool totpMode = false;
  int _genSerial = 0;

  void resetAll() {
    resetCredentials();
    workspaceWriteRestriction = null;
    totpMode = false;
    remote
      ..resetRemote()
      ..connections = const [_nextcloudWebdav, _dropboxConnection]
      ..recent = const []
      ..startup = null
      ..folder = null;
    recent = const [
      VaultSummary(
        sourceKind: VaultSourceKindView.local,
        id: 'demo-local',
        displayName: '个人密码库',
        fileName: 'Personal.kdbx',
        directory: '文稿 / 密码库',
        kdbxMinor: 1,
        readOnly: false,
        canRevealInFileManager: true,
      ),
    ];
    startup = 'demo-local';
    phase = AccessPhase.unlocked;
  }

  @override
  List<ConnectionSummaryView> crateApiRemoteListConnections() =>
      remote.crateApiRemoteListConnections();

  @override
  RemoteBrowseView? crateApiRemoteRemoteBrowse() =>
      remote.crateApiRemoteRemoteBrowse();

  @override
  Future<CommandResultView> crateApiRemoteBrowseRemoteFolder({
    required String connectionId,
    required String folderPath,
  }) async {
    remote.folder = RemoteBrowseView(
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
    return CommandResultView(
      stateSeq: BigInt.one,
      changed: true,
      events: const [EventView.remoteBrowseChanged()],
    );
  }

  @override
  RemoteSubmitOutcomeView crateApiRemoteResolveRemoteSubmit({
    required RemoteSubmitKindView kind,
    required List<EventView> events,
  }) => remote.crateApiRemoteResolveRemoteSubmit(kind: kind, events: events);

  @override
  RemoteErrorView crateApiRemoteRemoteErrorForUnavailable({
    required UnavailableReasonView reason,
  }) => remote.crateApiRemoteRemoteErrorForUnavailable(reason: reason);

  @override
  WorkspaceStartView crateApiWorkspaceWorkspaceStart({int? navigationDepth}) =>
      WorkspaceStartView(
        totpEntries: _totpEntries.length,
        session: 'showcase-session',
        groups: _groups,
        recycleGroups: const [],
        tags: const ['开发', '通行密钥', '运维', '团队'],
        scope: totpMode
            ? const BrowseScopeView(kind: ScopeKindView.totp)
            : const BrowseScopeView(kind: ScopeKindView.all),
        writeRestriction: null,
        totalEntries: _entries.length,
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
        ? _totpEntries
        : [for (final idx in _orderedIndexes) _entries[idx]];
    return BrowsePageView(
      totpEntries: _totpEntries.length,
      inRecycle: false,
      groups: const [],
      entries: list,
      total: list.length,
      selectedMatches:
          selectedId != null && list.any((e) => e.id == selectedId),
      totalEntries: _entries.length,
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
    final row = _entries.firstWhere(
      (e) => e.id == id,
      orElse: () => _entries.first,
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
          value: '仅供界面演示的合成示例条目。',
        ),
      ],
      notes: '仅供界面演示的合成示例条目。',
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
                  DateTime.now().millisecondsSinceEpoch + 19800,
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

Future<void> _pumpFrames(WidgetTester t, [int count = 10]) async {
  if (Platform.isAndroid) {
    final frames = count >= 8 ? 3 : 2;
    for (var i = 0; i < frames; i++) {
      await t.pump(const Duration(milliseconds: 220));
    }
    return;
  }
  for (var i = 0; i < count; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 40)),
    );
    await t.pump();
  }
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final shots = IntegrationShotCapture(binding);

  testWidgets('真实 GPU 宣传图采集（macOS Metal / Android Vulkan）', (t) async {
    if (!captureShotsEnabled) return;

    final api = _RealGpuShowcaseApi();
    RustLib.initMock(api: api);
    t.binding.defaultBinaryMessenger.setMockStreamHandler(
      const EventChannel('keeva/ui/events'),
      MockStreamHandler.inline(onListen: (_, _) {}),
    );
    addTearDown(() {
      t.binding.defaultBinaryMessenger.setMockStreamHandler(
        const EventChannel('keeva/ui/events'),
        null,
      );
    });

    ThemeData realTheme(
      KColorStyle style,
      Brightness brightness, {
      TargetPlatform? platform,
    }) => keevaTheme(
      brightness: brightness,
      highContrast: false,
      style: style,
      surfaceMaterial: KSurfaceMaterial.liquid,
      iconPack: KIconPack.mingcute,
      platform:
          platform ??
          (Platform.isAndroid ? TargetPlatform.android : TargetPlatform.macOS),
    );

    const onlyRaw = String.fromEnvironment('SHOTS_ONLY');
    final onlySet = onlyRaw.isEmpty
        ? null
        : onlyRaw
              .split(',')
              .map((s) => s.trim())
              .where((s) => s.isNotEmpty)
              .toSet();
    bool want(String name) => onlySet == null || onlySet.contains(name);

    var macosInsets = WindowInsets.zero;
    if (!Platform.isAndroid) {
      final probed = await t.runAsync(
        () => const PlatformChannel().probeWindowInsets(),
      );
      macosInsets = probed != null && probed.extendsIntoTitlebar
          ? probed
          : const WindowInsets(
              topInset: 28,
              extendsIntoTitlebar: true,
              controlRects: [
                Rect.fromLTWH(12, 8, 12, 12),
                Rect.fromLTWH(32, 8, 12, 12),
                Rect.fromLTWH(52, 8, 12, 12),
              ],
            );
      debugPrint(
        '[shot] macOS insets: top=${macosInsets.topInset} controls=${macosInsets.controlRects}',
      );
    }

    EffectHost? activeHost;
    Future<void> unmount() async {
      FocusManager.instance.primaryFocus?.unfocus();
      await t.pumpWidget(const SizedBox.shrink());
      await _pumpFrames(t, 4);
      activeHost?.dispose();
      activeHost = null;
    }

    Future<void> mountShell({
      required KColorStyle style,
      required Brightness brightness,
      bool windowsChrome = false,
    }) async {
      await unmount();
      const platform = PlatformChannel();
      final host = EffectHost(
        platform,
        windowId: 'main',
        observeFileDrops: false,
        observeSystemEvents: false,
      );
      activeHost = host;
      final logicalW = t.view.physicalSize.width / t.view.devicePixelRatio;
      final winInsets = WindowInsets(
        topInset: 32,
        extendsIntoTitlebar: true,
        isMaximized: false,
        controlRects: [Rect.fromLTWH(logicalW - 138, 0, 138, 32)],
      );
      final app = MaterialApp(
        key: UniqueKey(),
        debugShowCheckedModeBanner: false,
        theme: realTheme(
          style,
          brightness,
          platform: windowsChrome ? TargetPlatform.windows : null,
        ),
        builder: (context, child) {
          final inner = KFocusVisibility(child: child!);
          if (Platform.isAndroid) return inner;
          if (windowsChrome) {
            return KWindowChrome.host(
              insets: winInsets,
              onWindowControl: (_) {},
              child: inner,
            );
          }
          return KWindowChrome.host(insets: macosInsets, child: inner);
        },
        home: AppShell(host: host, platform: platform),
      );
      await t.pumpWidget(shots.wrap(app));
      await _pumpFrames(t, 14);
      debugPrint(
        '[shot] mounted $style $brightness${windowsChrome ? ' (windows)' : ''}',
      );
    }

    addTearDown(() => activeHost?.dispose());

    Future<void> tapEntry(String keyName) async {
      final finder = find.byKey(Key(keyName));
      if (finder.evaluate().isEmpty) {
        debugPrint('[shot] key not found: $keyName');
        return;
      }
      debugPrint('[shot] tapping $keyName');
      await t.ensureVisible(finder.first);
      await _pumpFrames(t, 2);
      await t.tap(finder.first);
      await _pumpFrames(t, 10);
    }

    const adbScreencapMode = bool.fromEnvironment('ADB_SCREENCAP_MODE');
    Future<void> saveShot(String name) async {
      if (adbScreencapMode && Platform.isAndroid) {
        await _pumpFrames(t, 2);
        final ack = File('/data/user/0/tech.taicheng.keeva/files/ack_$name');
        await t.runAsync(() async {
          if (ack.existsSync()) ack.deleteSync();
        });
        debugPrint('[shot] READY $name');
        await t.runAsync(() async {
          final deadline = DateTime.now().add(const Duration(seconds: 60));
          while (DateTime.now().isBefore(deadline)) {
            if (ack.existsSync()) {
              ack.deleteSync();
              break;
            }
            await Future<void>.delayed(const Duration(milliseconds: 300));
          }
        });
        debugPrint('[shot] saved $name');
        return;
      }
      debugPrint('[shot] capturing $name');
      await shots.capture(t, name);
      debugPrint('[shot] saved $name');
    }

    if (Platform.isAndroid) {
      // Android emulator real GPU captures (411x914 @ 420dpi = 1080x2400)
      for (final (name, brightness) in const [
        ('showcase-phone-reader-light', Brightness.light),
        ('showcase-phone-reader-dark', Brightness.dark),
      ]) {
        if (!want(name)) continue;
        api.resetAll();
        await mountShell(style: KColorStyle.ocean, brightness: brightness);
        await tapEntry('entry-github');
        await saveShot(name);
      }

      if (want('showcase-phone-list-light')) {
        api.resetAll();
        await mountShell(
          style: KColorStyle.emerald,
          brightness: Brightness.light,
        );
        await saveShot('showcase-phone-list-light');
      }

      if (want('showcase-totp-phone-light')) {
        api.resetAll();
        api.totpMode = true;
        await mountShell(
          style: KColorStyle.ocean,
          brightness: Brightness.light,
        );
        await saveShot('showcase-totp-phone-light');
      }

      if (want('showcase-phone-unlock-light')) {
        await unmount();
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
        await t.pumpWidget(
          shots.wrap(
            MaterialApp(
              key: UniqueKey(),
              debugShowCheckedModeBanner: false,
              theme: realTheme(KColorStyle.ocean, Brightness.light),
              builder: (context, child) => KWindowChrome.host(
                insets: macosInsets,
                child: KFocusVisibility(child: child!),
              ),
              home: Scaffold(
                body: KAmbientCanvas(
                  child: SafeArea(
                    child: UnlockPage(
                      view: mobileAccess,
                      skipSplashHold: true,
                      onIntent: (_) {},
                      onCreate: () {},
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await _pumpFrames(t, 8);
        await t.enterText(
          find.byKey(const Key('password')),
          'demo-only-password',
        );
        await _pumpFrames(t, 6);
        await saveShot('showcase-phone-unlock-light');
      }
      await unmount();
      return;
    }

    // macOS real Metal GPU captures (uses live Retina window size)
    for (final (name, brightness) in const [
      ('showcase-desktop-ocean-light', Brightness.light),
      ('showcase-desktop-ocean-dark', Brightness.dark),
    ]) {
      if (!want(name)) continue;
      api.resetAll();
      await mountShell(style: KColorStyle.ocean, brightness: brightness);
      await tapEntry('entry-github');
      await saveShot(name);
    }

    if (want('showcase-totp-desktop-dark')) {
      api.resetAll();
      api.totpMode = true;
      await mountShell(style: KColorStyle.ocean, brightness: Brightness.dark);
      await tapEntry('entry-github');
      await saveShot('showcase-totp-desktop-dark');
    }

    const presets = [
      (
        'showcase-theme-ocean-light',
        KColorStyle.ocean,
        Brightness.light,
        false,
      ),
      (
        'showcase-theme-violet-dark',
        KColorStyle.violet,
        Brightness.dark,
        false,
      ),
      (
        'showcase-theme-emerald-light',
        KColorStyle.emerald,
        Brightness.light,
        false,
      ),
      (
        'showcase-theme-terracotta-dark',
        KColorStyle.terracotta,
        Brightness.dark,
        true,
      ),
      ('showcase-theme-amber-light', KColorStyle.amber, Brightness.light, true),
      ('showcase-theme-berry-dark', KColorStyle.berry, Brightness.dark, true),
    ];
    for (final (name, style, brightness, windowsChrome) in presets) {
      if (!want(name)) continue;
      api.resetAll();
      await mountShell(
        style: style,
        brightness: brightness,
        windowsChrome: windowsChrome,
      );
      await tapEntry('entry-github');
      await saveShot(name);
    }

    // Unlock screen (macOS dark)
    if (want('showcase-unlock-dark')) {
      await unmount();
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
      await t.pumpWidget(
        shots.wrap(
          MaterialApp(
            key: UniqueKey(),
            debugShowCheckedModeBanner: false,
            theme: realTheme(KColorStyle.ocean, Brightness.dark),
            builder: (context, child) => KWindowChrome.host(
              insets: macosInsets,
              child: KFocusVisibility(child: child!),
            ),
            home: Scaffold(
              body: KAmbientCanvas(
                child: SafeArea(
                  child: UnlockPage(
                    view: unlockView,
                    skipSplashHold: true,
                    onIntent: (_) {},
                    onCreate: () {},
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await _pumpFrames(t, 8);
      await t.enterText(
        find.byKey(const Key('password')),
        'demo-only-master-pass',
      );
      await _pumpFrames(t, 6);
      await saveShot('showcase-unlock-dark');
    }

    // Password generator modal (macOS dark)
    if (want('showcase-generator-dark')) {
      api.resetAll();
      await mountShell(style: KColorStyle.ocean, brightness: Brightness.dark);
      await tapEntry('workspace-generator');
      await saveShot('showcase-generator-dark');
    }

    // Remote vault browser (Windows 11 light)
    if (want('showcase-remote-light')) {
      api.resetAll();
      api
        ..recent = const []
        ..startup = null
        ..phase = AccessPhase.welcome;
      await mountShell(
        style: KColorStyle.ocean,
        brightness: Brightness.light,
        windowsChrome: true,
      );
      await tapEntry('open');
      await tapEntry('connection-${_nextcloudWebdav.id}');
      await tapEntry('remote-entry-/团队');
      await saveShot('showcase-remote-light');
    }
    await unmount();
  });
}
