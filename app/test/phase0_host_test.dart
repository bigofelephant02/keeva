import 'dart:async';

import 'package:flutter/foundation.dart'
    show
        DebugPrintCallback,
        TargetPlatform,
        debugPrint,
        debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/host/close_flow.dart';
import 'package:keelune/host/effect_host.dart';
import 'package:keelune/pages/access_feedback.dart';
import 'package:keelune/pages/draft_save_feedback.dart';
import 'package:keelune/pages/native_menu.dart';
import 'package:keelune/pages/shared/access_visuals.dart';
import 'package:keelune/pages/shared/attachment_labels.dart';
import 'package:keelune/pages/shared/entry_visuals.dart';
import 'package:keelune/pages/shared/settings_feedback.dart';
import 'package:keelune/pages/shared/totp_preview_card.dart';
import 'package:keelune/platform/android_fill_bridge.dart';
import 'package:keelune/platform/platform_channel.dart';
import 'package:keelune/src/rust/api/close.dart';
import 'package:keelune/src/rust/api/menu.dart';
import 'package:keelune/src/rust/api/remote.dart';
import 'package:keelune/src/rust/api/session_views.dart';
import 'package:keelune/src/rust/api/vault.dart';
import 'package:keelune/src/rust/api/workspace_draft.dart';
import 'package:keelune/src/rust/api/workspace_save.dart';
import 'package:keelune/src/rust/frb_generated.dart';
import 'package:keelune/theme/theme.dart';
import 'package:keelune/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

class _PeerPlatform extends PlatformChannel {
  _PeerPlatform({required this.peerChanges, required this.onNotifyPeer});

  final Stream<void> peerChanges;
  final VoidCallback onNotifyPeer;

  @override
  Stream<void> stateChanges() => peerChanges;

  @override
  Future<void> notifyStateChanged() async => onNotifyPeer();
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
  final claims = <BigInt>[];
  final available = <BigInt>{};
  final outcomes = <OutcomeInput>[];
  final httpTokens = <(BigInt, BigInt)>[];
  final activities = <BigInt>[];
  final activeCloseRequests = <String>{};
  final closeRequests = <(String, CloseScopeView, bool?)>[];
  final closeDecisions = <(String, CloseDecisionView)>[];
  final menuContexts = <MenuContextView>[];

  FutureOr<ReplyView> Function(OutcomeInput outcome)? onReportEffect;
  FutureOr<ReplyView> Function(BigInt token)? onRunHttpTask;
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

  static const emptyReply = ReplyView(changed: false, effects: [], events: []);

  void reset() {
    claims.clear();
    available.clear();
    outcomes.clear();
    httpTokens.clear();
    activities.clear();
    activeCloseRequests.clear();
    closeRequests.clear();
    closeDecisions.clear();
    menuContexts.clear();
    onReportEffect = null;
    onRunHttpTask = null;
    onRequestClose = null;
    onDecideClose = null;
    onMenuSnapshot = null;
    onMenuExecute = null;
  }

  @override
  bool crateApiSessionClaimEffect({required BigInt token}) {
    claims.add(token);
    return available.remove(token);
  }

  @override
  Future<ReplyView> crateApiSessionReportEffect({
    required OutcomeInput outcome,
    required BigInt nowMs,
  }) async {
    outcomes.add(outcome);
    return await onReportEffect?.call(outcome) ?? emptyReply;
  }

  @override
  Future<ReplyView> crateApiSessionRunHttpTask({
    required BigInt token,
    required BigInt nowMs,
  }) async {
    httpTokens.add((token, nowMs));
    return await onRunHttpTask?.call(token) ?? emptyReply;
  }

  @override
  ReplyView crateApiSessionReportActivity({required BigInt nowMs}) {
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
        const MenuSnapshotView(items: [], reply: emptyReply);
  }

