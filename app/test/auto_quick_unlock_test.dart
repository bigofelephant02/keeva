import 'dart:async';

import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart'
    show EventChannel, MethodCall, MethodChannel, PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/host/effect_host.dart';
import 'package:keeva/pages/app_shell.dart';
import 'package:keeva/pages/auto_quick_unlock.dart';
import 'package:keeva/pages/autofill_picker.dart';
import 'package:keeva/pages/unlock_page.dart';
import 'package:keeva/platform/android_fill_bridge.dart';
import 'package:keeva/platform/platform_channel.dart';
import 'package:keeva/src/rust/api/access.dart';
import 'package:keeva/src/rust/api/autofill.dart';
import 'package:keeva/src/rust/api/remote.dart' show VaultSourceKindView;
import 'package:keeva/src/rust/api/session_views.dart';
import 'package:keeva/src/rust/frb_generated.dart';
import 'package:keeva/theme/theme.dart';
import 'package:keeva/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

import 'support/generator_fixture.dart';

const _vault = VaultSummary(
  sourceKind: VaultSourceKindView.local,
  id: 'synthetic-a',
  displayName: 'Synthetic Vault',
  fileName: 'Synthetic.kdbx',
  directory: '/synthetic',
  readOnly: false,
  canRevealInFileManager: true,
);

AccessView _view({
  AccessPhase phase = AccessPhase.locked,
  VaultSummary? target = _vault,
  bool configured = true,
  bool enabled = true,
  BiometricMethod? biometric = BiometricMethod.fingerprint,
  String actionId = 'synthetic-a',
}) => AccessView(
  phase: phase,
  target: target,
  recent: const [_vault],
  biometric: biometric,
  actions: [
    if (configured)
      AccessAction(
        kind: AccessIntentKind.quickUnlock,
        id: actionId,
        enabled: enabled,
      ),
  ],
);

String? _consume(
  AutoQuickUnlockController controller, {
  AccessView? view,
  bool introDone = true,
  bool pageUnobstructed = true,
  bool hasPasswordDraft = false,
}) => controller.consumeIfReady(
  view: view ?? _view(),
  introDone: introDone,
  pageUnobstructed: pageUnobstructed,
  hasPasswordDraft: hasPasswordDraft,
);

class _Platform extends PlatformChannel {
  int activations = 0;
  Completer<void>? activationGate;
  bool failActivation = false;

  @override
  Stream<void> stateChanges() => const Stream.empty();
  @override
  Future<void> notifyStateChanged() async {}
  @override
  Future<void> activateWindow() async {
    activations++;
    if (failActivation) throw PlatformException(code: 'syntheticFailure');
    await activationGate?.future;
  }

  @override
  Future<void> closeSecondaryWindows() async {}
  @override
  Stream<String> menuSelections() => const Stream.empty();
  @override
  Future<void> setMenuItems(
    Map<String, bool> items, {
    Map<String, String> references = const {},
    Map<String, bool> visibility = const {},
  }) async {}
}

Future<void> _frames(WidgetTester tester) async {
  // Let each animation begin before advancing its clock to completion.
  await tester.pump(const Duration(seconds: 1));
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
  await tester.pump();
}

