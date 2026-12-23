import 'dart:async';

import 'package:flutter/foundation.dart'
    show
        DebugPrintCallback,
        TargetPlatform,
        debugPrint,
        debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/host/close_flow.dart';
import 'package:keeva/host/effect_host.dart';
import 'package:keeva/pages/access_feedback.dart';
import 'package:keeva/pages/draft_save_feedback.dart';
import 'package:keeva/pages/native_menu.dart';
import 'package:keeva/pages/shared/access_visuals.dart';
import 'package:keeva/pages/shared/attachment_labels.dart';
import 'package:keeva/pages/shared/entry_visuals.dart';
import 'package:keeva/pages/shared/settings_feedback.dart';
import 'package:keeva/pages/shared/totp_preview_card.dart';
import 'package:keeva/platform/android_fill_bridge.dart';
import 'package:keeva/platform/platform_channel.dart';
import 'package:keeva/src/rust/api/close.dart';
import 'package:keeva/src/rust/api/menu.dart';
import 'package:keeva/src/rust/api/remote.dart';
import 'package:keeva/src/rust/api/session_views.dart';
import 'package:keeva/src/rust/api/ui.dart';
import 'package:keeva/src/rust/api/vault.dart';
import 'package:keeva/src/rust/api/workspace_draft.dart';
import 'package:keeva/src/rust/api/workspace_save.dart';
import 'package:keeva/src/rust/frb_generated.dart';
import 'package:keeva/theme/theme.dart';
import 'package:keeva/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

class _PeerPlatform extends PlatformChannel {
  const _PeerPlatform({this.peerChanges, this.onNotifyPeer});
  final Stream<void>? peerChanges;
  final VoidCallback? onNotifyPeer;
}

class _SpyHost extends EffectHost {
  _SpyHost(super.platform) : super(observeSystemEvents: false);

  final syncChanges = StreamController<void>.broadcast(sync: true);
  final syncEvents = StreamController<EventView>.broadcast(sync: true);
  int eventListens = 0;
  int eventCancels = 0;
  int changeListens = 0;
  int changeCancels = 0;

  @override
  Stream<EventView> get events => Stream<EventView>.multi((sink) {
    eventListens++;
    final sub = syncEvents.stream.listen(
      sink.add,
      onError: sink.addError,
      onDone: sink.close,
    );
    sink.onCancel = () {
      eventCancels++;
      return sub.cancel();
    };
  });

  @override
  Stream<void> get changes => Stream<void>.multi((sink) {
    changeListens++;
    final sub = syncChanges.stream.listen(
      sink.add,
      onError: sink.addError,
      onDone: sink.close,
    );
    sink.onCancel = () {
      changeCancels++;
      return sub.cancel();
    };
  });

  @override
  void dispose() {
    unawaited(syncChanges.close());
    unawaited(syncEvents.close());
    super.dispose();
  }
}

class _Phase0MockApi implements RustLibApi {
  final activities = <BigInt>[];
  final activeCloseRequests = <String>{};
  final closeRequests = <(String, CloseScopeView, bool?)>[];
  final closeDecisions = <(String, CloseDecisionView)>[];
  final menuContexts = <MenuContextView>[];

  CloseReplyView Function(
    String requestId,
    CloseScopeView scope,
    bool? unsubmitted,
  )?
  onRequestClose;
  CloseReplyView Function(String requestId, CloseDecisionView decision)?
  onDecideClose;
  MenuSnapshotView Function(MenuContextView context)? onMenuSnapshot;
  MenuResultView Function(String reference, MenuContextView context)?
  onMenuExecute;

  static final emptyReply = CommandResultView(
    stateSeq: BigInt.zero,
    changed: false,
    events: const [],
  );

  void reset() {
    activities.clear();
    activeCloseRequests.clear();
    closeRequests.clear();
    closeDecisions.clear();
    menuContexts.clear();
    onRequestClose = null;
    onDecideClose = null;
    onMenuSnapshot = null;
    onMenuExecute = null;
  }

  @override
  CommandResultView crateApiSessionReportActivity({required BigInt nowMs}) {
    activities.add(nowMs);
    return emptyReply;
  }

  @override
  bool crateApiCloseCloseRequestActive({required String requestId}) =>
      activeCloseRequests.contains(requestId);

  @override
  CloseReplyView crateApiCloseRequestClose({
    required String requestId,
    required CloseScopeView scope,
    bool? unsubmitted,
  }) {
    closeRequests.add((requestId, scope, unsubmitted));
    final reply =
        onRequestClose?.call(requestId, scope, unsubmitted) ??
        const CloseReplyView.cancel();
    switch (reply) {
      case CloseReplyView_Allow() || CloseReplyView_Cancel():
        activeCloseRequests.remove(requestId);
      case CloseReplyView_Confirm() ||
          CloseReplyView_StartSave() ||
          CloseReplyView_WaitForSave():
        activeCloseRequests.add(requestId);
    }
    return reply;
  }

  @override
  CloseReplyView crateApiCloseDecideClose({
    required String requestId,
    required CloseDecisionView decision,
  }) {
    closeDecisions.add((requestId, decision));
    final reply =
        onDecideClose?.call(requestId, decision) ??
        const CloseReplyView.cancel();
    switch (reply) {
      case CloseReplyView_Allow() || CloseReplyView_Cancel():
        activeCloseRequests.remove(requestId);
      case CloseReplyView_Confirm() ||
          CloseReplyView_StartSave() ||
          CloseReplyView_WaitForSave():
        activeCloseRequests.add(requestId);
    }
    return reply;
  }

