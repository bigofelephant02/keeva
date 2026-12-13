import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/host/close_bindings.dart';
import 'package:keelune/host/close_coordinator.dart';
import 'package:keelune/host/close_flow.dart';
import 'package:keelune/host/effect_host.dart';
import 'package:keelune/host/window_presentation.dart';
import 'package:keelune/main.dart'
    show KeeluneApp, bindMainWindow, bindSettingsWindow;
import 'package:keelune/pages/shared/core_labels.dart';
import 'package:keelune/platform/android_fill_bridge.dart';
import 'package:keelune/platform/platform_channel.dart';
import 'package:keelune/src/rust/api/close.dart';
import 'package:keelune/src/rust/api/menu.dart';
import 'package:keelune/src/rust/api/session_views.dart';
import 'package:keelune/src/rust/api/vault.dart';
import 'package:keelune/src/rust/api/workspace_save.dart';
import 'package:keelune/src/rust/frb_generated.dart';
import 'package:keelune/theme/theme.dart';
import 'package:material_ui/material_ui.dart';

import 'support/access_fixture.dart';

class _WaveE0Fixture extends AccessFixture {
  final outcomes = <OutcomeInput>[];
  final claims = <BigInt>[];
  final available = <BigInt>{};

  final closeRequests = <(String, CloseScopeView, bool?)>[];
  final closeDecisions = <(String, CloseDecisionView)>[];
  CloseReplyView Function(String id, CloseScopeView scope, bool? unsubmitted)?
  onRequestClose;
  CloseReplyView Function(String id, CloseDecisionView decision)? onDecideClose;

  final coordinationBegins =
      <({CloseCoordinationKindView kind, List<String> secondaryIds})>[];
  final coordinationAdvances = <({String requestId, bool approved})>[];
  final coordinationTimeouts = <String>[];
  CloseCoordinationStepView Function(
    CloseCoordinationKindView kind,
    List<String> openSecondaryIds,
  )?
  onBeginCoordination;
  CloseCoordinationStepView Function(String requestId, bool approved)?
  onAdvanceCoordination;
  CloseCoordinationStepView Function(String requestId)? onTimeoutCoordination;
  bool defaultRequestActive = true;
  int shutdownCalls = 0;

  void resetWave() {
    outcomes.clear();
    claims.clear();
    available.clear();
    closeRequests.clear();
    closeDecisions.clear();
    onRequestClose = null;
    onDecideClose = null;
    coordinationBegins.clear();
    coordinationAdvances.clear();
    coordinationTimeouts.clear();
    onBeginCoordination = null;
    onAdvanceCoordination = null;
    onTimeoutCoordination = null;
    defaultRequestActive = true;
    shutdownCalls = 0;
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
    return unchanged;
  }

  @override
  Future<ReplyView> crateApiAccessShutdown() async {
    shutdownCalls++;
    return unchanged;
  }

  @override
  bool crateApiWorkspaceSaveDraftSaveIssueBlocksSave({
    required DraftSaveIssueView issue,
  }) => false;

  @override
  CloseReplyView crateApiCloseRequestClose({
    required String requestId,
    required CloseScopeView scope,
    bool? unsubmitted,
  }) {
    closeRequests.add((requestId, scope, unsubmitted));
    return onRequestClose?.call(requestId, scope, unsubmitted) ??
        const CloseReplyView.allow(reply: unchanged);
  }

  @override
  CloseReplyView crateApiCloseDecideClose({
    required String requestId,
    required CloseDecisionView decision,
  }) {
    closeDecisions.add((requestId, decision));
    return onDecideClose?.call(requestId, decision) ??
        const CloseReplyView.cancel();
  }

  @override
  CloseCoordinationStepView crateApiCloseBeginCloseCoordination({
    required CloseCoordinationKindView kind,
    required List<String> openSecondaryIds,
  }) {
    coordinationBegins.add((
      kind: kind,
      secondaryIds: List<String>.of(openSecondaryIds),
    ));
    return onBeginCoordination?.call(kind, openSecondaryIds) ??
        const CloseCoordinationStepView.noOp();
  }

  @override
  CloseCoordinationStepView crateApiCloseAdvanceCloseCoordination({
    required String requestId,
    required bool approved,
  }) {
    coordinationAdvances.add((requestId: requestId, approved: approved));
    return onAdvanceCoordination?.call(requestId, approved) ??
        const CloseCoordinationStepView.noOp();
  }

  @override
  CloseCoordinationStepView crateApiCloseTimeoutCloseCoordination({
    required String requestId,
  }) {
    coordinationTimeouts.add(requestId);
    return onTimeoutCoordination?.call(requestId) ??
        const CloseCoordinationStepView.noOp();
  }

  @override
  bool crateApiCloseCloseRequestActive({required String requestId}) =>
      defaultRequestActive;
}

class _FakePlatform extends PlatformChannel {
  final prompts = <({String requestId, String windowId, String scope})>[];
  final hiddenWindows = <String>[];
  final restoredWindows = <List<String>>[];
  final completedTerminations = <List<String>>[];
  final presentationCalls = <Map<String, Object?>>[];

