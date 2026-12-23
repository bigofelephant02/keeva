import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart'
    show EventChannel, MethodCall, MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/host/effect_host.dart';
import 'package:keeva/pages/app_shell.dart';
import 'package:keeva/pages/app_shell_feedback.dart';
import 'package:keeva/pages/native_menu.dart';
import 'package:keeva/pages/web_totp_bind.dart';
import 'package:keeva/platform/platform_channel.dart';
import 'package:keeva/src/rust/api/access.dart';
import 'package:keeva/src/rust/api/autofill.dart';
import 'package:keeva/src/rust/api/menu.dart';
import 'package:keeva/src/rust/api/passkey.dart';
import 'package:keeva/src/rust/api/remote.dart';
import 'package:keeva/src/rust/api/session_views.dart';
import 'package:keeva/src/rust/api/ui.dart';
import 'package:keeva/src/rust/frb_generated.dart';
import 'package:keeva/theme/theme.dart';
import 'package:keeva/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

class _WaveE1MenuBindFixture implements RustLibApi {
  static final _unchanged = CommandResultView(
    stateSeq: BigInt.zero,
    changed: false,
    events: [],
  );

  List<BoundMenuItemView> menuItems = const [];
  final Map<String, MenuResultView Function()> menuResults = {};
  WebTotpBindView? webTotpBind;
  final List<WebTotpBindConfirmInput> preflightInputs = [];
  bool preflightCanSave = false;

  void reset() {
    menuItems = const [];
    menuResults.clear();
    webTotpBind = null;
    preflightInputs.clear();
    preflightCanSave = false;
  }

  @override
  AccessView crateApiAccessAccessView() => const AccessView(
    phase: AccessPhase.welcome,
    recent: [],
    actions: [],
    autoQuickUnlockReady: false,
  );

  @override
  List<ConnectionSummaryView> crateApiRemoteListConnections() => const [];

  @override
  AutofillView crateApiAutofillAutofillView() => const AutofillView(
    enabled: false,
    listening: false,
    busy: false,
    clientIds: [],
  );

  @override
  MenuSnapshotView crateApiMenuMenuSnapshot({
    required MenuContextView context,
  }) => MenuSnapshotView(items: menuItems, result: _unchanged);

  @override
  MenuResultView crateApiMenuMenuExecute({
    required String reference,
    required MenuContextView context,
  }) => menuResults[reference]?.call() ?? MenuResultView(result: _unchanged);

  @override
  WebPasskeyCreateView? crateApiPasskeyAutofillWebPasskeyCreateView() => null;

  @override
  WebTotpBindView? crateApiAutofillAutofillWebTotpBindView() => webTotpBind;

