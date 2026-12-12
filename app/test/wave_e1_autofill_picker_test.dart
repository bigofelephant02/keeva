import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/host/effect_host.dart';
import 'package:keelune/pages/autofill_pairing.dart';
import 'package:keelune/pages/autofill_picker.dart';
import 'package:keelune/pages/autofill_picker_views.dart'
    show AutofillUnlockView;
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

class _WaveE1AutofillApi implements RustLibApi {
  AccessPhase phase = AccessPhase.unlocked;
  SystemAutofillQueryResultView Function(SystemAutofillQueryView query)?
  onQuery;
  final queries = <SystemAutofillQueryView>[];
  final pairingDecisions = <(String, bool)>[];

  void reset() {
    phase = AccessPhase.unlocked;
    onQuery = null;
    queries.clear();
    pairingDecisions.clear();
  }

  @override
  AccessView crateApiAccessAccessView() => AccessView(
    phase: phase,
    target: const VaultSummary(
      id: 'v-a',
      sourceKind: VaultSourceKindView.local,
      displayName: 'Vault A',
      fileName: 'a.kdbx',
      directory: '/synthetic',
      readOnly: false,
      canRevealInFileManager: true,
    ),
    recent: const [],
    actions: const [],
  );

  @override
  SystemAutofillQueryResultView crateApiAutofillSystemAutofillQuery({
    required SystemAutofillQueryView query,
    required BigInt nowMs,
  }) {
    queries.add(query);
    return onQuery?.call(query) ??
        const SystemAutofillQueryResultView.candidates(
          targetLabel: 'example.invalid',
          showAppSearch: true,
          items: [],
        );
  }