  Future<bool> Function(String requestId, String windowId, String scope)?
  onPromptWindowClose;
  Future<void> Function(String windowId)? onHideSecondaryWindow;
  Future<void> Function(List<String> windowIds)? onRestoreSecondaryWindows;
  Future<void> Function(List<String> closeWindowIds)? onCompleteTermination;
  Future<void> Function(Map<String, Object?> args)? onSetWindowPresentation;

  @override
  Stream<void> stateChanges() => const Stream.empty();

  @override
  Stream<String> windowArguments() => const Stream.empty();

  @override
  Future<WindowInsets?> probeWindowInsets() async => WindowInsets.zero;

  @override
  Stream<WindowInsets> windowInsetsChanges() => const Stream.empty();

  @override
  Future<bool> promptWindowClose({
    required String requestId,
    required String windowId,
    required String scope,
  }) {
    prompts.add((requestId: requestId, windowId: windowId, scope: scope));
    if (onPromptWindowClose case final cb?) {
      return cb(requestId, windowId, scope);
    }
    return Future<bool>.value(true);
  }

  @override
  Future<void> hideSecondaryWindow({required String windowId}) {
    hiddenWindows.add(windowId);
    if (onHideSecondaryWindow case final cb?) {
      return cb(windowId);
    }
    return Future<void>.value();
  }

  @override
  Future<void> restoreSecondaryWindows({required List<String> windowIds}) {
    restoredWindows.add(List<String>.of(windowIds));
    if (onRestoreSecondaryWindows case final cb?) {
      return cb(windowIds);
    }
    return Future<void>.value();
  }

  @override
  Future<void> completeTermination({required List<String> closeWindowIds}) {
    completedTerminations.add(List<String>.of(closeWindowIds));
    if (onCompleteTermination case final cb?) {
      return cb(closeWindowIds);
    }
    return Future<void>.value();
  }

  @override
  Future<void> setWindowPresentation({
    String? title,
    double? initialWidth,
    double? initialHeight,
    double? minWidth,
    double? minHeight,
    int? backgroundArgb,
  }) async {
    final args = <String, Object?>{
      'title': ?title,
      'initialWidth': ?initialWidth,
      'initialHeight': ?initialHeight,
      'minWidth': ?minWidth,
      'minHeight': ?minHeight,
      'backgroundArgb': ?backgroundArgb,
    };
    presentationCalls.add(args);
    if (onSetWindowPresentation case final cb?) {
      await cb(args);
    }
  }
}

class _ThrowingHost extends EffectHost {
  _ThrowingHost(super.platform) : super(observeSystemEvents: false);

  @override
  Future<List<EventView>> run(FutureOr<ReplyView> response) =>
      Future<List<EventView>>.error(StateError('unexpected dart error'));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final api = _WaveE0Fixture();
  RustLib.initMock(api: api);

  const platformChannel = MethodChannel('keelune/platform');
  const fillChannel = MethodChannel('keelune/system_fill');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final token = BigInt.from(77);

  setUp(() {
    api.resetWave();
    api.settingsStyle = ColorStyleView.ocean;
    api.settingsMode = AppearanceModeView.system;
    api.settingsMaterial = SurfaceMaterialView.liquid;
    api.settingsPack = IconPackView.mingcute;
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(platformChannel, null);
    messenger.setMockMethodCallHandler(fillChannel, null);
  });

  group('AndroidFillStatus', () {
    test('retains only autofillEnabled and ignores legacy fields', () async {
      const status = AndroidFillStatus(autofillEnabled: true);
      expect(status.autofillEnabled, isTrue);

      const bridge = AndroidFillBridge();
      messenger.setMockMethodCallHandler(fillChannel, (call) async {
        expect(call.method, 'getSystemFillStatus');
        return <String, Object?>{
          'autofillEnabled': true,
          'autofillSupported': false,
          'credentialProviderSupported': false,
        };
      });
      final decoded = await bridge.getSystemFillStatus();
      expect(decoded?.autofillEnabled, isTrue);

      messenger.setMockMethodCallHandler(
        fillChannel,
        (_) async => <String, Object?>{'autofillEnabled': false},
      );
      expect((await bridge.getSystemFillStatus())?.autofillEnabled, isFalse);

      messenger.setMockMethodCallHandler(fillChannel, (_) async => null);
      expect(await bridge.getSystemFillStatus(), isNull);
    });
  });

