import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/platform/platform_channel.dart';

import 'support/multi_view_fixture.dart';

void main() {
  const methods = MethodChannel('keelune/platform');

  testWidgets('window-scoped forwarding preserves main target and view ID', (
    tester,
  ) async {
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(methods, (
      call,
    ) async {
      calls.add(call);
      return call.method == 'openWindow' ? 100 : null;
    });
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        methods,
        null,
      );
    });
    const main = PlatformChannel();
    final settings = main.forWindow('settings');
    expect(await main.openWindow('settingsMain', 'settings'), 100);
    await main.closeWindow();
    expect(calls.last.arguments, isNull);
    await settings.closeWindow();
    await settings.probeWindowInsets();
    await settings.startWindowDrag();
    await settings.performTitlebarDoubleClick();
    await settings.performWindowControl('maximize');
    await settings.setWindowPresentation(title: 'Synthetic settings');
    for (final call in calls.skip(2)) {
      expect((call.arguments as Map)['windowId'], 'settings');
    }
    expect((calls[calls.length - 2].arguments as Map)['action'], 'maximize');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      methods,
      (_) async => null,
    );
    expect(await main.openWindow('settingsMain', 'settings'), isNull);
  });

  testWidgets('scoped streams filter one shared event subscription', (
    tester,
  ) async {
    late MockStreamHandlerEventSink sink;
    var listens = 0;
    tester.binding.defaultBinaryMessenger.setMockStreamHandler(
      const EventChannel('keelune/platform/events'),
      MockStreamHandler.inline(
        onListen: (_, events) {
          listens++;
          sink = events;
        },
      ),
    );
    const main = PlatformChannel();
    final settings = main.forWindow('settings');
    final mainArguments = <String>[];
    final settingsArguments = <String>[];
    final mainInsets = <WindowInsets>[];
    final settingsInsets = <WindowInsets>[];
    final subscriptions = <StreamSubscription<Object?>>[
      main.windowArguments().listen(mainArguments.add),
      settings.windowArguments().listen(settingsArguments.add),
      main.windowInsetsChanges().listen(mainInsets.add),
      settings.windowInsetsChanges().listen(settingsInsets.add),
    ];
    addTearDown(() async {
      for (final subscription in subscriptions) {
        await subscription.cancel();
      }
      tester.binding.defaultBinaryMessenger.setMockStreamHandler(
        const EventChannel('keelune/platform/events'),
        null,
      );
    });
    await tester.pump();
    expect(listens, 1);
    sink.success({'event': 'windowArgument', 'argument': 'main'});
    sink.success({
      'event': 'windowArgument',
      'windowId': 'settings',
      'argument': 'secondary',
    });
    for (final target in ['main', 'settings', 'other']) {
      sink.success({
        'event': 'windowInsetsChanged',
        'windowId': target,
        'insets': {'topInset': 30, 'extendsIntoTitlebar': true},
      });
    }
    await tester.pump();
    expect(mainArguments, ['main']);
    expect(settingsArguments, ['secondary']);
    expect(mainInsets, hasLength(1));
    expect(settingsInsets, hasLength(1));
  });

  testWidgets(
    'main close dispatcher routes secondary calls without overwrite',
    (tester) async {
      const main = PlatformChannel();
      final routed = <String>[];
      main.setCloseHandler(
        'applicationWillTerminate',
        () async => routed.add('terminate'),
        onRequest: (id, scope) async {
          routed.add('main:$id:$scope');
          return true;
        },
        onSecondaryRequest: (id, scope, target) async {
          routed.add('$target:$id:$scope');
          return target == 'settings';
        },
        onSecondaryWillClose: (target, viewId) async =>
            routed.add('detach:$target:$viewId'),
      );
      expect(
        () => main
            .forWindow('settings')
            .setCloseHandler('windowWillClose', () async {}),
        throwsStateError,
      );
      expect(
        await dispatchWindowCall(tester, 'requestClose', {
          'id': 'M',
          'scope': 'window',
        }),
        isTrue,
      );
      expect(
        await dispatchWindowCall(tester, 'requestClose', {
          'id': 'S',
          'scope': 'secondaryWindow',
          'windowId': 'settings',
        }),
        isTrue,
      );
      expect(
        await dispatchWindowCall(tester, 'windowWillClose', {
          'windowId': 'settings',
          'viewId': 100,
        }),
        isTrue,
      );
      expect(
        await dispatchWindowCall(tester, 'applicationWillTerminate'),
        isTrue,
      );
      expect(routed, [
        'main:M:window',
        'settings:S:secondaryWindow',
        'detach:settings:100',
        'terminate',
      ]);
    },
  );
}
