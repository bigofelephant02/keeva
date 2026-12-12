import 'dart:async' show Completer, unawaited;

import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart'
    show
        ByteData,
        EventChannel,
        MethodCall,
        MethodChannel,
        MissingPluginException,
        PlatformException,
        StandardMethodCodec;
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/host/effect_host.dart';
import 'package:keelune/main.dart' show bindAutofillApp;
import 'package:keelune/pages/autofill_picker.dart';
import 'package:keelune/pages/unlock_page.dart';
import 'package:keelune/platform/android_fill_bridge.dart';
import 'package:keelune/platform/platform_channel.dart';
import 'package:keelune/src/rust/api/access.dart';
import 'package:keelune/src/rust/api/autofill.dart';
import 'package:keelune/src/rust/api/remote.dart';
import 'package:keelune/src/rust/api/session_views.dart' show ReplyView;
import 'package:keelune/src/rust/frb_generated.dart';
import 'package:keelune/theme/theme.dart';
import 'package:keelune/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

import 'support/access_fixture.dart';

class _AutofillApi extends AccessFixture {
  void resetAutofill() {
    recent = const [
      VaultSummary(
        sourceKind: VaultSourceKindView.local,
        id: 'vault-a',
        displayName: 'Synthetic Vault',
        fileName: 'Synthetic.kdbx',
        directory: '/synthetic',
        readOnly: false,
        canRevealInFileManager: true,
      ),
    ];
    target = recent.first;
    phase = AccessPhase.locked;
    biometric = null;
    issue = null;
    intents.clear();
    systemAutofillQueries.clear();
    onSystemAutofillQuery = null;
  }
}

class _Platform extends PlatformChannel {
  @override
  Stream<void> stateChanges() => const Stream.empty();
  @override
  Future<void> notifyStateChanged() async {}
  @override
  Future<WindowInsets?> probeWindowInsets() async => null;
  @override
  Stream<WindowInsets> windowInsetsChanges() => const Stream.empty();
  @override
  Future<void> reattachEventStream() async {}
}

class _ModalProbe extends StatefulWidget {
  const _ModalProbe({required this.onDispose});

  final VoidCallback onDispose;

  @override
  State<_ModalProbe> createState() => _ModalProbeState();
}