  group('EffectHost Wave E0 contracts', () {
    EffectHost makeHost() {
      final host = EffectHost(
        const PlatformChannel(),
        observeSystemEvents: false,
      );
      addTearDown(host.dispose);
      return host;
    }

    test('KeychainGet passes localized prompt only when interactive', () async {
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(platformChannel, (call) async {
        calls.add(call);
        return Uint8List.fromList([1, 2]);
      });

      await makeHost().run(
        ReplyView(
          changed: false,
          effects: [
            EffectView.keychainGet(
              token: token,
              account: 'acct-interactive',
              interactive: true,
            ),
            EffectView.keychainGet(
              token: token + BigInt.one,
              account: 'acct-silent',
              interactive: false,
            ),
          ],
          events: const [],
        ),
      );

      expect(calls.map((c) => [c.method, c.arguments]), [
        [
          'keychainGet',
          {'account': 'acct-interactive', 'prompt': kInteractiveKeychainPrompt},
        ],
        [
          'keychainGet',
          {'account': 'acct-silent', 'prompt': ''},
        ],
      ]);
      expect(api.claims, isEmpty);
    });

    test(
      'PickSaveFile supplies fallbackSaveName only when suggestedName is blank',
      () async {
        final calls = <MethodCall>[];
        messenger.setMockMethodCallHandler(platformChannel, (call) async {
          calls.add(call);
          return <String, Object?>{'token': 'grant-1'};
        });

        await makeHost().run(
          ReplyView(
            changed: false,
            effects: [
              EffectView.pickSaveFile(
                token: token,
                suggestedName: '',
                extensions: const ['log'],
              ),
              EffectView.pickSaveFile(
                token: token + BigInt.one,
                suggestedName: '   ',
                extensions: const ['png'],
              ),
              EffectView.pickSaveFile(
                token: token + BigInt.two,
                suggestedName: 'Vault.kdbx',
                extensions: const ['kdbx'],
              ),
            ],
            events: const [],
          ),
        );

        expect(calls.map((c) => c.arguments), [
          {
            'suggestedName': 'keelune-diagnostics.log',
            'allowedExtensions': ['log'],
          },
          {
            'suggestedName': '附件',
            'allowedExtensions': ['png'],
          },
          {
            'suggestedName': 'Vault.kdbx',
            'allowedExtensions': ['kdbx'],
          },
        ]);
      },
    );

    test(
      'SetStatusItem uses semantic localization and falls back cleanly',
      () async {
        final calls = <Object?>[];
        messenger.setMockMethodCallHandler(platformChannel, (call) async {
          if (call.method == 'setStatusItem') calls.add(call.arguments);
          return null;
        });

        await makeHost().run(
          const ReplyView(
            changed: false,
            effects: [
              EffectView.setStatusItem(
                item: StatusItemView(
                  primaryReference: 'R-primary',
                  header: 'raw-header',
                  titleKind: StatusTitleKindView.unlockedReadOnly,
                  vaultName: 'Work',
                  actions: [
                    StatusItemActionView(
                      separatorBefore: false,
                      id: 'lock',
                      action: MenuItemActionView.lock,
                      title: 'raw-lock',
                      enabled: true,
                      reference: 'R-lock',
                    ),
                    StatusItemActionView(
                      separatorBefore: false,
                      id: 'custom',
                      title: 'Raw Action',
                      enabled: false,
                      reference: '',
                    ),
                  ],
                ),
              ),
              EffectView.setStatusItem(
                item: StatusItemView(
                  primaryReference: 'R-primary',
                  header: 'fallback-header',
                  actions: [
                    StatusItemActionView(
                      separatorBefore: false,
                      id: 'open',
                      title: 'Open',
                      enabled: true,
                      reference: 'R-open',
                    ),
                  ],
                ),
              ),
              EffectView.setStatusItem(),
            ],
            events: [],
          ),
        );

        expect(calls, [
          {
            'header': 'Work · 已解锁 · 只读',
            'primaryReference': 'R-primary',
            'actions': [
              {
                'id': 'lock',
                'title': '锁定密码库',
                'enabled': true,
                'reference': 'R-lock',
                'separatorBefore': false,
              },
              {
                'id': 'custom',
                'title': 'Raw Action',
                'enabled': false,
                'reference': '',
                'separatorBefore': false,
              },
            ],
          },
          {
            'header': 'fallback-header',
            'primaryReference': 'R-primary',
            'actions': [
              {
                'id': 'open',
                'title': 'Open',
                'enabled': true,
                'reference': 'R-open',
                'separatorBefore': false,
              },
            ],
          },
          null,
        ]);
      },
    );

    test('KeychainDelete bypasses claimEffect even after dispose and nullable displayName stays null', () async {
      final calls = <String>[];
      messenger.setMockMethodCallHandler(platformChannel, (call) async {
        calls.add(call.method);
        return switch (call.method) {
          'pickOpenFile' => <String, Object?>{'reference': 'open-ref'},
          'createReference' => <String, Object?>{'reference': 'drop-ref'},
          'pickSaveFile' => <String, Object?>{'token': 'save-grant'},
          'writeNewFile' => <String, Object?>{'reference': 'created-ref'},
          _ => null,
        };
      });

      final host = EffectHost(
        const PlatformChannel(),
        observeSystemEvents: false,
      );
      final t1 = BigInt.from(1);
      final t2 = BigInt.from(2);
      final t3 = BigInt.from(3);
      final t4 = BigInt.from(4);
      final t5 = BigInt.from(5);
      api.available.add(t4);

      await host.run(
        ReplyView(
          changed: false,
          effects: [
            EffectView.pickOpenFile(token: t1, extensions: const ['kdbx']),
            EffectView.createReference(token: t2, handle: 'drop-h'),
            EffectView.pickSaveFile(
              token: t3,
              suggestedName: 'a.kdbx',
              extensions: const ['kdbx'],
            ),
            EffectView.writeNewFile(
              token: t4,
              grant: 'save-grant',
              bytes: Uint8List.fromList([1, 2]),
            ),
            EffectView.keychainDelete(token: t5, account: 'acct-active'),
          ],
          events: const [],
        ),
      );

      expect(api.claims, [t4]);
      expect(api.outcomes, [
        OutcomeInput.openFilePicked(
          token: t1,
          file: const FileSelectionView(reference: 'open-ref'),
        ),
        OutcomeInput.referenceCreated(
          token: t2,
          file: const FileSelectionView(reference: 'drop-ref'),
        ),
        OutcomeInput.saveFilePicked(
          token: t3,
          grant: const SaveGrantView(token: 'save-grant'),
        ),
        OutcomeInput.newFileWritten(
          token: t4,
          created: const CreatedFileView(reference: 'created-ref'),
        ),
        OutcomeInput.keychainDeleted(token: t5),
      ]);

      // After dispose, KeychainDelete still runs cleanup without claimEffect.
      calls.clear();
      api.claims.clear();
      api.outcomes.clear();
      host.dispose();
      await host.run(
        ReplyView(
          changed: false,
          effects: [
            EffectView.keychainDelete(token: t5, account: 'acct-disposed'),
          ],
          events: const [],
        ),
      );
      expect(calls, ['keychainDelete']);
      expect(api.claims, isEmpty);
      expect(api.outcomes, [OutcomeInput.keychainDeleted(token: t5)]);
    });
  });