  @override
  bool crateApiWorkspaceSaveDraftSaveIssueBlocksSave({
    required DraftSaveIssueView issue,
  }) => false;

  @override
  MenuSnapshotView crateApiMenuMenuSnapshot({
    required MenuContextView context,
  }) {
    menuContexts.add(context);
    return onMenuSnapshot?.call(context) ??
        MenuSnapshotView(items: const [], result: emptyReply);
  }

  @override
  MenuResultView crateApiMenuMenuExecute({
    required String reference,
    required MenuContextView context,
  }) {
    menuContexts.add(context);
    return onMenuExecute?.call(reference, context) ??
        MenuResultView(result: emptyReply);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const platformChannel = MethodChannel('keeva/ui');
  const eventChannel = EventChannel('keeva/ui/events');
  const fillChannel = MethodChannel('keeva/system_fill');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final mockApi = _Phase0MockApi();
  RustLib.initMock(api: mockApi);

  setUp(mockApi.reset);

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(platformChannel, null);
    messenger.setMockStreamHandler(eventChannel, null);
    messenger.setMockMethodCallHandler(fillChannel, null);
  });

  group('AndroidFillBridge Phase 0 seams', () {
    test('completeFill(null) returns failed instead of done', () async {
      const bridge = AndroidFillBridge();
      messenger.setMockMethodCallHandler(fillChannel, (_) async => null);
      final outcome = await bridge.completeFill(entryToken: 'tok-1');
      expect(outcome.status, SystemFillStatus.failed);
      expect(outcome.isDone, isFalse);
    });

    test('PendingSystemFillRequest passes rawCallingOrigin straight to rawVerifiedOrigin', () async {
      const bridge = AndroidFillBridge();
      messenger.setMockMethodCallHandler(fillChannel, (call) async {
        expect(call.method, 'getPendingFillRequest');
        return {
          'state': 'active',
          'mode': 'credential_entry',
          'appId': 'com.android.chrome',
          'rawCallingOrigin': 'https://Sub.Example.INVALID:8443/path',
          'webOriginVerifiedByOs': true,
        };
      });
      final req = (await bridge.getPendingFillRequest())!;
      expect(req.rawCallingOrigin, 'https://Sub.Example.INVALID:8443/path');
      final query = req.toQuery();
      expect(
        query.target.rawVerifiedOrigin,
        'https://Sub.Example.INVALID:8443/path',
      );
      expect(query.target.webOriginVerifiedByOs, isTrue);
    });

    test('setPendingFillRequestChangedHandler awaits async bool handler and returns bool envelope', () async {
      const bridge = AndroidFillBridge();
      var calls = 0;
      bridge.setPendingFillRequestChangedHandler(() async {
        calls++;
        return true;
      });
      addTearDown(() => bridge.setPendingFillRequestChangedHandler(null));

      const codec = StandardMethodCodec();
      ByteData? reply;
      await messenger.handlePlatformMessage(
        'keeva/system_fill',
        codec.encodeMethodCall(const MethodCall('pendingFillRequestChanged')),
        (data) => reply = data,
      );
      expect(calls, 1);
      expect(reply, isNotNull);
      expect(codec.decodeEnvelope(reply!), isTrue);
    });

    test('AutofillBridgeController clears old request first, refreshes upstream, reloads with fresh key, and parks on explicit parked without cancelFill', () async {
      const bridge = AndroidFillBridge();
      final steps = <String>[];
      final requests = <PendingSystemFillRequest?>[
        const PendingSystemFillRequest(mode: 'autofill', appId: 'app.one'),
        null,
        const PendingSystemFillRequest(mode: 'autofill', appId: 'app.two'),
      ];
      final cancelCalls = <String>[];

      messenger.setMockMethodCallHandler(fillChannel, (call) async {
        if (call.method == 'getPendingFillRequest') {
          steps.add('fetch');
          final next = requests.removeAt(0);
          if (next == null) return {'state': 'parked'};
          return {'state': 'active', 'mode': next.mode, 'appId': next.appId};
        }
        if (call.method == 'cancelFill') {
          cancelCalls.add('cancelFill');
        }
        return null;
      });

      final controller = AutofillBridgeController(
        bridge: bridge,
        onRefreshPlatform: () async {
          steps.add('refresh');
        },
      );
      addTearDown(controller.dispose);

      final observedRequests = <String?>[];
      controller.addListener(() {
        observedRequests.add(controller.request?.appId);
      });

      await controller.reloadPendingRequest();
      expect(steps, ['refresh', 'fetch']);
      expect(controller.request?.appId, 'app.one');
      final firstKey = controller.requestKey;

      steps.clear();
      observedRequests.clear();
      await controller.reloadPendingRequest();
      // Old request cleared synchronously before refresh/fetch; nil parks without cancelFill.
      expect(observedRequests, [null]);
      expect(steps, ['refresh', 'fetch']);
      expect(controller.request, isNull);
      expect(cancelCalls, isEmpty);

      steps.clear();
      await controller.reloadPendingRequest();
      expect(steps, ['refresh', 'fetch']);
      expect(controller.request?.appId, 'app.two');
      expect(controller.requestKey, isNot(firstKey));
    });
  });

  group('close_flow Phase 0 seams', () {
    testWidgets(
      'subscribes to host.events before requestClose so early CloseSaveSettled is never lost',
      (t) async {
        messenger.setMockStreamHandler(
          eventChannel,
          MockStreamHandler.inline(onListen: (_, _) {}),
        );
        final host = EffectHost(
          const PlatformChannel(),
          observeSystemEvents: false,
        );
        addTearDown(host.dispose);
        final navigator = GlobalKey<NavigatorState>();
        await t.pumpWidget(
          MaterialApp(
            navigatorKey: navigator,
            theme: keevaTheme(brightness: Brightness.light),
            home: const Scaffold(body: Text('settings')),
          ),
        );

        var phase = 0;
        mockApi.onRequestClose = (requestId, scope, unsubmitted) {
          expect(scope, CloseScopeView.secondaryWindow);
          if (phase == 0) {
            phase = 1;
            // Simulate save settling immediately before WaitForSave branch even begins awaiting.
            scheduleMicrotask(() {
              host.run(
                CommandResultView(
                  stateSeq: BigInt.zero,
                  changed: false,
                  events: [EventView.closeSaveSettled(requestId: requestId)],
                ),
              );
            });
            return const CloseReplyView.waitForSave();
          }
          return CloseReplyView.allow(result: _Phase0MockApi.emptyReply);
        };

        final approved = await handleCloseRequest(
          host,
          navigator,
          'sec-req-1',
          CloseScopeView.secondaryWindow,
          canRequestClose: () => true,
          hasUnsubmittedInput: () => false,
        );
        await t.pumpAndSettle();
        expect(approved, isTrue);
        expect(mockApi.closeRequests, [
          ('sec-req-1', CloseScopeView.secondaryWindow, false),
          ('sec-req-1', CloseScopeView.secondaryWindow, false),
        ]);
      },
    );

    testWidgets(
      'WaitForSave ignores mismatched requestId and settles only on matching CloseSaveSettled',
      (t) async {
        messenger.setMockStreamHandler(
          eventChannel,
          MockStreamHandler.inline(onListen: (_, _) {}),
        );
        final host = EffectHost(
          const PlatformChannel(),
          observeSystemEvents: false,
        );
        addTearDown(host.dispose);
        final navigator = GlobalKey<NavigatorState>();
        await t.pumpWidget(
          MaterialApp(
            navigatorKey: navigator,
            theme: keevaTheme(brightness: Brightness.light),
            home: const Scaffold(body: Text('main')),
          ),
        );

        var allow = false;
        mockApi.onRequestClose = (_, _, _) => allow
            ? CloseReplyView.allow(result: _Phase0MockApi.emptyReply)
            : const CloseReplyView.waitForSave();

        bool? result;
        final future = handleCloseRequest(
          host,
          navigator,
          'req-match',
          CloseScopeView.window,
          canRequestClose: () => true,
          hasUnsubmittedInput: () => false,
        ).then((v) => result = v);

        await t.pump();
        expect(result, isNull);
        expect(mockApi.closeRequests, hasLength(1));

        // Wrong requestId does not settle.
        await host.run(
          CommandResultView(
            stateSeq: BigInt.zero,
            changed: false,
            events: [EventView.closeSaveSettled(requestId: 'other-req')],
          ),
        );
        await t.pump();
        expect(result, isNull);
        expect(mockApi.closeRequests, hasLength(1));

        // Matching requestId settles WaitForSave and triggers single resume request.
        allow = true;
        await host.run(
          CommandResultView(
            stateSeq: BigInt.zero,
            changed: false,
            events: [EventView.closeSaveSettled(requestId: 'req-match')],
          ),
        );
        await t.pumpAndSettle();
        expect(await future, isTrue);
        expect(mockApi.closeRequests, hasLength(2));
        expect(mockApi.closeDecisions, isEmpty);
      },
    );

    testWidgets(
      'cross-Host WaitForSave wakes on peer host.changes for both Allow and Cancel without CloseSaveSettled on hostB',
      (t) async {
        final updatesB = StreamController<UiUpdateView>.broadcast();
        addTearDown(updatesB.close);
        final hostB = EffectHost(
          const PlatformChannel(),
          windowId: 'settings',
          observeFileDrops: false,
          attachUiFn: (_) => updatesB.stream,
          takeUiBootstrapFn: (_) => UiBootstrapView(
            stateSeq: BigInt.zero,
            pendingNotices: const [],
            isReattach: false,
          ),
          detachUiFn: (_) {},
        );
        addTearDown(hostB.dispose);

        final navB = GlobalKey<NavigatorState>();
        await t.pumpWidget(
          MaterialApp(
            navigatorKey: navB,
            theme: keevaTheme(brightness: Brightness.light),
            home: const Scaffold(body: Text('settings')),
          ),
        );

        // Case 1: peer save succeeds -> Core returns Allow.
        var settledOutcome = const CloseReplyView.waitForSave();
        mockApi.onRequestClose = (_, _, _) => settledOutcome;

        final closeSuccess = handleCloseRequest(
          hostB,
          navB,
          'sec-cross-ok',
          CloseScopeView.secondaryWindow,
          canRequestClose: () => true,
          hasUnsubmittedInput: () => false,
        );
        await t.pump();
        expect(find.byKey(const Key('close-flow-saving')), findsOneWidget);

        settledOutcome = CloseReplyView.allow(
          result: _Phase0MockApi.emptyReply,
        );
        // Host A finishes save with changed: true (CloseSaveSettled only on hostA).
        updatesB.add(
          UiUpdateView(
            stateSeq: BigInt.one,
            changed: true,
            events: const [
              EventView.closeSaveSettled(requestId: 'sec-cross-ok'),
            ],
          ),
        );
        await t.pumpAndSettle();
        expect(await closeSuccess, isTrue);
        expect(find.byKey(const Key('close-flow-saving')), findsNothing);

        // Case 2: peer save fails -> Core returns Cancel (must NOT infer success).
        settledOutcome = const CloseReplyView.waitForSave();
        final closeFail = handleCloseRequest(
          hostB,
          navB,
          'sec-cross-fail',
          CloseScopeView.secondaryWindow,
          canRequestClose: () => true,
          hasUnsubmittedInput: () => false,
        );
        await t.pump();
        expect(find.byKey(const Key('close-flow-saving')), findsOneWidget);

        settledOutcome = const CloseReplyView.cancel();
        updatesB.add(
          UiUpdateView(
            stateSeq: BigInt.two,
            changed: true,
            events: const [
              EventView.closeSaveSettled(requestId: 'sec-cross-fail'),
            ],
          ),
        );
        await t.pumpAndSettle();
        expect(await closeFail, isFalse);
        expect(find.byKey(const Key('close-flow-saving')), findsNothing);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );

    testWidgets(
      'WaitForSave keeps waiting on unrelated peer changes, guards request->await lost wake, and cancels cleanly',
      (t) async {
        var changeListens = 0;
        var changeCancels = 0;
        late StreamController<void> peerBController;
        peerBController = StreamController<void>.broadcast(
          onListen: () => changeListens++,
          onCancel: () => changeCancels++,
        );
        addTearDown(peerBController.close);

        final hostB = EffectHost(
          const PlatformChannel(),
          windowId: 'settings',
          observeFileDrops: false,
          attachUiFn: (_) => peerBController.stream.map(
            (_) => UiUpdateView(
              stateSeq: BigInt.zero,
              changed: true,
              events: const [],
            ),
          ),
          takeUiBootstrapFn: (_) => UiBootstrapView(
            stateSeq: BigInt.zero,
            pendingNotices: const [],
            isReattach: false,
          ),
          detachUiFn: (_) {},
        );
        addTearDown(hostB.dispose);

        final navB = GlobalKey<NavigatorState>();
        await t.pumpWidget(
          MaterialApp(
            navigatorKey: navB,
            theme: keevaTheme(brightness: Brightness.light),
            home: const Scaffold(body: Text('settings')),
          ),
        );

        // 1. Unrelated peer change -> Core returns WaitForSave again (never falls back to continueEditing).
        var callCount = 0;
        mockApi.onRequestClose = (_, _, _) {
          callCount++;
          if (callCount < 3) return const CloseReplyView.waitForSave();
          return CloseReplyView.allow(result: _Phase0MockApi.emptyReply);
        };

        bool? approved;
        final pending = handleCloseRequest(
          hostB,
          navB,
          'sec-unrelated',
          CloseScopeView.secondaryWindow,
          canRequestClose: () => true,
          hasUnsubmittedInput: () => false,
        ).then((v) => approved = v);

        await t.pump();
        expect(callCount, 1);

        // Unrelated change wakes close_flow -> Core returns WaitForSave (#2) -> keeps waiting.
        peerBController.add(null);
        await t.pump();
        expect(callCount, 2);
        expect(approved, isNull);
        expect(mockApi.closeDecisions, isEmpty);

        // Real completion wake -> Core returns Allow (#3).
        peerBController.add(null);
        await t.pumpAndSettle();
        expect(await pending, isTrue);
        expect(callCount, 3);

        // 2. Lost-wake guard: peer change fires synchronously during requestClose before WaitForSave awaits.
        var lostWakeCalls = 0;
        mockApi.onRequestClose = (_, _, _) {
          lostWakeCalls++;
          if (lostWakeCalls == 1) {
            peerBController.add(null);
            return const CloseReplyView.waitForSave();
          }
          return CloseReplyView.allow(result: _Phase0MockApi.emptyReply);
        };
        final lostWakeOk = await handleCloseRequest(
          hostB,
          navB,
          'sec-lost-wake',
          CloseScopeView.secondaryWindow,
          canRequestClose: () => true,
          hasUnsubmittedInput: () => false,
        );
        await t.pumpAndSettle();
        expect(lostWakeOk, isTrue);
        expect(lostWakeCalls, 2);

        // 3. Cancel while waiting in WaitForSave cancels cleanly with no leaked subscriptions.
        mockApi.onRequestClose = (_, _, _) =>
            const CloseReplyView.waitForSave();
        final cancelPending = handleCloseRequest(
          hostB,
          navB,
          'sec-cancel',
          CloseScopeView.secondaryWindow,
          canRequestClose: () => true,
          hasUnsubmittedInput: () => false,
        );
        await t.pump();
        expect(find.byKey(const Key('close-flow-saving')), findsOneWidget);

        mockApi.activeCloseRequests.remove('sec-cancel');
        peerBController.add(null);
        await t.pumpAndSettle();
        expect(await cancelPending, isFalse);
        expect(find.byKey(const Key('close-flow-saving')), findsNothing);
        expect(mockApi.closeDecisions, isEmpty);

        hostB.dispose();
        expect(changeListens, 1);
        expect(changeCancels, 1);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );

    testWidgets(
      'sync lost-wake during requestClose skips dialog and cleans up all subscriptions exact once',
      (t) async {
        final platform = _PeerPlatform(
          peerChanges: const Stream.empty(),
          onNotifyPeer: () {},
        );
        final spyHost = _SpyHost(platform);
        addTearDown(spyHost.dispose);

        final nav = GlobalKey<NavigatorState>();
        await t.pumpWidget(
          MaterialApp(
            navigatorKey: nav,
            theme: keevaTheme(brightness: Brightness.light),
            home: const Scaffold(body: Text('settings')),
          ),
        );

        // Both sync changes and events are subscribed before requestClose.
        var calls = 0;
        var sawPreSubscribed = false;
        mockApi.onRequestClose = (_, _, _) {
          calls++;
          if (calls == 1) {
            sawPreSubscribed =
                spyHost.eventListens == 1 && spyHost.changeListens == 1;
            // Synchronous wake between requestClose and WaitForSave check.
            spyHost.syncChanges.add(null);
            return const CloseReplyView.waitForSave();
          }
          return CloseReplyView.allow(result: _Phase0MockApi.emptyReply);
        };

        final approved = await handleCloseRequest(
          spyHost,
          nav,
          'sec-sync-lost',
          CloseScopeView.secondaryWindow,
          canRequestClose: () => true,
          hasUnsubmittedInput: () => false,
        );
        await t.pumpAndSettle();

        expect(approved, isTrue);
        expect(sawPreSubscribed, isTrue);
        expect(calls, 2);
        expect(spyHost.eventListens, 1);
        expect(spyHost.eventCancels, 1);
        expect(spyHost.changeListens, 1);
        expect(spyHost.changeCancels, 1);
      },
    );

    testWidgets(
      'WaitForSave and StartSave resume via requestClose even when canRequestClose is temporarily false without calling continueEditing',
      (t) async {
        final peerController = StreamController<void>.broadcast();
        addTearDown(peerController.close);
        final host = EffectHost(
          const PlatformChannel(),
          windowId: 'settings',
          observeFileDrops: false,
          attachUiFn: (_) => peerController.stream.map(
            (_) => UiUpdateView(
              stateSeq: BigInt.zero,
              changed: true,
              events: const [],
            ),
          ),
          takeUiBootstrapFn: (_) => UiBootstrapView(
            stateSeq: BigInt.zero,
            pendingNotices: const [],
            isReattach: false,
          ),
          detachUiFn: (_) {},
        );
        addTearDown(host.dispose);

        final nav = GlobalKey<NavigatorState>();
        await t.pumpWidget(
          MaterialApp(
            navigatorKey: nav,
            theme: keevaTheme(brightness: Brightness.light),
            home: const Scaffold(body: Text('settings')),
          ),
        );

        var allowRequest = true;
        var calls = 0;
        mockApi.onRequestClose = (_, _, _) {
          calls++;
          if (calls == 1) {
            // UI turns busy / modal after registration while WaitForSave runs.
            allowRequest = false;
            return const CloseReplyView.waitForSave();
          }
          if (calls == 2) {
            return const CloseReplyView.waitForSave();
          }
          return CloseReplyView.allow(result: _Phase0MockApi.emptyReply);
        };

        final pending = handleCloseRequest(
          host,
          nav,
          'sec-busy-wait',
          CloseScopeView.secondaryWindow,
          canRequestClose: () => allowRequest,
          hasUnsubmittedInput: () => false,
        );
        await t.pump();
        expect(calls, 1);

        // First wake while canRequestClose() == false -> must NOT decide continueEditing; Core still returns WaitForSave.
        peerController.add(null);
        await t.pump();
        expect(calls, 2);
        expect(mockApi.closeDecisions, isEmpty);

        // Second wake while canRequestClose() == false -> Core returns Allow -> closes cleanly.
        peerController.add(null);
        await t.pumpAndSettle();
        expect(await pending, isTrue);
        expect(calls, 3);
        expect(mockApi.closeDecisions, isEmpty);
      },
    );

    testWidgets(
      'handleCloseRequestWithNavigator drives SecondaryWindow confirmation and Allow using direct NavigatorState',
      (t) async {
        messenger.setMockStreamHandler(
          eventChannel,
          MockStreamHandler.inline(onListen: (_, _) {}),
        );
        final host = EffectHost(
          const PlatformChannel(),
          observeSystemEvents: false,
        );
        addTearDown(host.dispose);

        NavigatorState? capturedNav;
        await t.pumpWidget(
          MaterialApp(
            theme: keevaTheme(brightness: Brightness.light),
            home: Scaffold(
              body: Builder(
                builder: (context) {
                  capturedNav = Navigator.of(context);
                  return const Text('route-settings');
                },
              ),
            ),
          ),
        );

        mockApi.onRequestClose = (_, _, _) =>
            const CloseReplyView.confirm(canSave: false);
        mockApi.onDecideClose = (_, _) =>
            CloseReplyView.allow(result: _Phase0MockApi.emptyReply);

        final pending = handleCloseRequestWithNavigator(
          host,
          capturedNav,
          'settings-route-1',
          CloseScopeView.secondaryWindow,
          canRequestClose: () => true,
          hasUnsubmittedInput: () => true,
        );
        await t.pumpAndSettle();

        expect(find.byKey(const Key('close-confirmation')), findsOneWidget);
        expect(find.text('放弃修改并关闭？'), findsOneWidget);
        expect(find.text('放弃并关闭'), findsOneWidget);
        await t.tap(find.text('放弃并关闭'));
        await t.pumpAndSettle();

        expect(await pending, isTrue);
        expect(mockApi.closeRequests, [
          ('settings-route-1', CloseScopeView.secondaryWindow, true),
        ]);
        expect(mockApi.closeDecisions, [
          ('settings-route-1', CloseDecisionView.discard),
        ]);
      },
    );

    testWidgets(
      'handleCloseRequestWithNavigator handles null or unmounted NavigatorState safely across async awaits',
      (t) async {
        final peerController = StreamController<void>.broadcast();
        addTearDown(peerController.close);
        final host = EffectHost(
          const PlatformChannel(),
          windowId: 'settings',
          observeFileDrops: false,
          attachUiFn: (_) => peerController.stream.map(
            (_) => UiUpdateView(
              stateSeq: BigInt.zero,
              changed: true,
              events: const [],
            ),
          ),
          takeUiBootstrapFn: (_) => UiBootstrapView(
            stateSeq: BigInt.zero,
            pendingNotices: const [],
            isReattach: false,
          ),
          detachUiFn: (_) {},
        );
        addTearDown(host.dispose);

        // 1. Null nav on Confirm safely returns false and cancels with continueEditing.
        mockApi.onRequestClose = (_, _, _) =>
            const CloseReplyView.confirm(canSave: false);
        final nullResult = await handleCloseRequestWithNavigator(
          host,
          null,
          'nav-null',
          CloseScopeView.secondaryWindow,
          canRequestClose: () => true,
          hasUnsubmittedInput: () => false,
        );
        expect(nullResult, isFalse);
        expect(mockApi.closeDecisions, [
          ('nav-null', CloseDecisionView.continueEditing),
        ]);

        // 2. Nav unmounts during WaitForSave -> Allow still resolves cleanly without touching disposed Navigator.
        mockApi.reset();
        NavigatorState? routeNav;
        await t.pumpWidget(
          MaterialApp(
            theme: keevaTheme(brightness: Brightness.light),
            home: Scaffold(
              body: Builder(
                builder: (context) {
                  routeNav = Navigator.of(context);
                  return const Text('mounted-route');
                },
              ),
            ),
          ),
        );
        var waitPhase = 0;
        mockApi.onRequestClose = (_, _, _) {
          waitPhase++;
          if (waitPhase == 1) return const CloseReplyView.waitForSave();
          return CloseReplyView.allow(result: _Phase0MockApi.emptyReply);
        };

        final unmountedPending = handleCloseRequestWithNavigator(
          host,
          routeNav,
          'nav-unmount',
          CloseScopeView.secondaryWindow,
          canRequestClose: () => true,
          hasUnsubmittedInput: () => false,
        );
        await t.pump();
        expect(find.byKey(const Key('close-flow-saving')), findsOneWidget);

        // Unmount the Navigator while WaitForSave is pending.
        await t.pumpWidget(const SizedBox.shrink());
        expect(routeNav!.mounted, isFalse);

        peerController.add(null);
        await t.pump();
        expect(await unmountedPending, isTrue);
      },
    );

    testWidgets(
      'handleCloseRequest(GlobalKey) resolves navigator.currentState dynamically when mounted after WaitForSave begins',
      (t) async {
        final peerController = StreamController<void>.broadcast();
        addTearDown(peerController.close);
        final host = EffectHost(
          const PlatformChannel(),
          windowId: 'settings',
          observeFileDrops: false,
          attachUiFn: (_) => peerController.stream.map(
            (_) => UiUpdateView(
              stateSeq: BigInt.zero,
              changed: true,
              events: const [],
            ),
          ),
          takeUiBootstrapFn: (_) => UiBootstrapView(
            stateSeq: BigInt.zero,
            pendingNotices: const [],
            isReattach: false,
          ),
          detachUiFn: (_) {},
        );
        addTearDown(host.dispose);

        final navKey = GlobalKey<NavigatorState>();
        var phase = 0;
        mockApi.onRequestClose = (_, _, _) {
          phase++;
          if (phase == 1) return const CloseReplyView.waitForSave();
          return const CloseReplyView.confirm(canSave: false);
        };
        mockApi.onDecideClose = (_, _) =>
            CloseReplyView.allow(result: _Phase0MockApi.emptyReply);

        // Start close request while navKey.currentState is still null.
        expect(navKey.currentState, isNull);
        final pending = handleCloseRequest(
          host,
          navKey,
          'async-mount',
          CloseScopeView.window,
          canRequestClose: () => true,
          hasUnsubmittedInput: () => true,
        );

        // Mount Navigator asynchronously before WaitForSave settles.
        await t.pumpWidget(
          MaterialApp(
            navigatorKey: navKey,
            theme: keevaTheme(brightness: Brightness.light),
            home: const Scaffold(body: Text('async-window')),
          ),
        );
        expect(navKey.currentState, isNotNull);

        peerController.add(null);
        await t.pumpAndSettle();
        expect(find.byKey(const Key('close-confirmation')), findsOneWidget);

        await t.tap(find.text('放弃并关闭'));
        await t.pumpAndSettle();
        expect(await pending, isTrue);
        expect(mockApi.closeDecisions, [
          ('async-mount', CloseDecisionView.discard),
        ]);
      },
    );
  });

  group('Feedback & NativeMenu Phase 0 seams', () {
    test('draftIssueText and access_feedback compile and map issue copy', () {
      for (final kind in DraftIssueKindView.values) {
        expect(draftIssueText(kind), isNotEmpty);
      }
      expect(errorText(OpenErrorView.wrongPassword), isNotEmpty);
    });

    testWidgets(
      'NativeMenuHost catches PlatformException visibly, logs safe type only, and keeps focusContext/TextAction',
      (t) async {
        MockStreamHandlerEventSink? eventSink;
        messenger.setMockStreamHandler(
          eventChannel,
          MockStreamHandler.inline(
            onListen: (_, s) {
              eventSink = s;
            },
          ),
        );
        messenger.setMockMethodCallHandler(platformChannel, (call) async {
          if (call.method == 'setMenuItems') {
            throw PlatformException(
              code: 'menuFailed',
              message: 'SECRET_SHOULD_NOT_APPEAR_IN_LOG',
            );
          }
          return null;
        });

        final logs = <String>[];
        final DebugPrintCallback previousPrint = debugPrint;
        debugPrint = (String? message, {int? wrapWidth}) {
          if (message != null) logs.add(message);
        };
        addTearDown(() => debugPrint = previousPrint);

        mockApi.onMenuSnapshot = (_) => MenuSnapshotView(
          items: const [
            BoundMenuItemView(
              visible: true,
              id: 'copy',
              action: MenuItemActionView.copy,
              enabled: true,
              reference: 'ref-copy',
            ),
          ],
          result: _Phase0MockApi.emptyReply,
        );
        mockApi.onMenuExecute = (_, _) => MenuResultView(
          action: 'textSelectAll',
          result: _Phase0MockApi.emptyReply,
        );

        final host = EffectHost(
          const PlatformChannel(),
          observeSystemEvents: false,
        );
        addTearDown(host.dispose);
        final controller = TextEditingController(text: 'synthetic-text');
        final focus = FocusNode();
        addTearDown(controller.dispose);
        addTearDown(focus.dispose);

        await t.pumpWidget(
          MaterialApp(
            theme: keevaTheme(brightness: Brightness.light),
            home: Scaffold(
              body: NativeMenuHost(
                host: host,
                platform: const PlatformChannel(),
                contextForMenu: () => const NativeMenuContext(window: 'main'),
                onAction: (_) async {},
                child: KInputSurface(controller: controller, focusNode: focus),
              ),
            ),
          ),
        );
        await t.pump();

        expect(find.byKey(const Key('k-toast')), findsOneWidget);
        expect(logs, isNotEmpty);
        expect(logs.join('\n'), contains('PlatformException'));
        expect(
          logs.join('\n'),
          isNot(contains('SECRET_SHOULD_NOT_APPEAR_IN_LOG')),
        );

        focus.requestFocus();
        await t.pump();
        eventSink?.success({'event': 'menuSelected', 'item': 'ref-copy'});
        await t.pumpAndSettle();

        expect(mockApi.menuContexts.last.focus, isNotNull);
        expect(mockApi.menuContexts.last.textActions, contains('selectAll'));
        expect(
          controller.selection,
          const TextSelection(baseOffset: 0, extentOffset: 14),
        );
        await t.pump(const Duration(seconds: 4));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );
  });

  group('k_surface, k_field, k_remote_browser Phase 0 seams', () {
    testWidgets(
      'liquid blurs top-level KGlassSurface and pill KInputSurface, while nested surfaces render fill+sheen without BackdropFilter',
      (t) async {
        final topController = TextEditingController();
        final nestedController = TextEditingController();
        addTearDown(topController.dispose);
        addTearDown(nestedController.dispose);

        await t.pumpWidget(
          MaterialApp(
            theme: keevaTheme(
              brightness: Brightness.light,
              surfaceMaterial: KSurfaceMaterial.liquid,
            ),
            home: Scaffold(
              body: KAmbientCanvas.workspace(
                child: Column(
                  children: [
                    KInputSurface(
                      key: const Key('top-pill'),
                      pill: true,
                      controller: topController,
                    ),
                    KGlassSurface(
                      key: const Key('outer-glass'),
                      kind: KGlassKind.dialog,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          KGlassSurface(
                            key: const Key('nested-glass'),
                            kind: KGlassKind.card,
                            child: KInputSurface(
                              key: const Key('nested-pill'),
                              pill: true,
                              controller: nestedController,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        // Top-level pill has a BackdropFilter; nested pill has NO BackdropFilter.
        expect(
          find.descendant(
            of: find.byKey(const Key('top-pill')),
            matching: find.byType(BackdropFilter),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('nested-pill')),
            matching: find.byType(BackdropFilter),
          ),
          findsNothing,
        );
        // Nested pill retains KSurfaceGradient sheen.
        final nestedPillDecor =
            t
                    .widget<Container>(
                      find.descendant(
                        of: find.byKey(const Key('nested-pill')),
                        matching: find.byKey(const Key('k-input-surface')),
                      ),
                    )
                    .decoration
                as BoxDecoration;
        expect(nestedPillDecor.gradient, isA<KSurfaceGradient>());

        // Outer glass has exactly ONE BackdropFilter (its own); nested glass has ZERO BackdropFilter.
        expect(
          find.descendant(
            of: find.byKey(const Key('outer-glass')),
            matching: find.byType(BackdropFilter),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('nested-glass')),
            matching: find.byType(BackdropFilter),
          ),
          findsNothing,
        );
      },
    );

    testWidgets(
      'KRemoteBrowser virtualizes entries via ListView.builder when height is bounded and works inside SingleChildScrollView',
      (t) async {
        const connection = ConnectionSummaryView(
          id: 'conn-1',
          kind: ConnectionKindView.webDav,
          displayName: 'Remote DAV',
        );
        final entries = [
          for (var i = 0; i < 200; i++)
            RemoteEntryView(
              path: '/item-$i.kdbx',
              displayName: 'Vault $i',
              kind: RemoteEntryKindView.vault,
            ),
        ];
        final browseView = RemoteBrowseView(
          connectionId: 'conn-1',
          folderPath: '/',
          entries: entries,
        );

        await t.pumpWidget(
          MaterialApp(
            theme: keevaTheme(brightness: Brightness.light),
            home: Scaffold(
              body: SizedBox(
                height: 320,
                child: KRemoteBrowser(
                  connection: connection,
                  view: browseView,
                  onFolder: (_) {},
                  onVault: (_) {},
                ),
              ),
            ),
          ),
        );

        expect(find.byType(ListView), findsOneWidget);
        final builtCount = find.byType(KListAction).evaluate().length;
        expect(builtCount, greaterThan(0));
        expect(builtCount, lessThan(40));

        // Unbounded parent (e.g. KDialogShell scrollable body) still renders cleanly.
        await t.pumpWidget(
          MaterialApp(
            theme: keevaTheme(brightness: Brightness.light),
            home: Scaffold(
              body: SingleChildScrollView(
                child: KRemoteBrowser(
                  connection: connection,
                  view: browseView,
                  onFolder: (_) {},
                  onVault: (_) {},
                ),
              ),
            ),
          ),
        );
        expect(find.byType(ListView), findsOneWidget);
        expect(
          find.byKey(const Key('remote-entry-/item-0.kdbx')),
          findsOneWidget,
        );
      },
    );
  });

  group('pages/shared Phase 0 coverage', () {
    testWidgets('EntryBadge uses Core glyph and toneSlot directly', (t) async {
      await t.pumpWidget(
        MaterialApp(
          theme: keevaTheme(brightness: Brightness.light),
          home: Scaffold(
            body: Builder(
              builder: (context) {
                return Row(
                  children: [
                    EntryBadge(
                      key: const Key('slot-0'),
                      glyph: EntryGlyphKindView.key,
                      toneSlot: 0,
                      visibleTitle: '',
                      session: 's',
                    ),
                    EntryBadge(
                      key: const Key('slot-1'),
                      glyph: EntryGlyphKindView.key,
                      toneSlot: 1,
                      visibleTitle: '',
                      session: 's',
                    ),
                    EntryBadge(
                      key: const Key('slot-2'),
                      glyph: EntryGlyphKindView.key,
                      toneSlot: 2,
                      visibleTitle: '',
                      session: 's',
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      );

      final c = KColors.light;
      Color bgOf(String key) {
        final box = t.widget<Container>(
          find.descendant(
            of: find.byKey(Key(key)),
            matching: find.byKey(const Key('entry-identity')),
          ),
        );
        return (box.decoration! as BoxDecoration).color!;
      }

      expect(bgOf('slot-0'), c.roseC);
      expect(bgOf('slot-1'), c.tealC);
      expect(bgOf('slot-2'), c.orangeC);
    });

    test('formatAttachmentSize uses Core slowSaveWarning flag', () {
      expect(
        formatAttachmentSize(BigInt.from(512), slowSaveWarning: false),
        '512 B',
      );
      expect(
        formatAttachmentSize(BigInt.from(512), slowSaveWarning: true),
        '512 B · 较大附件，保存可能较慢',
      );
      expect(
        formatAttachmentSize(
          BigInt.from(12 * 1024 * 1024),
          slowSaveWarning: false,
        ),
        '12.0 MB',
      );
    });

    testWidgets('shared widgets render cleanly', (t) async {
      expect(entryFieldLabel(FieldRoleView.password, 'Password'), '密码');
      expect(entryFieldLabel(FieldRoleView.custom, 'PIN'), 'PIN');

      await t.pumpWidget(
        MaterialApp(
          theme: keevaTheme(brightness: Brightness.light),
          home: Scaffold(
            body: SingleChildScrollView(
              child: Builder(
                builder: (context) {
                  final ui = KUi.of(context);
                  return Column(
                    children: [
                      const AccessHeading(title: '解锁', showMark: false),
                      const TotpPreviewCard(
                        keyPrefix: 'totp',
                        issuer: 'Issuer',
                        account: 'alice',
                        digits: 6,
                        period: 30,
                        code: '123456',
                        remainingMs: 15000,
                      ),
                      const AttachmentName(name: 'synthetic-archive-v2.zip'),
                      librarySaveFeedback(ui, 'error'),
                      libraryRecoveryAction(KButton('重试', onPressed: () {})),
                      WorkspaceFieldCard(
                        rows: [entryFieldBadge(ui, FieldRoleView.username)],
                      ),
                      const WorkspaceFieldsHeading(),
                      const WorkspaceMessage('空'),
                      SaveBlockBanner(
                        kind: SaveBlockKindView.externalModification,
                        onReload: () {},
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      );

      expect(find.byKey(const Key('totp-preview')), findsOneWidget);
      expect(find.byKey(const Key('workspace-field-card')), findsOneWidget);
      expect(find.byKey(const Key('workspace-save-block')), findsOneWidget);
    });
  });
}
