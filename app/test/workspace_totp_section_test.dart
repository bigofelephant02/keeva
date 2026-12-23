import 'dart:async';

import 'package:flutter/services.dart' show EventChannel;
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show PlatformInt64Util;
import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/host/effect_host.dart';
import 'package:keeva/pages/app_settings_appearance.dart';
import 'package:keeva/pages/shared/totp_preview_card.dart';
import 'package:keeva/pages/workspace_controller.dart';
import 'package:keeva/pages/workspace_models.dart';
import 'package:keeva/pages/workspace_totp_list.dart';
import 'package:keeva/platform/platform_channel.dart';
import 'package:keeva/src/rust/api/session_views.dart';
import 'package:keeva/src/rust/api/totp.dart';
import 'package:keeva/src/rust/api/ui.dart';
import 'package:keeva/src/rust/api/vault.dart';
import 'package:keeva/src/rust/api/workspace.dart';
import 'package:keeva/src/rust/api/workspace_draft.dart';
import 'package:keeva/src/rust/frb_generated.dart';
import 'package:keeva/theme/theme.dart';
import 'package:keeva/ui/glyphs.dart';
import 'package:keeva/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

import 'support/access_fixture.dart';
import 'support/draft_fixture.dart';
import 'support/workspace_fixture.dart';
import 'support/workspace_harness.dart';