  group('close_flow contracts', () {
    testWidgets(
      'catches Object errors (StateError), calls continueEditing, and removes routes safely when Navigator unmounts',
      (t) async {
        final platform = _FakePlatform();
        final host = _ThrowingHost(platform);
        addTearDown(host.dispose);
        final navigator = GlobalKey<NavigatorState>();

        await t.pumpWidget(
          MaterialApp(
            navigatorKey: navigator,
            theme: keeluneTheme(brightness: Brightness.light),
            home: const Scaffold(body: Text('home')),
          ),
        );

        api.onRequestClose = (_, _, _) =>
            const CloseReplyView.confirm(canSave: true);
        api.onDecideClose = (_, decision) {
          if (decision == CloseDecisionView.save) {
            return const CloseReplyView.startSave(reply: unchanged);
          }
          return const CloseReplyView.cancel();
        };

        final pending = handleCloseRequest(
          host,
          navigator,
          platform,
          'err-close',
          CloseScopeView.window,
          canRequestClose: () => true,
          hasUnsubmittedInput: () => false,
        );
        await t.pumpAndSettle();
        await t.tap(find.text('保存并关闭'));
        await t.pumpAndSettle();

        expect(await pending, isFalse);
        expect(find.byKey(const Key('close-flow-saving')), findsNothing);
        expect(api.closeDecisions, [
          ('err-close', CloseDecisionView.save),
          ('err-close', CloseDecisionView.continueEditing),
        ]);

        // Unmounting Navigator while WaitForSave saving dialog is open safely avoids removeRoute crash.
        api.resetWave();
        final changes = StreamController<void>.broadcast();
        addTearDown(changes.close);
        final host2 = EffectHost(_FakePlatform(), observeSystemEvents: false);
        addTearDown(host2.dispose);
        NavigatorState? capturedNav;
        await t.pumpWidget(
          MaterialApp(
            theme: keeluneTheme(brightness: Brightness.light),
            home: Scaffold(
              body: Builder(
                builder: (context) {
                  capturedNav = Navigator.of(context);
                  return const Text('mounted');
                },
              ),
            ),
          ),
        );
        var phase = 0;
        api.onRequestClose = (_, _, _) {
          phase++;
          if (phase == 1) return const CloseReplyView.waitForSave();
          return const CloseReplyView.allow(reply: unchanged);
        };
        final waitFuture = handleCloseRequestWithNavigator(
          host2,
          capturedNav,
          platform,
          'unmount-safe',
          CloseScopeView.secondaryWindow,
          canRequestClose: () => true,
          hasUnsubmittedInput: () => false,
        );
        await t.pump();
        expect(find.byKey(const Key('close-flow-saving')), findsOneWidget);

        await t.pumpWidget(const SizedBox.shrink());
        expect(capturedNav!.mounted, isFalse);
        await host2.run(
          const ReplyView(
            changed: false,
            effects: [],
            events: [EventView.closeSaveSettled(requestId: 'unmount-safe')],
          ),
        );
        await t.pump();
        expect(await waitFuture, isTrue);
      },
    );
  });