class _ModalProbeState extends State<_ModalProbe> {
  @override
  void dispose() {
    widget.onDispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      const SizedBox.shrink(key: Key('modal-probe'));
}

void main() {
  final api = _AutofillApi();
  RustLib.initMock(api: api);

  setUp(api.resetAutofill);

  const defaultRequest = PendingSystemFillRequest(
    mode: 'autofill',
    appId: 'com.android.chrome',
    webDomain: 'example.invalid',
    webScheme: 'https',
    webOriginVerifiedByOs: false,
    fieldSet: SystemAutofillFieldSetView.usernamePassword,
    requireUsernameAndPassword: false,
    targetLabel: 'example.invalid',
  );

  Future<
    ({
      EffectHost host,
      List<MethodCall> bridgeCalls,
      void Function(AccessPhase) setPhase,
    })
  >
  mount(
    WidgetTester tester, {
    PendingSystemFillRequest request = defaultRequest,
    Object? Function(MethodCall call)? onBridge,
  }) async {
    final bridgeCalls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockStreamHandler(
      const EventChannel('keelune/platform/events'),
      MockStreamHandler.inline(onListen: (_, _) {}),
    );
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('keelune/system_fill'),
      (call) async {
        bridgeCalls.add(call);
        return onBridge?.call(call);
      },
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('keelune/system_fill'),
        null,
      );
    });

    final host = EffectHost(_Platform(), observeSystemEvents: false);
    addTearDown(host.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: keeluneTheme(brightness: Brightness.light)
            .copyWith(platform: TargetPlatform.android),
        home: AutofillFlowPage(
          host: host,
          bridge: const AndroidFillBridge(),
          request: request,
          clock: () => BigInt.from(12_345),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return (
      host: host,
      bridgeCalls: bridgeCalls,
      setPhase: (AccessPhase phase) {
        api.phase = phase;
        host.notifyChanged();
      },
    );
  }

  testWidgets('锁定时展示解锁页，点取消通知宿主，解锁后自动查询候选', (tester) async {
    api.onSystemAutofillQuery = (_) =>
        const SystemAutofillQueryResultView.candidates(
          targetLabel: 'example.invalid',
          showAppSearch: true,
          items: [
            SystemAutofillCandidateView(
              entryToken: 'tok-1',
              title: 'Synthetic Login',
              username: 'alice',
              primaryDisplay: 'Synthetic Login',
              secondaryDisplay: 'alice',
              hasTotp: false,
              matchLevel: SystemAutofillMatchLevelView.host,
              requiresConfirmation: false,
            ),
          ],
        );

    final mounted = await mount(tester);
    expect(find.byType(UnlockPage), findsOneWidget);

    await tester.tap(find.byKey(const Key('autofill-cancel')));
    await tester.pumpAndSettle();
    expect(mounted.bridgeCalls.map((c) => c.method), ['cancelFill']);

    mounted.setPhase(AccessPhase.unlocked);
    await tester.pumpAndSettle();

    expect(find.byType(UnlockPage), findsNothing);
    expect(find.text('Synthetic Login'), findsOneWidget);
    expect(find.text('alice · 精确匹配'), findsOneWidget);
    expect(api.systemAutofillQueries, hasLength(1));
  });

  testWidgets('点击受信任候选直接单次释放并回填', (tester) async {
    api.phase = AccessPhase.unlocked;
    api.onSystemAutofillQuery = (_) =>
        const SystemAutofillQueryResultView.candidates(
          targetLabel: 'example.invalid',
          showAppSearch: true,
          items: [
            SystemAutofillCandidateView(
              entryToken: 'tok-host',
              title: 'Synthetic Host',
              username: 'alice',
              primaryDisplay: 'Synthetic Host',
              secondaryDisplay: 'alice',
              hasTotp: true,
              matchLevel: SystemAutofillMatchLevelView.host,
              requiresConfirmation: false,
            ),
          ],
        );
    final mounted = await mount(tester);
    await tester.tap(find.byKey(const ValueKey('autofill-candidate-tok-host')));
    await tester.pumpAndSettle();

    // Dart never releases credentials: the host does it through JNI.
    expect(mounted.bridgeCalls, hasLength(1));
    expect(mounted.bridgeCalls.single.method, 'completeFill');
    final args = mounted.bridgeCalls.single.arguments as Map<Object?, Object?>;
    expect(args['entryToken'], 'tok-host');
    expect(args['confirmed'], isFalse);
    expect(args.containsKey('password'), isFalse);
    expect(args.containsKey('totp'), isFalse);
  });

  testWidgets('跨来源或手动搜索候选弹出明确来源确认，确认后才释放', (tester) async {
    api.phase = AccessPhase.unlocked;
    api.onSystemAutofillQuery = (query) =>
        SystemAutofillQueryResultView.candidates(
          targetLabel: 'other.invalid',
          showAppSearch: true,
          items: [
            if (query.search == 'synth')
              const SystemAutofillCandidateView(
                entryToken: 'tok-manual',
                title: 'Manual Entry',
                username: 'bob',
                primaryDisplay: 'Manual Entry',
                secondaryDisplay: 'bob',
                hasTotp: false,
                matchLevel: SystemAutofillMatchLevelView.manual,
                requiresConfirmation: true,
              ),
          ],
        );
    final mounted = await mount(
      tester,
      onBridge: (call) {
        if (call.method != 'completeFill') return null;
        final args = call.arguments as Map<Object?, Object?>;
        if (args['confirmed'] == true) return {'status': 'done'};
        return {
          'status': 'needsConfirmation',
          'targetLabel': 'other.invalid',
          'entryTitle': 'Manual Entry',
        };
      },
    );
    expect(find.byKey(const Key('autofill-empty')), findsOneWidget);

    await tester.enterText(find.byKey(const Key('autofill-search')), 'synth');
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
    expect(find.text('Manual Entry'), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey('autofill-candidate-tok-manual')),
    );
    await tester.pumpAndSettle();
    expect(find.byType(KConfirmation), findsOneWidget);
    expect(find.text('将此条目的凭据填入 other.invalid。'), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.byType(KConfirmation),
        matching: find.text('取消'),
      ),
    );
    await tester.pumpAndSettle();
    expect(mounted.bridgeCalls.map((c) => (c.arguments as Map)['confirmed']), [
      false,
    ]);

    await tester.tap(
      find.byKey(const ValueKey('autofill-candidate-tok-manual')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(KConfirmation),
        matching: find.text('确认填充'),
      ),
    );
    await tester.pumpAndSettle();

    final calls = mounted.bridgeCalls.map((c) => c.arguments as Map).toList();
    expect(calls.map((c) => c['entryToken']), everyElement('tok-manual'));
    expect(calls.map((c) => c['confirmed']), [false, false, true]);
  });

  testWidgets('凭据管理器认证模式选择跨来源条目时先确认并交回 token', (tester) async {
    api.phase = AccessPhase.unlocked;
    api.onSystemAutofillQuery = (_) =>
        const SystemAutofillQueryResultView.candidates(
          targetLabel: 'com.example.app',
          showAppSearch: true,
          items: [
            SystemAutofillCandidateView(
              entryToken: 'tok-cred',
              title: 'Cred Entry',
              username: 'carol',
              primaryDisplay: 'Cred Entry',
              secondaryDisplay: 'carol',
              hasTotp: false,
              matchLevel: SystemAutofillMatchLevelView.manual,
              requiresConfirmation: true,
            ),
          ],
        );

    final mounted = await mount(
      tester,
      request: const PendingSystemFillRequest(
        mode: 'credential_auth',
        appId: 'com.example.app',
        fieldSet: SystemAutofillFieldSetView.usernamePassword,
        requireUsernameAndPassword: true,
        targetLabel: 'com.example.app',
      ),
      onBridge: (call) =>
          call.method == 'completeFill' ? {'status': 'done'} : null,
    );

    await tester.tap(find.byKey(const ValueKey('autofill-candidate-tok-cred')));
    await tester.pumpAndSettle();
    expect(find.byType(KConfirmation), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.byType(KConfirmation),
        matching: find.text('确认填充'),
      ),
    );
    await tester.pumpAndSettle();

    expect(mounted.bridgeCalls.single.method, 'completeFill');
    final args = mounted.bridgeCalls.single.arguments as Map<Object?, Object?>;
    expect(args['entryToken'], 'tok-cred');
    expect(args['title'], 'Cred Entry');
    expect(args['username'], 'carol');
    expect(args['confirmed'], isTrue);
  });

  testWidgets('令牌过期时提示并自动重新匹配', (tester) async {
    api.phase = AccessPhase.unlocked;
    var generation = 0;
    api.onSystemAutofillQuery = (_) {
      generation++;
      return SystemAutofillQueryResultView.candidates(
        targetLabel: 'example.invalid',
        showAppSearch: true,
        items: [
          SystemAutofillCandidateView(
            entryToken: 'tok-$generation',
            title: 'Fresh $generation',
            username: 'alice',
            primaryDisplay: 'Fresh $generation',
            secondaryDisplay: 'alice',
            hasTotp: false,
            matchLevel: SystemAutofillMatchLevelView.host,
            requiresConfirmation: false,
          ),
        ],
      );
    };
    await mount(
      tester,
      onBridge: (call) =>
          call.method == 'completeFill' ? {'status': 'expired'} : null,
    );
    await tester.tap(find.byKey(const ValueKey('autofill-candidate-tok-1')));
    await tester.pumpAndSettle();

    expect(find.text('匹配结果已过期，已重新匹配。'), findsOneWidget);
    expect(find.text('Fresh 2'), findsOneWidget);
  });

  testWidgets('凭据管理器认证模式空回执按 failed 诚实提示', (tester) async {
    api.phase = AccessPhase.unlocked;
    api.onSystemAutofillQuery = (_) =>
        const SystemAutofillQueryResultView.candidates(
          targetLabel: 'com.example.app',
          showAppSearch: true,
          items: [
            SystemAutofillCandidateView(
              entryToken: 'tok-cred-null',
              title: 'Cred Entry',
              username: 'carol',
              primaryDisplay: 'Cred Entry',
              secondaryDisplay: 'carol',
              hasTotp: false,
              matchLevel: SystemAutofillMatchLevelView.app,
              requiresConfirmation: false,
            ),
          ],
        );

    final mounted = await mount(
      tester,
      request: const PendingSystemFillRequest(
        mode: 'credential_auth',
        appId: 'com.example.app',
        fieldSet: SystemAutofillFieldSetView.usernamePassword,
        requireUsernameAndPassword: true,
        targetLabel: 'com.example.app',
      ),
      onBridge: (_) => null,
    );

    await tester.tap(
      find.byKey(const ValueKey('autofill-candidate-tok-cred-null')),
    );
    await tester.pumpAndSettle();

    expect(mounted.bridgeCalls.single.method, 'completeFill');
    expect((mounted.bridgeCalls.single.arguments as Map)['confirmed'], isFalse);
    expect(find.text('无法完成填充。'), findsOneWidget);
  });

  group('Autofill engine park acknowledgment', () {
    const codec = StandardMethodCodec();
    const fillChannelName = 'keelune/system_fill';

    Future<Object?> sendPendingChanged(
      WidgetTester tester, {
      void Function(ByteData? raw)? onRawReply,
    }) async {
      ByteData? captured;
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        fillChannelName,
        codec.encodeMethodCall(const MethodCall('pendingFillRequestChanged')),
        (reply) {
          captured = reply;
          onRawReply?.call(reply);
        },
      );
      if (captured == null) {
        fail('Expected non-null platform reply envelope');
      }
      return codec.decodeEnvelope(captured!);
    }

    Future<({AutofillBridgeController controller, EffectHost host})>
    mountHostedAutofill(
      WidgetTester tester, {
      required Future<Object?> Function(MethodCall call) onBridge,
      Future<void> Function()? onRefreshPlatform,
      Future<bool> Function()? onParkCleanup,
      PendingSystemFillRequest? initialRequest,
    }) async {
      tester.binding.defaultBinaryMessenger.setMockStreamHandler(
        const EventChannel('keelune/platform/events'),
        MockStreamHandler.inline(onListen: (_, _) {}),
      );
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel(fillChannelName),
        onBridge,
      );
      addTearDown(() {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel(fillChannelName),
          null,
        );
      });

      final host = EffectHost(_Platform(), observeSystemEvents: false);
      addTearDown(host.dispose);
      const bridge = AndroidFillBridge();
      final controller = AutofillBridgeController(
        bridge: bridge,
        onRefreshPlatform: onRefreshPlatform,
        onParkCleanup: onParkCleanup,
        initialRequest: initialRequest,
      )..listen();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: keeluneTheme(brightness: Brightness.light)
              .copyWith(platform: TargetPlatform.android),
          home: KeyedSubtree(
            key: const Key('autofill-home'),
            child: ListenableBuilder(
              listenable: controller,
              builder: (context, _) {
                final request = controller.request;
                if (request == null) return const SizedBox.shrink();
                return AutofillFlowPage(
                  key: controller.requestKey,
                  host: host,
                  bridge: bridge,
                  request: request,
                  clock: () => BigInt.from(12_345),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return (controller: controller, host: host);
    }

    testWidgets(
      'setPendingFillRequestChangedHandler awaits Future<bool> handler and encodes bool wire ack',
      (tester) async {
        const bridge = AndroidFillBridge();
        var pending = Completer<bool>();
        bridge.setPendingFillRequestChangedHandler(() => pending.future);
        addTearDown(() => bridge.setPendingFillRequestChangedHandler(null));

        ByteData? firstReply;
        final pushDone = tester.binding.defaultBinaryMessenger
            .handlePlatformMessage(
              fillChannelName,
              codec.encodeMethodCall(
                const MethodCall('pendingFillRequestChanged'),
              ),
              (reply) => firstReply = reply,
            );
        await tester.idle();
        expect(firstReply, isNull);

        pending.complete(true);
        await pushDone;
        expect(firstReply, isNotNull);
        expect(codec.decodeEnvelope(firstReply!), isTrue);

        pending = Completer<bool>();
        final secondFuture = sendPendingChanged(tester);
        pending.complete(false);
        expect(await secondFuture, isFalse);
      },
    );

    testWidgets(
      'listen acks true only after onRefreshPlatform, explicit parked state, and AutofillFlowPage unmount frame',
      (tester) async {
        final refreshGate = Completer<void>();
        final pendingGate = Completer<Map<String, Object?>?>();
        final trace = <String>[];

        await mountHostedAutofill(
          tester,
          initialRequest: defaultRequest,
          onRefreshPlatform: () async {
            trace.add('refresh:start');
            await refreshGate.future;
            trace.add('refresh:end');
          },
          onBridge: (call) async {
            if (call.method == 'getPendingFillRequest') {
              trace.add('getPending:start');
              final result = await pendingGate.future;
              trace.add('getPending:end');
              return result;
            }
            return null;
          },
        );
        expect(find.byType(AutofillFlowPage), findsOneWidget);

        ByteData? wireReply;
        final pushFuture = tester.binding.defaultBinaryMessenger
            .handlePlatformMessage(
              fillChannelName,
              codec.encodeMethodCall(
                const MethodCall('pendingFillRequestChanged'),
              ),
              (reply) => wireReply = reply,
            );
        await tester.idle();
        expect(trace, ['refresh:start']);
        expect(wireReply, isNull);
        expect(find.byType(AutofillFlowPage), findsOneWidget);

        refreshGate.complete();
        await tester.idle();
        expect(trace, ['refresh:start', 'refresh:end', 'getPending:start']);
        expect(wireReply, isNull);
        expect(find.byType(AutofillFlowPage), findsOneWidget);

        pendingGate.complete({'state': 'parked'});
        await tester.idle();
        expect(trace, [
          'refresh:start',
          'refresh:end',
          'getPending:start',
          'getPending:end',
        ]);
        // Before an actual frame renders, AutofillFlowPage is still mounted and ack must wait.
        expect(find.byType(AutofillFlowPage), findsOneWidget);
        expect(wireReply, isNull);

        await tester.pump();
        await pushFuture;
        expect(find.byType(AutofillFlowPage), findsNothing);
        final parked = tester.widget<SizedBox>(
          find.descendant(
            of: find.byKey(const Key('autofill-home')),
            matching: find.byType(SizedBox),
          ),
        );
        expect(parked.width, 0.0);
        expect(parked.height, 0.0);
        expect(wireReply, isNotNull);
        expect(codec.decodeEnvelope(wireReply!), isTrue);
      },
    );

    testWidgets(
      'active request keeps AutofillFlowPage mounted and acks false',
      (tester) async {
        await mountHostedAutofill(
          tester,
          initialRequest: defaultRequest,
          onBridge: (call) async {
            if (call.method == 'getPendingFillRequest') {
              return {
                'state': 'active',
                'mode': 'autofill',
                'appId': 'org.example.next',
                'webDomain': 'next.invalid',
                'webScheme': 'https',
              };
            }
            return null;
          },
        );

        final ack = await sendPendingChanged(tester);
        await tester.pumpAndSettle();
        expect(ack, isFalse);
        expect(find.byType(AutofillFlowPage), findsOneWidget);
      },
    );

    testWidgets(
      'no listeners safely skips render frame and acks true when pending state is parked',
      (tester) async {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel(fillChannelName),
          (call) async => call.method == 'getPendingFillRequest'
              ? const {'state': 'parked'}
              : null,
        );
        addTearDown(() {
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            const MethodChannel(fillChannelName),
            null,
          );
        });

        final controller = AutofillBridgeController(
          bridge: const AndroidFillBridge(),
        )..listen();
        addTearDown(controller.dispose);

        ByteData? wireReply;
        final pushFuture = tester.binding.defaultBinaryMessenger
            .handlePlatformMessage(
              fillChannelName,
              codec.encodeMethodCall(
                const MethodCall('pendingFillRequestChanged'),
              ),
              (reply) => wireReply = reply,
            );
        await tester.idle();
        expect(wireReply, isNotNull);
        await pushFuture;
        expect(codec.decodeEnvelope(wireReply!), isTrue);
        expect(controller.request, isNull);
      },
    );

    testWidgets(
      'dispose while waiting for unmount frame completes immediately with false',
      (tester) async {
        final hosted = await mountHostedAutofill(
          tester,
          initialRequest: defaultRequest,
          onBridge: (call) async => call.method == 'getPendingFillRequest'
              ? const {'state': 'parked'}
              : null,
        );

        ByteData? wireReply;
        final pushFuture = tester.binding.defaultBinaryMessenger
            .handlePlatformMessage(
              fillChannelName,
              codec.encodeMethodCall(
                const MethodCall('pendingFillRequestChanged'),
              ),
              (reply) => wireReply = reply,
            );
        await tester.idle();
        expect(wireReply, isNull);

        hosted.controller.dispose();
        await pushFuture;
        expect(wireReply, isNotNull);
        expect(codec.decodeEnvelope(wireReply!), isFalse);
      },
    );

    testWidgets(
      'dispose during in-flight getPendingFillRequest returns false even when native returns null',
      (tester) async {
        final pendingGate = Completer<Map<String, Object?>?>();
        final hosted = await mountHostedAutofill(
          tester,
          initialRequest: defaultRequest,
          onBridge: (call) async {
            if (call.method == 'getPendingFillRequest') {
              return pendingGate.future;
            }
            return null;
          },
        );

        ByteData? wireReply;
        final pushFuture = tester.binding.defaultBinaryMessenger
            .handlePlatformMessage(
              fillChannelName,
              codec.encodeMethodCall(
                const MethodCall('pendingFillRequestChanged'),
              ),
              (reply) => wireReply = reply,
            );
        await tester.idle();
        expect(wireReply, isNull);

        hosted.controller.dispose();
        pendingGate.complete({'state': 'parked'});
        await pushFuture;
        expect(wireReply, isNotNull);
        expect(codec.decodeEnvelope(wireReply!), isFalse);
      },
    );

    testWidgets(
      'newRequest arriving during unmount frame wait rejects stale park and mounts new AutofillFlowPage',
      (tester) async {
        api.phase = AccessPhase.unlocked;
        api.onSystemAutofillQuery = (q) =>
            SystemAutofillQueryResultView.candidates(
              targetLabel: q.target.webDomain ?? '',
              showAppSearch: true,
              items: const [],
            );
        var callIndex = 0;
        final hosted = await mountHostedAutofill(
          tester,
          initialRequest: defaultRequest,
          onBridge: (call) async {
            if (call.method == 'getPendingFillRequest') {
              callIndex++;
              if (callIndex == 1) return {'state': 'parked'};
              return {
                'state': 'active',
                'mode': 'autofill',
                'appId': 'org.example.resumed',
                'webDomain': 'resumed.invalid',
                'webScheme': 'https',
              };
            }
            return null;
          },
        );

        ByteData? firstReply;
        final firstPush = tester.binding.defaultBinaryMessenger
            .handlePlatformMessage(
              fillChannelName,
              codec.encodeMethodCall(
                const MethodCall('pendingFillRequestChanged'),
              ),
              (reply) => firstReply = reply,
            );
        await tester.idle();
        expect(firstReply, isNull);

        ByteData? secondReply;
        final secondPush = tester.binding.defaultBinaryMessenger
            .handlePlatformMessage(
              fillChannelName,
              codec.encodeMethodCall(
                const MethodCall('pendingFillRequestChanged'),
              ),
              (reply) => secondReply = reply,
            );

        await firstPush;
        await secondPush;
        await tester.pumpAndSettle();

        expect(firstReply, isNotNull);
        expect(codec.decodeEnvelope(firstReply!), isFalse);
        expect(secondReply, isNotNull);
        expect(codec.decodeEnvelope(secondReply!), isFalse);
        expect(hosted.controller.request?.appId, 'org.example.resumed');
        expect(find.byType(AutofillFlowPage), findsOneWidget);
        expect(find.text('resumed.invalid'), findsOneWidget);
      },
    );

    testWidgets(
      'late null from superseded reload does not ack true when newer request arrives',
      (tester) async {
        final firstPending = Completer<Map<String, Object?>?>();
        final secondPending = Completer<Map<String, Object?>?>();
        var callIndex = 0;

        final hosted = await mountHostedAutofill(
          tester,
          initialRequest: defaultRequest,
          onBridge: (call) async {
            if (call.method == 'getPendingFillRequest') {
              callIndex++;
              if (callIndex == 1) return firstPending.future;
              return secondPending.future;
            }
            return null;
          },
        );

        ByteData? firstReply;
        final firstPush = tester.binding.defaultBinaryMessenger
            .handlePlatformMessage(
              fillChannelName,
              codec.encodeMethodCall(
                const MethodCall('pendingFillRequestChanged'),
              ),
              (reply) => firstReply = reply,
            );
        await tester.idle();
        expect(callIndex, 1);

        ByteData? secondReply;
        final secondPush = tester.binding.defaultBinaryMessenger
            .handlePlatformMessage(
              fillChannelName,
              codec.encodeMethodCall(
                const MethodCall('pendingFillRequestChanged'),
              ),
              (reply) => secondReply = reply,
            );
        await tester.idle();

        // Late parked for the first (superseded) reload must never ack true.
        firstPending.complete({'state': 'parked'});
        await firstPush;
        expect(codec.decodeEnvelope(firstReply!), isFalse);

        secondPending.complete({
          'state': 'active',
          'mode': 'autofill',
          'appId': 'org.example.fresh',
          'webDomain': 'fresh.invalid',
          'webScheme': 'https',
        });
        await secondPush;
        await tester.pumpAndSettle();

        expect(codec.decodeEnvelope(secondReply!), isFalse);
        expect(hosted.controller.request?.appId, 'org.example.fresh');
        expect(find.byType(AutofillFlowPage), findsOneWidget);
      },
    );

    testWidgets(
      'app pause while waiting for unmount frame returns false without hanging',
      (tester) async {
        addTearDown(() {
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
        });
        await mountHostedAutofill(
          tester,
          initialRequest: defaultRequest,
          onBridge: (call) async => call.method == 'getPendingFillRequest'
              ? const {'state': 'parked'}
              : null,
        );

        ByteData? wireReply;
        final pushFuture = tester.binding.defaultBinaryMessenger
            .handlePlatformMessage(
              fillChannelName,
              codec.encodeMethodCall(
                const MethodCall('pendingFillRequestChanged'),
              ),
              (reply) => wireReply = reply,
            );
        await tester.idle();
        expect(wireReply, isNull);

        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await pushFuture;
        expect(wireReply, isNotNull);
        expect(codec.decodeEnvelope(wireReply!), isFalse);
      },
    );

    testWidgets(
      'out-of-order late null after newer request already mounted never clears new request or acks true',
      (tester) async {
        final firstPending = Completer<Map<String, Object?>?>();
        final secondPending = Completer<Map<String, Object?>?>();
        var callIndex = 0;

        final hosted = await mountHostedAutofill(
          tester,
          initialRequest: defaultRequest,
          onBridge: (call) async {
            if (call.method == 'getPendingFillRequest') {
              callIndex++;
              if (callIndex == 1) return firstPending.future;
              return secondPending.future;
            }
            return null;
          },
        );

        ByteData? firstReply;
        final firstPush = tester.binding.defaultBinaryMessenger
            .handlePlatformMessage(
              fillChannelName,
              codec.encodeMethodCall(
                const MethodCall('pendingFillRequestChanged'),
              ),
              (reply) => firstReply = reply,
            );
        await tester.idle();

        ByteData? secondReply;
        final secondPush = tester.binding.defaultBinaryMessenger
            .handlePlatformMessage(
              fillChannelName,
              codec.encodeMethodCall(
                const MethodCall('pendingFillRequestChanged'),
              ),
              (reply) => secondReply = reply,
            );
        await tester.idle();

        // Second reload finishes first and mounts the new request.
        secondPending.complete({
          'state': 'active',
          'mode': 'autofill',
          'appId': 'org.example.newer',
          'webDomain': 'newer.invalid',
          'webScheme': 'https',
        });
        await secondPush;
        await tester.pumpAndSettle();
        expect(codec.decodeEnvelope(secondReply!), isFalse);
        expect(hosted.controller.request?.appId, 'org.example.newer');

        // Stale parked arrives after newer request is already active.
        firstPending.complete({'state': 'parked'});
        await firstPush;
        await tester.pump();
        expect(codec.decodeEnvelope(firstReply!), isFalse);
        expect(hosted.controller.request?.appId, 'org.example.newer');
        expect(find.byType(AutofillFlowPage), findsOneWidget);
      },
    );

    testWidgets(
      'MissingPluginException, PlatformException, malformed payload, and refresh error return false instead of parking',
      (tester) async {
        Future<bool> pushAndExpectImmediateReply() async {
          ByteData? wireReply;
          final pushFuture = tester.binding.defaultBinaryMessenger
              .handlePlatformMessage(
                fillChannelName,
                codec.encodeMethodCall(
                  const MethodCall('pendingFillRequestChanged'),
                ),
                (reply) => wireReply = reply,
              );
          await tester.idle();
          expect(wireReply, isNotNull);
          await pushFuture;
          return codec.decodeEnvelope(wireReply!) as bool;
        }

        // 1. Empty native channel reply -> MissingPluginException must return false.
        tester.binding.defaultBinaryMessenger.setMockMessageHandler(
          fillChannelName,
          (_) async => null,
        );
        addTearDown(() {
          tester.binding.defaultBinaryMessenger.setMockMessageHandler(
            fillChannelName,
            null,
          );
        });
        final headless = AutofillBridgeController(
          bridge: const AndroidFillBridge(),
        )..listen();
        addTearDown(headless.dispose);
        expect(await pushAndExpectImmediateReply(), isFalse);
        headless.dispose();

        // 2. PlatformException from getPendingFillRequest must return false immediately.
        await mountHostedAutofill(
          tester,
          initialRequest: defaultRequest,
          onBridge: (call) async {
            if (call.method == 'getPendingFillRequest') {
              throw PlatformException(code: 'unavailable');
            }
            return null;
          },
        );
        expect(await pushAndExpectImmediateReply(), isFalse);

        // 3. Explicit MissingPluginException from mock handler must return false.
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel(fillChannelName),
          (call) async {
            if (call.method == 'getPendingFillRequest') {
              throw MissingPluginException(call.method);
            }
            return null;
          },
        );
        expect(await pushAndExpectImmediateReply(), isFalse);

        // 4. Malformed payload without valid mode must return false.
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel(fillChannelName),
          (call) async {
            if (call.method == 'getPendingFillRequest') {
              return <String, Object?>{'state': 'active', 'mode': ''};
            }
            return null;
          },
        );
        expect(await pushAndExpectImmediateReply(), isFalse);

        // 5. Malformed field type in payload must return false.
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel(fillChannelName),
          (call) async {
            if (call.method == 'getPendingFillRequest') {
              return <String, Object?>{
                'state': 'active',
                'mode': 'autofill',
                'appId': 123,
              };
            }
            return null;
          },
        );
        expect(await pushAndExpectImmediateReply(), isFalse);

        // 6. onRefreshPlatform failure must return false.
        final refreshFailController = AutofillBridgeController(
          bridge: const AndroidFillBridge(),
          onRefreshPlatform: () async => throw PlatformException(code: 'dead'),
        )..listen();
        addTearDown(refreshFailController.dispose);
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel(fillChannelName),
          (call) async => call.method == 'getPendingFillRequest'
              ? const {'state': 'parked'}
              : null,
        );
        expect(await pushAndExpectImmediateReply(), isFalse);
      },
    );

    testWidgets(
      'bare null and missing/unknown wire state are Unavailable (false), while public getPendingFillRequest remains nullable-compatible',
      (tester) async {
        Future<bool> pushAndExpectImmediateReply() async {
          ByteData? wireReply;
          final pushFuture = tester.binding.defaultBinaryMessenger
              .handlePlatformMessage(
                fillChannelName,
                codec.encodeMethodCall(
                  const MethodCall('pendingFillRequestChanged'),
                ),
                (reply) => wireReply = reply,
              );
          await tester.idle();
          expect(wireReply, isNotNull);
          await pushFuture;
          return codec.decodeEnvelope(wireReply!) as bool;
        }

        // Bare null (no session / finishing / destroyed / missing mode) must NOT park.
        await mountHostedAutofill(
          tester,
          initialRequest: defaultRequest,
          onBridge: (call) async => null,
        );
        expect(await pushAndExpectImmediateReply(), isFalse);

        // Missing 'state' field must NOT be treated as active or parked.
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel(fillChannelName),
          (call) async => <String, Object?>{'mode': 'autofill'},
        );
        expect(await pushAndExpectImmediateReply(), isFalse);

        // Unknown 'state' field must NOT be treated as active or parked.
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel(fillChannelName),
          (call) async => <String, Object?>{'state': 'unexpected'},
        );
        expect(await pushAndExpectImmediateReply(), isFalse);

        // Public nullable getPendingFillRequest returns null on parked/bare-null and request on active.
        const bridge = AndroidFillBridge();
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel(fillChannelName),
          (call) async => const {'state': 'parked'},
        );
        expect(await bridge.getPendingFillRequest(), isNull);

        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel(fillChannelName),
          (call) async => null,
        );
        expect(await bridge.getPendingFillRequest(), isNull);

        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel(fillChannelName),
          (call) async => const {
            'state': 'active',
            'mode': 'autofill',
            'appId': 'org.example.ok',
          },
        );
        expect((await bridge.getPendingFillRequest())?.appId, 'org.example.ok');
      },
    );

    testWidgets(
      'onParkCleanup runs strictly after Frame 1 unmount and acks true only after final frame',
      (tester) async {
        final cleanupGate = Completer<bool>();
        var cleanupCalls = 0;

        await mountHostedAutofill(
          tester,
          initialRequest: defaultRequest,
          onParkCleanup: () {
            cleanupCalls++;
            return cleanupGate.future;
          },
          onBridge: (call) async => call.method == 'getPendingFillRequest'
              ? const {'state': 'parked'}
              : null,
        );
        expect(find.byType(AutofillFlowPage), findsOneWidget);

        ByteData? wireReply;
        final pushFuture = tester.binding.defaultBinaryMessenger
            .handlePlatformMessage(
              fillChannelName,
              codec.encodeMethodCall(
                const MethodCall('pendingFillRequestChanged'),
              ),
              (reply) => wireReply = reply,
            );
        await tester.idle();
        expect(cleanupCalls, 0);
        expect(find.byType(AutofillFlowPage), findsOneWidget);
        expect(wireReply, isNull);

        // Frame 1: unmounts AutofillFlowPage before onParkCleanup runs.
        await tester.pump();
        expect(find.byType(AutofillFlowPage), findsNothing);
        expect(cleanupCalls, 1);
        expect(wireReply, isNull);

        // Cleanup completes; ack must still wait for final frame.
        cleanupGate.complete(true);
        await tester.idle();
        expect(wireReply, isNull);

        // Final frame completes overlay/route disposal and sends true.
        await tester.pump();
        await pushFuture;
        expect(wireReply, isNotNull);
        expect(codec.decodeEnvelope(wireReply!), isTrue);
      },
    );

    testWidgets(
      'onParkCleanup returning false or throwing rejects park with false',
      (tester) async {
        var shouldThrow = false;
        await mountHostedAutofill(
          tester,
          initialRequest: defaultRequest,
          onParkCleanup: () async {
            if (shouldThrow) throw StateError('cleanup error');
            return false;
          },
          onBridge: (call) async => call.method == 'getPendingFillRequest'
              ? const {'state': 'parked'}
              : null,
        );

        ByteData? firstReply;
        final firstPush = tester.binding.defaultBinaryMessenger
            .handlePlatformMessage(
              fillChannelName,
              codec.encodeMethodCall(
                const MethodCall('pendingFillRequestChanged'),
              ),
              (reply) => firstReply = reply,
            );
        await tester.idle();
        await tester.pump();
        await firstPush;
        expect(codec.decodeEnvelope(firstReply!), isFalse);

        shouldThrow = true;
        ByteData? secondReply;
        final secondPush = tester.binding.defaultBinaryMessenger
            .handlePlatformMessage(
              fillChannelName,
              codec.encodeMethodCall(
                const MethodCall('pendingFillRequestChanged'),
              ),
              (reply) => secondReply = reply,
            );
        await tester.idle();
        await tester.pump();
        await secondPush;
        expect(codec.decodeEnvelope(secondReply!), isFalse);
      },
    );

    testWidgets(
      'newRequest or dispose during onParkCleanup prevents final ack and returns false',
      (tester) async {
        final cleanupGate = Completer<bool>();
        var callIndex = 0;
        final hosted = await mountHostedAutofill(
          tester,
          initialRequest: defaultRequest,
          onParkCleanup: () => cleanupGate.future,
          onBridge: (call) async {
            if (call.method == 'getPendingFillRequest') {
              callIndex++;
              if (callIndex == 1) return const {'state': 'parked'};
              return const {
                'state': 'active',
                'mode': 'autofill',
                'appId': 'org.example.midcleanup',
              };
            }
            return null;
          },
        );

        ByteData? firstReply;
        final firstPush = tester.binding.defaultBinaryMessenger
            .handlePlatformMessage(
              fillChannelName,
              codec.encodeMethodCall(
                const MethodCall('pendingFillRequestChanged'),
              ),
              (reply) => firstReply = reply,
            );
        await tester.pump();
        expect(firstReply, isNull);

        ByteData? secondReply;
        final secondPush = tester.binding.defaultBinaryMessenger
            .handlePlatformMessage(
              fillChannelName,
              codec.encodeMethodCall(
                const MethodCall('pendingFillRequestChanged'),
              ),
              (reply) => secondReply = reply,
            );
        await secondPush;
        expect(codec.decodeEnvelope(secondReply!), isFalse);

        cleanupGate.complete(true);
        await firstPush;
        expect(codec.decodeEnvelope(firstReply!), isFalse);
        await tester.pumpAndSettle();
        expect(hosted.controller.request?.appId, 'org.example.midcleanup');
        expect(find.byType(AutofillFlowPage), findsOneWidget);
      },
    );

    testWidgets(
      'dispose during onParkCleanup or final frame wait resolves false without hanging',
      (tester) async {
        // Case 1: dispose during onParkCleanup.
        final cleanupGate = Completer<bool>();
        final hosted1 = await mountHostedAutofill(
          tester,
          initialRequest: defaultRequest,
          onParkCleanup: () => cleanupGate.future,
          onBridge: (call) async => call.method == 'getPendingFillRequest'
              ? const {'state': 'parked'}
              : null,
        );
        ByteData? reply1;
        final push1 = tester.binding.defaultBinaryMessenger
            .handlePlatformMessage(
              fillChannelName,
              codec.encodeMethodCall(
                const MethodCall('pendingFillRequestChanged'),
              ),
              (reply) => reply1 = reply,
            );
        await tester.pump();
        hosted1.controller.dispose();
        cleanupGate.complete(true);
        await push1;
        expect(codec.decodeEnvelope(reply1!), isFalse);

        // Case 2: dispose while waiting for final frame after onParkCleanup returns true.
        final hosted2 = await mountHostedAutofill(
          tester,
          initialRequest: defaultRequest,
          onParkCleanup: () async => true,
          onBridge: (call) async => call.method == 'getPendingFillRequest'
              ? const {'state': 'parked'}
              : null,
        );
        ByteData? reply2;
        final push2 = tester.binding.defaultBinaryMessenger
            .handlePlatformMessage(
              fillChannelName,
              codec.encodeMethodCall(
                const MethodCall('pendingFillRequestChanged'),
              ),
              (reply) => reply2 = reply,
            );
        await tester.pump();
        await tester.idle();
        expect(reply2, isNull);
        hosted2.controller.dispose();
        await push2;
        expect(codec.decodeEnvelope(reply2!), isFalse);
      },
    );

    testWidgets(
      'bindAutofillApp cleanup dismisses KStatusToast, pops modal route, drains EffectHost within 150ms, and acks true after final frame',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);

        api.phase = AccessPhase.unlocked;
        api.onSystemAutofillQuery = (_) =>
            const SystemAutofillQueryResultView.candidates(
              targetLabel: 'example.invalid',
              showAppSearch: true,
              items: [
                SystemAutofillCandidateView(
                  entryToken: 'tok-exp',
                  title: 'Expired Item',
                  username: 'alice',
                  primaryDisplay: 'Expired Item',
                  secondaryDisplay: 'alice',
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
        var parked = false;
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel(fillChannelName),
          (call) async {
            if (call.method == 'completeFill') return {'status': 'expired'};
            if (call.method == 'getPendingFillRequest') {
              return parked
                  ? const {'state': 'parked'}
                  : const {
                      'state': 'active',
                      'mode': 'autofill',
                      'appId': 'com.android.chrome',
                      'webDomain': 'example.invalid',
                      'webScheme': 'https',
                    };
            }
            return null;
          },
        );
        addTearDown(() {
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            const MethodChannel(fillChannelName),
            null,
          );
        });

        final host = EffectHost(_Platform(), observeSystemEvents: false);
        addTearDown(host.dispose);
        final bound = bindAutofillApp(
          host: host,
          platform: _Platform(),
          bridge: const AndroidFillBridge(),
          initialRequest: defaultRequest,
        );
        addTearDown(bound.controller.dispose);

        await tester.pumpWidget(bound.app);
        await tester.pumpAndSettle();
        expect(find.byType(AutofillFlowPage), findsOneWidget);

        // Trigger a real KStatusToast on the root overlay from AutofillFlowPage.
        await tester.tap(
          find.byKey(const ValueKey('autofill-candidate-tok-exp')),
        );
        await tester.pumpAndSettle();
        expect(find.byType(KStatusToast), findsOneWidget);

        // Start an in-flight EffectHost task that finishes within 150ms.
        final pendingHostReply = Completer<ReplyView>();
        final hostTask = host.run(pendingHostReply.future);

        parked = true;
        ByteData? wireReply;
        final pushFuture = tester.binding.defaultBinaryMessenger
            .handlePlatformMessage(
              fillChannelName,
              codec.encodeMethodCall(
                const MethodCall('pendingFillRequestChanged'),
              ),
              (reply) => wireReply = reply,
            );
        await tester.idle();
        expect(wireReply, isNull);
        expect(find.byType(AutofillFlowPage), findsOneWidget);

        // Frame 1 unmounts AutofillFlowPage; cleanup dismisses toast entry and waits on host.drain().
        await tester.pump();
        expect(find.byType(AutofillFlowPage), findsNothing);
        expect(wireReply, isNull);

        // Complete EffectHost task < 150ms -> still waits for final frame before acking true.
        pendingHostReply.complete(
          const ReplyView(changed: false, effects: [], events: []),
        );
        await hostTask;
        await tester.idle();
        expect(wireReply, isNull);

        // Final frame removes toast from overlay and acks true.
        await tester.pump();
        await pushFuture;
        expect(wireReply, isNotNull);
        expect(codec.decodeEnvelope(wireReply!), isTrue);
        expect(find.byType(KStatusToast), findsNothing);
      },
    );

    testWidgets(
      'bindAutofillApp host.drain timeout at 150ms rejects park with false without hanging',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);

        tester.binding.defaultBinaryMessenger.setMockStreamHandler(
          const EventChannel('keelune/platform/events'),
          MockStreamHandler.inline(onListen: (_, _) {}),
        );
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel(fillChannelName),
          (call) async => call.method == 'getPendingFillRequest'
              ? const {'state': 'parked'}
              : null,
        );
        addTearDown(() {
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            const MethodChannel(fillChannelName),
            null,
          );
        });

        final host = EffectHost(_Platform(), observeSystemEvents: false);
        addTearDown(host.dispose);
        final bound = bindAutofillApp(
          host: host,
          platform: _Platform(),
          bridge: const AndroidFillBridge(),
          initialRequest: defaultRequest,
        );
        addTearDown(bound.controller.dispose);

        await tester.pumpWidget(bound.app);
        await tester.pumpAndSettle();

        final stuckReply = Completer<ReplyView>();
        final stuckTask = host.run(stuckReply.future);

        ByteData? wireReply;
        final pushFuture = tester.binding.defaultBinaryMessenger
            .handlePlatformMessage(
              fillChannelName,
              codec.encodeMethodCall(
                const MethodCall('pendingFillRequestChanged'),
              ),
              (reply) => wireReply = reply,
            );
        await tester.idle();
        await tester.pump();
        expect(wireReply, isNull);

        await tester.pump(const Duration(milliseconds: 160));
        await tester.idle();
        await pushFuture;
        expect(wireReply, isNotNull);
        expect(codec.decodeEnvelope(wireReply!), isFalse);

        // Complete the synthetic in-flight task while still inside FakeAsync.
        stuckReply.complete(
          const ReplyView(changed: false, effects: [], events: []),
        );
        await stuckTask;
      },
    );

    testWidgets(
      'bindAutofillApp removes confirmation and Navigator DialogRoute cleanly so modal is disposed before true ack',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);

        api.phase = AccessPhase.unlocked;
        api.onSystemAutofillQuery = (_) =>
            const SystemAutofillQueryResultView.candidates(
              targetLabel: 'example.invalid',
              showAppSearch: true,
              items: [
                SystemAutofillCandidateView(
                  entryToken: 'tok-confirm',
                  title: 'Confirm Entry',
                  username: 'alice',
                  primaryDisplay: 'Confirm Entry',
                  secondaryDisplay: 'alice',
                  hasTotp: false,
                  matchLevel: SystemAutofillMatchLevelView.manual,
                  requiresConfirmation: true,
                ),
              ],
            );

        tester.binding.defaultBinaryMessenger.setMockStreamHandler(
          const EventChannel('keelune/platform/events'),
          MockStreamHandler.inline(onListen: (_, _) {}),
        );
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel(fillChannelName),
          (call) async {
            if (call.method == 'completeFill') {
              return {
                'status': 'needsConfirmation',
                'targetLabel': 'example.invalid',
                'entryTitle': 'Confirm Entry',
              };
            }
            if (call.method == 'getPendingFillRequest') {
              return const {'state': 'parked'};
            }
            return null;
          },
        );
        addTearDown(() {
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            const MethodChannel(fillChannelName),
            null,
          );
        });

        final host = EffectHost(_Platform(), observeSystemEvents: false);
        addTearDown(host.dispose);
        final bound = bindAutofillApp(
          host: host,
          platform: _Platform(),
          bridge: const AndroidFillBridge(),
          initialRequest: defaultRequest,
        );
        addTearDown(bound.controller.dispose);

        await tester.pumpWidget(bound.app);
        await tester.pumpAndSettle();

        // Confirmation dialog uses removeRoute on dispose, so final frame removes it cleanly.
        await tester.tap(
          find.byKey(const ValueKey('autofill-candidate-tok-confirm')),
        );
        await tester.pumpAndSettle();
        expect(find.byType(KConfirmation), findsOneWidget);

        // Also push a standard DialogRoute (200ms reverse transition) to verify popUntil behavior.
        final navigator = Navigator.of(
          tester.element(find.byType(AutofillFlowPage)),
        );
        var modalDisposed = false;
        unawaited(
          navigator.push(
            DialogRoute<void>(
              context: tester.element(find.byType(AutofillFlowPage)),
              builder: (_) =>
                  _ModalProbe(onDispose: () => modalDisposed = true),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('modal-probe')), findsOneWidget);
        expect(navigator.canPop(), isTrue);

        ByteData? wireReply;
        final pushFuture = tester.binding.defaultBinaryMessenger
            .handlePlatformMessage(
              fillChannelName,
              codec.encodeMethodCall(
                const MethodCall('pendingFillRequestChanged'),
              ),
              (reply) => wireReply = reply,
            );
        await tester.idle();
        await tester.pump();
        await tester.idle();
        await tester.pump();
        await pushFuture;
        expect(codec.decodeEnvelope(wireReply!), isTrue);
        expect(find.byType(KConfirmation), findsNothing);
        expect(find.byType(AutofillFlowPage), findsNothing);
        expect(navigator.canPop(), isFalse);
        expect(find.byKey(const Key('modal-probe')), findsNothing);
        expect(modalDisposed, isTrue);
      },
    );

    testWidgets(
      'bindAutofillApp handles didReplace on overlay route and disposes replacement immediately before ack',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);

        tester.binding.defaultBinaryMessenger.setMockStreamHandler(
          const EventChannel('keelune/platform/events'),
          MockStreamHandler.inline(onListen: (_, _) {}),
        );
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel(fillChannelName),
          (call) async => call.method == 'getPendingFillRequest'
              ? const {'state': 'parked'}
              : null,
        );
        addTearDown(() {
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            const MethodChannel(fillChannelName),
            null,
          );
        });

        final host = EffectHost(_Platform(), observeSystemEvents: false);
        addTearDown(host.dispose);
        final bound = bindAutofillApp(
          host: host,
          platform: _Platform(),
          bridge: const AndroidFillBridge(),
          initialRequest: defaultRequest,
        );
        addTearDown(bound.controller.dispose);

        await tester.pumpWidget(bound.app);
        await tester.pumpAndSettle();

        final navigator = Navigator.of(
          tester.element(find.byType(AutofillFlowPage)),
        );
        var firstDisposed = false;
        var replacedDisposed = false;
        final firstRoute = DialogRoute<void>(
          context: tester.element(find.byType(AutofillFlowPage)),
          builder: (_) => _ModalProbe(onDispose: () => firstDisposed = true),
        );
        unawaited(navigator.push(firstRoute));
        await tester.pumpAndSettle();
        navigator.replace(
          oldRoute: firstRoute,
          newRoute: DialogRoute<void>(
            context: tester.element(find.byType(AutofillFlowPage)),
            builder: (_) =>
                _ModalProbe(onDispose: () => replacedDisposed = true),
          ),
        );
        await tester.pumpAndSettle();
        expect(firstDisposed, isTrue);
        expect(replacedDisposed, isFalse);

        ByteData? wireReply;
        final pushFuture = tester.binding.defaultBinaryMessenger
            .handlePlatformMessage(
              fillChannelName,
              codec.encodeMethodCall(
                const MethodCall('pendingFillRequestChanged'),
              ),
              (reply) => wireReply = reply,
            );
        await tester.idle();
        await tester.pump();
        await tester.idle();
        await tester.pump();
        await pushFuture;
        expect(codec.decodeEnvelope(wireReply!), isTrue);
        expect(replacedDisposed, isTrue);
        expect(find.byType(AutofillFlowPage), findsNothing);
      },
    );

    testWidgets(
      'bindAutofillApp already-popping DialogRoute keeps modalDisposed false after removeRoute so tracker rejects ack with false',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);

        tester.binding.defaultBinaryMessenger.setMockStreamHandler(
          const EventChannel('keelune/platform/events'),
          MockStreamHandler.inline(onListen: (_, _) {}),
        );
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel(fillChannelName),
          (call) async => call.method == 'getPendingFillRequest'
              ? const {'state': 'parked'}
              : null,
        );
        addTearDown(() {
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            const MethodChannel(fillChannelName),
            null,
          );
        });

        final host = EffectHost(_Platform(), observeSystemEvents: false);
        addTearDown(host.dispose);
        final bound = bindAutofillApp(
          host: host,
          platform: _Platform(),
          bridge: const AndroidFillBridge(),
          initialRequest: defaultRequest,
        );
        addTearDown(bound.controller.dispose);

        await tester.pumpWidget(bound.app);
        await tester.pumpAndSettle();

        final navigator = Navigator.of(
          tester.element(find.byType(AutofillFlowPage)),
        );
        var modalDisposed = false;
        unawaited(
          navigator.push(
            DialogRoute<void>(
              context: tester.element(find.byType(AutofillFlowPage)),
              builder: (_) =>
                  _ModalProbe(onDispose: () => modalDisposed = true),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Start popping so the DialogRoute enters _RouteLifecycle.popping (mid-200ms reverse transition).
        navigator.pop();
        await tester.pump();
        expect(navigator.canPop(), isFalse);
        expect(modalDisposed, isFalse);

        ByteData? firstReply;
        final firstPush = tester.binding.defaultBinaryMessenger
            .handlePlatformMessage(
              fillChannelName,
              codec.encodeMethodCall(
                const MethodCall('pendingFillRequestChanged'),
              ),
              (reply) => firstReply = reply,
            );
        await tester.idle();
        await tester.pump();
        await tester.idle();
        await firstPush;
        // removeRoute is a no-op on already-popping TransitionRoutes, leaving modalDisposed false;
        // tracker.overlays remains non-empty so cleanup must refuse ack (false).
        expect(modalDisposed, isFalse);
        expect(codec.decodeEnvelope(firstReply!), isFalse);

        // Once the 200ms transition actually completes, TransitionRoute.completed untracks it and subsequent park acks true.
        await tester.pumpAndSettle();
        expect(modalDisposed, isTrue);

        ByteData? secondReply;
        final secondPush = tester.binding.defaultBinaryMessenger
            .handlePlatformMessage(
              fillChannelName,
              codec.encodeMethodCall(
                const MethodCall('pendingFillRequestChanged'),
              ),
              (reply) => secondReply = reply,
            );
        await tester.idle();
        await tester.pump();
        await tester.idle();
        await tester.pump();
        await secondPush;
        expect(codec.decodeEnvelope(secondReply!), isTrue);
      },
    );
  });
}
