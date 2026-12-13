import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart' show EventChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/host/effect_host.dart';
import 'package:keelune/pages/app_settings.dart';
import 'package:keelune/pages/autofill_picker.dart';
import 'package:keelune/pages/create_vault.dart';
import 'package:keelune/pages/unlock_page.dart';
import 'package:keelune/pages/workspace_view.dart';
import 'package:keelune/platform/android_fill_bridge.dart';
import 'package:keelune/platform/platform_channel.dart';
import 'package:keelune/src/rust/api/access.dart';
import 'package:keelune/src/rust/api/autofill.dart';
import 'package:keelune/src/rust/api/remote.dart';
import 'package:keelune/src/rust/api/workspace.dart';
import 'package:keelune/src/rust/api/workspace_save.dart';
import 'package:keelune/src/rust/frb_generated.dart';
import 'package:keelune/theme/theme.dart';
import 'package:keelune/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

import 'support/draft_fixture.dart';

enum _Page {
  unlock,
  create,
  workspace,
  workspaceBlocked,
  workspaceOffline,
  settings,
  autofill,
}

class _Viewport {
  const _Viewport(
    this.name,
    this.size, {
    this.platform = TargetPlatform.windows,
    this.topInset = 32,
    this.padding = FakeViewPadding.zero,
    this.viewInsets = FakeViewPadding.zero,
    this.settingsSize,
  });

  final String name;
  final Size size;
  final TargetPlatform platform;
  final double topInset;
  final FakeViewPadding padding;
  final FakeViewPadding viewInsets;
  final Size? settingsSize;
}

const _viewports = [
  _Viewport('fractional tiny', Size(220.7, 18.7)),
  _Viewport(
    'touch short',
    Size(390, 120),
    platform: TargetPlatform.android,
    topInset: 0,
    padding: FakeViewPadding(top: 24, bottom: 16),
  ),
  _Viewport(
    'touch IME',
    Size(390, 120),
    platform: TargetPlatform.android,
    topInset: 0,
    padding: FakeViewPadding(top: 24),
    viewInsets: FakeViewPadding(bottom: 60),
  ),
  _Viewport(
    'compact normal',
    Size(320, 480),
    platform: TargetPlatform.android,
    topInset: 0,
    padding: FakeViewPadding(top: 24, bottom: 16),
  ),
  _Viewport('desktop normal', Size(700, 600), settingsSize: Size(640, 460)),
];

const _vault = VaultSummary(
  sourceKind: VaultSourceKindView.local,
  id: 'layout-fixture',
  displayName: 'Synthetic Vault',
  fileName: 'synthetic.kdbx',
  directory: '/synthetic',
  readOnly: false,
  canRevealInFileManager: false,
);

Future<void> _mount(
  WidgetTester tester,
  WorkspaceDraftFixture api,
  _Page page,
  _Viewport viewport,
  double textScale,
) async {
  debugDefaultTargetPlatformOverride = viewport.platform;
  addTearDown(() => debugDefaultTargetPlatformOverride = null);
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = page == _Page.settings
        ? viewport.settingsSize ?? viewport.size
        : viewport.size
    ..padding = viewport.padding
    ..viewInsets = viewport.viewInsets;
  addTearDown(tester.view.reset);
  api.resetDraft();
  api
    ..recent = const [_vault]
    ..target = _vault
    ..startup = _vault.id
    ..biometric = null
    ..issue = null
    ..saveBlock = page == _Page.workspaceBlocked
        ? SaveBlockKindView.externalModification
        : null
    ..workspaceWriteRestriction = page == _Page.workspaceOffline
        ? WriteRestrictionView.offlineCache
        : null
    ..phase =
        page == _Page.workspace ||
            page == _Page.workspaceBlocked ||
            page == _Page.workspaceOffline ||
            page == _Page.autofill
        ? AccessPhase.unlocked
        : AccessPhase.locked
    ..onSystemAutofillQuery = (_) =>
        const SystemAutofillQueryResultView.candidates(
          targetLabel: 'example.invalid',
          showAppSearch: true,
          items: [
            SystemAutofillCandidateView(
              entryToken: 'synthetic-candidate',
              title: 'Synthetic Login',
              username: 'synthetic-user',
              primaryDisplay: 'Synthetic Login',
              secondaryDisplay: 'synthetic-user',
              hasTotp: false,
              matchLevel: SystemAutofillMatchLevelView.host,
              requiresConfirmation: false,
            ),
          ],
        );
  tester.binding.defaultBinaryMessenger.setMockStreamHandler(
    const EventChannel('keelune/platform/events'),
    MockStreamHandler.inline(onListen: (_, _) {}),
  );
  const platform = PlatformChannel();
  final host = EffectHost(platform, observeSystemEvents: false);
  addTearDown(host.dispose);
  final child = switch (page) {
    _Page.unlock => UnlockPage(
      view: api.crateApiAccessAccessView(),
      onIntent: (_) {},
      onCreate: () {},
    ),
    _Page.create => CreateVaultForm(onCancel: () {}),
    _Page.workspace || _Page.workspaceBlocked || _Page.workspaceOffline =>
      Workspace(host: host, target: _vault, onLock: () {}),
    _Page.settings => AppSettingsPage(host: host),
    _Page.autofill => AutofillFlowPage(
      host: host,
      bridge: const AndroidFillBridge(),
      request: const PendingSystemFillRequest(
        mode: 'autofill',
        appId: 'com.android.chrome',
        webDomain: 'example.invalid',
        webScheme: 'https',
        webOriginVerifiedByOs: false,
        fieldSet: SystemAutofillFieldSetView.usernamePassword,
        requireUsernameAndPassword: false,
        targetLabel: 'example.invalid',
      ),
      clock: () => BigInt.one,
    ),
  };
  await tester.pumpWidget(
    MaterialApp(
      theme: keeluneTheme(brightness: Brightness.light)
          .copyWith(platform: viewport.platform),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: KWindowChrome.host(
          insets: WindowInsets(
            topInset: viewport.topInset,
            extendsIntoTitlebar: viewport.topInset > 0,
            controlRects: const [],
          ),
          child: KFocusVisibility(child: child!),
        ),
      ),
      home: Scaffold(body: child),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  final api = WorkspaceDraftFixture();
  RustLib.initMock(api: api);

  for (final page in _Page.values) {
    final viewports = [
      ..._viewports,
      if (page == _Page.settings) const _Viewport('wide tiny', Size(640, 18.7)),
    ];
    for (final viewport in viewports) {
      for (final textScale in [1.0, 1.3]) {
        testWidgets('${page.name} ${viewport.name} scale $textScale', (
          tester,
        ) async {
          await _mount(tester, api, page, viewport, textScale);
          expect(
            tester.takeException(),
            isNull,
            reason: '${page.name} must not overflow its available viewport',
          );
          if (viewport.name.endsWith('normal')) {
            final control = find.byKey(
              Key(switch (page) {
                _Page.unlock => 'unlock',
                _Page.create => 'create-submit',
                _Page.workspace ||
                _Page.workspaceBlocked ||
                _Page.workspaceOffline => 'workspace-search',
                _Page.settings => 'settings-category-appearance',
                _Page.autofill => 'autofill-search',
              }),
            );
            expect(control, findsOneWidget);
            await tester.ensureVisible(control);
            await tester.pumpAndSettle();
            expect(control.hitTestable(), findsOneWidget);
            expect(tester.takeException(), isNull);
          }
        });
      }
    }
  }
}
