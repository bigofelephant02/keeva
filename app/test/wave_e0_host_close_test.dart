import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/host/close_bindings.dart';
import 'package:keeva/host/close_flow.dart';
import 'package:keeva/host/effect_host.dart';
import 'package:keeva/host/window_presentation.dart';
import 'package:keeva/main.dart'
    show KeevaApp, bindMainWindow, bindSettingsWindow;
import 'package:keeva/platform/android_fill_bridge.dart';
import 'package:keeva/platform/platform_channel.dart';
import 'package:keeva/src/rust/api/close.dart';
import 'package:keeva/src/rust/api/generator.dart';
import 'package:keeva/src/rust/api/session_views.dart';
import 'package:keeva/src/rust/api/ui.dart';
import 'package:keeva/src/rust/api/vault.dart';
import 'package:keeva/src/rust/api/workspace_save.dart';
import 'package:keeva/src/rust/frb_generated.dart';
import 'package:keeva/theme/theme.dart';
import 'package:material_ui/material_ui.dart';

import 'support/access_fixture.dart';

class _WaveE0Fixture extends AccessFixture {
  final closeRequests = <(String, CloseScopeView, bool?)>[];
  final closeDecisions = <(String, CloseDecisionView)>[];
  CloseReplyView Function(String id, CloseScopeView scope, bool? unsubmitted)?
  onRequestClose;
  CloseReplyView Function(String id, CloseDecisionView decision)? onDecideClose;
  bool defaultRequestActive = true;

  void resetWave() {
    closeRequests.clear();
    closeDecisions.clear();
    onRequestClose = null;
    onDecideClose = null;
    defaultRequestActive = true;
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
        CloseReplyView.allow(result: unchanged);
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
  bool crateApiCloseCloseRequestActive({required String requestId}) =>
      defaultRequestActive;

  @override
  GeneratorLimitsView crateApiGeneratorGeneratorLimits() =>
      const GeneratorLimitsView(
        minLength: 8,
        maxLength: 128,
        defaultLength: 24,
        minWords: 6,
        maxWords: 12,
        defaultWords: 6,
        maxExcludedChars: 96,
        defaultClasses: 15,
        defaultExcludeSimilar: true,
        defaultSeparator: GeneratorSeparatorView.hyphen,
      );

  @override
  CharacterClassesView crateApiGeneratorGeneratorCharacterClassesFromBits({
    required int bits,
  }) => const CharacterClassesView(
    uppercase: true,
    lowercase: true,
    digits: true,
    symbols: true,
  );

  @override
  CharacterClassesView crateApiGeneratorGeneratorCharacterClassesValidate({
    required CharacterClassesView classes,
  }) => classes;

  @override
  int crateApiGeneratorGeneratorCharacterClassesBits({
    required CharacterClassesView classes,
  }) => 15;

  @override
  bool crateApiGeneratorGeneratorCharacterClassesContains({
    required CharacterClassesView classes,
    required CharacterClassView class_,
  }) => true;

  @override
  void crateApiGeneratorGeneratorDiscard({
    String? session,
    required BigInt id,
  }) {}

  @override
  GeneratorCandidateView crateApiGeneratorGeneratorGenerateRandom({
    String? session,
    required int length,
    required int classes,
    required bool excludeSimilar,
    required String excluded,
  }) => GeneratorCandidateView(
    id: BigInt.one,
    value: 'Keeva·合成示例',
    entropyBits: 24,
  );
}

class _FakePlatform extends PlatformChannel {
  final presentationCalls = <Map<String, Object?>>[];
  Future<void> Function(Map<String, Object?> args)? onSetWindowPresentation;

  @override
  Stream<String> windowArguments() => const Stream.empty();

  @override
  Future<WindowInsets?> probeWindowInsets() async => WindowInsets.zero;

  @override
  Stream<WindowInsets> windowInsetsChanges() => const Stream.empty();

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
  Future<List<EventView>> run(FutureOr<CommandResultView> response) =>
      Future<List<EventView>>.error(StateError('unexpected dart error'));
}

class _DrainTrackingHost extends EffectHost {
  _DrainTrackingHost(
    super.platform, {
    required this.onDrain,
    required this.onDispose,
  }) : super(observeSystemEvents: false);

  final Future<void> Function() onDrain;
  final VoidCallback onDispose;

  @override
  Future<void> drain() => onDrain();

  @override
  void dispose() {
    onDispose();
    super.dispose();
  }
}

class _DisposeRecorder extends StatefulWidget {
  const _DisposeRecorder({required this.onDispose});

  final VoidCallback onDispose;

  @override
  State<_DisposeRecorder> createState() => _DisposeRecorderState();
}

class _DisposeRecorderState extends State<_DisposeRecorder> {
  @override
  void dispose() {
    widget.onDispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const Scaffold(body: Text('mounted'));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final api = _WaveE0Fixture();
  RustLib.initMock(api: api);

  const uiChannel = MethodChannel('keeva/ui');
  const fillChannel = MethodChannel('keeva/system_fill');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() {
    api.resetWave();
    api.settingsStyle = ColorStyleView.ocean;
    api.settingsMode = AppearanceModeView.system;
    api.settingsMaterial = SurfaceMaterialView.liquid;
    api.settingsPack = IconPackView.mingcute;
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(uiChannel, null);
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
            theme: keevaTheme(brightness: Brightness.light),
            home: const Scaffold(body: Text('home')),
          ),
        );

