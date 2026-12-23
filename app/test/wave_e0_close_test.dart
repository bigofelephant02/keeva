import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/host/close_coordinator.dart';
import 'package:keeva/host/close_flow.dart';
import 'package:keeva/host/effect_host.dart';
import 'package:keeva/platform/platform_channel.dart';
import 'package:keeva/src/rust/api/close.dart';
import 'package:keeva/src/rust/api/session_views.dart' show ReplyView;
import 'package:keeva/src/rust/frb_generated.dart';
import 'package:keeva/theme/theme.dart';
import 'package:material_ui/material_ui.dart';

import 'support/access_fixture.dart';

class _CloseFixture extends AccessFixture {
  final activeRequests = <String>{};
  final activeChecks = <String>[];
  final requests = <(String, CloseScopeView, bool?)>[];
  final decisions = <(String, CloseDecisionView)>[];
  final timeouts = <String>[];
  final advances = <(String, bool)>[];

  CloseReplyView Function(String id, CloseScopeView scope, bool? unsubmitted)?
  onRequest;
  CloseReplyView Function(String id, CloseDecisionView decision)? onDecide;
  CloseCoordinationStepView Function(
    CloseCoordinationKindView kind,
    List<String> secondaryIds,
  )?
  onBegin;
  CloseCoordinationStepView Function(String requestId, bool approved)?
  onAdvance;
  CloseCoordinationStepView Function(String requestId)? onTimeout;

  void reset() {
    activeRequests.clear();
    activeChecks.clear();
    requests.clear();
    decisions.clear();
    timeouts.clear();
    advances.clear();
    onRequest = null;
    onDecide = null;
    onBegin = null;
    onAdvance = null;
    onTimeout = null;
  }

  bool isRequestActive({required String requestId}) =>
      activeRequests.contains(requestId);

  @override
  bool crateApiCloseCloseRequestActive({required String requestId}) {
    activeChecks.add(requestId);
    return activeRequests.contains(requestId);
  }

  @override
  CloseReplyView crateApiCloseRequestClose({
    required String requestId,
    required CloseScopeView scope,
    bool? unsubmitted,
  }) {
    requests.add((requestId, scope, unsubmitted));
    return onRequest?.call(requestId, scope, unsubmitted) ??
        const CloseReplyView.confirm(canSave: true);
  }

  @override
  CloseReplyView crateApiCloseDecideClose({
    required String requestId,
    required CloseDecisionView decision,
  }) {
    decisions.add((requestId, decision));
    return onDecide?.call(requestId, decision) ?? const CloseReplyView.cancel();
  }

  @override
  CloseCoordinationStepView crateApiCloseBeginCloseCoordination({
    required CloseCoordinationKindView kind,
    required List<String> openSecondaryIds,
  }) =>
      onBegin?.call(kind, openSecondaryIds) ??
      const CloseCoordinationStepView.noOp();

  @override
  CloseCoordinationStepView crateApiCloseAdvanceCloseCoordination({
    required String requestId,
    required bool approved,
  }) {
    advances.add((requestId, approved));
    return onAdvance?.call(requestId, approved) ??
        const CloseCoordinationStepView.noOp();
  }

  @override
  CloseCoordinationStepView crateApiCloseTimeoutCloseCoordination({
    required String requestId,
  }) {
    timeouts.add(requestId);
    return onTimeout?.call(requestId) ?? const CloseCoordinationStepView.noOp();
  }
}

class _PeerPlatform extends PlatformChannel {
  _PeerPlatform({
    this.peerChanges = const Stream.empty(),
    this.onNotifyPeer,
    this.onPrompt,
  });

  final Stream<void> peerChanges;
  final VoidCallback? onNotifyPeer;
  final Future<bool> Function(String requestId, String windowId, String scope)?
  onPrompt;
  final restored = <List<String>>[];
  final committed = <List<String>>[];

  @override
  Stream<void> stateChanges() => peerChanges;

  @override
  Future<void> notifyStateChanged() async => onNotifyPeer?.call();

  @override
  Future<bool> promptWindowClose({
    required String requestId,
    required String windowId,
    required String scope,
  }) => onPrompt?.call(requestId, windowId, scope) ?? Future<bool>.value(false);

  @override
  Future<void> restoreSecondaryWindows({
    required List<String> windowIds,
  }) async {
    restored.add(List<String>.of(windowIds));
  }

