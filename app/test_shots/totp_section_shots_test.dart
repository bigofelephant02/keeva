import 'dart:io';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show PlatformInt64Util;
import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/src/rust/api/totp.dart';
import 'package:keeva/src/rust/api/vault.dart';
import 'package:keeva/src/rust/api/workspace.dart';
import 'package:keeva/src/rust/frb_generated.dart';
import 'package:keeva/theme/theme.dart';
import 'package:material_ui/material_ui.dart';

import '../test/support/credentials_fixture.dart';
import '../test/support/workspace_fixture.dart';
import '../test/support/workspace_harness.dart';
import 'settings_harness.dart';
import 'workspace_shots_test.dart'
    show appearance, capture, destination, loadFonts;

class _TotpShotFixture extends CredentialsFixture {
  final List<BrowseEntryView> rows = [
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

  bool emptyMode = false;
  bool urgentMode = false;

  TotpCodeView _code(String id) {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final rem = urgentMode
        ? (id == 'aws' ? 2_400 : 3_400)
        : switch (id) {
            'gh' => 19_000,
            'cf' => 11_000,
            'aws' => 14_000,
            _ => 22_000,
          };
    return switch (id) {
      'gh' => TotpCodeView(
        code: '48291304',
        nextCode: '77112233',
        validUntilMs: PlatformInt64Util.from(nowMs + rem),
        period: 30,
        digits: 8,
      ),
      'cf' => TotpCodeView(
        code: '917304',
        nextCode: '305192',
        validUntilMs: PlatformInt64Util.from(nowMs + rem),
        period: 15,
        digits: 6,
      ),
      'aws' => TotpCodeView(
        code: '205841',
        nextCode: '619044',
        validUntilMs: PlatformInt64Util.from(nowMs + rem),
        period: 10,
        digits: 6,
      ),
      _ => TotpCodeView(
        code: '751028',
        nextCode: '842913',
        validUntilMs: PlatformInt64Util.from(nowMs + rem),
        period: 30,
        digits: 6,
      ),
    };
  }

  void configure({
    bool readOnly = false,
    bool empty = false,
    bool urgent = false,
  }) {
    emptyMode = empty;
    urgentMode = urgent;
    workspaceWriteRestriction = readOnly
        ? WriteRestrictionView.filePermission
        : null;
    initialWorkspaceScope = const BrowseScopeView(kind: ScopeKindView.totp);
    totpReply = _code;
    totpBatchReply = (ids) => [
      for (final id in ids) EntryTotpCodeView(id: id, code: _code(id)),
    ];
    browseReply = (call) {
      if (emptyMode) {
        return workspacePage(
          entries: const [],
          totalEntries: 12,
          totpEntries: 0,
          showSections: false,
        );
      }
      final q = call.query.trim().toLowerCase();
      final filtered = q.isEmpty
          ? rows
          : rows
                .where(
                  (e) =>
                      (e.title ?? '').toLowerCase().contains(q) ||
                      (e.username ?? '').toLowerCase().contains(q),
                )
                .toList();
      final selectedMatches =
          call.selectedId != null &&
          filtered.any((e) => e.id == call.selectedId);
      return workspacePage(
        entries: filtered,
        totalEntries: 12,
        totpEntries: rows.length,
        selectedMatches: selectedMatches,
        showSections: false,
      );
    };
  }

  @override
  WorkspaceStartView crateApiWorkspaceWorkspaceStart({int? navigationDepth}) =>
      WorkspaceStartView(
        session: 'fixture-session',
        groups: workspaceGroupsRoot,
        recycleGroups: workspaceRecycleGroups,
        tags: workspaceTags,
        scope: initialWorkspaceScope,
        writeRestriction: workspaceWriteRestriction,
        totalEntries: 12,
        favoriteEntries: 2,
        totpEntries: emptyMode ? 0 : rows.length,
      );

  @override
  EntryDetailView crateApiWorkspaceWorkspaceEntry({
    required String session,
    required String id,
  }) {
    final row = rows.firstWhere((e) => e.id == id, orElse: () => rows.first);
    final isTotpOnly = id == 'npm';
    return EntryDetailView(
      id: id,
      fields: [
        fieldView(key: 'Title', value: row.title),
        if (row.username != null)
          fieldView(key: 'UserName', value: row.username),
        if (!isTotpOnly) fieldView(key: 'Password', protected: true),
        if (!isTotpOnly)
          fieldView(key: 'URL', value: 'https://${row.id}.invalid'),
      ],
      tags: isTotpOnly ? const ['仅验证码'] : const ['常用'],
      totpOnly: isTotpOnly,
    );
  }
}

void main() {
  final api = _TotpShotFixture();
  RustLib.initMock(api: api);

  setUpAll(() {
    if (destination.isEmpty) throw StateError('请用 make shots 运行');
    Directory(destination).createSync(recursive: true);
  });

  setUp(() {
    api.resetCredentials();
    api.configure();
  });

  testWidgets('桌面端二次验证码 浅色', (t) async {
    await t.runAsync(loadFonts);
    final boundary = await mountWorkspace(
      t,
      api,
      size: const Size(1280, 800),
      theme: appearance(Brightness.light, false, KColorStyle.ocean),
    );
    await tapWorkspace(t, 'entry-npm');
    await capture(t, boundary, 'desktop-light', prefix: 'totp-');
  });

  testWidgets('桌面端二次验证码 深色', (t) async {
    await t.runAsync(loadFonts);
    final boundary = await mountWorkspace(
      t,
      api,
      size: const Size(1280, 800),
      theme: appearance(Brightness.dark, false, KColorStyle.ocean),
    );
    await tapWorkspace(t, 'entry-gh');
    await capture(t, boundary, 'desktop-dark', prefix: 'totp-');
  });

  testWidgets('桌面端二次验证码 临近过期警示红与下一组预览', (t) async {
    await t.runAsync(loadFonts);
    api.configure(urgent: true);
    final boundary = await mountWorkspace(
      t,
      api,
      size: const Size(1280, 800),
      theme: appearance(Brightness.light, false, KColorStyle.ocean),
    );
    await tapWorkspace(t, 'entry-aws');
    await capture(t, boundary, 'desktop-urgent-light', prefix: 'totp-');
  });

  testWidgets('折叠侧栏二次验证码', (t) async {
    await t.runAsync(loadFonts);
    final boundary = await mountWorkspace(
      t,
      api,
      size: const Size(1024, 768),
      theme: appearance(Brightness.light, false, KColorStyle.ocean),
    );
    await capture(t, boundary, 'rail-light', prefix: 'totp-');
  });

  testWidgets('移动端二次验证码 浅色', (t) async {
    await t.runAsync(loadFonts);
    final boundary = await mountWorkspace(
      t,
      api,
      size: const Size(390, 844),
      theme: appearance(Brightness.light, false, KColorStyle.ocean),
    );
    await capture(t, boundary, 'compact-light', prefix: 'totp-');
  });

  testWidgets('移动端二次验证码 深色', (t) async {
    await t.runAsync(loadFonts);
    final boundary = await mountWorkspace(
      t,
      api,
      size: const Size(390, 844),
      theme: appearance(Brightness.dark, false, KColorStyle.ocean),
    );
    await capture(t, boundary, 'compact-dark', prefix: 'totp-');
  });

  testWidgets('只读空库与无匹配搜索状态', (t) async {
    await t.runAsync(loadFonts);
    api.configure(readOnly: true, empty: true);
    final b1 = await mountWorkspace(
      t,
      api,
      size: const Size(1280, 800),
      theme: appearance(Brightness.light, false, KColorStyle.ocean),
    );
    await capture(t, b1, 'empty-readonly-light', prefix: 'totp-');

    api.configure();
    final b2 = await mountWorkspace(
      t,
      api,
      size: const Size(1280, 800),
      theme: appearance(Brightness.light, false, KColorStyle.ocean),
    );
    await searchWorkspace(t, 'missing');
    await capture(t, b2, 'empty-search-light', prefix: 'totp-');
  });

  testWidgets('设置外观页 解锁后默认打开', (t) async {
    await t.runAsync(loadFonts);
    api.settingsUnlockLanding = UnlockLandingView.totp;
    final b1 = await mountWorkspace(
      t,
      api,
      size: const Size(780, 620),
      inputPlatform: TargetPlatform.iOS,
      theme: appearance(Brightness.light, false, KColorStyle.ocean),
    );
    await tapWorkspace(t, 'workspace-drawer');
    await tapWorkspace(t, 'workspace-settings');
    await selectSettingsCategory(t, 'appearance');
    await t.ensureVisible(workspaceKey('settings-unlock-landing'));
    await t.pumpAndSettle();
    await capture(t, b1, 'settings-appearance-light', prefix: 'totp-');

    final b2 = await mountSettingsShot(
      t,
      api,
      size: const Size(390, 844),
      mobile: true,
      brightness: Brightness.dark,
    );
    await selectSettingsCategory(t, 'appearance');
    await t.ensureVisible(workspaceKey('settings-unlock-landing'));
    await t.pumpAndSettle();
    await capture(t, b2, 'settings-appearance-compact-dark', prefix: 'totp-');
  });
}