        api.onRequestClose = (_, _, _) =>
            const CloseReplyView.confirm(canSave: true);
        api.onDecideClose = (_, decision) {
          if (decision == CloseDecisionView.save) {
            return CloseReplyView.startSave(result: unchanged);
          }
          return const CloseReplyView.cancel();
        };

        final pending = handleCloseRequest(
          host,
          navigator,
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
        final host2 = EffectHost(_FakePlatform(), observeSystemEvents: false);
        addTearDown(host2.dispose);
        NavigatorState? capturedNav;
        await t.pumpWidget(
          MaterialApp(
            theme: keevaTheme(brightness: Brightness.light),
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
          return CloseReplyView.allow(result: unchanged);
        };
        final waitFuture = handleCloseRequestWithNavigator(
          host2,
          capturedNav,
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
          commandResult(
            events: const [
              EventView.closeSaveSettled(requestId: 'unmount-safe'),
            ],
          ),
        );
        await t.pump();
        expect(await waitFuture, isTrue);
      },
    );
  });

  group('close_bindings contracts', () {
    testWidgets(
      'bindMainWindow routes requestClose and disposes host on windowWillClose',
      (t) async {
        final platform = _FakePlatform();
        var detached = false;
        final host = EffectHost(
          platform,
          attachUiFn: (_) => const Stream.empty(),
          takeUiBootstrapFn: (_) => UiBootstrapView(
            stateSeq: BigInt.zero,
            pendingNotices: const [],
            isReattach: false,
          ),
          detachUiFn: (_) => detached = true,
          observeFileDrops: false,
        );
        await t.pumpWidget(bindMainWindow(host, platform));
        await t.pumpAndSettle();

        const codec = StandardMethodCodec();
        Future<Object?> send(String method, Map<String, Object?> args) async {
          Object? reply;
          await messenger.handlePlatformMessage(
            uiChannel.name,
            codec.encodeMethodCall(MethodCall(method, args)),
            (data) => reply = codec.decodeEnvelope(data!),
          );
          return reply;
        }

        expect(
          await send('requestClose', {'id': 'm-window', 'scope': 'window'}),
          isTrue,
        );
        expect(api.closeRequests, [('m-window', CloseScopeView.window, false)]);
        expect(await send('windowWillClose', {'windowId': 'main'}), isTrue);
        expect(detached, isTrue);
      },
    );

    testWidgets(
      'attachMainCloseHandler unmounts widget tree synchronously before drain completes',
      (t) async {
        final platform = _FakePlatform();
        final events = <String>[];
        final drainGate = Completer<void>();
        final host = _DrainTrackingHost(
          platform,
          onDrain: () {
            events.add('drain:start');
            return drainGate.future.then((_) => events.add('drain:done'));
          },
          onDispose: () => events.add('dispose'),
        );
        final navigator = GlobalKey<NavigatorState>();

        await t.pumpWidget(
          MaterialApp(
            navigatorKey: navigator,
            theme: keevaTheme(brightness: Brightness.light),
            home: _DisposeRecorder(onDispose: () => events.add('unmount')),
          ),
        );
        attachMainCloseHandler(
          host: host,
          platform: platform,
          navigator: navigator,
          canRequestClose: () => true,
          hasUnsubmittedInput: () => false,
        );

        const codec = StandardMethodCodec();
        Object? reply;
        final closing = messenger.handlePlatformMessage(
          uiChannel.name,
          codec.encodeMethodCall(
            const MethodCall('windowWillClose', {'windowId': 'main'}),
          ),
          (data) => reply = codec.decodeEnvelope(data!),
        );

        // Widget tree unmount and drain start must run before drainGate finishes.
        expect(events, ['unmount', 'drain:start']);
        drainGate.complete();
        await closing;
        expect(reply, isTrue);
        expect(events, ['unmount', 'drain:start', 'drain:done', 'dispose']);
      },
    );

    testWidgets(
      'recreated KeevaApp with isReattach skips cold splash hold and consumes bootstrap notices',
      (t) async {
        t.view
          ..devicePixelRatio = 1
          ..physicalSize = const Size(1280, 800);
        addTearDown(t.view.reset);
        messenger.setMockStreamHandler(
          const EventChannel('keeva/ui/events'),
          MockStreamHandler.inline(onListen: (_, _) {}),
        );
        messenger.setMockMethodCallHandler(uiChannel, (_) async => null);

        final platform = _FakePlatform();
        final updates = StreamController<UiUpdateView>.broadcast();
        addTearDown(updates.close);
        final host = EffectHost(
          platform,
          attachUiFn: (_) => updates.stream,
          takeUiBootstrapFn: (_) => UiBootstrapView(
            stateSeq: BigInt.from(3),
            initialIntent: UiLaunchIntentView.openGenerator,
            pendingNotices: const [EventView.clipboardCleared()],
            isReattach: true,
          ),
          detachUiFn: (_) {},
          observeFileDrops: false,
        );
        addTearDown(host.dispose);

        await t.pumpWidget(KeevaApp(host: host, platform: platform));
        await t.pump();
        await t.pump();

        expect(host.isReattach, isTrue);
        expect(host.takeInitialIntent(), isNull);
        expect(host.takePendingNotices(), isEmpty);
        expect(find.text('生成密码'), findsOneWidget);
      },
    );

    testWidgets(
      'bindSettingsWindow accepts window and secondaryWindow, rejects process',
      (t) async {
        final platform = _FakePlatform();
        final host = EffectHost(
          platform,
          windowId: 'settings',
          observeSystemEvents: false,
        );
        addTearDown(host.dispose);
        await t.pumpWidget(bindSettingsWindow(host, platform));
        await t.pumpAndSettle();

        const codec = StandardMethodCodec();
        Future<Object?> sendClose(String scope) async {
          Object? reply;
          await messenger.handlePlatformMessage(
            uiChannel.name,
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
        final host = EffectHost(
          platform,
          windowId: 'settings',
          observeSystemEvents: false,
        );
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
            theme: keevaTheme(brightness: Brightness.light),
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
          uiChannel.name,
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
            'title': 'Keeva',
            'initialWidth': KWindow.width,
            'initialHeight': KWindow.height,
            'minWidth': KWindow.minWidth,
            'minHeight': KWindow.minHeight,
            'backgroundArgb': KColors.light.container.toARGB32(),
          },
        ]);

        sync.sync(
          platform: platform,
          enabled: false,
          settingsWindow: true,
          appearance: appearance,
          platformBrightness: Brightness.dark,
          highContrast: false,
        );
        expect(platform.presentationCalls, hasLength(1));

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
      'KeevaApp pushes main & settings presentation from KWindow/KColors on startup and theme changes',
      (t) async {
        t.view
          ..devicePixelRatio = 1
          ..physicalSize = const Size(1280, 800);
        addTearDown(t.view.reset);
        messenger.setMockStreamHandler(
          const EventChannel('keeva/ui/events'),
          MockStreamHandler.inline(onListen: (_, _) {}),
        );
        messenger.setMockMethodCallHandler(uiChannel, (_) async => null);

        final platform = _FakePlatform();
        final host = EffectHost(platform, observeSystemEvents: false);
        addTearDown(host.dispose);

        await t.pumpWidget(
          MediaQuery(
            data: MediaQueryData.fromView(t.view).copyWith(
              platformBrightness: Brightness.light,
              highContrast: false,
            ),
            child: KeevaApp(host: host, platform: platform),
          ),
        );
        await t.pump();

        expect(platform.presentationCalls, [
          {
            'title': 'Keeva',
            'initialWidth': KWindow.width,
            'initialHeight': KWindow.height,
            'minWidth': KWindow.minWidth,
            'minHeight': KWindow.minHeight,
            'backgroundArgb': KColors.light.container.toARGB32(),
          },
        ]);

        await t.pumpWidget(
          MediaQuery(
            data: MediaQueryData.fromView(t.view).copyWith(
              platformBrightness: Brightness.dark,
              highContrast: false,
            ),
            child: KeevaApp(host: host, platform: platform),
          ),
        );
        await t.pump();
        expect(platform.presentationCalls.last, {
          'title': 'Keeva',
          'initialWidth': KWindow.width,
          'initialHeight': KWindow.height,
          'minWidth': KWindow.minWidth,
          'minHeight': KWindow.minHeight,
          'backgroundArgb': KColors.dark.container.toARGB32(),
        });

        api.settingsStyle = ColorStyleView.violet;
        await host.notifyChanged();
        await t.pump();
        expect(platform.presentationCalls.last, {
          'title': 'Keeva',
          'initialWidth': KWindow.width,
          'initialHeight': KWindow.height,
          'minWidth': KWindow.minWidth,
          'minHeight': KWindow.minHeight,
          'backgroundArgb': KColors.violetDark.container.toARGB32(),
        });

        await t.pumpWidget(
          MediaQuery(
            data: MediaQueryData.fromView(
              t.view,
            ).copyWith(platformBrightness: Brightness.dark, highContrast: true),
            child: KeevaApp(host: host, platform: platform),
          ),
        );
        await t.pump();
        expect(
          platform.presentationCalls.last['backgroundArgb'],
          KColors.highContrastDark.container.toARGB32(),
        );

        final settingsPlatform = _FakePlatform();
        final settingsHost = EffectHost(
          settingsPlatform,
          windowId: 'settings',
          observeSystemEvents: false,
        );
        addTearDown(settingsHost.dispose);
        await t.pumpWidget(
          MediaQuery(
            data: MediaQueryData.fromView(t.view).copyWith(
              platformBrightness: Brightness.light,
              highContrast: false,
            ),
            child: KeevaApp.settings(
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

      await t.pumpWidget(KeevaApp(host: host, platform: platform));
      await t.pump();
      expect(platform.presentationCalls, isEmpty);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  });
}
