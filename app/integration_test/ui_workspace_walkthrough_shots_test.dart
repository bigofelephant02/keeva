import 'dart:io' show Platform;

import 'package:flutter/services.dart' show EventChannel;
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show PlatformInt64Util;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:keeva/host/effect_host.dart';
import 'package:keeva/pages/app_settings.dart';
import 'package:keeva/pages/app_shell.dart';
import 'package:keeva/platform/platform_channel.dart';
import 'package:keeva/src/rust/api/access.dart';
import 'package:keeva/src/rust/api/autofill.dart';
import 'package:keeva/src/rust/api/remote.dart';
import 'package:keeva/src/rust/api/session_views.dart';
import 'package:keeva/src/rust/api/totp.dart';
import 'package:keeva/src/rust/api/vault.dart';
import 'package:keeva/src/rust/api/workspace.dart';
import 'package:keeva/src/rust/api/workspace_draft.dart';
import 'package:keeva/src/rust/api/workspace_media.dart';
import 'package:keeva/src/rust/api/workspace_save.dart';
import 'package:keeva/src/rust/frb_generated.dart';
import 'package:keeva/theme/theme.dart';
import 'package:keeva/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

import '../test/support/draft_fixture.dart';
import '../test/support/transfer_fixture.dart';
import '../test/support/workspace_fixture.dart';
import 'support/shot_capture.dart';

class _WalkthroughFixture extends TransferFixture {
  final List<BrowseEntryView> totpRows = [
    browseEntry(
      id: 'gh',
      groupId: 'root',
      groupName: '',
      titleSection: 'G',
      title: 'GitHub',
      username: 'taicheng@dev.invalid',
      favorite: true,
    ),
    browseEntry(
      id: 'cf',
      groupId: 'root',
      groupName: '',
      titleSection: 'C',
      title: 'Cloudflare',
      username: 'ops@example.invalid',
      favorite: true,
    ),
    browseEntry(
      id: 'aws',
      groupId: 'root',
      groupName: '',
      titleSection: 'A',
      title: 'AWS Root',
      username: 'root@company.invalid',
    ),
    browseEntry(
      id: 'npm',
      groupId: 'root',
      groupName: '',
      titleSection: 'N',
      title: 'npm Registry',
      username: null,
    ),
  ];

  bool totpEmptyMode = false;
  bool totpUrgentMode = false;
  bool totpReadErrorMode = false;
  bool recycleEntryMode = false;
  bool totpOnlyDetailMode = false;
  BrowseScopeView? forcedScope;

  TotpCodeView _totpCode(String id) {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final rem = totpUrgentMode
        ? (id == 'aws' ? 2400 : 3400)
        : switch (id) {
            'gh' => 19000,
            'cf' => 11000,
            'aws' => 14000,
            _ => 22000,
          };
    return switch (id) {
      'gh' => TotpCodeView(
        code: '48291304',
        validUntilMs: PlatformInt64Util.from(nowMs + rem),
        period: 30,
        digits: 8,
      ),
      'cf' => TotpCodeView(
        code: '917304',
        validUntilMs: PlatformInt64Util.from(nowMs + rem),
        period: 15,
        digits: 6,
      ),
      'aws' => TotpCodeView(
        code: '205841',
        validUntilMs: PlatformInt64Util.from(nowMs + rem),
        period: 10,
        digits: 6,
      ),
      _ => TotpCodeView(
        code: '751028',
        validUntilMs: PlatformInt64Util.from(nowMs + rem),
        period: 30,
        digits: 6,
      ),
    };
  }