class _TotpSectionFixture extends WorkspaceDraftFixture {
  final List<BrowseEntryView> totpRows = [
    browseEntry(
      id: 'gh',
      groupId: 'root',
      groupName: '',
      titleSection: 'G',
      title: 'GitHub',
      username: 'alice@dev.invalid',
      favorite: true,
    ),
    browseEntry(
      id: 'aws',
      groupId: 'root',
      groupName: '',
      titleSection: 'A',
      title: 'AWS Root',
      username: 'root@ops.invalid',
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
  int remainingMsFor(String id) => switch (id) {
    'aws' => 3_000,
    'npm' => 12_000,
    _ => 18_000,
  };

  TotpCodeView codeFor(String id) {
    final validUntil =
        DateTime.now().millisecondsSinceEpoch + remainingMsFor(id);
    return switch (id) {
      'gh' => TotpCodeView(
        code: '48291304',
        nextCode: '77112233',
        validUntilMs: PlatformInt64Util.from(validUntil),
        period: 30,
        digits: 8,
      ),
      'aws' => TotpCodeView(
        code: '205841',
        nextCode: '913407',
        validUntilMs: PlatformInt64Util.from(validUntil),
        period: 10,
        digits: 6,
      ),
      _ => TotpCodeView(
        code: '751028',
        nextCode: '642819',
        validUntilMs: PlatformInt64Util.from(validUntil),
        period: 30,
        digits: 6,
      ),
    };
  }

  void configure({bool writable = true, bool empty = false}) {
    emptyMode = empty;
    workspaceWriteRestriction = writable
        ? null
        : WriteRestrictionView.filePermission;
    initialWorkspaceScope = const BrowseScopeView(kind: ScopeKindView.totp);
    this.totpReply = codeFor;
    totpBatchReply = (ids) => [
      for (final id in ids) EntryTotpCodeView(id: id, code: codeFor(id)),
    ];
    browseReply = (call) {
      if (call.scope.kind != ScopeKindView.totp) {
        return workspacePage(
          entries: const [],
          totpEntries: emptyMode ? 0 : totpRows.length,
        );
      }
      if (emptyMode) {
        return workspacePage(
          entries: const [],
          totpEntries: 0,
          showSections: false,
        );
      }
      final q = call.query.trim().toLowerCase();
      final filtered = q.isEmpty
          ? totpRows
          : totpRows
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
        totalEntries: 10,
        totpEntries: totpRows.length,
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
        totalEntries: 10,
        favoriteEntries: 1,
        totpEntries: emptyMode ? 0 : totpRows.length,
      );

  @override
  EntryDetailView crateApiWorkspaceWorkspaceEntry({
    required String session,
    required String id,
  }) {
    final row = totpRows.firstWhere(
      (e) => e.id == id,
      orElse: () => totpRows.first,
    );
    final isTotpOnly = id == 'npm';
    return EntryDetailView(
      id: id,
      fields: [
        fieldView(key: 'Title', value: row.title),
        if (row.username != null)
          fieldView(key: 'UserName', value: row.username),
        if (!isTotpOnly) fieldView(key: 'Password', protected: true),
      ],
      tags: const [],
      totpOnly: isTotpOnly,
    );
  }

  @override
  CommandResultView crateApiTotpWorkspaceCopyTotp({
    required String session,
    required String id,
  }) {
    totpCopies.add((session, id));
    return commandResult(
      events: [
        EventView.clipboardCopied(
          source: ClipboardSourceView.entry,
          field: const ClipboardFieldView.totp(),
          clearAfterMs: BigInt.from(30000),
        ),
      ],
    );
  }
}

DraftView _newTotpDraft({required String title, required String username}) =>
    DraftView(
      draftId: 'draft-totp-1',
      revision: 'fixture-session/draft-totp-1/0',
      entryId: null,
      groupId: 'root',
      template: DraftTemplateView.login,
      glyph: EntryGlyphKindView.key,
      toneSlot: 0,
      fields: [
        DraftFieldView(
          name: 'Title',
          role: FieldRoleView.title,
          value: title,
          isProtected: false,
          isSecret: false,
          fixedName: true,
          templateFieldKind: TemplateFieldKindView.title,
        ),
        DraftFieldView(
          name: 'UserName',
          role: FieldRoleView.username,
          value: username,
          isProtected: false,
          isSecret: false,
          fixedName: true,
          templateFieldKind: TemplateFieldKindView.username,
        ),
      ],
      orderedFields: [
        DraftOrderedFieldView(
          name: 'Title',
          role: FieldRoleView.title,
          isRemoved: false,
          value: title,
          isProtected: false,
          isSecret: false,
          fixedName: true,
          templateFieldKind: TemplateFieldKindView.title,
        ),
        DraftOrderedFieldView(
          name: 'UserName',
          role: FieldRoleView.username,
          isRemoved: false,
          value: username,
          isProtected: false,
          isSecret: false,
          fixedName: true,
          templateFieldKind: TemplateFieldKindView.username,
        ),
      ],
      tags: const [],
      hasTotp: true,
      supportsTotp: true,
      attachments: const [],
      dirty: true,
      canUndo: false,
      canRedo: false,
      availableStandardFields: const [],
      removedFields: const [],
    );

void main() {
  final api = _TotpSectionFixture();
  RustLib.initMock(api: api);

  setUp(() {
    api
      ..resetDraft()
      ..totpCopies.clear()
      ..totpBatchReads.clear()
      ..totpManualRequests.clear()
      ..totpNewDraftConfirmations.clear()
      ..totpCancellations.clear()
      ..totpManualPreview = null
      ..totpNewDraftConfirmation = null
      ..configure();
  });

  test('isTotpUrgent handles 30s, 60s, 15s, 10s, 6s and 0s', () {
    expect(isTotpUrgent(0, 30), isFalse);
    expect(isTotpUrgent(5, 30), isTrue);
    expect(isTotpUrgent(6, 30), isFalse);
    expect(isTotpUrgent(5, 60), isTrue);
    expect(isTotpUrgent(6, 60), isFalse);
    expect(isTotpUrgent(5, 15), isTrue);
    expect(isTotpUrgent(3, 10), isTrue);
    expect(isTotpUrgent(4, 10), isFalse);
    expect(isTotpUrgent(2, 6), isTrue);
    expect(isTotpUrgent(3, 6), isFalse);
  });

  testWidgets('桌面端三栏展示置顶分段、8位与短周期下一组预览、复制不重复弹窗与纯2FA轻提示', (t) async {
    await mountWorkspace(t, api, size: const Size(1280, 800));

    expect(workspaceKey('workspace-totp'), findsOneWidget);
    final favRect = t.getRect(workspaceKey('workspace-favorites'));
    final totpRect = t.getRect(workspaceKey('workspace-totp'));
    expect(totpRect.top, greaterThanOrEqualTo(favRect.bottom));
    expect(workspaceKey('workspace-totp-section-favorites'), findsOneWidget);
    expect(workspaceKey('workspace-totp-section-all'), findsOneWidget);
    expect(find.text('4829 1304'), findsOneWidget);
    expect(find.text('205 841'), findsOneWidget);
    expect(workspaceKey('workspace-totp-next-aws'), findsOneWidget);
    expect(find.text('下一组 913 407'), findsOneWidget);
    expect(api.totpBatchReads, isNotEmpty);

    await tapWorkspace(t, 'workspace-totp-copy-gh');
    expect(api.totpCopies, [('fixture-session', 'gh')]);
    expect(find.text('已复制'), findsOneWidget);
    await t.pump(KDurations.totpCopied + const Duration(milliseconds: 50));
    expect(find.text('已复制'), findsNothing);

    await tapWorkspace(t, 'entry-npm');
    expect(workspaceKey('workspace-reader-totp-only-hint'), findsOneWidget);
    expect(find.text('仅包含二次验证码，随时可点『编辑』补充密码和网址。'), findsOneWidget);
  });

  testWidgets('只读库在二次验证码栏目隐藏添加、编辑、收藏与纯2FA提示', (t) async {
    api.configure(writable: false);
    await mountWorkspace(t, api, size: const Size(1280, 800));
    expect(workspaceKey('workspace-add-totp'), findsNothing);
    await tapWorkspace(t, 'entry-npm');
    expect(workspaceKey('workspace-edit-entry'), findsNothing);
    expect(workspaceKey('workspace-favorite'), findsNothing);
    expect(workspaceKey('workspace-reader-totp-only-hint'), findsNothing);

    api.configure(writable: false, empty: true);
    await mountWorkspace(t, api, size: const Size(1280, 800));
    expect(find.text('还没有二次验证码'), findsOneWidget);
    expect(find.text('当前密码库为只读，无法新增条目。'), findsOneWidget);
    expect(workspaceKey('workspace-totp-empty-add'), findsNothing);
  });

  testWidgets('搜索无匹配提供清除搜索按钮且可恢复列表', (t) async {
    await mountWorkspace(t, api, size: const Size(1280, 800));
    await searchWorkspace(t, 'no-match-keyword');
    expect(find.text('未找到匹配的验证码'), findsOneWidget);
    expect(workspaceKey('workspace-empty-clear-search'), findsOneWidget);
    await tapWorkspace(t, 'workspace-empty-clear-search');
    expect(workspaceKey('entry-gh'), findsOneWidget);
  });

  testWidgets('移动端卡片点整卡复制并显示行内已复制，点箭头进入详情', (t) async {
    await mountWorkspace(t, api, size: const Size(390, 844));
    expect(workspaceKey('workspace-add-totp'), findsOneWidget);
    expect(workspaceKey('workspace-new-entry'), findsNothing);

    await tapWorkspace(t, 'entry-gh');
    expect(api.totpCopies, [('fixture-session', 'gh')]);
    expect(workspaceKey('workspace-totp-copied-gh'), findsOneWidget);

    await tapWorkspace(t, 'workspace-totp-detail-npm');
    expect(workspaceKey('workspace-reader-title'), findsOneWidget);
    expect(workspaceKey('workspace-reader-totp-only-hint'), findsOneWidget);
  });

  testWidgets('移动端卡片右侧详情箭头使用朝右 chevronRight', (t) async {
    await mountWorkspace(t, api, size: const Size(390, 844));
    final detailBtn = t.widget<KIconAction>(
      workspaceKey('workspace-totp-detail-gh'),
    );
    expect(detailBtn.glyph, Glyph.chevronRight);
  });

  testWidgets('瞬时读取失败与部分响应可在后续每秒 tick 自动恢复', (t) async {
    var call = 0;
    final now = DateTime.fromMillisecondsSinceEpoch(1_700_000_000_000);
    TotpCodeView fixedCode(String id) => TotpCodeView(
      code: switch (id) {
        'gh' => '48291304',
        'aws' => '205841',
        _ => '751028',
      },
      nextCode: '999999',
      validUntilMs: PlatformInt64Util.from(now.millisecondsSinceEpoch + 15_000),
      period: 30,
      digits: id == 'gh' ? 8 : 6,
    );
    api.totpBatchReply = (ids) {
      call += 1;
      if (call == 1) throw OpenErrorView.staleSession;
      if (call == 2) {
        return [EntryTotpCodeView(id: 'gh', code: fixedCode('gh'))];
      }
      return [
        for (final id in ids) EntryTotpCodeView(id: id, code: fixedCode(id)),
      ];
    };
    final scroll = ScrollController();
    final search = TextEditingController();
    final searchFocus = FocusNode();
    final drawerFocus = FocusNode();
    final newEntryFocus = FocusNode();
    addTearDown(() {
      scroll.dispose();
      search.dispose();
      searchFocus.dispose();
      drawerFocus.dispose();
      newEntryFocus.dispose();
    });
    await t.pumpWidget(
      MaterialApp(
        theme: keevaTheme(brightness: Brightness.light),
        home: Scaffold(
          body: WorkspaceTotpList(
            model: WorkspaceListModel(
              session: 'fixture-session',
              scope: const BrowseScopeView(kind: ScopeKindView.totp),
              order: BrowseOrderView.title,
              descending: false,
              canWrite: true,
              canAscend: false,
              inRecycle: false,
              compact: false,
              single: false,
              rail: false,
              page: null,
              error: null,
              selectedEntryId: null,
              savedEntryId: null,
              query: '',
              undoState: null,
              refreshToken: 0,
              clock: () => now,
            ),
            controls: WorkspaceListControls(
              searchController: search,
              searchFocus: searchFocus,
              drawerFocus: drawerFocus,
              newEntryFocus: newEntryFocus,
              scrollController: scroll,
              savedEntryKey: GlobalKey(),
            ),
            actions: WorkspaceListActions(
              onOpenDrawer: () {},
              onToggleRail: () {},
              onBack: () {},
              onQueryChanged: (_) {},
              onClearQuery: () {},
              onSortChanged: (_) {},
              onSelectEntry: (_) {},
              onNavigateScope: (_, {bool drill = false}) {},
              onBeginNewEntry: () {},
              onCopyTotp: (_) async => const [],
              onOpenStructure: (_) {},
              onSubmitUndo: (_, _) {},
              onRetry: () {},
            ),
            entries: api.totpRows,
            query: '',
            padding: const EdgeInsets.all(KSpace.md),
          ),
        ),
      ),
    );
    expect(call, 1);
    expect(find.text('—'), findsNWidgets(3));

    await t.pump(const Duration(seconds: 1));
    expect(call, 2);
    expect(find.text('4829 1304'), findsOneWidget);
    expect(find.text('—'), findsNWidgets(2));

    await t.pump(const Duration(seconds: 1));
    expect(call, 3);
    expect(find.text('—'), findsNothing);
    expect(find.text('205 841'), findsOneWidget);
    expect(find.text('751 028'), findsOneWidget);
  });

  testWidgets('乱序完成的复制请求不会用旧条目覆盖新条目的已复制状态', (t) async {
    final first = Completer<List<EventView>>();
    final second = Completer<List<EventView>>();
    final calls = <String>[];
    final now = DateTime.fromMillisecondsSinceEpoch(1_700_000_000_000);
    api.totpBatchReply = (ids) => [
      for (final id in ids)
        EntryTotpCodeView(
          id: id,
          code: TotpCodeView(
            code: '123456',
            nextCode: '654321',
            validUntilMs: PlatformInt64Util.from(
              now.millisecondsSinceEpoch + 20_000,
            ),
            period: 30,
            digits: 6,
          ),
        ),
    ];
    final scroll = ScrollController();
    final search = TextEditingController();
    final searchFocus = FocusNode();
    final drawerFocus = FocusNode();
    final newEntryFocus = FocusNode();
    addTearDown(() {
      scroll.dispose();
      search.dispose();
      searchFocus.dispose();
      drawerFocus.dispose();
      newEntryFocus.dispose();
    });

    await t.pumpWidget(
      MaterialApp(
        theme: keevaTheme(brightness: Brightness.light),
        home: Scaffold(
          body: WorkspaceTotpList(
            model: WorkspaceListModel(
              session: 'fixture-session',
              scope: const BrowseScopeView(kind: ScopeKindView.totp),
              order: BrowseOrderView.title,
              descending: false,
              canWrite: true,
              canAscend: false,
              inRecycle: false,
              compact: true,
              single: true,
              rail: false,
              page: null,
              error: null,
              selectedEntryId: null,
              savedEntryId: null,
              query: '',
              undoState: null,
              refreshToken: 0,
              clock: () => now,
            ),
            controls: WorkspaceListControls(
              searchController: search,
              searchFocus: searchFocus,
              drawerFocus: drawerFocus,
              newEntryFocus: newEntryFocus,
              scrollController: scroll,
              savedEntryKey: GlobalKey(),
            ),
            actions: WorkspaceListActions(
              onOpenDrawer: () {},
              onToggleRail: () {},
              onBack: () {},
              onQueryChanged: (_) {},
              onClearQuery: () {},
              onSortChanged: (_) {},
              onSelectEntry: (_) {},
              onNavigateScope: (_, {bool drill = false}) {},
              onBeginNewEntry: () {},
              onCopyTotp: (id) {
                calls.add(id);
                return id == 'gh' ? first.future : second.future;
              },
              onOpenStructure: (_) {},
              onSubmitUndo: (_, _) {},
              onRetry: () {},
            ),
            entries: api.totpRows,
            query: '',
            padding: const EdgeInsets.all(KSpace.md),
          ),
        ),
      ),
    );
    await t.tap(workspaceKey('entry-gh'));
    await t.pump();
    await t.tap(workspaceKey('entry-aws'));
    await t.pump();
    expect(calls, ['gh', 'aws']);

    second.complete([
      EventView.clipboardCopied(
        source: ClipboardSourceView.entry,
        field: const ClipboardFieldView.totp(),
        clearAfterMs: BigInt.from(30000),
      ),
    ]);
    await t.pump();
    await t.pump();
    expect(workspaceKey('workspace-totp-copied-aws'), findsOneWidget);
    expect(workspaceKey('workspace-totp-copied-gh'), findsNothing);

    first.complete([
      EventView.clipboardCopied(
        source: ClipboardSourceView.entry,
        field: const ClipboardFieldView.totp(),
        clearAfterMs: BigInt.from(30000),
      ),
    ]);
    await t.pump();
    await t.pump();
    expect(workspaceKey('workspace-totp-copied-aws'), findsOneWidget);
    expect(workspaceKey('workspace-totp-copied-gh'), findsNothing);
  });

  testWidgets('确认含标题的验证码后不会把焦点抢回添加验证码按钮', (t) async {
    api.totpManualPreview = () => TotpPreviewView(
      candidate: BigInt.from(77),
      source: TotpSetupSourceView.manual,
      issuer: 'GitHub',
      account: 'alice',
      digits: 6,
      period: 30,
      code: '123456',
      validUntilMs: PlatformInt64Util.from(
        DateTime.now().millisecondsSinceEpoch + 25_000,
      ),
      replacesExisting: false,
    );
    api.totpNewDraftConfirmation = (_) =>
        _newTotpDraft(title: 'GitHub', username: 'alice');

    await mountWorkspace(t, api, size: const Size(1280, 800));
    await tapWorkspace(t, 'workspace-add-totp');
    await tapWorkspace(t, 'workspace-totp-manual');
    await t.enterText(
      workspaceKey('workspace-draft-prompt-input'),
      'otpauth://totp/GitHub:alice?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&issuer=GitHub',
    );
    await t.pumpAndSettle();
    await tapWorkspace(t, 'workspace-totp-manual-preview');
    await t.pumpAndSettle();
    await tapWorkspace(t, 'workspace-totp-confirm');
    await t.pumpAndSettle();

    final addButton = t.widget<KButton>(workspaceKey('workspace-add-totp'));
    expect(addButton.focusNode?.hasFocus ?? false, isFalse);
  });

  testWidgets('已有面板打开时 beginTotpAdd 不叠加 totpSetupOpen', (t) async {
    t.binding.defaultBinaryMessenger.setMockStreamHandler(
      const EventChannel('keeva/ui/events'),
      MockStreamHandler.inline(onListen: (_, _) {}),
    );
    addTearDown(
      () => t.binding.defaultBinaryMessenger.setMockStreamHandler(
        const EventChannel('keeva/ui/events'),
        null,
      ),
    );
    final host = EffectHost(
      const PlatformChannel(),
      observeSystemEvents: false,
    );
    final controller = WorkspaceController(host: host)..initialize();
    addTearDown(() {
      controller.dispose();
      host.dispose();
    });
    await t.pump();
    await controller.openGenerator();
    expect(controller.generatorOpen, isTrue);
    await controller.beginTotpAdd();
    expect(controller.generatorOpen, isTrue);
    expect(controller.totpSetupOpen, isFalse);
  });

  testWidgets('添加验证码先采集：取消不建草稿，确认带入登录编辑器', (t) async {
    api.totpManualPreview = () => TotpPreviewView(
      candidate: BigInt.from(42),
      source: TotpSetupSourceView.manual,
      issuer: null,
      account: '',
      digits: 6,
      period: 30,
      code: '123456',
      validUntilMs: PlatformInt64Util.from(
        DateTime.now().millisecondsSinceEpoch + 25_000,
      ),
      replacesExisting: false,
    );
    api.totpNewDraftConfirmation = (_) =>
        _newTotpDraft(title: '', username: '');

    await mountWorkspace(t, api, size: const Size(1280, 800));
    await tapWorkspace(t, 'workspace-add-totp');
    expect(workspaceKey('workspace-totp-close'), findsOneWidget);
    await tapWorkspace(t, 'workspace-totp-close');
    expect(api.totpCancellations, isNotEmpty);
    expect(api.totpNewDraftConfirmations, isEmpty);
    expect(workspaceKey('workspace-draft-save'), findsNothing);

    await tapWorkspace(t, 'workspace-add-totp');
    await tapWorkspace(t, 'workspace-totp-manual');
    await t.enterText(
      workspaceKey('workspace-draft-prompt-input'),
      'GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ',
    );
    await t.pumpAndSettle();
    await tapWorkspace(t, 'workspace-totp-manual-preview');
    await t.pumpAndSettle();
    await tapWorkspace(t, 'workspace-totp-confirm');
    await t.pumpAndSettle();

    expect(api.totpNewDraftConfirmations, [
      (session: 'fixture-session', candidate: BigInt.from(42)),
    ]);
    expect(workspaceKey('workspace-draft-save'), findsOneWidget);
  });

  testWidgets('外观设置页底部包含解锁后默认打开选择行', (t) async {
    UnlockLandingView? picked;
    await t.pumpWidget(
      MaterialApp(
        theme: keevaTheme(
          brightness: Brightness.light,
          highContrast: false,
          style: KColorStyle.ocean,
        ),
        home: Scaffold(
          body: SingleChildScrollView(
            child: AppearanceSettingsSection(
              projection: SettingsProjectionView(
                colorStyle: ColorStyleView.ocean,
                appearanceMode: AppearanceModeView.light,
                surfaceMaterial: SurfaceMaterialView.liquid,
                iconPack: IconPackView.mingcute,
                unlockLanding: UnlockLandingView.all,
                idleTimeout: IdleTimeoutView.fiveMinutes,
                lockOnScreenSleep: true,
                clipboardTimeout: ClipboardTimeoutView.thirtySeconds,
                diagnosticLoggingEnabled: false,
                dropboxEnabled: false,
                hasBuiltinDropboxAppKey: false,
                canChangeDropboxAppKey: true,
                canResetDropboxAppKey: false,
                quickUnlockConfigured: false,
                canToggleQuickUnlock: false,
              ),
              compact: false,
              busy: false,
              onColorStyle: (_) {},
              onAppearanceMode: (_) {},
              onSurfaceMaterial: (_) {},
              onIconPack: (_) {},
              onUnlockLanding: (v) => picked = v,
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('解锁后默认打开'), findsOneWidget);
    final selectRow = workspaceKey('settings-unlock-landing');
    expect(selectRow, findsOneWidget);
    final trigger = find.descendant(
      of: selectRow,
      matching: find.byType(KSelectionTrigger),
    );
    await t.ensureVisible(trigger);
    await t.tap(trigger);
    await t.pumpAndSettle();
    await t.tap(find.text('二次验证码').last);
    await t.pumpAndSettle();
    expect(picked, UnlockLandingView.totp);
  });
}
