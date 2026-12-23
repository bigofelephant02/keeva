import 'dart:async';

import 'package:flutter/services.dart' show MissingPluginException;
import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/host/effect_host.dart';
import 'package:keeva/pages/app_shell.dart';
import 'package:keeva/pages/autofill_picker.dart';
import 'package:keeva/pages/unlock_page.dart';
import 'package:keeva/platform/android_fill_bridge.dart';
import 'package:keeva/platform/platform_channel.dart';
import 'package:keeva/src/rust/api/access.dart';
import 'package:keeva/src/rust/api/remote.dart' show VaultSourceKindView;
import 'package:keeva/src/rust/api/session_views.dart';
import 'package:keeva/src/rust/frb_generated.dart';
import 'package:keeva/theme/theme.dart';
import 'package:material_ui/material_ui.dart';

import 'support/access_fixture.dart';

const _vault = VaultSummary(
  id: 'synthetic-vault',
  sourceKind: VaultSourceKindView.local,
  fileName: 'synthetic.kdbx',
  directory: '/synthetic',
  readOnly: false,
  canRevealInFileManager: false,
);

AccessView _lockedView({
  required bool autoQuickUnlockReady,
  bool quickEnabled = true,
}) => AccessView(
  biometric: BiometricMethod.windowsHello,
  phase: AccessPhase.locked,
  target: _vault,
  recent: const [_vault],
  actions: [
    const AccessAction(kind: AccessIntentKind.openFile, enabled: true),
    const AccessAction(
      kind: AccessIntentKind.unlockWithPassword,
      id: 'synthetic-vault',
      enabled: true,
    ),
    AccessAction(
      kind: AccessIntentKind.quickUnlock,
      id: 'synthetic-vault',
      enabled: quickEnabled,
    ),
  ],
  autoQuickUnlockReady: autoQuickUnlockReady,
);

class _FakePlatform extends PlatformChannel {
  _FakePlatform({this.notifyGate});

  Completer<void>? notifyGate;
  int notifyCalls = 0;

  @override
  Stream<String> systemEvents() => const Stream.empty();

  @override
  Stream<LocalIpcEvent> localIpcEvents() => const Stream.empty();

  @override
  Stream<DroppedFile> fileDrops() => const Stream.empty();

  @override
  Stream<void> stateChanges() => const Stream.empty();

  @override
  Future<void> notifyStateChanged() async {
    notifyCalls++;
    final gate = notifyGate;
    if (gate != null) await gate.future;
  }

  @override
  Future<void> setMenuItems(
    Map<String, bool> items, {
    Map<String, String> references = const {},
    Map<String, bool> visibility = const {},
  }) async {}

  @override
  Future<void> setStatusItem(Map<String, Object?>? item) async {}

  @override
  Future<void> activateWindow() async {}

  @override
  Future<void> hideWindow() async {}

  @override
  Future<void> requestApplicationTermination() async {}

  @override
  Future<void> setSecureInputActive(bool active) async {}

  @override
  Future<void> closeWindow() async {
    throw MissingPluginException('unused in test');
  }
}

class _FakeAndroidFillBridge extends AndroidFillBridge {
  int cancelCalls = 0;

  @override
  Future<void> cancelFill() async {
    cancelCalls++;
  }
}

PendingSystemFillRequest _fillRequest(String label) => PendingSystemFillRequest(
  mode: 'credential_auth',
  targetLabel: label,
  webDomain: 'synthetic.example',
);

Widget _app(Widget child, {TargetPlatform platform = TargetPlatform.windows}) =>
    MaterialApp(
      theme: keevaTheme(brightness: Brightness.light)
          .copyWith(platform: platform),
      home: Scaffold(body: child),
    );

Future<void> _pumpFrames(WidgetTester tester, [int count = 3]) async {
  for (var i = 0; i < count; i++) {
    await tester.pump();
  }
}