  group('CloseCoordinator contracts', () {
    test('ignores unknown coordination kind and handles NoOp', () async {
      final platform = _FakePlatform();
      final coordinator = CloseCoordinator(platform: platform);
      addTearDown(coordinator.dispose);

      await coordinator.coordinate('unknown', const ['s1']);
      expect(api.coordinationBegins, isEmpty);

      api.onBeginCoordination = (_, _) =>
          const CloseCoordinationStepView.noOp();
      await coordinator.coordinate('window', const []);
      expect(api.coordinationBegins, hasLength(1));
      expect(platform.prompts, isEmpty);
    });

    test('drives HideAndPromptNext -> PromptWindow -> CommitTerminate across secondary and process scopes', () async {
      final platform = _FakePlatform();
      final coordinator = CloseCoordinator(platform: platform);
      addTearDown(coordinator.dispose);

      api.onBeginCoordination = (kind, secondaryIds) {
        expect(kind, CloseCoordinationKindView.termination);
        expect(secondaryIds, ['settings']);
        return CloseCoordinationStepView.promptWindow(
          requestId: 'req-sec',
          windowId: 'settings',
          scope: CloseScopeView.secondaryWindow,
          timeoutMs: BigInt.from(1000),
        );
      };
      api.onAdvanceCoordination = (requestId, approved) {
        expect(approved, isTrue);
        if (requestId == 'req-sec') {
          return CloseCoordinationStepView.hideAndPromptNext(
            hideWindowId: 'settings',
            requestId: 'req-main',
            nextWindowId: 'main',
            scope: CloseScopeView.process,
            timeoutMs: BigInt.from(1000),
          );
        }
        expect(requestId, 'req-main');
        return const CloseCoordinationStepView.commitTerminate(
          closeWindowIds: ['settings'],
        );
      };

      await coordinator.coordinate('termination', const ['settings']);

      expect(platform.prompts, [
        (requestId: 'req-sec', windowId: 'settings', scope: 'secondaryWindow'),
        (requestId: 'req-main', windowId: 'main', scope: 'process'),
      ]);
      expect(platform.hiddenWindows, ['settings']);
      expect(platform.completedTerminations, [
        ['settings'],
      ]);
      expect(platform.restoredWindows, isEmpty);
      expect(coordinator.hasActiveTimer, isFalse);
    });

    test('aborts without unapproved exit when prompt throws or hideSecondaryWindow throws', () async {
      final platform = _FakePlatform();
      final coordinator = CloseCoordinator(platform: platform);
      addTearDown(coordinator.dispose);

      // 1. Prompt throws -> approved: false -> AbortTerminate.
      api.onBeginCoordination = (_, _) =>
          CloseCoordinationStepView.promptWindow(
            requestId: 'req-err',
            windowId: 'main',
            scope: CloseScopeView.process,
            timeoutMs: BigInt.from(1000),
          );
      api.onAdvanceCoordination = (requestId, approved) {
        expect(requestId, 'req-err');
        expect(approved, isFalse);
        return const CloseCoordinationStepView.abortTerminate(
          restoreWindowIds: ['settings'],
        );
      };
      platform.onPromptWindowClose = (_, _, _) =>
          Future<bool>.error(PlatformException(code: 'failed'));

      await coordinator.coordinate('termination', const []);
      expect(platform.completedTerminations, isEmpty);
      expect(platform.restoredWindows, [
        ['settings'],
      ]);

      // 2. hideSecondaryWindow throws -> approved: false -> AbortTerminate without prompting next window.
      api.resetWave();
      platform.prompts.clear();
      platform.hiddenWindows.clear();
      platform.restoredWindows.clear();
      platform.onPromptWindowClose = (_, _, _) async => true;
      platform.onHideSecondaryWindow = (_) =>
          Future<void>.error(PlatformException(code: 'notFound'));

      api.onBeginCoordination = (_, _) =>
          CloseCoordinationStepView.promptWindow(
            requestId: 'req-1',
            windowId: 'settings',
            scope: CloseScopeView.secondaryWindow,
            timeoutMs: BigInt.from(1000),
          );
      api.onAdvanceCoordination = (requestId, approved) {
        if (requestId == 'req-1') {
          expect(approved, isTrue);
          return CloseCoordinationStepView.hideAndPromptNext(
            hideWindowId: 'settings',
            requestId: 'req-2',
            nextWindowId: 'main',
            scope: CloseScopeView.process,
            timeoutMs: BigInt.from(1000),
          );
        }
        expect(requestId, 'req-2');
        expect(approved, isFalse);
        return const CloseCoordinationStepView.abortTerminate(
          restoreWindowIds: ['settings'],
        );
      };

      await coordinator.coordinate('termination', const ['settings']);
      expect(platform.prompts.map((p) => p.requestId), ['req-1']);
      expect(platform.hiddenWindows, ['settings']);
      expect(platform.restoredWindows, [
        ['settings'],
      ]);
      expect(platform.completedTerminations, isEmpty);
    });

    testWidgets(
      'timer-vs-late-prompt race guard: timeout wins and ignores late approval, and prompt win cancels timer',
      (t) async {
        final platform = _FakePlatform();
        final coordinator = CloseCoordinator(platform: platform);
        addTearDown(coordinator.dispose);

        // Case 1: Timer fires first while promptWindowClose is stuck; late completion is ignored.
        final hungPrompt = Completer<bool>();
        platform.onPromptWindowClose = (_, _, _) => hungPrompt.future;
        api.onBeginCoordination = (_, _) =>
            CloseCoordinationStepView.promptWindow(
              requestId: 'req-timeout',
              windowId: 'main',
              scope: CloseScopeView.process,
              timeoutMs: BigInt.from(50),
            );
        api.onTimeoutCoordination = (requestId) =>
            const CloseCoordinationStepView.abortTerminate(
              restoreWindowIds: ['settings'],
            );

        final running = coordinator.coordinate('termination', const [
          'settings',
        ]);
        await t.pump();
        expect(coordinator.hasActiveTimer, isTrue);

        await t.pump(const Duration(milliseconds: 60));
        await running;
        expect(api.coordinationTimeouts, ['req-timeout']);
        expect(platform.restoredWindows, [
          ['settings'],
        ]);
        expect(coordinator.hasActiveTimer, isFalse);

        // Late prompt completion must not trigger advanceCloseCoordination.
        hungPrompt.complete(true);
        await t.pump();
        expect(api.coordinationAdvances, isEmpty);
        expect(platform.completedTerminations, isEmpty);

        // Case 2: Prompt wins before timeout -> cancels timer so timeout never fires.
        api.resetWave();
        platform.restoredWindows.clear();
        final fastPrompt = Completer<bool>();
        platform.onPromptWindowClose = (_, _, _) => fastPrompt.future;
        api.onBeginCoordination = (_, _) =>
            CloseCoordinationStepView.promptWindow(
              requestId: 'req-fast',
              windowId: 'main',
              scope: CloseScopeView.process,
              timeoutMs: BigInt.from(50),
            );
        api.onAdvanceCoordination = (_, approved) =>
            const CloseCoordinationStepView.commitTerminate(closeWindowIds: []);

        final fastRun = coordinator.coordinate('termination', const []);
        await t.pump();
        expect(coordinator.hasActiveTimer, isTrue);
        fastPrompt.complete(true);
        await t.pump();
        await fastRun;
        expect(coordinator.hasActiveTimer, isFalse);

        await t.pump(const Duration(milliseconds: 80));
        expect(api.coordinationTimeouts, isEmpty);
        expect(api.coordinationAdvances, [
          (requestId: 'req-fast', approved: true),
        ]);
        expect(platform.completedTerminations, [[]]);
      },
    );

    test('captures queuedSecondaryIds for StartQueuedTermination and clears on abort', () async {
      final platform = _FakePlatform();
      final coordinator = CloseCoordinator(platform: platform);
      addTearDown(coordinator.dispose);

      final mainPrompt = Completer<bool>();
      platform.onPromptWindowClose = (requestId, windowId, scope) {
        if (requestId == 'req-win') return mainPrompt.future;
        return Future<bool>.value(true);
      };

      api.onBeginCoordination = (kind, secondaryIds) {
        if (kind == CloseCoordinationKindView.window) {
          if (api.coordinationBegins.length == 1) {
            return CloseCoordinationStepView.promptWindow(
              requestId: 'req-win',
              windowId: 'main',
              scope: CloseScopeView.window,
              timeoutMs: BigInt.from(1000),
            );
          }
          return const CloseCoordinationStepView.noOp();
        }
        // When window is active, first termination begin returns NoOp; after
        // StartQueuedTermination, re-entered begin returns PromptWindow with queued IDs.
        if (api.coordinationBegins.length == 2) {
          return const CloseCoordinationStepView.noOp();
        }
        return CloseCoordinationStepView.promptWindow(
          requestId: 'req-queued-sec',
          windowId: secondaryIds.single,
          scope: CloseScopeView.secondaryWindow,
          timeoutMs: BigInt.from(1000),
        );
      };
      api.onAdvanceCoordination = (requestId, approved) {
        if (requestId == 'req-win') {
          return const CloseCoordinationStepView.startQueuedTermination();
        }
        return const CloseCoordinationStepView.commitTerminate(
          closeWindowIds: ['aux-win'],
        );
      };

      final first = coordinator.coordinate('window', const []);
      await Future<void>.value();
      // Termination arrives while window close prompt is active.
      await coordinator.coordinate('termination', const ['aux-win']);

      mainPrompt.complete(true);
      await first;

      expect(api.coordinationBegins.length, 3);
      expect(
        api.coordinationBegins[2].kind,
        CloseCoordinationKindView.termination,
      );
      expect(api.coordinationBegins[2].secondaryIds, ['aux-win']);
      expect(platform.completedTerminations, [
        ['aux-win'],
      ]);
    });

    testWidgets(
      'disposes active timer when host.dispose() or applicationWillTerminate runs and supports secondaryWindow scope',
      (t) async {
        final platform = _FakePlatform();
        final host = EffectHost(platform, observeSystemEvents: false);
        final hungPrompt = Completer<bool>();
        platform.onPromptWindowClose = (_, _, _) => hungPrompt.future;
        api.onBeginCoordination = (_, _) =>
            CloseCoordinationStepView.promptWindow(
              requestId: 'req-dispose',
              windowId: 'main',
              scope: CloseScopeView.window,
              timeoutMs: BigInt.from(50),
            );

        bindMainWindow(host, platform);

        const codec = StandardMethodCodec();
        unawaited(
          messenger.handlePlatformMessage(
            platformChannel.name,
            codec.encodeMethodCall(
              const MethodCall('coordinateTermination', {
                'kind': 'window',
                'secondaryWindowIds': <String>[],
              }),
            ),
            null,
          ),
        );
        await t.pump();
        expect(api.coordinationBegins, hasLength(1));

        // Disposing host cancels the pending timer cleanly.
        host.dispose();
        await t.pump(const Duration(milliseconds: 80));
        expect(api.coordinationTimeouts, isEmpty);

        // New host wired via bindMainWindow also cleans up on applicationWillTerminate.
        api.resetWave();
        final host2 = EffectHost(platform, observeSystemEvents: false);
        bindMainWindow(host2, platform);
        unawaited(
          messenger.handlePlatformMessage(
            platformChannel.name,
            codec.encodeMethodCall(
              const MethodCall('coordinateTermination', {
                'kind': 'window',
                'secondaryWindowIds': <String>[],
              }),
            ),
            null,
          ),
        );
        await t.pump();
        Object? terminateReply;
        await messenger.handlePlatformMessage(
          platformChannel.name,
          codec.encodeMethodCall(const MethodCall('applicationWillTerminate')),
          (data) => terminateReply = codec.decodeEnvelope(data!),
        );
        expect(terminateReply, isTrue);
        expect(api.shutdownCalls, 1);
        await t.pump(const Duration(milliseconds: 80));
        expect(api.coordinationTimeouts, isEmpty);

        // bindSettingsWindow accepts both 'window' and 'secondaryWindow', rejects 'process'.
        api.resetWave();
        final host3 = EffectHost(platform, observeSystemEvents: false);
        addTearDown(host3.dispose);
        await t.pumpWidget(bindSettingsWindow(host3, platform));
        await t.pumpAndSettle();
        Future<Object?> sendClose(String scope) async {
          Object? reply;
          await messenger.handlePlatformMessage(
            platformChannel.name,
            codec.encodeMethodCall(
              MethodCall('requestClose', {'id': 's-$scope', 'scope': scope}),
            ),
            (data) => reply = codec.decodeEnvelope(data!),
          );
          return reply;
        }

        expect(await sendClose('process'), isFalse);
        expect(await sendClose('secondaryWindow'), isTrue);
        expect(await sendClose('window'), isTrue);
        expect(api.closeRequests, [
          ('s-secondaryWindow', CloseScopeView.secondaryWindow, false),
          ('s-window', CloseScopeView.secondaryWindow, false),
        ]);
      },
    );

    testWidgets(
      'attachSettingsCloseHandler wraps handleCloseRequest in runCloseRequest when provided',
      (t) async {
        final platform = _FakePlatform();
        final host = EffectHost(platform, observeSystemEvents: false);
        addTearDown(host.dispose);
        final navigator = GlobalKey<NavigatorState>();
        final args = StreamController<String>();
        final sub = platform.windowArguments().listen(args.add);
        addTearDown(() async {
          await sub.cancel();
          unawaited(args.close());
        });

        await t.pumpWidget(
          MaterialApp(
            navigatorKey: navigator,
            theme: keeluneTheme(brightness: Brightness.light),
            home: const Scaffold(body: Text('settings-host')),
          ),
        );

        final trace = <String>[];
        attachSettingsCloseHandler(
          host: host,
          platform: platform,
          navigator: navigator,
          argumentSubscription: sub,
          arguments: args,
          canRequestClose: () => true,
          hasUnsubmittedInput: () => false,
          runCloseRequest: (request) async {
            trace.add('before');
            try {
              return await request();
            } finally {
              trace.add('after');
            }
          },
        );

        const codec = StandardMethodCodec();
        Object? reply;
        await messenger.handlePlatformMessage(
          platformChannel.name,
          codec.encodeMethodCall(
            const MethodCall('requestClose', {
              'id': 'req-wrapped',
              'scope': 'window',
            }),
          ),
          (data) => reply = codec.decodeEnvelope(data!),
        );
        expect(reply, isTrue);
        expect(trace, ['before', 'after']);
        expect(api.closeRequests, [
          ('req-wrapped', CloseScopeView.secondaryWindow, false),
        ]);
      },
    );
  });

