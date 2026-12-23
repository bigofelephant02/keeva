import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/platform/platform_channel.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const uiChannel = MethodChannel('keeva/ui');
  const uiEvents = EventChannel('keeva/ui/events');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    messenger.setMockMethodCallHandler(uiChannel, null);
    messenger.setMockStreamHandler(uiEvents, null);
  });

  group('keeva/ui method channel', () {
    test(
      'invokes all 10 Dart-to-Native methods with expected arguments',
      () async {
        final calls = <MethodCall>[];
        messenger.setMockMethodCallHandler(uiChannel, (call) async {
          calls.add(call);
          return switch (call.method) {
            'openWindow' => 7,
            'windowInsets' => {
              'topInset': 28.0,
              'extendsIntoTitlebar': true,
              'isMaximized': false,
              'controlRects': [
                {'x': 12.0, 'y': 6.0, 'width': 54.0, 'height': 16.0},
              ],
            },
            _ => null,
          };
        });

        const main = PlatformChannel();
        final settings = main.forWindow('settings');

        expect(
          await main.openWindow(
            'settingsMain',
            'settings',
            title: '设置',
            argument: 'vault-general',
            initialWidth: 720,
            initialHeight: 540,
            minWidth: 640,
            minHeight: 480,
            backgroundArgb: 0xFF112233,
          ),
          7,
        );
        await settings.closeWindow();
        await main.activateWindow();
        final insets = await settings.probeWindowInsets();
        expect(insets?.topInset, 28.0);
        expect(insets?.extendsIntoTitlebar, isTrue);
        expect(insets?.controlRects, [const Rect.fromLTWH(12, 6, 54, 16)]);
        await settings.startWindowDrag();
        await settings.performTitlebarDoubleClick();
        await settings.performWindowControl('maximize');
        await main.setSecureInputActive(true);
        await main.setMenuItems(
          {'save': true, 'lock': false},
          references: {'save': 'ref-save'},
          visibility: {'lock': false},
        );
        await settings.setWindowPresentation(
          title: '设置',
          initialWidth: 720,
          initialHeight: 540,
          minWidth: 640,
          minHeight: 480,
          backgroundArgb: 0xFF112233,
        );

        expect(calls.map((c) => c.method).toList(), [
          'openWindow',
          'closeWindow',
          'activateWindow',
          'windowInsets',
          'startWindowDrag',
          'performTitlebarDoubleClick',
          'performWindowControl',
          'setSecureInputActive',
          'setMenuItems',
          'setWindowPresentation',
        ]);
        expect(calls[1].arguments, {'windowId': 'settings'});
        expect(calls[3].arguments, {'windowId': 'settings'});
        expect(calls[6].arguments, {
          'windowId': 'settings',
          'action': 'maximize',
        });
        expect(calls[7].arguments, {'active': true});
        expect(calls[8].arguments, {
          'items': [
            {
              'id': 'save',
              'enabled': true,
              'visible': true,
              'reference': 'ref-save',
            },
            {'id': 'lock', 'enabled': false, 'visible': false},
          ],
        });
      },
    );

    test('dispatches requestClose and windowWillClose from native', () async {
      final seen = <String>[];
      const PlatformChannel(windowId: 'main').setCloseHandler(
        onRequestClose: (id, scope) async {
          seen.add('request:$id:$scope');
          return scope == 'window';
        },
        onWindowWillClose: (windowId) async {
          seen.add('willClose:$windowId');
          return true;
        },
      );

      const codec = StandardMethodCodec();
      Future<Object?> send(String method, Object? args) async {
        Object? result;
        await messenger.handlePlatformMessage(
          'keeva/ui',
          codec.encodeMethodCall(MethodCall(method, args)),
          (data) => result = codec.decodeEnvelope(data!),
        );
        return result;
      }

      expect(
        await send('requestClose', {'id': 'req-1', 'scope': 'window'}),
        isTrue,
      );
      expect(
        await send('requestClose', {'id': 'req-2', 'scope': 'process'}),
        isFalse,
      );
      expect(await send('windowWillClose', {'windowId': 'main'}), isTrue);
      expect(seen, [
        'request:req-1:window',
        'request:req-2:process',
        'willClose:main',
      ]);
    });

    test('throws MissingPluginException for unknown native method', () async {
      const PlatformChannel().setCloseHandler();
      const codec = StandardMethodCodec();
      ByteData? response;
      await messenger.handlePlatformMessage(
        'keeva/ui',
        codec.encodeMethodCall(const MethodCall('unknownMethod')),
        (data) => response = data,
      );
      expect(response, isNull);
    });
  });

  group('keeva/ui/events stream', () {
    test('demultiplexes all 4 event types and filters by windowId', () async {
      MockStreamHandlerEventSink? sink;
      messenger.setMockStreamHandler(
        uiEvents,
        MockStreamHandler.inline(
          onListen: (_, eventSink) => sink = eventSink,
          onCancel: (_) => sink = null,
        ),
      );

      const main = PlatformChannel();
      final settings = main.forWindow('settings');
      final insets = <WindowInsets>[];
      final args = <String>[];
      final menus = <String>[];
      final drops = <String>[];

      final subs = <StreamSubscription<Object?>>[
        settings.windowInsetsChanges().listen(insets.add),
        settings.windowArguments().listen(args.add),
        main.menuSelections().listen(menus.add),
        main.fileDrops().listen((d) => drops.add(d.handle)),
      ];
      addTearDown(() async {
        for (final sub in subs) {
          await sub.cancel();
        }
      });

      sink!.success({
        'event': 'windowInsetsChanged',
        'windowId': 'main',
        'insets': {'topInset': 10.0, 'extendsIntoTitlebar': false},
      });
      sink!.success({
        'event': 'windowInsetsChanged',
        'windowId': 'settings',
        'insets': {'topInset': 24.0, 'extendsIntoTitlebar': true},
      });
      sink!.success({
        'event': 'windowArgument',
        'windowId': 'main',
        'argument': 'ignored',
      });
      sink!.success({
        'event': 'windowArgument',
        'windowId': 'settings',
        'argument': 'vault-transfer',
      });
      sink!.success({'event': 'menuSelected', 'item': 'ref-open'});
      sink!.success({'event': 'fileDropped', 'handle': 'drop-1'});
      await Future<void>.delayed(Duration.zero);

      expect(insets, [
        const WindowInsets(
          topInset: 24.0,
          extendsIntoTitlebar: true,
          controlRects: [],
        ),
      ]);
      expect(args, ['vault-transfer']);
      expect(menus, ['ref-open']);
      expect(drops, ['drop-1']);
    });
  });

  test('wipeBytes zeroes writable buffers and ignores read-only views', () {
    final writable = Uint8List.fromList([1, 2, 3, 4]);
    wipeBytes(writable);
    expect(writable, [0, 0, 0, 0]);
    wipeBytes(writable.asUnmodifiableView());
    wipeBytes(null);
  });
}