  void resetAll() {
    resetStructure();
    totpEmptyMode = false;
    totpUrgentMode = false;
    totpReadErrorMode = false;
    recycleEntryMode = false;
    totpOnlyDetailMode = false;
    forcedScope = null;
    saveBlock = null;
    webTotpBind = null;
    workspaceWriteRestriction = null;
    initialWorkspaceScope = const BrowseScopeView(kind: ScopeKindView.all);
    this.totpReply = _totpCode;
    totpBatchReply = (ids) {
      if (totpReadErrorMode) {
        throw OpenErrorView.corrupted;
      }
      return [
        for (final id in ids) EntryTotpCodeView(id: id, code: _totpCode(id)),
      ];
    };
    browseReply = (call) {
      final scope = forcedScope ?? call.scope;
      if (scope.kind == ScopeKindView.totp) {
        if (totpEmptyMode) {
          return workspacePage(
            entries: const [],
            totalEntries: 12,
            totpEntries: 0,
            showSections: false,
          );
        }
        return workspacePage(
          entries: totpRows,
          totalEntries: 12,
          totpEntries: totpRows.length,
          selectedMatches: totpRows.any((e) => e.id == call.selectedId),
          showSections: false,
        );
      }
      if (recycleEntryMode) {
        final recycled = browseEntry(
          id: 'old-mail',
          groupId: 'bin',
          groupName: '回收站',
          titleSection: '旧',
          title: '旧版企业邮箱',
          username: 'legacy@example.invalid',
          recycled: true,
        );
        return workspacePage(
          entries: [recycled],
          totalEntries: 12,
          totpEntries: totpRows.length,
          selectedMatches: call.selectedId == recycled.id,
        );
      }
      return workspacePage(
        entries: workspaceRows,
        totalEntries: 12,
        totpEntries: totpEmptyMode ? 0 : totpRows.length,
        selectedMatches: workspaceRows.any((e) => e.id == call.selectedId),
      );
    };
  }

  @override
  List<WorkspaceAttachmentView> crateApiWorkspaceMediaWorkspaceAttachments({
    required String session,
    required String entryId,
    String? versionId,
  }) {
    if (totpOnlyDetailMode || entryId == 'npm') return const [];
    return super.crateApiWorkspaceMediaWorkspaceAttachments(
      session: session,
      entryId: entryId,
      versionId: versionId,
    );
  }

  @override
  EntryDetailView crateApiWorkspaceWorkspaceEntry({
    required String session,
    required String id,
  }) {
    final totpMatch = totpRows.where((e) => e.id == id).firstOrNull;
    if (totpOnlyDetailMode || id == 'npm' || totpMatch != null) {
      final isTotpOnly = totpOnlyDetailMode || id == 'npm';
      return EntryDetailView(
        id: id,
        fields: [
          fieldView(key: 'Title', value: totpMatch?.title ?? 'npm Registry'),
          if (totpMatch?.username case final user?)
            fieldView(key: 'UserName', value: user)
          else if (isTotpOnly)
            fieldView(key: 'UserName', value: 'ops@example.invalid'),
          if (!isTotpOnly) fieldView(key: 'Password', protected: true),
          if (!isTotpOnly)
            fieldView(key: 'URL', value: 'https://$id.example.invalid'),
        ],
        tags: const ['常用'],
        totpOnly: isTotpOnly,
      );
    }
    if (id == 'old-mail') {
      return EntryDetailView(
        id: id,
        fields: [
          fieldView(key: 'Title', value: '旧版企业邮箱'),
          fieldView(key: 'UserName', value: 'legacy@example.invalid'),
          fieldView(key: 'Password', protected: true),
        ],
        tags: const ['归档'],
        totpOnly: false,
      );
    }
    return super.crateApiWorkspaceWorkspaceEntry(session: session, id: id);
  }
}

Future<void> _pumpFrames(WidgetTester t, [int count = 8]) async {
  for (var i = 0; i < count; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 45)),
    );
    await t.pump();
  }
}

Future<void> _waitFor(
  WidgetTester t,
  Finder finder, {
  Duration timeout = const Duration(seconds: 8),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (finder.evaluate().isEmpty && DateTime.now().isBefore(deadline)) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 40)),
    );
    await t.pump();
  }
}