  group('Desktop window presentation', () {
    test(
      'deduplicates identical calls and catches platform failures',
      () async {
        final platform = _FakePlatform();
        platform.onSetWindowPresentation = (_) =>
            Future<void>.error(MissingPluginException('setWindowPresentation'));
        final sync = WindowPresentationSync();
        const appearance = (
          style: KColorStyle.ocean,
          mode: ThemeMode.light,
          material: KSurfaceMaterial.liquid,
          pack: KIconPack.mingcute,
        );

        sync.sync(
          platform: platform,
          enabled: true,
          settingsWindow: false,
          appearance: appearance,
          platformBrightness: Brightness.light,
          highContrast: false,
        );
        // Identical spec is deduplicated.
        sync.sync(
          platform: platform,
          enabled: true,
          settingsWindow: false,
          appearance: appearance,
          platformBrightness: Brightness.dark,
          highContrast: false,
        );
        expect(platform.presentationCalls, [
          {
            'title': 'Keelune',
            'initialWidth': KWindow.width,
            'initialHeight': KWindow.height,
            'minWidth': KWindow.minWidth,
            'minHeight': KWindow.minHeight,
            'backgroundArgb': KColors.light.container.toARGB32(),
          },
        ]);

        // Disabled on mobile/autofill emits nothing.
        sync.sync(
          platform: platform,
          enabled: false,
          settingsWindow: true,
          appearance: appearance,
          platformBrightness: Brightness.dark,
          highContrast: false,
        );
        expect(platform.presentationCalls, hasLength(1));

        // Changing settingsWindow / color style emits updated spec and catches PlatformException.
        platform.onSetWindowPresentation = (_) =>
            Future<void>.error(PlatformException(code: 'failed'));
        sync.sync(
          platform: platform,
          enabled: true,
          settingsWindow: true,
          appearance: (
            style: KColorStyle.violet,
            mode: ThemeMode.dark,
            material: KSurfaceMaterial.liquid,
            pack: KIconPack.mingcute,
          ),
          platformBrightness: Brightness.light,
          highContrast: false,
        );
        expect(platform.presentationCalls.last, {
          'title': '设置',
          'initialWidth': KWindow.settingsWidth,
          'initialHeight': KWindow.settingsHeight,
          'minWidth': KWindow.settingsMinWidth,
          'minHeight': KWindow.settingsMinHeight,
          'backgroundArgb': KColors.violetDark.container.toARGB32(),
        });
      },
    );

    testWidgets(
      'KeeluneApp pushes main & settings presentation from KWindow/KColors on startup and theme changes',
      (t) async {
        t.view
          ..devicePixelRatio = 1
          ..physicalSize = const Size(1280, 800);
        addTearDown(t.view.reset);
        messenger.setMockStreamHandler(
          const EventChannel('keelune/platform/events'),
          MockStreamHandler.inline(onListen: (_, _) {}),
        );
        messenger.setMockMethodCallHandler(platformChannel, (_) async => null);

        final platform = _FakePlatform();
        final host = EffectHost(platform, observeSystemEvents: false);
        addTearDown(host.dispose);

        await t.pumpWidget(
          MediaQuery(
            data: MediaQueryData.fromView(t.view).copyWith(
              platformBrightness: Brightness.light,
              highContrast: false,
            ),
            child: KeeluneApp(host: host, platform: platform),
          ),
        );
        await t.pump();

        expect(platform.presentationCalls, [
          {
            'title': 'Keelune',
            'initialWidth': KWindow.width,
            'initialHeight': KWindow.height,
            'minWidth': KWindow.minWidth,
            'minHeight': KWindow.minHeight,
            'backgroundArgb': KColors.light.container.toARGB32(),
          },
        ]);

        // System brightness change pushes dark container ARGB.
        await t.pumpWidget(
          MediaQuery(
            data: MediaQueryData.fromView(t.view).copyWith(
              platformBrightness: Brightness.dark,
              highContrast: false,
            ),
            child: KeeluneApp(host: host, platform: platform),
          ),
        );
        await t.pump();
        expect(platform.presentationCalls.last, {
          'title': 'Keelune',
          'initialWidth': KWindow.width,
          'initialHeight': KWindow.height,
          'minWidth': KWindow.minWidth,
          'minHeight': KWindow.minHeight,
          'backgroundArgb': KColors.dark.container.toARGB32(),
        });

        // Settings color style change pushes updated container ARGB.
        api.settingsStyle = ColorStyleView.violet;
        await host.notifyChanged();
        await t.pump();
        expect(platform.presentationCalls.last, {
          'title': 'Keelune',
          'initialWidth': KWindow.width,
          'initialHeight': KWindow.height,
          'minWidth': KWindow.minWidth,
          'minHeight': KWindow.minHeight,
          'backgroundArgb': KColors.violetDark.container.toARGB32(),
        });

        // High contrast change switches to highContrastDark container ARGB.
        await t.pumpWidget(
          MediaQuery(
            data: MediaQueryData.fromView(
              t.view,
            ).copyWith(platformBrightness: Brightness.dark, highContrast: true),
            child: KeeluneApp(host: host, platform: platform),
          ),
        );
        await t.pump();
        expect(
          platform.presentationCalls.last['backgroundArgb'],
          KColors.highContrastDark.container.toARGB32(),
        );

        // Settings window uses settings dimensions and title '设置'.
        final settingsPlatform = _FakePlatform();
        final settingsHost = EffectHost(
          settingsPlatform,
          observeSystemEvents: false,
        );
        addTearDown(settingsHost.dispose);
        await t.pumpWidget(
          MediaQuery(
            data: MediaQueryData.fromView(t.view).copyWith(
              platformBrightness: Brightness.light,
              highContrast: false,
            ),
            child: KeeluneApp.settings(
              host: settingsHost,
              platform: settingsPlatform,
            ),
          ),
        );
        await t.pump();
        expect(settingsPlatform.presentationCalls, [
          {
            'title': '设置',
            'initialWidth': KWindow.settingsWidth,
            'initialHeight': KWindow.settingsHeight,
            'minWidth': KWindow.settingsMinWidth,
            'minHeight': KWindow.settingsMinHeight,
            'backgroundArgb': KColors.violetLight.container.toARGB32(),
          },
        ]);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );

    testWidgets('Android skips window presentation calls', (t) async {
      final platform = _FakePlatform();
      final host = EffectHost(platform, observeSystemEvents: false);
      addTearDown(host.dispose);

      await t.pumpWidget(KeeluneApp(host: host, platform: platform));
      await t.pump();
      expect(platform.presentationCalls, isEmpty);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  });
}
