// Web TOTP bind panel. Rust owns phase, match level and gate rules.
// These tests cover only what Flutter owns: which actions the projection
// enables, which intent the user submits, and layout at narrow width and 1.3x text.
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show PlatformInt64Util;
import 'package:flutter/services.dart' show EventChannel, LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/host/effect_host.dart';
import 'package:keeva/pages/app_shell.dart';
import 'package:keeva/platform/platform_channel.dart';
import 'package:keeva/src/rust/api/access.dart';
import 'package:keeva/src/rust/api/autofill.dart';
import 'package:keeva/src/rust/api/remote.dart';
import 'package:keeva/src/rust/api/session_views.dart';
import 'package:keeva/src/rust/api/ui.dart';
import 'package:keeva/src/rust/api/totp.dart';
import 'package:keeva/src/rust/api/workspace.dart';
import 'package:keeva/src/rust/api/workspace_save.dart';
import 'package:keeva/src/rust/frb_generated.dart';
import 'package:keeva/theme/theme.dart';
import 'package:keeva/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

import 'support/draft_fixture.dart';
import 'support/workspace_harness.dart';

class _CountingBindFixture extends WorkspaceDraftFixture {
  int bindReads = 0;

  @override
  WebTotpBindView? crateApiAutofillAutofillWebTotpBindView() {
    bindReads++;
    return super.crateApiAutofillAutofillWebTotpBindView();
  }
}

WebTotpBindView bind({
  WebTotpBindPhaseView phase = const WebTotpBindPhaseView.pendingConfirm(),
  bool crossSite = false,
  List<WebTotpBindEntryView>? entries,
  int validForMs = 60000,
  String code = '123456',
  bool? canSave,
}) => WebTotpBindView(
  bindId: 'bind-1',
  requestId: 'request-1',
  session: 'fixture-session',
  pageUrl: 'https://accounts.beacon.example/security/2fa',
  topOrigin: 'https://accounts.beacon.example',
  frameOrigin: crossSite
      ? 'https://frame.other.example'
      : 'https://accounts.beacon.example',
  crossSiteIframe: crossSite,
  issuer: 'Beacon',
  account: 'demo@beacon.example',
  digits: 6,
  period: 30,
  currentCode: code,
  validUntilMs: PlatformInt64Util.from(
    DateTime.now().millisecondsSinceEpoch + validForMs,
  ),
  prefillTitle: 'Beacon',
  prefillUsername: 'demo@beacon.example',
  prefillUrl: 'https://accounts.beacon.example',
  entries:
      entries ??
      const [
        WebTotpBindEntryView(
          entryId: 'synthetic',
          groupId: 'work',
          title: 'Atlas 工作空间',
          username: 'lin@atlas.example',
          matchLevel: WebTotpMatchLevelView.host,
          requiresOverwriteConfirm: false,
          requiresCrossSiteConfirm: false,
        ),
        WebTotpBindEntryView(
          entryId: 'beacon',
          groupId: 'work',
          title: 'Beacon 邮箱',
          username: 'demo@beacon.example',
          matchLevel: WebTotpMatchLevelView.site,
          requiresOverwriteConfirm: true,
          requiresCrossSiteConfirm: false,
        ),
      ],
  phase: phase,
  canSave:
      canSave ??
      (phase is WebTotpBindPhaseView_PendingConfirm && validForMs > 0),
);

