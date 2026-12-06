// Web TOTP bind panel. Rust owns phase, match level and gate rules.
// These tests cover only what Flutter owns: which actions the projection
// enables, which intent the user submits, and layout at narrow width and 1.3x text.
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show PlatformInt64Util;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/pages/app_shell.dart';
import 'package:keelune/src/rust/api/autofill.dart';
import 'package:keelune/src/rust/api/session.dart';
import 'package:keelune/src/rust/api/totp.dart';
import 'package:keelune/src/rust/api/workspace_save.dart';
import 'package:keelune/src/rust/frb_generated.dart';
import 'package:keelune/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

import 'support/draft_fixture.dart';
import 'support/workspace_harness.dart';

WebTotpBindView bind({
  WebTotpBindPhaseView phase = const WebTotpBindPhaseView.pendingConfirm(),
  bool crossSite = false,
  List<WebTotpBindEntryView>? entries,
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
  currentCode: '123456',
  validUntilMs: PlatformInt64Util.from(
    DateTime.now().millisecondsSinceEpoch + 60000,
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
);

void main() {
  final api = WorkspaceDraftFixture();
  RustLib.initMock(api: api);
  setUp(api.resetDraft);

  Future<void> open(
    WidgetTester t,
    WebTotpBindView view, {
    Size size = const Size(1280, 800),
    double textScale = 1,
  }) async {
    api.webTotpBind = view;
    await mountWorkspace(t, api, size: size, textScale: textScale);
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
    await open(t, bind(phase: const WebTotpBindPhaseView.saving()));
    expect(workspaceKey('workspace-web-totp-save'), findsNothing);
    expect(workspaceKey('workspace-web-totp-cancel'), findsNothing);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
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
    api.saveReply = (_) async => const ReplyView(
      changed: true,
      effects: [],
      events: [
        EventView.save(
          event: SaveEventView.saved(entryId: 'synthetic', groupId: 'work'),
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
      return const ReplyView(
        changed: true,
        effects: [],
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
    await host.run(const ReplyView(changed: true, effects: [], events: []));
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
}