  @override
  bool crateApiAutofillAutofillCanSaveWebTotpBind({
    required WebTotpBindConfirmInput input,
  }) {
    preflightInputs.add(input);
    return preflightCanSave;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final api = _WaveE1MenuBindFixture();
  RustLib.initMock(api: api);

  setUp(() {
    api.reset();
  });

  group('NativeMenuHost FRB migration', () {
    test(
      'menuCommandActionId & menuCommandForActionId round-trip typed commands',
      () {
        expect(
          menuCommandActionId(MenuItemActionView.appSettings),
          'appSettings',
        );
        expect(
          menuCommandForActionId('appSettings'),
          MenuItemActionView.appSettings,
        );
        expect(menuCommandActionId(MenuItemActionView.lock), isNull);
        expect(menuCommandActionId(MenuItemActionView.quit), isNull);
        expect(menuCommandActionId(MenuItemActionView.openMain), isNull);
      },
    );

    testWidgets(
      'MenuResult.command dispatches typed commands and ignores Core-handled Lock/Quit',
      (t) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        const channel = MethodChannel('keeva/ui');
        const eventsChannel = EventChannel('keeva/ui/events');
        late MockStreamHandlerEventSink events;
        final calls = <MethodCall>[];
        final messenger = t.binding.defaultBinaryMessenger;
        messenger.setMockStreamHandler(
          eventsChannel,
          MockStreamHandler.inline(
            onListen: (_, sink) {
              events = sink;
            },
          ),
        );
        messenger.setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return null;
        });
        addTearDown(() {
          messenger.setMockStreamHandler(eventsChannel, null);
          messenger.setMockMethodCallHandler(channel, null);
        });

        api.menuItems = const [
          BoundMenuItemView(
            visible: true,
            id: 'appSettings',
            action: MenuItemActionView.appSettings,
            enabled: true,
            reference: 'R-settings',
          ),
          BoundMenuItemView(
            visible: true,
            id: 'lock',
            action: MenuItemActionView.lock,
            enabled: true,
            reference: 'R-lock',
          ),
        ];
        api.menuResults['R-settings'] = () => MenuResultView(
          command: MenuItemActionView.appSettings,
          result: CommandResultView(
            stateSeq: BigInt.zero,
            changed: false,
            events: [],
          ),
        );
        api.menuResults['R-lock'] = () => MenuResultView(
          command: MenuItemActionView.lock,
          result: CommandResultView(
            stateSeq: BigInt.zero,
            changed: false,
            events: [],
          ),
        );

        final host = EffectHost(
          const PlatformChannel(),
          observeSystemEvents: false,
        );
        addTearDown(host.dispose);
        final received = <MenuItemActionView>[];

        await t.pumpWidget(
          MaterialApp(
            theme: keevaTheme(brightness: Brightness.light),
            home: Scaffold(
              body: NativeMenuHost(
                host: host,
                platform: const PlatformChannel(),
                contextForMenu: () => const NativeMenuContext(window: 'main'),
                onCommand: (cmd) async => received.add(cmd),
                child: const SizedBox.expand(),
              ),
            ),
          ),
        );
        await t.pump();

        final menuCalls = calls
            .where((c) => c.method == 'setMenuItems')
            .toList();
        expect(menuCalls, hasLength(1));
        expect(menuCalls.single.arguments, {
          'items': [
            {
              'id': 'appSettings',
              'enabled': true,
              'visible': true,
              'reference': 'R-settings',
            },
            {
              'id': 'lock',
              'enabled': true,
              'visible': true,
              'reference': 'R-lock',
            },
          ],
        });

        events.success({'event': 'menuSelected', 'item': 'R-settings'});
        await t.pumpAndSettle();
        expect(received, [MenuItemActionView.appSettings]);

        events.success({'event': 'menuSelected', 'item': 'R-lock'});
        await t.pumpAndSettle();
        expect(received, [MenuItemActionView.appSettings]);
      },
    );
  });

  group('AppShell openWindow presentation & dispose safety', () {
    testWidgets(
      'openWindow includes KWindow settings dimensions and KColors surface ARGB',
      (t) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        const channel = MethodChannel('keeva/ui');
        const eventsChannel = EventChannel('keeva/ui/events');
        late MockStreamHandlerEventSink events;
        final calls = <MethodCall>[];
        final messenger = t.binding.defaultBinaryMessenger;
        messenger.setMockStreamHandler(
          eventsChannel,
          MockStreamHandler.inline(
            onListen: (_, sink) {
              events = sink;
            },
          ),
        );
        messenger.setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return null;
        });
        addTearDown(() {
          messenger.setMockStreamHandler(eventsChannel, null);
          messenger.setMockMethodCallHandler(channel, null);
        });

        api.menuItems = const [
          BoundMenuItemView(
            visible: true,
            id: 'appSettings',
            action: MenuItemActionView.appSettings,
            enabled: true,
            reference: 'R-open-settings',
          ),
        ];
        api.menuResults['R-open-settings'] = () => MenuResultView(
          command: MenuItemActionView.appSettings,
          result: CommandResultView(
            stateSeq: BigInt.zero,
            changed: false,
            events: [],
          ),
        );

        final host = EffectHost(
          const PlatformChannel(),
          observeSystemEvents: false,
        );
        addTearDown(host.dispose);
        final theme = keevaTheme(brightness: Brightness.light);
        final expectedBg = theme
            .extension<KeevaTokens>()!
            .colors
            .surface
            .toARGB32();

        await t.pumpWidget(
          MaterialApp(
            theme: theme,
            home: AppShell(host: host, platform: const PlatformChannel()),
          ),
        );
        await t.pumpAndSettle();

        events.success({'event': 'menuSelected', 'item': 'R-open-settings'});
        await t.pumpAndSettle();

        final openCall = calls.singleWhere((c) => c.method == 'openWindow');
        expect(openCall.arguments, {
          'main': 'settingsMain',
          'id': 'settings',
          'title': '设置',
          'initialWidth': KWindow.settingsWidth,
          'initialHeight': KWindow.settingsHeight,
          'minWidth': KWindow.settingsMinWidth,
          'minHeight': KWindow.settingsMinHeight,
          'backgroundArgb': expectedBg,
        });
      },
    );
  });

  group('WebTotpBindDialog Core preflight + detached Navigator safety', () {
    testWidgets(
      'save button uses view.canSave and autofillCanSaveWebTotpBind without UI rule overrides',
      (t) async {
        final host = EffectHost(
          const PlatformChannel(),
          observeSystemEvents: false,
        );
        addTearDown(host.dispose);

        const view = WebTotpBindView(
          bindId: 'bind-e1',
          requestId: 'req-e1',
          session: 'sess-e1',
          pageUrl: 'https://example.invalid/totp',
          topOrigin: 'https://example.invalid',
          frameOrigin: 'https://example.invalid',
          crossSiteIframe: false,
          issuer: 'Example',
          account: 'alice@example.invalid',
          digits: 6,
          period: 30,
          currentCode: '123456',
          validUntilMs: null,
          prefillTitle: '',
          prefillUsername: 'alice@example.invalid',
          prefillUrl: '',
          entries: [],
          phase: WebTotpBindPhaseView.pendingConfirm(),
          canSave: true,
        );
        api.webTotpBind = view;
        api.preflightCanSave = true;

        await t.pumpWidget(
          MaterialApp(
            theme: keevaTheme(brightness: Brightness.light),
            home: Scaffold(
              body: WebTotpBindDialog(
                initial: view,
                host: host,
                onClose: () {},
              ),
            ),
          ),
        );
        await t.pump();

        expect(api.preflightInputs, isNotEmpty);
        expect(
          t
              .widget<KButton>(find.byKey(const Key('workspace-web-totp-save')))
              .onPressed,
          isNotNull,
        );

        api.preflightCanSave = false;
        await t.enterText(
          find.byKey(const Key('workspace-web-totp-title')),
          'My Login',
        );
        await t.pump();
        expect(
          t
              .widget<KButton>(find.byKey(const Key('workspace-web-totp-save')))
              .onPressed,
          isNull,
        );
      },
    );

    testWidgets(
      'editing username in WebTotpTargetDetails triggers Core canSave re-evaluation',
      (t) async {
        final host = EffectHost(
          const PlatformChannel(),
          observeSystemEvents: false,
        );
        addTearDown(host.dispose);

        const view = WebTotpBindView(
          bindId: 'bind-user-e1',
          requestId: 'req-user-e1',
          session: 'sess-user-e1',
          pageUrl: 'https://example.invalid/totp',
          topOrigin: 'https://example.invalid',
          frameOrigin: 'https://example.invalid',
          crossSiteIframe: false,
          issuer: 'Example',
          account: 'alice@example.invalid',
          digits: 6,
          period: 30,
          currentCode: '123456',
          validUntilMs: null,
          prefillTitle: 'Example',
          prefillUsername: '',
          prefillUrl: 'https://example.invalid/totp',
          entries: [],
          phase: WebTotpBindPhaseView.pendingConfirm(),
          canSave: true,
        );
        api.webTotpBind = view;
        api.preflightCanSave = false;

        await t.pumpWidget(
          MaterialApp(
            theme: keevaTheme(brightness: Brightness.light),
            home: Scaffold(
              body: WebTotpBindDialog(
                initial: view,
                host: host,
                onClose: () {},
              ),
            ),
          ),
        );
        await t.pump();
        expect(
          t
              .widget<KButton>(find.byKey(const Key('workspace-web-totp-save')))
              .onPressed,
          isNull,
        );

        final countBefore = api.preflightInputs.length;
        api.preflightCanSave = true;
        await t.enterText(
          find.byKey(const Key('workspace-web-totp-username')),
          'bob@example.invalid',
        );
        await t.pump();

        expect(api.preflightInputs.length, greaterThan(countBefore));
        expect(
          api.preflightInputs.last.target,
          const WebTotpBindTargetInput.newLogin(
            title: 'Example',
            username: 'bob@example.invalid',
            url: 'https://example.invalid/totp',
          ),
        );
        expect(
          t
              .widget<KButton>(find.byKey(const Key('workspace-web-totp-save')))
              .onPressed,
          isNotNull,
        );
      },
    );

    testWidgets(
      'WebTotpBindPresenter dispose cleans up safely when Navigator is already detached',
      (t) async {
        final host = EffectHost(
          const PlatformChannel(),
          observeSystemEvents: false,
        );
        addTearDown(host.dispose);

        const view = WebTotpBindView(
          bindId: 'bind-detach',
          requestId: 'req-detach',
          session: 'sess-detach',
          pageUrl: 'https://example.invalid/totp',
          topOrigin: 'https://example.invalid',
          frameOrigin: 'https://example.invalid',
          crossSiteIframe: false,
          issuer: 'Example',
          account: 'alice@example.invalid',
          digits: 6,
          period: 30,
          currentCode: '123456',
          validUntilMs: null,
          prefillTitle: 'Example',
          prefillUsername: 'alice@example.invalid',
          prefillUrl: 'https://example.invalid/totp',
          entries: [],
          phase: WebTotpBindPhaseView.pendingConfirm(),
          canSave: true,
        );

        BuildContext? captured;
        final presenter = WebTotpBindPresenter(
          host: host,
          contextGetter: () => captured,
          canPresent: () => true,
          readBind: () => view,
        );

        await t.pumpWidget(
          MaterialApp(
            theme: keevaTheme(brightness: Brightness.light),
            home: Builder(
              builder: (context) {
                captured = context;
                return const SizedBox.shrink();
              },
            ),
          ),
        );
        presenter.schedule();
        await t.pumpAndSettle();
        expect(find.byType(WebTotpBindDialog), findsOneWidget);

        await t.pumpWidget(const SizedBox.shrink());
        presenter.dispose();
        await t.pump();
        expect(t.takeException(), isNull);
      },
    );
  });

  group('showShellEventToast ConnectionFailed vs RemoteBrowseFailed', () {
    testWidgets(
      'ConnectionFailed network/auth shows error toast only when !remoteTaskOpen; RemoteBrowseFailed keeps suppression',
      (t) async {
        late BuildContext captured;
        await t.pumpWidget(
          MaterialApp(
            theme: keevaTheme(brightness: Brightness.light),
            home: Scaffold(
              body: Builder(
                builder: (context) {
                  captured = context;
                  return const SizedBox.shrink();
                },
              ),
            ),
          ),
        );

        for (final error in const [
          RemoteErrorView.networkUnavailable,
          RemoteErrorView.authExpired,
        ]) {
          showShellEventToast(
            captured,
            EventView.connectionFailed(error: error),
            remoteTaskOpen: true,
            showCopyToast: false,
          );
          await t.pump();
          expect(find.byType(KStatusToast), findsNothing);

          showShellEventToast(
            captured,
            EventView.connectionFailed(error: error),
            remoteTaskOpen: false,
            showCopyToast: false,
          );
          await t.pump();
          final toast = t.widget<KStatusToast>(find.byType(KStatusToast));
          expect(toast.tone, KToastTone.error);
          expect(toast.message, remoteErrorText(error));
          KStatusToast.dismiss(captured);
          await t.pump();
        }

        for (final error in const [
          RemoteErrorView.networkUnavailable,
          RemoteErrorView.authExpired,
        ]) {
          showShellEventToast(
            captured,
            EventView.remoteBrowseFailed(error: error),
            remoteTaskOpen: false,
            showCopyToast: false,
          );
          await t.pump();
          expect(find.byType(KStatusToast), findsNothing);
        }

        showShellEventToast(
          captured,
          const EventView.remoteBrowseFailed(error: RemoteErrorView.tooLarge),
          remoteTaskOpen: true,
          showCopyToast: false,
        );
        await t.pump();
        expect(find.byType(KStatusToast), findsNothing);

        showShellEventToast(
          captured,
          const EventView.remoteBrowseFailed(error: RemoteErrorView.tooLarge),
          remoteTaskOpen: false,
          showCopyToast: false,
        );
        await t.pump();
        final browseToast = t.widget<KStatusToast>(find.byType(KStatusToast));
        expect(browseToast.tone, KToastTone.error);
        expect(browseToast.message, remoteErrorText(RemoteErrorView.tooLarge));
        KStatusToast.dismiss(captured);
        await t.pump();
      },
    );
  });
}