Future<void> _activate(EffectHost host) async {
  await host.run(
    const ReplyView(
      changed: false,
      effects: [EffectView.activateWindow()],
      events: [],
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AutoQuickUnlockController', () {
    late DateTime now;

    AutoQuickUnlockController controller({
      AccessPhase phase = AccessPhase.locked,
      bool? armedInitially,
      AppLifecycleState lifecycle = AppLifecycleState.resumed,
    }) {
      final value = AutoQuickUnlockController(
        initialPhase: phase,
        armedInitially: armedInitially,
        initialLifecycle: lifecycle,
        clock: () => now,
      );
      addTearDown(value.dispose);
      return value;
    }

    setUp(() => now = DateTime.utc(2026, 1, 1));

    test(
      'initial restoration, capability and intro finish before one attempt',
      () {
        final value = controller(phase: AccessPhase.restoring);
        expect(
          _consume(value, view: _view(phase: AccessPhase.restoring)),
          isNull,
        );
        value.syncPhase(AccessPhase.locked);
        expect(
          _consume(value, view: _view(enabled: false, biometric: null)),
          isNull,
        );
        expect(_consume(value, introDone: false), isNull);
        expect(_consume(value), _vault.id);
        expect(_consume(value), isNull);
        now = now.add(const Duration(days: 1));
        expect(_consume(value), isNull, reason: 'rebuilds never rearm');
      },
    );

    test(
      'no configured action or no selected target consumes the initial arm',
      () {
        for (final view in [_view(configured: false), _view(target: null)]) {
          final value = controller();
          expect(_consume(value, view: view), isNull);
          expect(_consume(value), isNull);
        }
      },
    );

    test('an action for another target never submits the selected vault', () {
      final value = controller();
      expect(_consume(value, view: _view(actionId: 'synthetic-b')), isNull);
      expect(_consume(value), isNull);
    });

    test(
      'disabled action with known capability does not wait for a rebuild',
      () {
        final value = controller();
        expect(_consume(value, view: _view(enabled: false)), isNull);
        expect(_consume(value), isNull);
      },
    );

    test(
      'a genuine foreground transition retries once, repeated resumed does not',
      () {
        final value = controller(armedInitially: false);
        value.handleLifecycleState(
          AppLifecycleState.paused,
          pageUnobstructed: true,
        );
        expect(_consume(value), isNull);
        value.handleLifecycleState(
          AppLifecycleState.resumed,
          pageUnobstructed: true,
        );
        expect(_consume(value), _vault.id);
        now = now.add(const Duration(seconds: 1));
        value.handleLifecycleState(
          AppLifecycleState.resumed,
          pageUnobstructed: true,
        );
        expect(_consume(value), isNull);
      },
    );

    for (final busy in [AccessPhase.unlocking, AccessPhase.checking]) {
      test('$busy and its cancellation focus churn cannot rearm a prompt', () {
        final value = controller();
        value.syncPhase(busy);
        value.handleLifecycleState(
          AppLifecycleState.inactive,
          pageUnobstructed: true,
        );
        value.handleWindowActivated();
        value.syncPhase(AccessPhase.locked);
        value.handleLifecycleState(
          AppLifecycleState.resumed,
          pageUnobstructed: true,
        );
        expect(_consume(value), isNull);
        now = now.add(const Duration(milliseconds: 799));
        value.handleWindowActivated();
        expect(_consume(value), isNull);
        now = now.add(const Duration(milliseconds: 1));
        expect(
          _consume(value),
          isNull,
          reason: 'cooldown expiry is not an event',
        );
        value.handleWindowActivated();
        expect(_consume(value), _vault.id);
        expect(_consume(value), isNull);
      });
    }

    test('consumption itself suppresses duplicate activation before busy projection', () {
      final value = controller();
      expect(_consume(value), _vault.id);
      value.handleWindowActivated();
      value.handleLifecycleState(
        AppLifecycleState.inactive,
        pageUnobstructed: true,
      );
      value.handleLifecycleState(
        AppLifecycleState.resumed,
        pageUnobstructed: true,
      );
      expect(_consume(value), isNull);
    });

    for (final lifecycle in [
      AppLifecycleState.resumed,
      AppLifecycleState.hidden,
    ]) {
      test('explicit window activation arms once while $lifecycle', () {
        final value = controller(armedInitially: false, lifecycle: lifecycle);
        value.handleWindowActivated();
        if (lifecycle != AppLifecycleState.resumed) {
          expect(_consume(value), isNull);
          value.handleLifecycleState(
            AppLifecycleState.resumed,
            pageUnobstructed: true,
          );
        }
        expect(_consume(value), _vault.id);
        expect(_consume(value), isNull);
      });
    }

    for (final reason in LockReasonView.values) {
      test('$reason lock in foreground never prompts immediately', () {
        final value = controller(phase: AccessPhase.unlocked);
        value.syncPhase(AccessPhase.locked);
        value.handleLocked(reason);
        expect(_consume(value), isNull);
      });
    }

    for (final reason in [LockReasonView.screenLocked, LockReasonView.sleep]) {
      test('$reason received before lifecycle resume waits for foreground', () {
        final value = controller(phase: AccessPhase.unlocked);
        value.syncPhase(AccessPhase.locked);
        value.handleLocked(reason);
        expect(_consume(value), isNull);
        value.handleLifecycleState(
          AppLifecycleState.resumed,
          pageUnobstructed: true,
        );
        expect(_consume(value), _vault.id);
        expect(_consume(value), isNull);
      });
    }

    test('background lock is ready only on return; manual lock clears it', () {
      for (final reason in [LockReasonView.idle, LockReasonView.manual]) {
        final value = controller(phase: AccessPhase.unlocked);
        value.handleLifecycleState(
          AppLifecycleState.hidden,
          pageUnobstructed: true,
        );
        value.syncPhase(AccessPhase.locked);
        value.handleLocked(reason);
        expect(_consume(value), isNull);
        value.handleLifecycleState(
          AppLifecycleState.resumed,
          pageUnobstructed: true,
        );
        expect(
          _consume(value),
          reason == LockReasonView.manual ? isNull : _vault.id,
        );
      }
    });

    test(
      'obstruction consumes even an unfinished intro; dismissal never arms',
      () {
        final value = controller();
        expect(
          _consume(value, introDone: false, pageUnobstructed: false),
          isNull,
        );
        expect(_consume(value), isNull);
        value.handleLifecycleState(
          AppLifecycleState.paused,
          pageUnobstructed: false,
        );
        value.handleLifecycleState(
          AppLifecycleState.resumed,
          pageUnobstructed: false,
        );
        expect(_consume(value), isNull);
      },
    );

    test('draft and typed-then-cleared input both consume the arm', () {
      final draft = controller();
      expect(_consume(draft, hasPasswordDraft: true), isNull);
      expect(_consume(draft), isNull);
      final input = controller();
      input.handleUserInput();
      expect(_consume(input), isNull);
    });

    test(
      'unlocked and detached states never submit; disposal ignores callbacks',
      () {
        final value = controller(phase: AccessPhase.unlocked);
        value.handleWindowActivated();
        expect(
          _consume(value, view: _view(phase: AccessPhase.unlocked)),
          isNull,
        );
        value.syncPhase(AccessPhase.locked);
        value.handleLifecycleState(
          AppLifecycleState.detached,
          pageUnobstructed: true,
        );
        value.handleLifecycleState(
          AppLifecycleState.resumed,
          pageUnobstructed: true,
        );
        expect(_consume(value), isNull);
        final disposed = AutoQuickUnlockController(
          initialPhase: AccessPhase.locked,
        );
        disposed.dispose();
        disposed.syncPhase(AccessPhase.locked);
        disposed.handleLocked(LockReasonView.screenLocked);
        disposed.handleWindowActivated();
        disposed.handleLifecycleState(
          AppLifecycleState.resumed,
          pageUnobstructed: true,
        );
        expect(_consume(disposed), isNull);
      },
    );
  });

  group('quick unlock widgets and effect transport', () {
    final api = GeneratorFixture();
    RustLib.initMock(api: api);

    setUp(() {
      api
        ..recent = const [_vault]
        ..startup = _vault.id
        ..quick = false
        ..biometric = BiometricMethod.fingerprint
        ..intents.clear()
        ..systemReports.clear()
        ..resetGenerator();
    });

    Future<({EffectHost host, _Platform platform})> mount(
      WidgetTester tester, {
      bool autofill = false,
      bool finishIntro = true,
      TargetPlatform targetPlatform = TargetPlatform.android,
    }) async {
      debugDefaultTargetPlatformOverride = targetPlatform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      addTearDown(() {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
      });
      tester.binding.defaultBinaryMessenger.setMockStreamHandler(
        const EventChannel('keeva/platform/events'),
        MockStreamHandler.inline(onListen: (_, _) {}),
      );
      final platform = _Platform();
      final host = EffectHost(platform, observeSystemEvents: false);
      addTearDown(host.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: keevaTheme(brightness: Brightness.light)
              .copyWith(platform: targetPlatform),
          builder: (context, child) => KFocusVisibility(child: child!),
          home: autofill
              ? AutofillFlowPage(
                  host: host,
                  bridge: const AndroidFillBridge(),
                  request: const PendingSystemFillRequest(
                    mode: 'autofill',
                    appId: 'org.synthetic.app',
                    webDomain: 'example.invalid',
                    fieldSet: SystemAutofillFieldSetView.usernamePassword,
                    requireUsernameAndPassword: false,
                  ),
                )
              : AppShell(host: host, platform: platform),
        ),
      );
      if (finishIntro) await _frames(tester);
      return (host: host, platform: platform);
    }

    Future<void> enable(WidgetTester tester, EffectHost host) async {
      api.quick = true;
      await host.notifyChanged();
      await tester.pump();
      await tester.pump();
    }

    Future<void> cancelPrompt(WidgetTester tester, EffectHost host) async {
      api
        ..phase = AccessPhase.locked
        ..fail(
          AccessIssueKind.quick,
          quickError: QuickUnlockErrorView.cancelled,
        );
      await host.notifyChanged();
      await _frames(tester);
    }

    testWidgets(
      'initial intro submits once, cancelled prompt preserves manual button',
      (tester) async {
        api.quick = true;
        final mounted = await mount(tester, finishIntro: false);
        expect(api.submitted(AccessIntentKind.quickUnlock), isEmpty);
        await _frames(tester);
        expect(api.submitted(AccessIntentKind.quickUnlock), [_vault.id]);
        expect(api.submitted(AccessIntentKind.unlockWithPassword), isEmpty);
        expect(find.byKey(const Key('password')), findsOneWidget);
        expect(
          tester
              .widget<KButton>(find.byKey(const Key('quick-unlock')))
              .onPressed,
          isNull,
        );
        await cancelPrompt(tester, mounted.host);
        await mounted.host.notifyChanged();
        await _frames(tester);
        expect(api.submitted(AccessIntentKind.quickUnlock), [_vault.id]);
        await tester.tap(find.byKey(const Key('quick-unlock')));
        await tester.pump();
        await tester.pump();
        expect(api.submitted(AccessIntentKind.quickUnlock), [
          _vault.id,
          _vault.id,
        ]);
        expect(api.submitted(AccessIntentKind.unlockWithPassword), isEmpty);
      },
    );

    testWidgets(
      'a foreground return submits once after configuration appears',
      (tester) async {
        final mounted = await mount(tester);
        await enable(tester, mounted.host);
        expect(api.submitted(AccessIntentKind.quickUnlock), isEmpty);
        for (final state in [
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(state);
        }
        await _frames(tester);
        expect(api.submitted(AccessIntentKind.quickUnlock), [_vault.id]);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await _frames(tester);
        expect(api.submitted(AccessIntentKind.quickUnlock), [_vault.id]);
      },
    );

    for (final hidden in [false, true]) {
      testWidgets(
        'ActivateWindow signals the shell while ${hidden ? 'hidden' : 'already resumed'}',
        (tester) async {
          final mounted = await mount(
            tester,
            targetPlatform: TargetPlatform.macOS,
          );
          await enable(tester, mounted.host);
          if (hidden) {
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.inactive,
            );
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.hidden,
            );
            expect(tester.binding.framesEnabled, isFalse);
          }
          await _activate(mounted.host);
          await tester.pump();
          expect(mounted.platform.activations, 1);
          if (hidden) {
            expect(api.submitted(AccessIntentKind.quickUnlock), isEmpty);
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.inactive,
            );
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.resumed,
            );
          }
          await _frames(tester);
          expect(api.submitted(AccessIntentKind.quickUnlock), [_vault.id]);
          await _frames(tester);
          expect(api.submitted(AccessIntentKind.quickUnlock), [_vault.id]);
        },
      );
    }

    testWidgets(
      'activation stream is delivered after native completion, not normal changes',
      (tester) async {
        final platform = _Platform()..activationGate = Completer<void>();
        final host = EffectHost(platform, observeSystemEvents: false);
        addTearDown(host.dispose);
        var signals = 0;
        final sub = host.windowActivations.listen((_) => signals++);
        addTearDown(sub.cancel);
        await host.notifyChanged();
        await tester.pump();
        expect(signals, 0);
        final task = _activate(host);
        await tester.pump();
        expect(platform.activations, 1);
        expect(signals, 0);
        platform.activationGate!.complete();
        await task;
        await tester.pump();
        expect(signals, 1);
      },
    );

    testWidgets('failed native activation never emits a foreground signal', (
      tester,
    ) async {
      final platform = _Platform()..failActivation = true;
      final host = EffectHost(platform, observeSystemEvents: false);
      addTearDown(host.dispose);
      var signals = 0;
      final sub = host.windowActivations.listen((_) => signals++);
      addTearDown(sub.cancel);
      await _activate(host);
      await tester.pump();
      expect(signals, 0);
    });

    for (final reason in LockReasonView.values) {
      testWidgets('$reason lock remount does not immediately auto unlock', (
        tester,
      ) async {
        final mounted = await mount(tester);
        await enable(tester, mounted.host);
        await mounted.host.run(
          ReplyView(
            changed: false,
            effects: const [],
            events: [EventView.locked(reason: reason)],
          ),
        );
        await _frames(tester);
        expect(api.submitted(AccessIntentKind.quickUnlock), isEmpty);
        expect(find.byKey(const Key('password')), findsOneWidget);
      });
    }

    for (final overlay in [
      'settings',
      'create',
      'remote',
      'generator',
      'picker',
      'info',
      'dialog',
    ]) {
      testWidgets(
        '$overlay prevents activation and does not prompt on dismissal',
        (tester) async {
          final mounted = await mount(tester);
          await enable(tester, mounted.host);
          switch (overlay) {
            case 'settings':
              await tester.tap(find.byKey(const Key('app-settings')));
            case 'create' || 'remote' || 'picker' || 'info':
              await tester.tap(find.byKey(const Key('vault-trigger')));
              await _frames(tester);
              if (overlay == 'create') {
                await tester.tap(find.byKey(const Key('create-menu')));
              } else if (overlay == 'remote') {
                await tester.tap(find.byKey(const Key('open')));
              } else if (overlay == 'info') {
                await tester.tap(find.byKey(const Key('info-synthetic-a')));
              }
            case 'generator':
              await tester.tap(find.byKey(const Key('app-generator')));
            case 'dialog':
              unawaited(
                showDialog<void>(
                  context: tester.element(find.byType(UnlockPage)),
                  builder: (context) => AlertDialog(
                    key: const Key('synthetic-dialog'),
                    actions: [
                      TextButton(
                        key: const Key('synthetic-dialog-close'),
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text('Close'),
                      ),
                    ],
                  ),
                ),
              );
          }
          await _frames(tester);
          await _activate(mounted.host);
          await _frames(tester);
          expect(api.submitted(AccessIntentKind.quickUnlock), isEmpty);
          final closeKey = switch (overlay) {
            'settings' => 'settings-return',
            'create' => 'create-cancel',
            'remote' => 'remote-close',
            'generator' => 'generator-close',
            'dialog' => 'synthetic-dialog-close',
            _ => null,
          };
          if (closeKey == null) {
            await tester.tapAt(Offset.zero);
          } else {
            expect(find.byKey(Key(closeKey)), findsOneWidget, reason: overlay);
            await tester.tap(find.byKey(Key(closeKey)));
          }
          await _frames(tester);
          await mounted.host.notifyChanged();
          await _frames(tester);
          expect(api.submitted(AccessIntentKind.quickUnlock), isEmpty);
        },
      );
    }

    testWidgets(
      'a password draft survives activation and clearing it does not ambush',
      (tester) async {
        final mounted = await mount(tester);
        await enable(tester, mounted.host);
        await tester.enterText(
          find.byKey(const Key('password')),
          'synthetic draft',
        );
        await _activate(mounted.host);
        await _frames(tester);
        final editable = tester.widget<EditableText>(
          find.descendant(
            of: find.byKey(const Key('password')),
            matching: find.byType(EditableText),
          ),
        );
        expect(editable.controller.text, 'synthetic draft');
        expect(api.submitted(AccessIntentKind.quickUnlock), isEmpty);
        await tester.enterText(find.byKey(const Key('password')), '');
        await mounted.host.notifyChanged();
        await _frames(tester);
        expect(api.submitted(AccessIntentKind.quickUnlock), isEmpty);
        expect(api.submitted(AccessIntentKind.unlockWithPassword), isEmpty);
      },
    );

    testWidgets(
      'AutofillFlowPage prompts once and cancellation does not loop',
      (tester) async {
        api.quick = true;
        final bridgeCalls = <MethodCall>[];
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('keeva/system_fill'),
          (call) async {
            bridgeCalls.add(call);
            return null;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            const MethodChannel('keeva/system_fill'),
            null,
          ),
        );
        final mounted = await mount(tester, autofill: true);
        expect(api.submitted(AccessIntentKind.quickUnlock), [_vault.id]);
        await cancelPrompt(tester, mounted.host);
        await mounted.host.notifyChanged();
        await _frames(tester);
        expect(api.submitted(AccessIntentKind.quickUnlock), [_vault.id]);
        await tester.tap(find.byKey(const Key('autofill-cancel')));
        await _frames(tester);
        expect(bridgeCalls.map((call) => call.method), ['cancelFill']);
        expect(api.submitted(AccessIntentKind.quickUnlock), [_vault.id]);
      },
    );

    testWidgets(
      'AutofillFlowPage cancelled during restoring never prompts later',
      (tester) async {
        api
          ..quick = true
          ..phase = AccessPhase.restoring;
        final bridgeCalls = <MethodCall>[];
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('keeva/system_fill'),
          (call) async {
            bridgeCalls.add(call);
            return null;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            const MethodChannel('keeva/system_fill'),
            null,
          ),
        );
        final mounted = await mount(tester, autofill: true, finishIntro: false);
        await tester.tap(find.byKey(const Key('autofill-cancel')));
        await tester.pump();
        api.phase = AccessPhase.locked;
        await mounted.host.notifyChanged();
        await _frames(tester);
        expect(bridgeCalls.map((call) => call.method), ['cancelFill']);
        expect(api.submitted(AccessIntentKind.quickUnlock), isEmpty);
      },
    );
  });
}