void main() {
  group('UnlockPage auto quick unlock presentation boundary', () {
    testWidgets(
      'triggers only when autoQuickUnlockReady is true and intro is done',
      (tester) async {
        final attempts = <UnlockPresentationView>[];
        var inputs = 0;
        final ready = ValueNotifier<bool>(false);
        addTearDown(ready.dispose);

        await tester.pumpWidget(
          _app(
            ValueListenableBuilder<bool>(
              valueListenable: ready,
              builder: (_, isReady, _) => UnlockPage(
                view: _lockedView(autoQuickUnlockReady: isReady),
                onIntent: (_) {},
                onCreate: () {},
                onTryAutoQuickUnlock: (presentation) async {
                  attempts.add(presentation);
                },
                onAutoQuickUnlockInput: () => inputs++,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(attempts, isEmpty);

        ready.value = true;
        await _pumpFrames(tester);
        expect(attempts, const [
          UnlockPresentationView(
            introDone: true,
            pageUnobstructed: true,
            hasPasswordDraft: false,
          ),
        ]);
        expect(inputs, 0);
      },
    );

    testWidgets(
      'reports password input and draft / obstruction facts cleanly',
      (tester) async {
        final attempts = <UnlockPresentationView>[];
        var inputs = 0;
        var unobstructed = false;

        await tester.pumpWidget(
          _app(
            UnlockPage(
              view: _lockedView(autoQuickUnlockReady: true),
              onIntent: (_) {},
              onCreate: () {},
              isAutoQuickUnlockUnobstructed: () => unobstructed,
              onTryAutoQuickUnlock: (presentation) async {
                attempts.add(presentation);
              },
              onAutoQuickUnlockInput: () => inputs++,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(attempts, const [
          UnlockPresentationView(
            introDone: true,
            pageUnobstructed: false,
            hasPasswordDraft: false,
          ),
        ]);

        await tester.enterText(find.byKey(const Key('password')), 'draft-pw');
        await _pumpFrames(tester);
        expect(inputs, greaterThanOrEqualTo(1));
      },
    );
  });

  group('AppShell and AutofillFlowPage boundary reporting', () {
    final api = AccessFixture();

    setUpAll(() {
      RustLib.initMock(api: api);
    });

    setUp(() {
      api
        ..phase = AccessPhase.locked
        ..target = _vault
        ..recent = const [_vault]
        ..biometric = BiometricMethod.windowsHello
        ..quick = true
        ..autoQuickUnlockReady = false
        ..visibilityReports.clear()
        ..autoQuickUnlockInputReports = 0
        ..autoQuickUnlockAutofillArms = 0
        ..autoQuickUnlockTries.clear();
    });

    testWidgets('AppShell forwards lifecycle visibility transitions to Rust', (
      tester,
    ) async {
      final platform = _FakePlatform();
      final host = EffectHost(platform, observeSystemEvents: false);
      addTearDown(host.dispose);

      await tester.pumpWidget(_app(AppShell(host: host, platform: platform)));
      await tester.pumpAndSettle();

      for (final state in const [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.detached,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await _pumpFrames(tester);

      expect(api.visibilityReports.map((entry) => entry.$1).toList(), const [
        WindowVisibilityView.inactive,
        WindowVisibilityView.hidden,
        WindowVisibilityView.hidden,
        WindowVisibilityView.hidden,
        WindowVisibilityView.inactive,
        WindowVisibilityView.foreground,
        WindowVisibilityView.inactive,
        WindowVisibilityView.hidden,
        WindowVisibilityView.hidden,
        WindowVisibilityView.detached,
      ]);
      expect(api.autoQuickUnlockTries, isEmpty);
    });

    testWidgets(
      'AutofillFlowPage respects manual lock readiness, arms on new request, and reports cancel input',
      (tester) async {
        final platform = _FakePlatform();
        final host = EffectHost(platform, observeSystemEvents: false);
        addTearDown(host.dispose);
        final bridge = _FakeAndroidFillBridge();
        final request = ValueNotifier<PendingSystemFillRequest>(
          _fillRequest('app-one.example'),
        );
        addTearDown(request.dispose);

        await tester.pumpWidget(
          _app(
            ValueListenableBuilder<PendingSystemFillRequest>(
              valueListenable: request,
              builder: (_, req, _) =>
                  AutofillFlowPage(host: host, bridge: bridge, request: req),
            ),
            platform: TargetPlatform.android,
          ),
        );
        await tester.pumpAndSettle();

        // After a manual lock Rust leaves autoQuickUnlockReady=false, so autofill must not auto-prompt.
        await host.run(
          const ReplyView(
            changed: true,
            effects: [],
            events: [EventView.locked(reason: LockReasonView.manual)],
          ),
        );
        await _pumpFrames(tester);
        expect(api.autoQuickUnlockTries, isEmpty);

        // A new locked autofill request explicitly asks Rust to arm.
        request.value = _fillRequest('app-two.example');
        await _pumpFrames(tester);
        expect(api.autoQuickUnlockAutofillArms, 1);

        // Lifecycle transitions forward to Rust.
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await _pumpFrames(tester);
        expect(api.visibilityReports.map((entry) => entry.$1).toList(), const [
          WindowVisibilityView.hidden,
          WindowVisibilityView.inactive,
          WindowVisibilityView.foreground,
        ]);

        // Cancel reports user input so Rust disarms.
        await tester.tap(find.byKey(const Key('autofill-cancel')));
        await _pumpFrames(tester);
        expect(api.autoQuickUnlockInputReports, 1);
        expect(bridge.cancelCalls, 1);
      },
    );
  });

  group('EffectHost event ordering', () {
    testWidgets(
      'delivers reply events before awaiting peer notifyStateChanged IPC',
      (tester) async {
        final gate = Completer<void>();
        final platform = _FakePlatform(notifyGate: gate);
        final host = EffectHost(platform, observeSystemEvents: false);
        addTearDown(host.dispose);

        final received = <EventView>[];
        final sub = host.events.listen(received.add);
        addTearDown(sub.cancel);

        final task = host.run(
          const ReplyView(
            changed: true,
            effects: [],
            events: [EventView.locked(reason: LockReasonView.manual)],
          ),
        );
        await tester.pump();

        expect(platform.notifyCalls, 1);
        expect(received, const [
          EventView.locked(reason: LockReasonView.manual),
        ]);

        gate.complete();
        await task;
      },
    );
  });
}