  @override
  ReplyView crateApiAutofillAutofillDecidePairing({
    required String id,
    required bool approved,
  }) {
    pairingDecisions.add((id, approved));
    return const ReplyView(changed: true, effects: [], events: []);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubPlatform extends PlatformChannel {
  const _StubPlatform();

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

void main() {
  final api = _WaveE1AutofillApi();
  RustLib.initMock(api: api);

  setUp(api.reset);

  const requestA = PendingSystemFillRequest(
    mode: 'autofill',
    appId: 'com.android.chrome',
    webDomain: 'a.example.invalid',
    webScheme: 'https',
    targetLabel: 'a.example.invalid',
  );
  const requestB = PendingSystemFillRequest(
    mode: 'autofill',
    appId: 'com.android.chrome',
    webDomain: 'b.example.invalid',
    webScheme: 'https',
    targetLabel: 'b.example.invalid',
  );

  group('PairingConfirmationPresenter safe route cleanup', () {
    testWidgets(
      'dispose with open route and detached Navigator does not throw',
      (tester) async {
        final host = EffectHost(
          const _StubPlatform(),
          observeSystemEvents: false,
        );
        addTearDown(host.dispose);

        BuildContext? captured;
        AutofillPairingView? pending = const AutofillPairingView(id: 'req-1');
        final presenter = PairingConfirmationPresenter(
          host: host,
          contextGetter: () => captured,
          canPresent: () => true,
          readPending: () => pending,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: keeluneTheme(brightness: Brightness.light),
            home: Builder(
              builder: (context) {
                captured = context;
                return const Scaffold(body: SizedBox.shrink());
              },
            ),
          ),
        );

        presenter.refresh(pending);
        await tester.pumpAndSettle();
        expect(find.byType(KConfirmation), findsOneWidget);

        // Detach the Navigator and dispose the presenter cleanly.
        pending = null;
        await tester.pumpWidget(const SizedBox.shrink());
        presenter.dispose();
        await tester.pump();
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('AutofillFlowPage Wave E1 behavior', () {
    Future<EffectHost> mountFlow(
      WidgetTester tester, {
      required ValueNotifier<PendingSystemFillRequest> requestNotifier,
      Future<Object?> Function(MethodCall call)? onBridge,
    }) async {
      tester.binding.defaultBinaryMessenger.setMockStreamHandler(
        const EventChannel('keelune/platform/events'),
        MockStreamHandler.inline(onListen: (_, _) {}),
      );
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('keelune/system_fill'),
        onBridge,
      );
      addTearDown(() {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('keelune/system_fill'),
          null,
        );
      });

      final host = EffectHost(
        const _StubPlatform(),
        observeSystemEvents: false,
      );
      addTearDown(host.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: keeluneTheme(brightness: Brightness.light)
              .copyWith(platform: TargetPlatform.android),
          home: ValueListenableBuilder<PendingSystemFillRequest>(
            valueListenable: requestNotifier,
            builder: (_, req, _) => AutofillFlowPage(
              host: host,
              bridge: const AndroidFillBridge(),
              request: req,
              clock: () => BigInt.from(12345),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return host;
    }

    testWidgets(
      'uses KDurations.searchDebounce (250ms), Core display fields, and showAppSearch gate',
      (tester) async {
        var showSearch = false;
        api.onQuery = (_) => SystemAutofillQueryResultView.candidates(
          targetLabel: 'a.example.invalid',
          showAppSearch: showSearch,
          items: const [
            SystemAutofillCandidateView(
              entryToken: 'tok-empty',
              title: 'HiddenTitleFallback',
              username: 'hidden_user',
              primaryDisplay: null,
              secondaryDisplay: null,
              hasTotp: false,
              matchLevel: SystemAutofillMatchLevelView.host,
              requiresConfirmation: false,
            ),
            SystemAutofillCandidateView(
              entryToken: 'tok-user-only',
              title: '',
              username: 'alice',
              primaryDisplay: 'alice',
              secondaryDisplay: null,
              hasTotp: true,
              matchLevel: SystemAutofillMatchLevelView.site,
              requiresConfirmation: false,
            ),
          ],
        );

        final req = ValueNotifier<PendingSystemFillRequest>(requestA);
        addTearDown(req.dispose);
        final host = await mountFlow(tester, requestNotifier: req);

        // showAppSearch == false hides search input.
        expect(find.byKey(const Key('autofill-search')), findsNothing);
        // Uses primaryDisplay directly with fallback '未命名条目', ignoring title/username fallback.
        expect(find.text('未命名条目'), findsOneWidget);
        expect(find.text('HiddenTitleFallback'), findsNothing);
        expect(find.text('alice'), findsOneWidget);
        expect(find.text('同注册域名 · 含验证码'), findsOneWidget);

        // Lock then unlock with showAppSearch == true.
        showSearch = true;
        api.phase = AccessPhase.locked;
        await host.notifyChanged();
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('autofill-search')), findsNothing);

        api.phase = AccessPhase.unlocked;
        await host.notifyChanged();
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('autofill-search')), findsOneWidget);

        final queriesBeforeSearch = api.queries.length;
        await tester.enterText(find.byKey(const Key('autofill-search')), 'abc');
        await tester.pump(const Duration(milliseconds: 150));
        expect(api.queries.length, queriesBeforeSearch);

        await tester.pump(const Duration(milliseconds: 100));
        expect(api.queries.length, queriesBeforeSearch + 1);
        expect(api.queries.last.search, 'abc');

        // Request update resets showAppSearch when new result sets false.
        showSearch = false;
        req.value = requestB;
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('autofill-search')), findsNothing);
      },
    );

    testWidgets(
      'ignores stale async completeFill response after didUpdateWidget or lock transition',
      (tester) async {
        final completer = Completer<Map<String, Object?>?>();
        api.onQuery = (q) => SystemAutofillQueryResultView.candidates(
          targetLabel: q.target.webDomain ?? '',
          showAppSearch: true,
          items: [
            SystemAutofillCandidateView(
              entryToken: 'tok-${q.target.webDomain}',
              title: 'Entry',
              username: 'alice',
              primaryDisplay: 'Entry',
              secondaryDisplay: 'alice',
              hasTotp: false,
              matchLevel: SystemAutofillMatchLevelView.host,
              requiresConfirmation: false,
            ),
          ],
        );

        final req = ValueNotifier<PendingSystemFillRequest>(requestA);
        addTearDown(req.dispose);
        await mountFlow(
          tester,
          requestNotifier: req,
          onBridge: (call) async {
            if (call.method == 'completeFill') {
              return completer.future;
            }
            return null;
          },
        );

        await tester.tap(
          find.byKey(
            const ValueKey('autofill-candidate-tok-a.example.invalid'),
          ),
        );
        await tester.pump();

        // Switch to requestB before requestA's completeFill resolves.
        req.value = requestB;
        await tester.pumpAndSettle();
        final queriesForB = api.queries.length;

        // Resolving stale requestA with 'expired' must not show a toast or re-query.
        completer.complete({'status': 'expired'});
        await tester.pumpAndSettle();
        expect(find.byType(KStatusToast), findsNothing);
        expect(api.queries.length, queriesForB);
      },
    );

    testWidgets(
      'dismisses confirmation dialog and blocks late fill when vault locks mid-confirmation',
      (tester) async {
        const authRequest = PendingSystemFillRequest(
          mode: 'credential_auth',
          appId: 'com.android.chrome',
          webDomain: 'a.example.invalid',
          webScheme: 'https',
          targetLabel: 'a.example.invalid',
        );
        var completeFillCalls = 0;
        api.onQuery = (_) => const SystemAutofillQueryResultView.candidates(
          targetLabel: 'a.example.invalid',
          showAppSearch: false,
          items: [
            SystemAutofillCandidateView(
              entryToken: 'tok-confirm',
              title: 'Entry',
              username: 'alice',
              primaryDisplay: 'Entry',
              secondaryDisplay: 'alice',
              hasTotp: false,
              matchLevel: SystemAutofillMatchLevelView.host,
              requiresConfirmation: true,
            ),
          ],
        );

        final req = ValueNotifier<PendingSystemFillRequest>(authRequest);
        addTearDown(req.dispose);
        final host = await mountFlow(
          tester,
          requestNotifier: req,
          onBridge: (call) async {
            if (call.method == 'completeFill') completeFillCalls++;
            return null;
          },
        );

        await tester.tap(
          find.byKey(const ValueKey('autofill-candidate-tok-confirm')),
        );
        await tester.pumpAndSettle();
        expect(find.byType(KConfirmation), findsOneWidget);

        api.phase = AccessPhase.locked;
        await host.notifyChanged();
        await tester.pumpAndSettle();

        expect(find.byType(KConfirmation), findsNothing);
        expect(find.byType(AutofillUnlockView), findsOneWidget);
        expect(completeFillCalls, 0);
      },
    );

    testWidgets(
      'dismisses confirmation dialog and guards stale actions on request swap',
      (tester) async {
        var completeFillCalls = 0;
        api.onQuery = (q) => SystemAutofillQueryResultView.candidates(
          targetLabel: q.target.webDomain ?? '',
          showAppSearch: false,
          items: [
            SystemAutofillCandidateView(
              entryToken: 'tok-${q.target.webDomain}',
              title: 'Entry',
              username: 'alice',
              primaryDisplay: 'Entry',
              secondaryDisplay: 'alice',
              hasTotp: false,
              matchLevel: SystemAutofillMatchLevelView.host,
              requiresConfirmation: false,
            ),
          ],
        );

        final req = ValueNotifier<PendingSystemFillRequest>(requestA);
        addTearDown(req.dispose);
        await mountFlow(
          tester,
          requestNotifier: req,
          onBridge: (call) async {
            if (call.method == 'completeFill') {
              completeFillCalls++;
              return {
                'status': 'needsConfirmation',
                'entryTitle': 'Entry',
                'targetLabel': 'a.example.invalid',
              };
            }
            return null;
          },
        );

        await tester.tap(
          find.byKey(
            const ValueKey('autofill-candidate-tok-a.example.invalid'),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(KConfirmation), findsOneWidget);
        expect(completeFillCalls, 1);

        final queriesBeforeSwap = api.queries.length;
        req.value = requestB;
        await tester.pumpAndSettle();

        expect(find.byType(KConfirmation), findsNothing);
        expect(api.queries.length, queriesBeforeSwap + 1);
        expect(api.queries.last.target.webDomain, 'b.example.invalid');
        expect(completeFillCalls, 1);
      },
    );
  });
}