  @override
  Future<void> completeTermination({
    required List<String> closeWindowIds,
  }) async {
    committed.add(List<String>.of(closeWindowIds));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final api = _CloseFixture();
  RustLib.initMock(api: api);

  setUp(() => api.reset());

  group('Wave E0 close timeout & isRequestActive seam', () {
    testWidgets(
      'main window confirmation dialog is dismissed on coordinator timeout without invoking late discard',
      (t) async {
        final navKey = GlobalKey<NavigatorState>();
        late EffectHost host;
        late Future<bool> promptCloseFuture;
        final platform = _PeerPlatform(
          onPrompt: (requestId, windowId, scope) {
            api.activeRequests.add(requestId);
            promptCloseFuture = handleCloseRequest(
              host,
              navKey,
              requestId,
              CloseScopeView.process,
              canRequestClose: () => true,
              hasUnsubmittedInput: () => false,
              isRequestActive: api.isRequestActive,
            );
            return promptCloseFuture;
          },
        );
        host = EffectHost(platform, observeSystemEvents: false);
        addTearDown(host.dispose);

        await t.pumpWidget(
          MaterialApp(
            navigatorKey: navKey,
            theme: keevaTheme(brightness: Brightness.light),
            home: const Scaffold(body: Text('main-window')),
          ),
        );

        final coordinator = CloseCoordinator(
          platform: platform,
          host: host,
          isRequestActive: api.isRequestActive,
        );
        addTearDown(coordinator.dispose);

        api.onBegin = (_, _) => CloseCoordinationStepView.promptWindow(
          requestId: 'main-timeout-req',
          windowId: 'main',
          scope: CloseScopeView.process,
          timeoutMs: BigInt.from(1000),
        );
        api.onTimeout = (requestId) {
          api.activeRequests.remove(requestId);
          return const CloseCoordinationStepView.abortTerminate(
            restoreWindowIds: [],
          );
        };

        final coordination = coordinator.coordinate('termination', const []);
        await t.pumpAndSettle();
        expect(find.byKey(const Key('close-confirmation')), findsOneWidget);

        await t.pump(const Duration(milliseconds: 900));
        await t.pumpAndSettle();
        await coordination;

        expect(await promptCloseFuture, isFalse);
        expect(find.byKey(const Key('close-confirmation')), findsNothing);
        expect(api.timeouts, ['main-timeout-req']);
        expect(api.decisions, isEmpty);
        expect(api.advances, isEmpty);
      },
    );

    testWidgets(
      'secondary window confirmation and WaitForSave dialogs dismiss via peer notifyChanged without late discard',
      (t) async {
        final mainPeer = StreamController<void>.broadcast();
        final secPeer = StreamController<void>.broadcast();
        addTearDown(() async {
          await mainPeer.close();
          await secPeer.close();
        });

        final secNav = GlobalKey<NavigatorState>();
        late EffectHost mainHost;
        late EffectHost secHost;
        late Future<bool> secPromptFuture;

        final secPlatform = _PeerPlatform(
          peerChanges: secPeer.stream,
          onNotifyPeer: () => mainPeer.add(null),
        );
        final mainPlatform = _PeerPlatform(
          peerChanges: mainPeer.stream,
          onNotifyPeer: () => secPeer.add(null),
          onPrompt: (requestId, windowId, scope) {
            api.activeRequests.add(requestId);
            secPromptFuture = handleCloseRequest(
              secHost,
              secNav,
              requestId,
              CloseScopeView.secondaryWindow,
              canRequestClose: () => true,
              hasUnsubmittedInput: () => false,
              isRequestActive: api.isRequestActive,
            );
            return secPromptFuture;
          },
        );
        mainHost = EffectHost(mainPlatform, observeSystemEvents: false);
        secHost = EffectHost(secPlatform, observeSystemEvents: false);
        addTearDown(mainHost.dispose);
        addTearDown(secHost.dispose);

        await t.pumpWidget(
          MaterialApp(
            navigatorKey: secNav,
            theme: keevaTheme(brightness: Brightness.light),
            home: const Scaffold(body: Text('settings-window')),
          ),
        );

        final coordinator = CloseCoordinator(
          platform: mainPlatform,
          host: mainHost,
          isRequestActive: api.isRequestActive,
        );
        addTearDown(coordinator.dispose);

        // 1. Secondary confirmation dialog dismissed on timeout.
        api.onBegin = (_, _) => CloseCoordinationStepView.promptWindow(
          requestId: 'sec-confirm-timeout',
          windowId: 'settings',
          scope: CloseScopeView.secondaryWindow,
          timeoutMs: BigInt.from(1000),
        );
        api.onTimeout = (requestId) {
          api.activeRequests.remove(requestId);
          return const CloseCoordinationStepView.abortTerminate(
            restoreWindowIds: ['settings'],
          );
        };

        final c1 = coordinator.coordinate('termination', const ['settings']);
        await t.pumpAndSettle();
        expect(find.byKey(const Key('close-confirmation')), findsOneWidget);

        await t.pump(const Duration(milliseconds: 900));
        await t.pumpAndSettle();
        await c1;

        expect(await secPromptFuture, isFalse);
        expect(find.byKey(const Key('close-confirmation')), findsNothing);
        expect(mainPlatform.restored, [
          ['settings'],
        ]);
        expect(api.decisions, isEmpty);

        // 2. Secondary WaitForSave saving dialog also dismissed when inactive on timeout.
        api.reset();
        mainPlatform.restored.clear();
        api.onRequest = (_, _, _) => const CloseReplyView.waitForSave();
        api.onBegin = (_, _) => CloseCoordinationStepView.promptWindow(
          requestId: 'sec-wait-timeout',
          windowId: 'settings',
          scope: CloseScopeView.secondaryWindow,
          timeoutMs: BigInt.from(50),
        );
        api.onTimeout = (requestId) {
          api.activeRequests.remove(requestId);
          return const CloseCoordinationStepView.abortTerminate(
            restoreWindowIds: ['settings'],
          );
        };

        final c2 = coordinator.coordinate('termination', const ['settings']);
        await t.pump();
        await t.pump(const Duration(milliseconds: 10));
        expect(find.byKey(const Key('close-flow-saving')), findsOneWidget);

        await t.pump(const Duration(milliseconds: 50));
        await t.pumpAndSettle();
        await c2;

        expect(await secPromptFuture, isFalse);
        expect(find.byKey(const Key('close-flow-saving')), findsNothing);
        expect(api.requests, [
          ('sec-wait-timeout', CloseScopeView.secondaryWindow, false),
        ]);
        expect(api.decisions, isEmpty);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );

    testWidgets(
      'rechecks isRequestActive before deciding discard on same-tick interaction and allows discard when active',
      (t) async {
        final navKey = GlobalKey<NavigatorState>();
        final platform = _PeerPlatform();
        final host = EffectHost(platform, observeSystemEvents: false);
        addTearDown(host.dispose);

        await t.pumpWidget(
          MaterialApp(
            navigatorKey: navKey,
            theme: keevaTheme(brightness: Brightness.light),
            home: const Scaffold(body: Text('main')),
          ),
        );

        // 1. User taps Discard AFTER request became inactive (before change stream arrived).
        api.activeRequests.add('stale-discard');
        final pendingStale = handleCloseRequest(
          host,
          navKey,
          'stale-discard',
          CloseScopeView.window,
          canRequestClose: () => true,
          hasUnsubmittedInput: () => false,
          isRequestActive: api.isRequestActive,
        );
        await t.pumpAndSettle();
        expect(find.text('放弃并关闭'), findsOneWidget);

        api.activeRequests.remove('stale-discard');
        await t.tap(find.text('放弃并关闭'));
        await t.pumpAndSettle();
        expect(await pendingStale, isFalse);
        expect(api.decisions, isEmpty);

        // 2. Active Discard returning Allow(changed: true) removes requestId in Core
        // without self-cancelling when Allow runs host.run(reply).
        api.reset();
        api.activeRequests.add('valid-discard');
        api.onDecide = (id, decision) {
          api.activeRequests.remove(id);
          return const CloseReplyView.allow(reply: changed);
        };
        final pendingValid = handleCloseRequest(
          host,
          navKey,
          'valid-discard',
          CloseScopeView.window,
          canRequestClose: () => true,
          hasUnsubmittedInput: () => false,
          isRequestActive: api.isRequestActive,
        );
        await t.pumpAndSettle();
        await t.tap(find.text('放弃并关闭'));
        await t.pumpAndSettle();
        expect(await pendingValid, isTrue);
        expect(api.decisions, [('valid-discard', CloseDecisionView.discard)]);
      },
    );

    testWidgets(
      'premature timer rearms 50ms when timeout returns NoOp while request is still active',
      (t) async {
        final hungPrompt = Completer<bool>();
        var notifyCount = 0;
        final platform = _PeerPlatform(
          onPrompt: (_, _, _) => hungPrompt.future,
        );
        final host = EffectHost(platform, observeSystemEvents: false);
        addTearDown(host.dispose);
        addTearDown(host.changes.listen((_) => notifyCount++).cancel);

        final coordinator = CloseCoordinator(
          platform: platform,
          host: host,
          isRequestActive: api.isRequestActive,
        );
        addTearDown(coordinator.dispose);

        // Case A: First timer fires early -> NoOp & active -> rearms 50ms without
        // settling or notifyChanged; second expiry sees deadline elapsed -> AbortTerminate.
        api.activeRequests.add('premature-1');
        var timeoutAttempt = 0;
        api.onBegin = (_, _) => CloseCoordinationStepView.promptWindow(
          requestId: 'premature-1',
          windowId: 'main',
          scope: CloseScopeView.process,
          timeoutMs: BigInt.from(30),
        );
        api.onTimeout = (requestId) {
          timeoutAttempt++;
          if (timeoutAttempt == 1) {
            return const CloseCoordinationStepView.noOp();
          }
          api.activeRequests.remove(requestId);
          return const CloseCoordinationStepView.abortTerminate(
            restoreWindowIds: ['settings'],
          );
        };

        final c1 = coordinator.coordinate('termination', const ['settings']);
        await t.pump();
        expect(coordinator.hasActiveTimer, isTrue);

        // Initial 30ms timer fires prematurely -> rearms 50ms timer, does NOT notify.
        await t.pump(const Duration(milliseconds: 35));
        expect(timeoutAttempt, 1);
        expect(notifyCount, 0);
        expect(coordinator.hasActiveTimer, isTrue);
        expect(platform.restored, isEmpty);

        // At +40ms (still inside 50ms rearm window), timer is still pending.
        await t.pump(const Duration(milliseconds: 35));
        expect(timeoutAttempt, 1);
        expect(coordinator.hasActiveTimer, isTrue);

        // Rearmed 50ms expires -> timeoutAttempt == 2 -> AbortTerminate + notifyChanged.
        await t.pump(const Duration(milliseconds: 20));
        await c1;
        expect(timeoutAttempt, 2);
        expect(notifyCount, 1);
        expect(coordinator.hasActiveTimer, isFalse);
        expect(platform.restored, [
          ['settings'],
        ]);

        // Case B: User responds during the 50ms rearm window -> advances & cancels timer.
        api.reset();
        notifyCount = 0;
        final secondPrompt = Completer<bool>();
        final platform2 = _PeerPlatform(
          onPrompt: (_, _, _) => secondPrompt.future,
        );
        final coordinator2 = CloseCoordinator(
          platform: platform2,
          host: host,
          isRequestActive: api.isRequestActive,
        );
        addTearDown(coordinator2.dispose);

        api.activeRequests.add('premature-2');
        api.onBegin = (_, _) => CloseCoordinationStepView.promptWindow(
          requestId: 'premature-2',
          windowId: 'main',
          scope: CloseScopeView.process,
          timeoutMs: BigInt.from(30),
        );
        api.onTimeout = (_) => const CloseCoordinationStepView.noOp();
        api.onAdvance = (id, approved) {
          api.activeRequests.remove(id);
          return const CloseCoordinationStepView.commitTerminate(
            closeWindowIds: [],
          );
        };

        final c2 = coordinator2.coordinate('termination', const []);
        await t.pump();
        await t.pump(const Duration(milliseconds: 35));
        expect(api.timeouts, ['premature-2']);
        expect(coordinator2.hasActiveTimer, isTrue);

        secondPrompt.complete(true);
        await t.pump();
        await c2;
        expect(coordinator2.hasActiveTimer, isFalse);
        expect(api.advances, [('premature-2', true)]);
        expect(platform2.committed, [[]]);

        await t.pump(const Duration(milliseconds: 80));
        expect(api.timeouts, ['premature-2']);
      },
    );

    testWidgets(
      'defaults isRequestActive to closeRequestActive in both CloseCoordinator and handleCloseRequest',
      (t) async {
        final navKey = GlobalKey<NavigatorState>();
        late EffectHost host;
        late Future<bool> promptFuture;
        final platform = _PeerPlatform(
          onPrompt: (requestId, windowId, scope) {
            api.activeRequests.add(requestId);
            promptFuture = handleCloseRequest(
              host,
              navKey,
              requestId,
              CloseScopeView.process,
              canRequestClose: () => true,
              hasUnsubmittedInput: () => false,
            );
            return promptFuture;
          },
        );
        host = EffectHost(platform, observeSystemEvents: false);
        addTearDown(host.dispose);

        await t.pumpWidget(
          MaterialApp(
            navigatorKey: navKey,
            theme: keevaTheme(brightness: Brightness.light),
            home: const Scaffold(body: Text('default-active-host')),
          ),
        );

        final coordinator = CloseCoordinator(platform: platform, host: host);
        addTearDown(coordinator.dispose);

        var timeoutAttempt = 0;
        api.onBegin = (_, _) => CloseCoordinationStepView.promptWindow(
          requestId: 'default-frb-req',
          windowId: 'main',
          scope: CloseScopeView.process,
          timeoutMs: BigInt.from(300),
        );
        api.onTimeout = (requestId) {
          timeoutAttempt++;
          if (timeoutAttempt == 1) {
            return const CloseCoordinationStepView.noOp();
          }
          api.activeRequests.remove(requestId);
          return const CloseCoordinationStepView.abortTerminate(
            restoreWindowIds: [],
          );
        };

        final running = coordinator.coordinate('termination', const []);
        await t.pump();
        await t.pump(const Duration(milliseconds: 160));
        expect(find.byKey(const Key('close-confirmation')), findsOneWidget);

        // First timer at 300ms hits NoOp while closeRequestActive == true -> rearms 50ms (due 350ms).
        await t.pump(const Duration(milliseconds: 150));
        expect(timeoutAttempt, 1);
        expect(api.activeChecks, contains('default-frb-req'));
        expect(find.byKey(const Key('close-confirmation')), findsOneWidget);

        // Rearmed 50ms timer expires -> AbortTerminate -> notifyChanged -> close_flow sees closeRequestActive == false.
        await t.pump(const Duration(milliseconds: 60));
        await t.pumpAndSettle();
        await running;

        expect(timeoutAttempt, 2);
        expect(await promptFuture, isFalse);
        expect(find.byKey(const Key('close-confirmation')), findsNothing);
        expect(api.decisions, isEmpty);
        expect(
          api.activeChecks.where((id) => id == 'default-frb-req').length,
          greaterThanOrEqualTo(2),
        );
      },
    );

    testWidgets(
      'handleCloseRequest skips onBeforePrompt on clean allow and invokes it once before confirm dialog',
      (t) async {
        final navKey = GlobalKey<NavigatorState>();
        final platform = _PeerPlatform();
        final host = EffectHost(platform, observeSystemEvents: false);
        addTearDown(host.dispose);

        await t.pumpWidget(
          MaterialApp(
            navigatorKey: navKey,
            theme: keevaTheme(brightness: Brightness.light),
            home: const Scaffold(body: Text('lazy-activate-host')),
          ),
        );

        var activateCalls = 0;
        api.reset();
        api.activeRequests.add('clean-close');
        api.onRequest = (_, _, _) => const CloseReplyView.allow(
          reply: ReplyView(changed: false, effects: [], events: []),
        );
        final cleanApproved = await handleCloseRequest(
          host,
          navKey,
          'clean-close',
          CloseScopeView.window,
          canRequestClose: () => true,
          hasUnsubmittedInput: () => false,
          isRequestActive: api.isRequestActive,
          onBeforePrompt: () async {
            activateCalls++;
          },
        );
        expect(cleanApproved, isTrue);
        expect(activateCalls, 0);

        api.reset();
        api.activeRequests.add('dirty-close');
        api.onRequest = (_, _, _) =>
            const CloseReplyView.confirm(canSave: true);
        api.onDecide = (_, _) => const CloseReplyView.allow(
          reply: ReplyView(changed: false, effects: [], events: []),
        );
        final dirtyFuture = handleCloseRequest(
          host,
          navKey,
          'dirty-close',
          CloseScopeView.window,
          canRequestClose: () => true,
          hasUnsubmittedInput: () => false,
          isRequestActive: api.isRequestActive,
          onBeforePrompt: () async {
            activateCalls++;
          },
        );
        await t.pumpAndSettle();
        expect(activateCalls, 1);
        expect(find.byKey(const Key('close-confirmation')), findsOneWidget);

        await t.tap(find.text('放弃并关闭'));
        await t.pumpAndSettle();
        expect(await dirtyFuture, isTrue);
        expect(activateCalls, 1);
      },
    );
  });
}