  @override
  MenuResultView crateApiMenuMenuExecute({
    required String reference,
    required MenuContextView context,
  }) {
    menuContexts.add(context);
    return onMenuExecute?.call(reference, context) ??
        const MenuResultView(reply: emptyReply);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const platformChannel = MethodChannel('keelune/platform');
  const eventChannel = EventChannel('keelune/platform/events');
  const fillChannel = MethodChannel('keelune/system_fill');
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

  group('PlatformChannel Phase 0 seams', () {
    test('single upstream serves Map and String events and reattachEventStream serializes cancel then listen', () async {
      final lifecycle = <String>[];
      var generation = 0;
      MockStreamHandlerEventSink? activeSink;
      messenger.setMockStreamHandler(
        eventChannel,
        MockStreamHandler.inline(
          onListen: (_, sink) {
            generation++;
            lifecycle.add('listen-$generation');
            activeSink = sink;
          },
          onCancel: (_) {
            lifecycle.add('cancel-$generation');
            activeSink = null;
          },
        ),
      );

      const channel = PlatformChannel();
      var stateChanges = 0;
      final system = <String>[];
      final sub1 = channel.stateChanges().listen((_) => stateChanges++);
      final sub2 = channel.systemEvents().listen(system.add);
      addTearDown(() async {
        await sub1.cancel();
        await sub2.cancel();
      });

      expect(lifecycle, ['listen-1']);
      activeSink!.success({'event': 'stateChanged'});
      activeSink!.success('screenLocked');
      await Future<void>.delayed(Duration.zero);
      expect(stateChanges, 1);
      expect(system, ['screenLocked']);

      // Concurrent reattach calls serialize strictly (cancel-1 -> listen-2 -> cancel-2 -> listen-3).
      await Future.wait([
        channel.reattachEventStream(),
        channel.reattachEventStream(),
      ]);
      expect(lifecycle, [
        'listen-1',
        'cancel-1',
        'listen-2',
        'cancel-2',
        'listen-3',
      ]);

      activeSink!.success({'event': 'stateChanged'});
      activeSink!.success('didWake');
      await Future<void>.delayed(Duration.zero);
      expect(stateChanges, 2);
      expect(system, ['screenLocked', 'didWake']);
    });

    test(
      'clipboardClearIfToken decodes exact 3-state strings without bool compat',
      () async {
        const channel = PlatformChannel();
        for (final (wire, expected) in <(Object?, ClipboardClearResult)>[
          ('cleared', ClipboardClearResult.cleared),
          ('ownerChanged', ClipboardClearResult.ownerChanged),
          ('failed', ClipboardClearResult.failed),
          (true, ClipboardClearResult.failed),
          (false, ClipboardClearResult.failed),
          (null, ClipboardClearResult.failed),
          ('unknown', ClipboardClearResult.failed),
        ]) {
          messenger.setMockMethodCallHandler(
            platformChannel,
            (_) async => wire,
          );
          expect(
            await channel.clipboardClearIfToken('tok'),
            expected,
            reason: 'wire=$wire',
          );
        }
      },
    );

    test(
      'pickSaveFile decodes optional destinationIdentity scope/value',
      () async {
        const channel = PlatformChannel();
        messenger.setMockMethodCallHandler(
          platformChannel,
          (_) async => {
            'token': 'grant-1',
            'displayName': 'vault.kdbx',
            'directory': '/tmp',
            'destinationIdentity': {'scope': 'volume', 'value': 'dev-42'},
          },
        );
        final withIdentity = (await channel.pickSaveFile('vault.kdbx', [
          'kdbx',
        ]))!;
        expect(withIdentity.destinationIdentity?.scope, 'volume');
        expect(withIdentity.destinationIdentity?.value, 'dev-42');

        messenger.setMockMethodCallHandler(
          platformChannel,
          (_) async => {'token': 'grant-2', 'displayName': 'plain.kdbx'},
        );
        final withoutIdentity = (await channel.pickSaveFile('plain.kdbx', [
          'kdbx',
        ]))!;
        expect(withoutIdentity.destinationIdentity, isNull);

        messenger.setMockMethodCallHandler(
          platformChannel,
          (_) async => {
            'token': 'grant-3',
            'displayName': 'bad.kdbx',
            'destinationIdentity': {'scope': '', 'value': 'dev-42'},
          },
        );
        await expectLater(
          channel.pickSaveFile('bad.kdbx', ['kdbx']),
          throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'io')),
        );
      },
    );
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
        'keelune/system_fill',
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

  group('EffectHost Phase 0 seams', () {
    ReplyView replyOf(List<EffectView> effects) =>
        ReplyView(changed: false, effects: effects, events: const []);

    test('batches consecutive read-only effects via Future.wait and runs mutating effects serially with claimEffect', () async {
      final read1 = Completer<Map<Object?, Object?>>();
      final read2 = Completer<Map<Object?, Object?>>();
      final read4 = Completer<Map<Object?, Object?>>();
      final log = <String>[];
      messenger.setMockMethodCallHandler(platformChannel, (call) async {
        final args = call.arguments as Map<Object?, Object?>?;
        switch (call.method) {
          case 'readFile':
            final ref = args!['reference'] as String;
            log.add('start:$ref');
            if (ref == 'r1') return read1.future;
            if (ref == 'r2') return read2.future;
            return read4.future;
          case 'atomicReplace':
            final ref = args!['reference'] as String;
            log.add('replace:$ref');
            return null;
          case 'keychainList':
            log.add('keychainList');
            return <String>[];
        }
        return null;
      });

      final t1 = BigInt.from(1);
      final t2 = BigInt.from(2);
      final t3 = BigInt.from(3);
      final t4 = BigInt.from(4);
      final t5 = BigInt.from(5);
      mockApi.available.add(t3);

      final host = EffectHost(
        const PlatformChannel(),
        observeSystemEvents: false,
      );
      addTearDown(host.dispose);

      final ten = BigInt.from(10);
      final running = host.run(
        replyOf([
          EffectView.readFile(token: t1, reference: 'r1', maxBytes: ten),
          EffectView.readFile(token: t2, reference: 'r2', maxBytes: ten),
          EffectView.atomicReplace(
            token: t3,
            reference: 'w3',
            bytes: Uint8List.fromList([1]),
          ),
          EffectView.readFile(token: t4, reference: 'r4', maxBytes: ten),
          EffectView.keychainList(token: t5),
        ]),
      );

      await Future<void>.delayed(Duration.zero);
      // Both r1 and r2 must start concurrently before either completes; w3 must wait.
      expect(log, ['start:r1', 'start:r2']);

      read2.complete({
        'bytes': Uint8List.fromList([2]),
      });
      await Future<void>.delayed(Duration.zero);
      // w3 still waits until r1 also finishes.
      expect(log, ['start:r1', 'start:r2']);

      read1.complete({
        'bytes': Uint8List.fromList([1]),
      });
      await Future<void>.delayed(Duration.zero);
      // After r1+r2 report, w3 runs serially, then r4 + keychainList run concurrently.
      expect(log, [
        'start:r1',
        'start:r2',
        'replace:w3',
        'start:r4',
        'keychainList',
      ]);

      read4.complete({
        'bytes': Uint8List.fromList([4]),
      });
      await running;
      expect(mockApi.outcomes.length, 5);
      expect(mockApi.claims, [t3]);
    });

    test('maps 3-state clipboard clear, unknown file error -> unexpected, destinationIdentity, and !claim LocalIpcSend -> null', () async {
      final token = BigInt.from(99);
      final host = EffectHost(
        const PlatformChannel(),
        observeSystemEvents: false,
      );
      addTearDown(host.dispose);

      // 1. Clipboard 3-state straight to Core (no bool compat).
      for (final (wire, expected) in [
        ('cleared', ClipboardClearResultView.cleared),
        ('ownerChanged', ClipboardClearResultView.ownerChanged),
        ('failed', ClipboardClearResultView.failed),
        (true, ClipboardClearResultView.failed),
      ]) {
        mockApi.outcomes.clear();
        messenger.setMockMethodCallHandler(platformChannel, (_) async => wire);
        await host.run(
          replyOf([
            EffectView.clipboardClearIfToken(
              token: token,
              clipboardToken: 'clip',
            ),
          ]),
        );
        expect(
          mockApi.outcomes.single,
          OutcomeInput.clipboardCleared(token: token, result: expected),
        );
      }

      // 2. Unknown FileError code -> unexpected (not outcomeUncertain), outcomeUncertain -> outcomeUncertain.
      mockApi.outcomes.clear();
      mockApi.available.add(token);
      messenger.setMockMethodCallHandler(
        platformChannel,
        (_) async => throw PlatformException(code: 'weirdVendorCode'),
      );
      await host.run(
        replyOf([
          EffectView.atomicReplace(
            token: token,
            reference: 'f',
            bytes: Uint8List.fromList([1]),
          ),
        ]),
      );
      expect(
        mockApi.outcomes.single,
        OutcomeInput.fileReplaced(
          token: token,
          error: FileErrorView.unexpected,
        ),
      );

      // 3. PickSaveFile forwards destinationIdentity.
      mockApi.outcomes.clear();
      messenger.setMockMethodCallHandler(
        platformChannel,
        (_) async => {
          'token': 'g-1',
          'displayName': 'new.kdbx',
          'destinationIdentity': {'scope': 'vol', 'value': 'id-9'},
        },
      );
      await host.run(
        replyOf([
          EffectView.pickSaveFile(
            token: token,
            suggestedName: 'new.kdbx',
            extensions: ['kdbx'],
          ),
        ]),
      );
      expect(
        mockApi.outcomes.single,
        OutcomeInput.saveFilePicked(
          token: token,
          grant: const SaveGrantView(
            token: 'g-1',
            displayName: 'new.kdbx',
            destinationIdentity: FileIdentityView(scope: 'vol', value: 'id-9'),
          ),
        ),
      );

      // 4. LocalIpcSend !claim skips native call, wipes bytes, and emits NO synthetic invalidReference.
      mockApi.outcomes.clear();
      var ipcCalled = false;
      messenger.setMockMethodCallHandler(platformChannel, (_) async {
        ipcCalled = true;
        return null;
      });
      final payload = Uint8List.fromList([7, 8]);
      await host.run(
        replyOf([
          EffectView.localIpcSend(
            token: token,
            connectionId: 'c1',
            bytes: payload,
          ),
        ]),
      );
      expect(ipcCalled, isFalse);
      expect(payload, Uint8List(2));
      expect(mockApi.outcomes, isEmpty);
    });

    testWidgets(
      'removes WakeAt coalescing & Android fake Woke while keeping 1s activity throttle',
      (t) async {
        MockStreamHandlerEventSink? sink;
        messenger.setMockStreamHandler(
          eventChannel,
          MockStreamHandler.inline(
            onListen: (_, s) {
              sink = s;
            },
          ),
        );

        var now = BigInt.from(1000);
        final host = EffectHost(const PlatformChannel(), clock: () => now);
        addTearDown(host.dispose);

        // Later WakeAt replaces earlier WakeAt (no stale smaller deadline coalescing).
        await host.run(
          replyOf([EffectView.wakeAt(atMs: now + BigInt.from(5000))]),
        );
        await host.run(
          replyOf([EffectView.wakeAt(atMs: now + BigInt.from(60000))]),
        );
        await t.pump(const Duration(seconds: 6));
        expect(mockApi.outcomes, isEmpty);

        now += BigInt.from(60000);
        await t.pump(const Duration(seconds: 55));
        expect(mockApi.outcomes, [const OutcomeInput.woke()]);

        // Android stateChanged must NOT emit fake Woke.
        mockApi.outcomes.clear();
        sink?.success({'event': 'stateChanged'});
        await t.pump();
        expect(mockApi.outcomes, isEmpty);

        // 1s activity throttle kept.
        await host.activity();
        await host.activity();
        now += BigInt.from(999);
        await host.activity();
        expect(mockApi.activities, hasLength(1));
        now += BigInt.from(1);
        await host.activity();
        expect(mockApi.activities, hasLength(2));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );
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
            theme: keeluneTheme(brightness: Brightness.light),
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
                ReplyView(
                  changed: false,
                  effects: const [],
                  events: [EventView.closeSaveSettled(requestId: requestId)],
                ),
              );
            });
            return const CloseReplyView.waitForSave();
          }
          return const CloseReplyView.allow(reply: _Phase0MockApi.emptyReply);
        };

        final approved = await handleCloseRequest(
          host,
          navigator,
          const PlatformChannel(),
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
            theme: keeluneTheme(brightness: Brightness.light),
            home: const Scaffold(body: Text('main')),
          ),
        );

        var allow = false;
        mockApi.onRequestClose = (_, _, _) => allow
            ? const CloseReplyView.allow(reply: _Phase0MockApi.emptyReply)
            : const CloseReplyView.waitForSave();

        bool? result;
        final future = handleCloseRequest(
          host,
          navigator,
          const PlatformChannel(),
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
          const ReplyView(
            changed: false,
            effects: [],
            events: [EventView.closeSaveSettled(requestId: 'other-req')],
          ),
        );
        await t.pump();
        expect(result, isNull);
        expect(mockApi.closeRequests, hasLength(1));

        // Matching requestId settles WaitForSave and triggers single resume request.
        allow = true;
        await host.run(
          const ReplyView(
            changed: false,
            effects: [],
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
        final peerAController = StreamController<void>.broadcast();
        final peerBController = StreamController<void>.broadcast();
        addTearDown(() async {
          await peerAController.close();
          await peerBController.close();
        });

        final platformA = _PeerPlatform(
          peerChanges: peerAController.stream,
          onNotifyPeer: () => peerBController.add(null),
        );
        final platformB = _PeerPlatform(
          peerChanges: peerBController.stream,
          onNotifyPeer: () => peerAController.add(null),
        );

        final hostA = EffectHost(platformA, observeSystemEvents: false);
        final hostB = EffectHost(platformB, observeSystemEvents: false);
        addTearDown(hostA.dispose);
        addTearDown(hostB.dispose);

        final navB = GlobalKey<NavigatorState>();
        await t.pumpWidget(
          MaterialApp(
            navigatorKey: navB,
            theme: keeluneTheme(brightness: Brightness.light),
            home: const Scaffold(body: Text('settings')),
          ),
        );

        // Case 1: peer save succeeds -> Core returns Allow.
        var settledOutcome = const CloseReplyView.waitForSave();
        mockApi.onRequestClose = (_, _, _) => settledOutcome;

        final closeSuccess = handleCloseRequest(
          hostB,
          navB,
          platformB,
          'sec-cross-ok',
          CloseScopeView.secondaryWindow,
          canRequestClose: () => true,
          hasUnsubmittedInput: () => false,
        );
        await t.pump();
        expect(find.byKey(const Key('close-flow-saving')), findsOneWidget);

        settledOutcome = const CloseReplyView.allow(
          reply: _Phase0MockApi.emptyReply,
        );
        // Host A finishes save with changed: true (CloseSaveSettled only on hostA).
        await hostA.run(
          const ReplyView(
            changed: true,
            effects: [],
            events: [EventView.closeSaveSettled(requestId: 'sec-cross-ok')],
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
          platformB,
          'sec-cross-fail',
          CloseScopeView.secondaryWindow,
          canRequestClose: () => true,
          hasUnsubmittedInput: () => false,
        );
        await t.pump();
        expect(find.byKey(const Key('close-flow-saving')), findsOneWidget);

        settledOutcome = const CloseReplyView.cancel();
        await hostA.run(
          const ReplyView(
            changed: true,
            effects: [],
            events: [EventView.closeSaveSettled(requestId: 'sec-cross-fail')],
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

        final platformB = _PeerPlatform(
          peerChanges: peerBController.stream,
          onNotifyPeer: () {},
        );
        final hostB = EffectHost(platformB, observeSystemEvents: false);
        addTearDown(hostB.dispose);

        final navB = GlobalKey<NavigatorState>();
        await t.pumpWidget(
          MaterialApp(
            navigatorKey: navB,
            theme: keeluneTheme(brightness: Brightness.light),
            home: const Scaffold(body: Text('settings')),
          ),
        );

        // 1. Unrelated peer change -> Core returns WaitForSave again (never falls back to continueEditing).
        var callCount = 0;
        mockApi.onRequestClose = (_, _, _) {
          callCount++;
          if (callCount < 3) return const CloseReplyView.waitForSave();
          return const CloseReplyView.allow(reply: _Phase0MockApi.emptyReply);
        };

        bool? approved;
        final pending = handleCloseRequest(
          hostB,
          navB,
          platformB,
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
          return const CloseReplyView.allow(reply: _Phase0MockApi.emptyReply);
        };
        final lostWakeOk = await handleCloseRequest(
          hostB,
          navB,
          platformB,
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
          platformB,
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
            theme: keeluneTheme(brightness: Brightness.light),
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
          return const CloseReplyView.allow(reply: _Phase0MockApi.emptyReply);
        };

        final approved = await handleCloseRequest(
          spyHost,
          nav,
          platform,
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
        final platform = _PeerPlatform(
          peerChanges: peerController.stream,
          onNotifyPeer: () {},
        );
        final host = EffectHost(platform, observeSystemEvents: false);
        addTearDown(host.dispose);

        final nav = GlobalKey<NavigatorState>();
        await t.pumpWidget(
          MaterialApp(
            navigatorKey: nav,
            theme: keeluneTheme(brightness: Brightness.light),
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
          return const CloseReplyView.allow(reply: _Phase0MockApi.emptyReply);
        };

        final pending = handleCloseRequest(
          host,
          nav,
          platform,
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
            theme: keeluneTheme(brightness: Brightness.light),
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
            const CloseReplyView.allow(reply: _Phase0MockApi.emptyReply);

        final pending = handleCloseRequestWithNavigator(
          host,
          capturedNav,
          const PlatformChannel(),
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
        final platform = _PeerPlatform(
          peerChanges: peerController.stream,
          onNotifyPeer: () {},
        );
        final host = EffectHost(platform, observeSystemEvents: false);
        addTearDown(host.dispose);

        // 1. Null nav on Confirm safely returns false and cancels with continueEditing.
        mockApi.onRequestClose = (_, _, _) =>
            const CloseReplyView.confirm(canSave: false);
        final nullResult = await handleCloseRequestWithNavigator(
          host,
          null,
          platform,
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
            theme: keeluneTheme(brightness: Brightness.light),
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
          return const CloseReplyView.allow(reply: _Phase0MockApi.emptyReply);
        };

        final unmountedPending = handleCloseRequestWithNavigator(
          host,
          routeNav,
          platform,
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
        final platform = _PeerPlatform(
          peerChanges: peerController.stream,
          onNotifyPeer: () {},
        );
        final host = EffectHost(platform, observeSystemEvents: false);
        addTearDown(host.dispose);

        final navKey = GlobalKey<NavigatorState>();
        var phase = 0;
        mockApi.onRequestClose = (_, _, _) {
          phase++;
          if (phase == 1) return const CloseReplyView.waitForSave();
          return const CloseReplyView.confirm(canSave: false);
        };
        mockApi.onDecideClose = (_, _) =>
            const CloseReplyView.allow(reply: _Phase0MockApi.emptyReply);

        // Start close request while navKey.currentState is still null.
        expect(navKey.currentState, isNull);
        final pending = handleCloseRequest(
          host,
          navKey,
          platform,
          'async-mount',
          CloseScopeView.window,
          canRequestClose: () => true,
          hasUnsubmittedInput: () => true,
        );

        // Mount Navigator asynchronously before WaitForSave settles.
        await t.pumpWidget(
          MaterialApp(
            navigatorKey: navKey,
            theme: keeluneTheme(brightness: Brightness.light),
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

        mockApi.onMenuSnapshot = (_) => const MenuSnapshotView(
          items: [
            BoundMenuItemView(
              visible: true,
              id: 'copy',
              action: MenuItemActionView.copy,
              enabled: true,
              reference: 'ref-copy',
            ),
          ],
          reply: _Phase0MockApi.emptyReply,
        );
        mockApi.onMenuExecute = (_, _) => const MenuResultView(
          action: 'textSelectAll',
          reply: _Phase0MockApi.emptyReply,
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
            theme: keeluneTheme(brightness: Brightness.light),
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
            theme: keeluneTheme(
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
            theme: keeluneTheme(brightness: Brightness.light),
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
            theme: keeluneTheme(brightness: Brightness.light),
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
          theme: keeluneTheme(brightness: Brightness.light),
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
        '12.0 MiB',
      );
    });

    testWidgets('shared widgets render cleanly', (t) async {
      expect(entryFieldLabel(FieldRoleView.password, 'Password'), '密码');
      expect(entryFieldLabel(FieldRoleView.custom, 'PIN'), 'PIN');

      await t.pumpWidget(
        MaterialApp(
          theme: keeluneTheme(brightness: Brightness.light),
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