void main() {
  final api = _CountingBindFixture();
  RustLib.initMock(api: api);
  setUp(() {
    api.resetDraft();
    api.bindReads = 0;
  });

  Future<void> open(
    WidgetTester t,
    WebTotpBindView view, {
    Size size = const Size(1280, 800),
    double textScale = 1,
    bool settle = true,
  }) async {
    api.webTotpBind = view;
    await mountWorkspace(
      t,
      api,
      size: size,
      textScale: textScale,
      settle: settle,
    );
  }

  testWidgets('W-03 pendingConfirm 显示面板，保存在选定目标前不可用', (t) async {
    await open(t, bind());
    expect(workspaceKey('workspace-web-totp-bind'), findsOneWidget);
    expect(
      t.widget<KButton>(workspaceKey('workspace-web-totp-save')).onPressed,
      isNull,
    );
    expect(api.webTotpConfirmations, isEmpty);
  });

  testWidgets('W-04 覆盖确认门禁：未勾选不可提交，勾选后提交 overwriteConfirmed', (t) async {
    await open(t, bind());
    await tapWorkspace(t, 'workspace-web-totp-target-beacon');
    expect(
      t.widget<KButton>(workspaceKey('workspace-web-totp-save')).onPressed,
      isNull,
    );
    await tapWorkspace(t, 'workspace-web-totp-overwrite-confirm');
    await tapWorkspace(t, 'workspace-web-totp-save');
    expect(api.webTotpConfirmations, [
      const WebTotpBindConfirmInput(
        bindId: 'bind-1',
        target: WebTotpBindTargetInput.existing(entryId: 'beacon'),
        overwriteConfirmed: true,
        crossSiteConfirmed: false,
      ),
    ]);
  });

  testWidgets('W-04 跨站确认门禁：未勾选不可提交，勾选后提交 crossSiteConfirmed', (t) async {
    await open(
      t,
      bind(
        crossSite: true,
        entries: const [
          WebTotpBindEntryView(
            entryId: 'synthetic',
            groupId: 'work',
            title: 'Atlas 工作空间',
            username: 'lin@atlas.example',
            matchLevel: WebTotpMatchLevelView.manual,
            requiresOverwriteConfirm: false,
            requiresCrossSiteConfirm: true,
          ),
        ],
      ),
    );
    await tapWorkspace(t, 'workspace-web-totp-target-synthetic');
    expect(
      t.widget<KButton>(workspaceKey('workspace-web-totp-save')).onPressed,
      isNull,
    );
    await tapWorkspace(t, 'workspace-web-totp-cross-site-confirm');
    await tapWorkspace(t, 'workspace-web-totp-save');
    expect(api.webTotpConfirmations.single.crossSiteConfirmed, isTrue);
    expect(api.webTotpConfirmations.single.overwriteConfirmed, isFalse);
  });

  testWidgets('W-05 新建条目提交标题、用户名和网址', (t) async {
    await open(t, bind());
    await tapWorkspace(t, 'workspace-web-totp-target-new');
    await tapWorkspace(t, 'workspace-web-totp-save');
    final target = api.webTotpConfirmations.single.target;
    expect(target, isA<WebTotpBindTargetInput_NewLogin>());
    final created = target as WebTotpBindTargetInput_NewLogin;
    final fieldsMatch =
        created.title == 'Beacon' &&
        created.username == 'demo@beacon.example' &&
        created.url == 'https://accounts.beacon.example';
    expect(fieldsMatch, isTrue, reason: '新建条目的标题、用户名或网址与预填值不一致');
  });

  testWidgets('W-06 saving 阶段没有保存和取消操作，Escape 不取消', (t) async {
    await open(
      t,
      bind(phase: const WebTotpBindPhaseView.saving()),
      settle: false,
    );
    expect(workspaceKey('workspace-web-totp-save'), findsNothing);
    expect(workspaceKey('workspace-web-totp-cancel'), findsNothing);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pump();
    expect(api.webTotpCancels, isEmpty);
    expect(api.webTotpDismisses, isEmpty);
  });

  testWidgets('W-07 readbackUncertain 只提交 workspaceRetryWebTotpReadback', (
    t,
  ) async {
    await open(t, bind(phase: const WebTotpBindPhaseView.readbackUncertain()));
    await tapWorkspace(t, 'workspace-web-totp-retry-readback');
    expect(api.webTotpReadbackRetries, [
      (session: 'fixture-session', bindId: 'bind-1'),
    ]);
    expect(api.webTotpConfirmations, isEmpty);
    expect(api.saved, isEmpty);
  });

  testWidgets('W-08 failed 阶段显示关闭操作并提交 dismiss', (t) async {
    await open(
      t,
      bind(
        phase: const WebTotpBindPhaseView.failed(
          error: WebTotpBindErrorView.multipleQrCodes,
        ),
      ),
    );
    await tapWorkspace(t, 'workspace-web-totp-dismiss');
    expect(api.webTotpDismisses, ['bind-1']);
    expect(api.webTotpConfirmations, isEmpty);
  });

  for (final (name, filled) in [('已填入', true), ('未填入', false), ('未知', null)]) {
    testWidgets('W-08 completed filled 三态：$name 都只提供完成操作', (t) async {
      await open(
        t,
        bind(
          phase: WebTotpBindPhaseView.completed(
            entryId: 'synthetic',
            groupId: 'work',
            filled: filled,
          ),
        ),
      );
      expect(workspaceKey('workspace-web-totp-finish'), findsOneWidget);
      expect(workspaceKey('workspace-web-totp-save'), findsNothing);
      await tapWorkspace(t, 'workspace-web-totp-finish');
      expect(api.webTotpDismisses, ['bind-1']);
    });
  }

  for (final (name, size, scale) in const [
    ('窄屏', Size(390, 844), 1.0),
    ('1.3 倍字号', Size(1280, 800), 1.3),
    ('窄屏 + 1.3 倍字号', Size(390, 844), 1.3),
  ]) {
    testWidgets('V-01 $name 不溢出不裁切', (t) async {
      await open(t, bind(crossSite: true), size: size, textScale: scale);
      expect(t.takeException(), isNull);
      final panel = t.getRect(workspaceKey('workspace-web-totp-bind'));
      expect(panel.left, greaterThanOrEqualTo(0));
      expect(panel.top, greaterThanOrEqualTo(0));
      expect(panel.right, lessThanOrEqualTo(size.width));
      expect(panel.bottom, lessThanOrEqualTo(size.height));
    });
  }

  Future<void> mountWithEntry(WidgetTester t) async {
    api.totpReply = (_) => TotpCodeView(
      digits: 6,
      period: 30,
      code: '123456',
      validUntilMs: DateTime.now().millisecondsSinceEpoch + 30000,
    );
    await mountWorkspace(t, api);
    await tapWorkspace(t, 'entry-synthetic');
    expect(api.totpReads, isNotEmpty);
  }

  testWidgets('W-09a 草稿保存后同条目详情立即刷新', (t) async {
    await mountWithEntry(t);
    final before = api.totpReads.length;
    api.saveReply = (_) async => CommandResultView(
      stateSeq: BigInt.zero,
      changed: true,
      events: [
        EventView.save(
          event: SaveEventView.saved(
            entryId: 'synthetic',
            groupId: 'work',
            newlyCreated: false,
            groupChanged: false,
            targetScope: BrowseScopeView(kind: ScopeKindView.all),
            clearSearch: false,
            rememberScope: false,
          ),
        ),
      ],
    );
    await tapWorkspace(t, 'workspace-edit-entry');
    // The save button stays disabled until the draft is dirty.
    await t.enterText(
      find.descendant(
        of: workspaceKey('workspace-draft-title'),
        matching: find.byType(EditableText),
      ),
      '合成修改',
    );
    await t.pumpAndSettle();
    await tapWorkspace(t, 'workspace-draft-save');
    await t.pumpAndSettle();
    expect(api.saved, isNotEmpty);
    expect(api.totpReads.length, greaterThan(before));
    expect(api.totpReads.last, ('fixture-session', 'synthetic'));
  });

  testWidgets('W-09b 网页绑定保存后同条目详情立即刷新', (t) async {
    await mountWithEntry(t);
    final before = api.totpReads.length;
    api.webTotpConfirm = (_) {
      api.webTotpBind = bind(
        phase: const WebTotpBindPhaseView.completed(
          entryId: 'synthetic',
          groupId: 'work',
          filled: true,
        ),
      );
      return CommandResultView(
        stateSeq: BigInt.zero,
        changed: true,
        events: [
          EventView.save(
            event: SaveEventView.webTotpSaved(
              bindId: 'bind-1',
              entryId: 'synthetic',
              groupId: 'work',
            ),
          ),
        ],
      );
    };
    api.webTotpBind = bind();
    // A focus change makes the shell read the pending bind.
    await tapWorkspace(t, 'workspace-search');
    await t.pumpAndSettle();
    await tapWorkspace(t, 'workspace-web-totp-target-synthetic');
    await tapWorkspace(t, 'workspace-web-totp-save');
    await t.pumpAndSettle();
    expect(api.webTotpConfirmations, hasLength(1));
    expect(api.totpReads.length, greaterThan(before));
    expect(api.totpReads.last, ('fixture-session', 'synthetic'));
  });

  testWidgets('W-10 对话框打开时 Rust 投影变化，标题随之更新', (t) async {
    await open(
      t,
      bind(
        phase: const WebTotpBindPhaseView.completed(
          entryId: 'synthetic',
          groupId: 'work',
        ),
      ),
    );
    expect(find.text('已保存并填入验证码'), findsNothing);
    expect(workspaceKey('workspace-web-totp-finish'), findsOneWidget);
    expect(workspaceKey('workspace-web-totp-save'), findsNothing);
    api.webTotpBind = bind(
      phase: const WebTotpBindPhaseView.completed(
        entryId: 'synthetic',
        groupId: 'work',
        filled: true,
      ),
    );
    final host = t.widget<AppShell>(find.byType(AppShell)).host;
    await host.run(
      CommandResultView(stateSeq: BigInt.zero, changed: true, events: []),
    );
    await t.pumpAndSettle();
    expect(find.text('已保存并填入验证码'), findsOneWidget);
  });

  testWidgets('页面无匹配条目时直接显示新建条目输入', (t) async {
    await open(t, bind(entries: const []));
    expect(workspaceKey('workspace-web-totp-title'), findsOneWidget);
    expect(workspaceKey('workspace-web-totp-url'), findsOneWidget);

    await t.enterText(
      find.descendant(
        of: workspaceKey('workspace-web-totp-title'),
        matching: find.byType(EditableText),
      ),
      '合成标题',
    );
    await t.enterText(
      find.descendant(
        of: workspaceKey('workspace-web-totp-username'),
        matching: find.byType(EditableText),
      ),
      'edited@beacon.example',
    );
    await t.pumpAndSettle();
    await tapWorkspace(t, 'workspace-web-totp-save');
    final target = api.webTotpConfirmations.single.target;
    expect(target, isA<WebTotpBindTargetInput_NewLogin>());
    final created = target as WebTotpBindTargetInput_NewLogin;
    final fieldsMatch =
        created.title == '合成标题' &&
        created.username == 'edited@beacon.example' &&
        created.url == 'https://accounts.beacon.example';
    expect(fieldsMatch, isTrue, reason: '新建条目应提交已编辑的标题、用户名和预填网址');
  });

  testWidgets('W-06b saving 阶段 Escape 后面板仍保留', (t) async {
    await open(
      t,
      bind(phase: const WebTotpBindPhaseView.saving()),
      settle: false,
    );
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pump();
    expect(workspaceKey('workspace-web-totp-bind'), findsOneWidget);
    expect(api.webTotpCancels, isEmpty);
    expect(api.webTotpDismisses, isEmpty);
  });

  testWidgets('W-07b readbackUncertain 阶段 Escape 后面板仍保留', (t) async {
    await open(t, bind(phase: const WebTotpBindPhaseView.readbackUncertain()));
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(workspaceKey('workspace-web-totp-bind'), findsOneWidget);
    expect(api.webTotpCancels, isEmpty);
    expect(api.webTotpDismisses, isEmpty);
  });

  testWidgets('W-11 验证码已过期时保存不可用', (t) async {
    await open(t, bind(validForMs: -1000));
    await tapWorkspace(t, 'workspace-web-totp-target-synthetic');
    expect(
      t.widget<KButton>(workspaceKey('workspace-web-totp-save')).onPressed,
      isNull,
    );
    expect(api.webTotpConfirmations, isEmpty);
  });

  testWidgets('W-11 应用离开前台时停止倒计时，回到前台重新读取投影', (t) async {
    await open(t, bind(validForMs: 500));
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    // Rust revoked the bind. An inactive dialog must not read this yet.
    api.webTotpBind = null;
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 700)),
    );
    await t.pump(const Duration(seconds: 2));
    expect(workspaceKey('workspace-web-totp-bind'), findsOneWidget);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pumpAndSettle();
    expect(workspaceKey('workspace-web-totp-bind'), findsNothing);
  });

  testWidgets('W-11 过期时钟到点后重新读取投影，获得新验证码', (t) async {
    await open(t, bind(validForMs: 500));
    expect(
      t.widget<Text>(workspaceKey('workspace-web-totp-code')).data,
      '123 456',
    );
    api.webTotpBind = bind(validForMs: 90000, code: '654321');
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 700)),
    );
    await t.pump(const Duration(seconds: 2));
    expect(
      t.widget<Text>(workspaceKey('workspace-web-totp-code')).data,
      '654 321',
    );
  });

  testWidgets('W-12 保存失败显示弹窗内 KNotice，面板保持待确认并保留输入', (t) async {
    api.webTotpConfirm = (_) => CommandResultView(
      stateSeq: BigInt.zero,
      changed: false,
      events: [
        EventView.save(
          event: SaveEventView.failed(issue: DraftSaveIssueView.conflict),
        ),
      ],
    );
    await open(t, bind(entries: const []));
    await t.enterText(
      find.descendant(
        of: workspaceKey('workspace-web-totp-title'),
        matching: find.byType(EditableText),
      ),
      '合成失败标题',
    );
    await t.pumpAndSettle();
    await tapWorkspace(t, 'workspace-web-totp-save');
    await t.pump();
    expect(api.webTotpConfirmations, hasLength(1));
    expect(find.byType(KStatusToast), findsNothing);
    expect(workspaceKey('workspace-web-totp-inline-error'), findsOneWidget);
    expect(
      t.widget<KNotice>(workspaceKey('workspace-web-totp-inline-error')).tone,
      KNoticeTone.error,
    );
    expect(workspaceKey('workspace-web-totp-bind'), findsOneWidget);
    expect(workspaceKey('workspace-web-totp-save'), findsOneWidget);
    final field = t.widget<EditableText>(
      find.descendant(
        of: workspaceKey('workspace-web-totp-title'),
        matching: find.byType(EditableText),
      ),
    );
    expect(field.controller.text, '合成失败标题');
    expect(api.webTotpDismisses, isEmpty);
  });

  testWidgets('W-06c pendingConfirm 阶段 Escape 只提交一次取消', (t) async {
    await open(t, bind());
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(api.webTotpCancels, ['bind-1']);
  });

  testWidgets('AppShell 无关 MediaQuery 重建不重复调度 bind，关闭生成器后仍呈现待绑定', (t) async {
    t.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(1280, 800);
    addTearDown(t.view.reset);
    api.recent = const [
      VaultSummary(
        sourceKind: VaultSourceKindView.local,
        id: 'workspace-a',
        displayName: '个人密码库',
        fileName: 'workspace.kdbx',
        directory: '/synthetic',
        kdbxMinor: 1,
        readOnly: false,
        canRevealInFileManager: true,
      ),
    ];
    api
      ..startup = 'workspace-a'
      ..phase = AccessPhase.unlocked;
    t.binding.defaultBinaryMessenger.setMockStreamHandler(
      const EventChannel('keeva/ui/events'),
      MockStreamHandler.inline(onListen: (_, _) {}),
    );
    const platform = PlatformChannel();
    final host = EffectHost(platform, observeSystemEvents: false);
    addTearDown(host.dispose);
    final scale = ValueNotifier<double>(1.0);
    addTearDown(scale.dispose);

    await t.pumpWidget(
      MaterialApp(
        theme: keevaTheme(brightness: Brightness.light)
            .copyWith(platform: TargetPlatform.macOS),
        builder: (context, child) => ValueListenableBuilder<double>(
          valueListenable: scale,
          builder: (context, factor, _) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(factor)),
            child: child!,
          ),
        ),
        home: AppShell(host: host, platform: platform),
      ),
    );
    await t.pumpAndSettle();

    // Open standalone password generator (ModalRoute.isCurrent remains true, canRequestClose=false).
    await tapWorkspace(t, 'workspace-generator');
    expect(workspaceKey('generator-close'), findsOneWidget);

    api.webTotpBind = bind();
    await host.notifyChanged();
    await t.pumpAndSettle();
    expect(workspaceKey('workspace-web-totp-bind'), findsNothing);
    final readsBeforeUnrelatedBuilds = api.bindReads;

    // Unrelated window size tweaks (while still wide, generator still open,
    // ModalRoute.isCurrent still true) trigger AppShell.build via MediaQuery.sizeOf,
    // and must NOT re-trigger _bind.schedule() from build().
    for (final width in [1281.0, 1282.0, 1283.0, 1284.0]) {
      t.view.physicalSize = Size(width, 800);
      await t.pump();
    }
    expect(api.bindReads, readsBeforeUnrelatedBuilds);

    // Closing the generator notifies AppShellCoordinator -> presents the pending bind.
    await tapWorkspace(t, 'generator-close');
    expect(workspaceKey('workspace-web-totp-bind'), findsOneWidget);
  });
}
