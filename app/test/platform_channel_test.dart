import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/platform/platform_channel.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const platformChannel = MethodChannel('keelune/platform');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    messenger.setMockMethodCallHandler(platformChannel, null);
  });

  group('nullable displayName decoding', () {
    test('PickedFile.fromMap accepts String and null, rejects non-String', () {
      final withName = PickedFile.fromMap({
        'reference': 'ref-1',
        'displayName': 'vault.kdbx',
        'directory': '/syn',
        'writable': true,
      });
      expect(withName.reference, 'ref-1');
      expect(withName.displayName, 'vault.kdbx');
      expect(withName.directory, '/syn');
      expect(withName.writable, isTrue);

      final withNull = PickedFile.fromMap({
        'reference': 'ref-2',
        'displayName': null,
      });
      expect(withNull.reference, 'ref-2');
      expect(withNull.displayName, isNull);

      final omitted = PickedFile.fromMap({'reference': 'ref-3'});
      expect(omitted.reference, 'ref-3');
      expect(omitted.displayName, isNull);

      for (final bad in [123, true, <String>[], <String, Object?>{}]) {
        expect(
          () =>
              PickedFile.fromMap({'reference': 'ref-bad', 'displayName': bad}),
          throwsA(isA<TypeError>()),
        );
      }
    });

    test('pickSaveFile accepts String and null, rejects malformed non-String with io', () async {
      const channel = PlatformChannel();

      messenger.setMockMethodCallHandler(
        platformChannel,
        (_) async => {'token': 'grant-null', 'displayName': null},
      );
      final withNull = (await channel.pickSaveFile('Vault.kdbx', ['kdbx']))!;
      expect(withNull.token, 'grant-null');
      expect(withNull.displayName, isNull);

      messenger.setMockMethodCallHandler(
        platformChannel,
        (_) async => {'token': 'grant-omitted'},
      );
      final omitted = (await channel.pickSaveFile('Vault.kdbx', ['kdbx']))!;
      expect(omitted.token, 'grant-omitted');
      expect(omitted.displayName, isNull);

      for (final bad in [42, false, <Object?>[], <String, Object?>{}]) {
        messenger.setMockMethodCallHandler(
          platformChannel,
          (_) async => {'token': 'grant-bad', 'displayName': bad},
        );
        await expectLater(
          channel.pickSaveFile('Vault.kdbx', ['kdbx']),
          throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'io')),
        );
      }
    });

    test('writeNewFile accepts String and null, rejects malformed non-String with outcomeUncertain', () async {
      const channel = PlatformChannel();
      final bytes = Uint8List.fromList([1, 2, 3]);

      messenger.setMockMethodCallHandler(
        platformChannel,
        (_) async => {
          'reference': 'created-null',
          'displayName': null,
          'identity': {'scope': 'saf', 'value': 'doc-1'},
        },
      );
      final withNull = await channel.writeNewFile('grant-1', bytes);
      expect(withNull.reference, 'created-null');
      expect(withNull.displayName, isNull);
      expect(withNull.identity?.scope, 'saf');
      expect(withNull.identity?.value, 'doc-1');

      messenger.setMockMethodCallHandler(
        platformChannel,
        (_) async => {'reference': 'created-omitted'},
      );
      final omitted = await channel.writeNewFile('grant-2', bytes);
      expect(omitted.reference, 'created-omitted');
      expect(omitted.displayName, isNull);

      for (final bad in [99, true, <Object?>[], <String, Object?>{}]) {
        messenger.setMockMethodCallHandler(
          platformChannel,
          (_) async => {'reference': 'created-bad', 'displayName': bad},
        );
        await expectLater(
          channel.writeNewFile('grant-bad', bytes),
          throwsA(
            isA<PlatformException>().having(
              (e) => e.code,
              'code',
              'outcomeUncertain',
            ),
          ),
        );
      }
    });
  });

  group('C1 window presentation and close coordination ports', () {
    test('setWindowPresentation and openWindow forward exact optional presentation arguments', () async {
      const channel = PlatformChannel();
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(platformChannel, (call) async {
        calls.add(call);
        return null;
      });

      await channel.setWindowPresentation(
        title: 'Synthetic',
        initialWidth: 900,
        initialHeight: 620,
        minWidth: 520,
        minHeight: 420,
        backgroundArgb: 0xFF141C2C,
      );
      await channel.openWindow(
        'settingsMain',
        'settings',
        title: 'Settings',
        argument: 'appearance',
        initialWidth: 720,
        initialHeight: 540,
        minWidth: 500,
        minHeight: 400,
        backgroundArgb: 0xFFFFFFFF,
      );
      await channel.openWindow('settingsMain', 'aux');

      expect(calls[0].method, 'setWindowPresentation');
      expect(calls[0].arguments, {
        'title': 'Synthetic',
        'initialWidth': 900.0,
        'initialHeight': 620.0,
        'minWidth': 520.0,
        'minHeight': 420.0,
        'backgroundArgb': 0xFF141C2C,
      });

      expect(calls[1].method, 'openWindow');
      expect(calls[1].arguments, {
        'main': 'settingsMain',
        'id': 'settings',
        'title': 'Settings',
        'argument': 'appearance',
        'initialWidth': 720.0,
        'initialHeight': 540.0,
        'minWidth': 500.0,
        'minHeight': 400.0,
        'backgroundArgb': 0xFFFFFFFF,
      });

      expect(calls[2].method, 'openWindow');
      expect(calls[2].arguments, {'main': 'settingsMain', 'id': 'aux'});
    });

    test('promptWindowClose, hideSecondaryWindow, restoreSecondaryWindows, completeTermination forward exact payloads', () async {
      const channel = PlatformChannel();
      final calls = <MethodCall>[];
      Object? nextReply = true;
      messenger.setMockMethodCallHandler(platformChannel, (call) async {
        calls.add(call);
        return nextReply;
      });

      expect(
        await channel.promptWindowClose(
          requestId: 'req-1',
          windowId: 'settings',
          scope: 'secondaryWindow',
        ),
        isTrue,
      );
      nextReply = false;
      expect(
        await channel.promptWindowClose(
          requestId: 'req-2',
          windowId: 'main',
          scope: 'process',
        ),
        isFalse,
      );
      nextReply = null;
      expect(
        await channel.promptWindowClose(
          requestId: 'req-3',
          windowId: 'main',
          scope: 'window',
        ),
        isFalse,
      );

      await channel.hideSecondaryWindow(windowId: 'settings');
      await channel.restoreSecondaryWindows(
        windowIds: const ['settings', 'gen'],
      );
      await channel.completeTermination(closeWindowIds: const ['settings']);
      await channel.closeSecondaryWindows();

      expect(calls, hasLength(7));
      expect(calls[0].method, 'promptWindowClose');
      expect(calls[0].arguments, {
        'requestId': 'req-1',
        'windowId': 'settings',
        'scope': 'secondaryWindow',
      });
      expect(calls[1].method, 'promptWindowClose');
      expect(calls[1].arguments, {
        'requestId': 'req-2',
        'windowId': 'main',
        'scope': 'process',
      });
      expect(calls[2].method, 'promptWindowClose');
      expect(calls[2].arguments, {
        'requestId': 'req-3',
        'windowId': 'main',
        'scope': 'window',
      });
      expect(calls[3].method, 'hideSecondaryWindow');
      expect(calls[3].arguments, {'windowId': 'settings'});
      expect(calls[4].method, 'restoreSecondaryWindows');
      expect(calls[4].arguments, {
        'windowIds': ['settings', 'gen'],
      });
      expect(calls[6].method, 'closeSecondaryWindows');
      expect(calls[6].arguments, isNull);
      expect(calls[5].method, 'completeTermination');
      expect(calls[5].arguments, {
        'closeWindowIds': ['settings'],
      });
    });

    test('setCloseHandler handles coordinateTermination and keeps bool replies on requestClose and close method', () async {
      const channel = PlatformChannel();
      final coordinated = <(String, List<String>)>[];
      final requested = <(String, String)>[];
      var closedCount = 0;

      channel.setCloseHandler(
        'applicationWillTerminate',
        () async {
          closedCount++;
        },
        onRequest: (id, scope) async {
          requested.add((id, scope));
          return scope == 'process';
        },
        onCoordinateTermination: (kind, secondaryWindowIds) async {
          coordinated.add((kind, secondaryWindowIds));
        },
      );
      addTearDown(
        () => messenger.setMockMethodCallHandler(platformChannel, null),
      );

      const codec = StandardMethodCodec();
      Future<Object?> sendIncoming(String method, Object? arguments) async {
        ByteData? reply;
        await messenger.handlePlatformMessage(
          'keelune/platform',
          codec.encodeMethodCall(MethodCall(method, arguments)),
          (data) => reply = data,
        );
        return reply == null ? null : codec.decodeEnvelope(reply!);
      }

      expect(
        await sendIncoming('coordinateTermination', {
          'kind': 'termination',
          'secondaryWindowIds': ['settings', 'generator'],
        }),
        isNull,
      );
      expect(
        await sendIncoming('coordinateTermination', {
          'kind': 'window',
          'secondaryWindowIds': <String>[],
        }),
        isNull,
      );
      expect(
        await sendIncoming('requestClose', {'id': 'r1', 'scope': 'process'}),
        isTrue,
      );
      expect(
        await sendIncoming('requestClose', {'id': 'r2', 'scope': 'window'}),
        isFalse,
      );
      expect(await sendIncoming('applicationWillTerminate', null), isTrue);

      expect(coordinated, hasLength(2));
      expect(coordinated[0].$1, 'termination');
      expect(coordinated[0].$2, ['settings', 'generator']);
      expect(coordinated[1].$1, 'window');
      expect(coordinated[1].$2, isEmpty);
      expect(requested, [('r1', 'process'), ('r2', 'window')]);
      expect(closedCount, 1);

      // Missing coordinateTermination handler replies with null (notImplemented).
      channel.setCloseHandler('applicationWillTerminate', () async {});
      ByteData? unimplementedReply;
      await messenger.handlePlatformMessage(
        'keelune/platform',
        codec.encodeMethodCall(
          const MethodCall('coordinateTermination', {
            'kind': 'window',
            'secondaryWindowIds': <String>[],
          }),
        ),
        (data) => unimplementedReply = data,
      );
      expect(unimplementedReply, isNull);
    });
  });

  group('keychainPut prompt forwarding', () {
    test('forwards empty default prompt on method channel', () async {
      const channel = PlatformChannel();
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(platformChannel, (call) async {
        calls.add(call);
        return null;
      });

      final bytes = Uint8List.fromList([1, 2, 3]);
      await channel.keychainPut('acct-1', bytes, 'whenUnlockedThisDeviceOnly');

      expect(calls, hasLength(1));
      expect(calls.single.method, 'keychainPut');
      expect(calls.single.arguments, {
        'account': 'acct-1',
        'bytes': bytes,
        'policy': 'whenUnlockedThisDeviceOnly',
        'prompt': '',
      });
    });

    test('forwards explicit prompt on method channel', () async {
      const channel = PlatformChannel();
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(platformChannel, (call) async {
        calls.add(call);
        return null;
      });

      final bytes = Uint8List.fromList([4, 5]);
      await channel.keychainPut(
        'acct-2',
        bytes,
        'biometryCurrentSet',
        prompt: '验证身份以启用快速解锁',
      );

      expect(calls, hasLength(1));
      expect(calls.single.method, 'keychainPut');
      expect(calls.single.arguments, {
        'account': 'acct-2',
        'bytes': bytes,
        'policy': 'biometryCurrentSet',
        'prompt': '验证身份以启用快速解锁',
      });
    });
  });
}
