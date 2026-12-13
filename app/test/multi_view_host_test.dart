import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/host/effect_host.dart';
import 'package:keelune/host/multi_view_host.dart';
import 'package:keelune/platform/platform_channel.dart';
import 'package:keelune/src/rust/api/session_views.dart';
import 'package:keelune/src/rust/frb_generated.dart';
import 'package:material_ui/material_ui.dart';

import 'support/multi_view_fixture.dart';
import 'support/structure_fixture.dart';

class _MainProbe extends StatefulWidget {
  const _MainProbe({super.key});

  @override
  State<_MainProbe> createState() => _MainProbeState();
}

class _MainProbeState extends State<_MainProbe> {
  int count = 0;

  void increment() => setState(() => count++);

  @override
  Widget build(BuildContext context) =>
      Directionality(textDirection: TextDirection.ltr, child: Text('$count'));
}

class _DrainProbe extends StatefulWidget {
  const _DrainProbe({required this.host, required this.onDispose});

  final EffectHost host;
  final VoidCallback onDispose;

  @override
  State<_DrainProbe> createState() => _DrainProbeState();
}

class _DrainProbeState extends State<_DrainProbe> {
  @override
  void dispose() {
    widget.onDispose();
    unawaited(
      widget.host.run(
        ReplyView(
          changed: false,
          effects: [
            EffectView.keychainDelete(
              token: BigInt.from(9),
              account: 'synthetic-disposal',
            ),
          ],
          events: const [],
        ),
      ),
    );
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox();
}

void main() {
  final api = WorkspaceStructureFixture();
  RustLib.initMock(api: api);
  const methods = MethodChannel('keelune/platform');
  const platform = PlatformChannel();

  setUp(api.resetStructure);

  testWidgets('registry buffers early arguments and reuses one app identity', (
    tester,
  ) async {
    late MockStreamHandlerEventSink events;
    tester.binding.defaultBinaryMessenger.setMockStreamHandler(
      const EventChannel('keelune/platform/events'),
      MockStreamHandler.inline(
        onListen: (_, sink) {
          events = sink;
        },
      ),
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockStreamHandler(
        const EventChannel('keelune/platform/events'),
        null,
      ),
    );
    final host = EffectHost(platform, observeSystemEvents: false);
    final registry = MultiViewWindowRegistry(
      host: host,
      platform: platform,
      settingsBuilder: (_) => const SizedBox(),
    );
    addTearDown(host.dispose);
    addTearDown(registry.dispose);
    await tester.pump();
    events.success({
      'event': 'windowArgument',
      'windowId': 'settings',
      'argument': 'vault-general',
    });
    await tester.pump();
    final entry = registry.openSettings(100, argument: 'vault-general')!;
    final arguments = <String>[];
    final subscription = entry.arguments.listen(arguments.add);
    addTearDown(subscription.cancel);
    await tester.pump();
    expect(entry.initialArgument, 'vault-general');
    expect(arguments, isEmpty);
    expect(registry.openSettings(100, argument: 'vault-transfer'), same(entry));
    expect(arguments, isEmpty);
    expect(registry.entries, hasLength(1));
    events.success({
      'event': 'windowArgument',
      'windowId': 'settings',
      'argument': 'vault-transfer',
    });
    await tester.pump();
    expect(arguments, ['vault-transfer']);
    await registry.closeView('settings');
    expect(registry.entries, isEmpty);
  });

  testWidgets('late mount receives argument without initial duplication', (
    tester,
  ) async {
    late MockStreamHandlerEventSink events;
    tester.binding.defaultBinaryMessenger.setMockStreamHandler(
      const EventChannel('keelune/platform/events'),
      MockStreamHandler.inline(
        onListen: (_, sink) {
          events = sink;
        },
      ),
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockStreamHandler(
        const EventChannel('keelune/platform/events'),
        null,
      ),
    );
    final host = EffectHost(platform, observeSystemEvents: false);
    final registry = MultiViewWindowRegistry(
      host: host,
      platform: platform,
      settingsBuilder: (_) => const SizedBox(),
    );
    addTearDown(host.dispose);
    addTearDown(registry.dispose);
    await tester.pump();
    final entry = registry.openSettings(100, argument: 'vault-general')!;
    for (final argument in ['vault-general', 'vault-transfer']) {
      events.success({
        'event': 'windowArgument',
        'windowId': 'settings',
        'argument': argument,
      });
    }
    await tester.pump();
    final arguments = <String>[];
    final subscription = entry.arguments.listen(arguments.add);
    addTearDown(subscription.cancel);
    await tester.pump();
    expect(arguments, ['vault-transfer']);
    await registry.closeView('settings');
  });

  testWidgets('host only renders views currently present in dispatcher', (
    tester,
  ) async {
    tester.binding.defaultBinaryMessenger.setMockStreamHandler(
      const EventChannel('keelune/platform/events'),
      MockStreamHandler.inline(onListen: (_, _) {}),
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockStreamHandler(
        const EventChannel('keelune/platform/events'),
        null,
      ),
    );
    final host = EffectHost(platform, observeSystemEvents: false);
    final registry = MultiViewWindowRegistry(
      host: host,
      platform: platform,
      settingsBuilder: (_) => const SizedBox(key: ValueKey('secondary-probe')),
    );
    addTearDown(host.dispose);
    addTearDown(registry.dispose);
    registry.openSettings(100);
    final dispatcher = MultiViewTestDispatcher(tester.platformDispatcher);
    final secondary = SecondaryTestView(tester.view);
    await tester.pumpWidget(
      MultiViewAppHost(
        registry: registry,
        mainView: tester.view,
        mainApp: const SizedBox(),
        dispatcher: dispatcher,
      ),
      wrapWithView: false,
    );
    expect(find.byKey(const ValueKey('secondary-probe')), findsNothing);
    dispatcher.currentViews.add(secondary);
    tester.binding.handleMetricsChanged();
    await tester.pump();
    expect(find.byKey(const ValueKey('secondary-probe')), findsOneWidget);
    dispatcher.currentViews.remove(secondary);
    tester.binding.handleMetricsChanged();
    await tester.pump();
    expect(find.byKey(const ValueKey('secondary-probe')), findsNothing);
    await registry.closeView('settings');
  });

  testWidgets('hidden close detaches only secondary and drains before reply', (
    tester,
  ) async {
    final cleanup = Completer<void>();
    var cleanupStarted = false;
    var disposed = false;
    var hostDisposed = false;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(methods, (
      call,
    ) async {
      if (call.method == 'keychainDelete') {
        cleanupStarted = true;
        await cleanup.future;
      }
      return null;
    });
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        methods,
        null,
      );
    });
    tester.binding.defaultBinaryMessenger.setMockStreamHandler(
      const EventChannel('keelune/platform/events'),
      MockStreamHandler.inline(onListen: (_, _) {}),
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockStreamHandler(
        const EventChannel('keelune/platform/events'),
        null,
      ),
    );
    final host = EffectHost(platform, observeSystemEvents: false)
      ..addDisposer(() => hostDisposed = true);
    final registry = MultiViewWindowRegistry(
      host: host,
      platform: platform,
      settingsBuilder: (_) =>
          _DrainProbe(host: host, onDispose: () => disposed = true),
    );
    addTearDown(host.dispose);
    addTearDown(registry.dispose);
    platform.setCloseHandler(
      'applicationWillTerminate',
      () async {},
      onSecondaryWillClose: (windowId, viewId) =>
          registry.closeView(windowId, viewId: viewId),
    );
    final mainKey = GlobalKey<_MainProbeState>();
    final dispatcher = MultiViewTestDispatcher(tester.platformDispatcher)
      ..currentViews.add(SecondaryTestView(tester.view));
    registry.openSettings(100);
    await tester.pumpWidget(
      MultiViewAppHost(
        registry: registry,
        mainView: tester.view,
        mainApp: _MainProbe(key: mainKey),
        dispatcher: dispatcher,
      ),
      wrapWithView: false,
    );
    final mainState = mainKey.currentState!;
    mainState.increment();
    await tester.pump();
    final mainElement = tester.element(find.byKey(const ValueKey('main')));
    var replied = false;
    final close =
        dispatchWindowCall(tester, 'windowWillClose', {
          'windowId': 'settings',
          'viewId': 100,
        }).then((result) {
          replied = true;
          return result;
        });
    // Flush microtasks, not a frame: native can destroy a hidden HWND next.
    await tester.idle();
    expect(disposed, isTrue);
    expect(cleanupStarted, isTrue);
    expect(registry.entries, isEmpty);
    expect(replied, isFalse);
    expect(hostDisposed, isFalse);
    expect(tester.binding.renderViews, hasLength(1));
    expect(mainKey.currentState, same(mainState));
    expect(mainState.count, 1);
    expect(
      tester.element(find.byKey(const ValueKey('main'))),
      same(mainElement),
    );
    cleanup.complete();
    await tester.idle();
    expect(await close, isTrue);
    expect(hostDisposed, isFalse);
    await host.notifyChanged();
    registry.openSettings(101);
    dispatcher.currentViews.add(SecondaryTestView(tester.view, viewId: 101));
    await tester.pump();
    expect(mainKey.currentState, same(mainState));
    await registry.closeView('settings', viewId: 101);
  });
}