VaultSummary _vault({
  required VaultSourceKindView sourceKind,
  required bool readOnly,
}) => VaultSummary(
  sourceKind: sourceKind,
  sourceLabel: sourceKind == VaultSourceKindView.dropbox ? 'Dropbox' : null,
  id: 'integ-workspace',
  displayName: sourceKind == VaultSourceKindView.dropbox ? '团队密码库' : '个人密码库',
  fileName: 'synthetic.kdbx',
  directory: '/synthetic',
  kdbxMinor: 1,
  readOnly: readOnly,
  canRevealInFileManager: false,
);

WebTotpBindView _crossSiteBindView() => WebTotpBindView(
  bindId: 'bind-integ',
  requestId: 'req-integ',
  session: 'fixture-session',
  pageUrl: 'https://accounts.beacon.example/security/2fa',
  topOrigin: 'https://accounts.beacon.example',
  frameOrigin: 'https://frame.other.example',
  crossSiteIframe: true,
  issuer: 'Beacon',
  account: 'demo@beacon.example',
  digits: 6,
  period: 30,
  currentCode: '482619',
  validUntilMs: PlatformInt64Util.from(
    DateTime.now().millisecondsSinceEpoch + 22000,
  ),
  prefillTitle: 'Beacon',
  prefillUsername: 'demo@beacon.example',
  prefillUrl: 'https://accounts.beacon.example',
  entries: const [
    WebTotpBindEntryView(
      entryId: 'synthetic',
      groupId: 'work',
      title: 'Beacon 邮箱',
      username: 'demo@beacon.example',
      matchLevel: WebTotpMatchLevelView.host,
      requiresOverwriteConfirm: false,
      requiresCrossSiteConfirm: true,
    ),
  ],
  phase: const WebTotpBindPhaseView.pendingConfirm(),
  canSave: true,
);

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final shots = IntegrationShotCapture(binding);

  Future<void> shot(WidgetTester t, String name) => shots.capture(t, name);

  Future<void> tapKey(WidgetTester t, String keyName) async {
    final target = find.byKey(Key(keyName));
    await _waitFor(t, target);
    if (target.evaluate().isEmpty) return;
    await t.ensureVisible(target.first);
    await _pumpFrames(t, 2);
    await t.tap(target.first);
    await _pumpFrames(t, 8);
  }

  Future<void> unmount(WidgetTester t) async {
    await t.pumpWidget(const SizedBox.shrink());
    await _pumpFrames(t, 4);
  }

  Future<EffectHost> mountRealShell(
    WidgetTester t,
    _WalkthroughFixture api, {
    Brightness brightness = Brightness.light,
    VaultSourceKindView sourceKind = VaultSourceKindView.local,
    bool readOnly = false,
  }) async {
    await unmount(t);
    final vault = _vault(sourceKind: sourceKind, readOnly: readOnly);
    api
      ..recent = [vault]
      ..startup = vault.id
      ..phase = AccessPhase.unlocked;
    t.binding.defaultBinaryMessenger.setMockStreamHandler(
      const EventChannel('keeva/ui/events'),
      MockStreamHandler.inline(onListen: (_, _) {}),
    );
    const platform = PlatformChannel();
    final host = EffectHost(platform, observeSystemEvents: false);
    addTearDown(host.dispose);
    await t.pumpWidget(
      shots.wrap(
        MaterialApp(
          key: UniqueKey(),
          debugShowCheckedModeBanner: false,
          theme: keevaTheme(
            brightness: brightness,
            style: KColorStyle.ocean,
            surfaceMaterial: KSurfaceMaterial.liquid,
          ),
          builder: (context, child) => KFocusVisibility(child: child!),
          home: AppShell(host: host, platform: platform),
        ),
      ),
    );
    await _pumpFrames(t, 12);
    return host;
  }

  testWidgets('工作区与弹窗真实宿主集成截图（仅合成 fixture）', (t) async {
    if (!captureShotsEnabled) return;

    final api = _WalkthroughFixture();
    RustLib.initMock(api: api);

    // w01: All entries (light, offline read-only pill visible).
    api.resetAll();
    api.workspaceWriteRestriction = WriteRestrictionView.offlineCache;
    await mountRealShell(
      t,
      api,
      sourceKind: VaultSourceKindView.dropbox,
      readOnly: true,
    );
    await shot(t, 'w01_workspace_all_light');

    // w03: Offline pill popover/modal.
    await tapKey(t, 'offline-pill');
    await shot(t, 'w03_workspace_offline_popover');

    // w04: Navigation (mobile drawer vs desktop rail).
    await mountRealShell(
      t,
      api,
      sourceKind: VaultSourceKindView.dropbox,
      readOnly: true,
    );
    await tapKey(t, 'workspace-drawer');
    await shot(t, 'w04_workspace_nav');

    // w02: All entries (dark mode).
    api.resetAll();
    api.workspaceWriteRestriction = WriteRestrictionView.offlineCache;
    await mountRealShell(
      t,
      api,
      brightness: Brightness.dark,
      sourceKind: VaultSourceKindView.dropbox,
      readOnly: true,
    );
    await shot(t, 'w02_workspace_all_dark');

    // w05: TOTP section (light).
    api.resetAll();
    api.initialWorkspaceScope = const BrowseScopeView(kind: ScopeKindView.totp);
    await mountRealShell(t, api);
    if (find.byKey(const Key('entry-gh')).evaluate().isNotEmpty &&
        !Platform.isAndroid) {
      await tapKey(t, 'entry-gh');
    }
    await shot(t, 'w05_workspace_totp_light');

    // w06: TOTP dark mode + urgent + inline copied pill.
    api.resetAll();
    api.totpUrgentMode = true;
    api.initialWorkspaceScope = const BrowseScopeView(kind: ScopeKindView.totp);
    await mountRealShell(t, api, brightness: Brightness.dark);
    if (find
        .byKey(const Key('workspace-totp-copy-aws'))
        .evaluate()
        .isNotEmpty) {
      await tapKey(t, 'workspace-totp-copy-aws');
    }
    await shot(t, 'w06_workspace_totp_urgent_dark');

    // w06b: TOTP read error KNotice.
    api.resetAll();
    api.totpReadErrorMode = true;
    api.initialWorkspaceScope = const BrowseScopeView(kind: ScopeKindView.totp);
    await mountRealShell(t, api, brightness: Brightness.dark);
    await shot(t, 'w06b_workspace_totp_read_error');

    // w07: TOTP empty KEmptyState.
    api.resetAll();
    api.totpEmptyMode = true;
    api.initialWorkspaceScope = const BrowseScopeView(kind: ScopeKindView.totp);
    await mountRealShell(t, api);
    await shot(t, 'w07_workspace_totp_empty');

    // w08: TOTP setup modal with inline KNotice error.
    api.resetAll();
    api.totpRequest = (_) => totpReply(
      const TotpSetupStatusView.failed(
        error: TotpSetupErrorView.noQrFound,
        source: TotpSetupSourceView.pickImage,
      ),
    );
    await mountRealShell(t, api);
    await tapKey(t, 'entry-synthetic');
    await tapKey(t, 'workspace-edit-entry');
    final totpTrigger = find.byKey(const Key('workspace-draft-totp'));
    for (var i = 0; i < 8 && totpTrigger.evaluate().isEmpty; i++) {
      final scroll = find.descendant(
        of: find.byKey(const Key('workspace-draft-editor')),
        matching: find.byType(Scrollable),
      );
      if (scroll.evaluate().isEmpty) break;
      await t.drag(scroll.first, const Offset(0, -260));
      await _pumpFrames(t, 4);
    }
    await tapKey(t, 'workspace-draft-totp');
    final actionKey = Platform.isAndroid
        ? 'workspace-totp-mobile-album'
        : 'workspace-totp-dropzone';
    await tapKey(t, actionKey);
    await shot(t, 'w08_workspace_totp_setup_modal');

    // w09: Entry detail reader (read-only + totp-only-hint KNotice).
    api.resetAll();
    api.workspaceWriteRestriction = WriteRestrictionView.filePermission;
    api.totpOnlyDetailMode = true;
    await mountRealShell(t, api, readOnly: true);
    await tapKey(t, 'entry-synthetic');
    await shot(t, 'w09_workspace_reader_detail');

    // w10: Draft editor with SaveBlockBanner warning KNotice.
    api.resetAll();
    api.saveBlock = SaveBlockKindView.conflict;
    await mountRealShell(t, api);
    await tapKey(t, 'entry-synthetic');
    await tapKey(t, 'workspace-edit-entry');
    await shot(t, 'w10_workspace_draft_editor');

    // w11: History panel.
    api.resetAll();
    await mountRealShell(t, api);
    await tapKey(t, 'entry-synthetic');
    await tapKey(t, 'workspace-history');
    await shot(t, 'w11_workspace_history_panel');

    // w12: App Settings pages + Library Transfer CSV export warning KNotice.
    api.resetAll();
    await unmount(t);
    final vault = _vault(
      sourceKind: VaultSourceKindView.local,
      readOnly: false,
    );
    api
      ..recent = [vault]
      ..startup = vault.id
      ..phase = AccessPhase.unlocked;
    const platform = PlatformChannel();
    final settingsHost = EffectHost(platform, observeSystemEvents: false);
    addTearDown(settingsHost.dispose);
    await t.pumpWidget(
      shots.wrap(
        MaterialApp(
          key: UniqueKey(),
          debugShowCheckedModeBanner: false,
          theme: keevaTheme(
            brightness: Brightness.light,
            style: KColorStyle.ocean,
            surfaceMaterial: KSurfaceMaterial.liquid,
          ),
          builder: (context, child) => KFocusVisibility(child: child!),
          home: AppSettingsPage(host: settingsHost),
        ),
      ),
    );
    await _pumpFrames(t, 10);
    if (Platform.isAndroid) {
      api.biometric = BiometricMethod.fingerprint;
    }
    if (find.byKey(const Key('settings-back')).evaluate().isEmpty &&
        find
            .byKey(const Key('settings-category-general'))
            .evaluate()
            .isNotEmpty &&
        MediaQuery.sizeOf(t.element(find.byType(MaterialApp).first)).width >=
            KBreakpoint.medium) {
      await tapKey(t, 'settings-category-general');
      await shot(t, 's01_settings_home');
      await tapKey(t, 'settings-category-appearance');
    } else {
      await shot(t, 's01_settings_home');
      await tapKey(t, 'settings-category-appearance');
    }
    await shot(t, 's02_settings_appearance');
    final scrollable = find.byType(Scrollable);
    if (scrollable.evaluate().isNotEmpty) {
      await t.drag(scrollable.last, const Offset(0, -320));
      await _pumpFrames(t, 6);
      await shot(t, 's03_settings_appearance_scrolled');
    }
    for (final (cat, name) in const [
      ('security', 's04_settings_security'),
      ('autofill', 's05_settings_autofill'),
      ('advanced', 's06_settings_diagnostics'),
    ]) {
      if (find.byKey(const Key('settings-back')).evaluate().isNotEmpty) {
        await tapKey(t, 'settings-back');
      }
      final btn = find.byKey(Key('settings-category-$cat'));
      if (btn.evaluate().isNotEmpty) {
        await tapKey(t, 'settings-category-$cat');
        await shot(t, name);
      }
    }
    if (find.byKey(const Key('settings-back')).evaluate().isNotEmpty) {
      await tapKey(t, 'settings-back');
    }
    await tapKey(t, 'settings-category-transfer');
    await tapKey(t, 'transfer-export-csv');
    await shot(t, 'w12_library_settings');

    // w13: WebTotpBindDialog with above-the-fold cross-site iframe warning.
    api.resetAll();
    api.webTotpBind = _crossSiteBindView();
    await mountRealShell(t, api);
    await shot(t, 'w13_web_totp_bind_cross_site');
  });
}
