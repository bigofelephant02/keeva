import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/platform/content_actions.dart';
import 'package:keeplune/platform/contracts.dart';
import 'package:keeplune/platform/composition.dart';
import 'package:keeplune/platform/macos_services.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/platform-contract');
  const adapter = MacosVaultLocations(channel);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('only the native window host opens a separate settings window', () async {
    const core = MethodChannel('dev.keeplune/core');
    final calls = <String>[];
    messenger.setMockMethodCallHandler(core, (call) async {
      calls.add(call.method);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(core, null));
    await createPlatformServices(TargetPlatform.macOS).openPreferencesWindow!();
    expect(calls, ['showSettingsWindow']);
    expect(createPlatformServices(TargetPlatform.linux).openPreferencesWindow, isNull);
    expect(createPlatformServices(TargetPlatform.android).openPreferencesWindow, isNull);
  });

  test('Linux persists workspace pane widths through private app storage', () async {
    const documents = MethodChannel('dev.keeplune/linux-documents');
    String? stored;
    messenger.setMockMethodCallHandler(documents, (call) async {
      switch (call.method) {
        case 'readPaneWidths':
          return stored;
        case 'writePaneWidths':
          stored = call.arguments as String;
          return null;
      }
      fail('Unexpected app storage call');
    });
    addTearDown(() => messenger.setMockMethodCallHandler(documents, null));

    final first = createPlatformServices(TargetPlatform.linux).paneWidthStorage!;
    expect(await first.readPaneWidths(), isNull);
    await first.writePaneWidths((sidebar: 285, entries: 347.5));
    final reopened = createPlatformServices(TargetPlatform.linux).paneWidthStorage!;
    expect(await reopened.readPaneWidths(), (sidebar: 285.0, entries: 347.5));
    stored = '{"sidebar":"invalid","entries":300}';
    expect(await reopened.readPaneWidths(), isNull);
  });

  test('detached recovery location is typed and rejects malformed responses', () async {
    Object? response = {'selection': 'recovery-selection', 'name': 'Synthetic'};
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'selectRecoveryLocation');
      expect(call.arguments, {'selection': null, 'id': 'retained'});
      return response;
    });

    final location = await adapter.selectRecovery('retained', currentSelection: null);
    expect(location?.selection, 'recovery-selection');
    expect(location?.recovery, 4);
    response = {'selection': '', 'name': 'Synthetic'};
    await expectLater(
      adapter.selectRecovery('retained', currentSelection: null),
      throwsA(isA<PlatformFailure>()),
    );
  });

  test('reload borrows the exact selection and requires a valid replacement', () async {
    var reply = <String, Object>{
      'selection': 'fresh',
      'name': 'Synthetic.kdbx',
      'recovery': 0,
    };
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'reload');
      expect(call.arguments, {'selection': 'previous'});
      return reply;
    });

    expect((await adapter.reload('previous')).selection, 'fresh');
    reply = {'selection': '', 'name': 'Synthetic.kdbx'};
    await expectLater(adapter.reload('previous'), throwsA(isA<PlatformFailure>()));
  });

  for (final platform in [
    TargetPlatform.macOS,
    TargetPlatform.linux,
    TargetPlatform.android,
  ]) {
    test('${platform.name} composes a clipboard that revokes pending reads', () async {
      const core = MethodChannel('dev.keeplune/core');
      const content = MethodChannel('dev.keeplune/content');
      final native = platform == TargetPlatform.macOS;
      final transport = native ? core : content;
      final calls = <String>[];
      messenger.setMockMethodCallHandler(transport, (call) async {
        calls.add(call.method);
        return switch (call.method) {
          'clipboardContext' => 'synthetic-generation',
          'copyText' || 'copySensitiveText' => true,
          'clearSensitiveClipboard' => null,
          _ => fail('Unexpected clipboard operation'),
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(transport, null));

      final clipboard = createPlatformServices(platform).clipboard
          as GuardedSensitiveClipboard;
      final revoked = await clipboard.withCopyAuthority((current) async {
        expect(current(), isTrue);
        await clipboard.clearOwned();
        expect(current(), isFalse);
        return true;
      });
      expect(revoked, isNull);
      final copied = await clipboard.withCopyAuthority((current) async {
        expect(current(), isTrue);
        return clipboard.copy('synthetic');
      });
      expect(copied, isTrue);
      expect(calls, [
        if (native) 'clipboardContext',
        'clearSensitiveClipboard',
        if (native) 'clipboardContext',
        native ? 'copyText' : 'copySensitiveText',
      ]);
    });
  }

  test('clipboard adapter forwards the absolute write window', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'copySensitiveText');
      expect(call.arguments, {
        'text': 'synthetic',
        'seconds': 15,
        'notBeforeUnixSeconds': 100,
        'notAfterUnixSeconds': 130,
      });
      return true;
    });
    expect(
      await const ChannelSensitiveClipboard(channel).copy(
        'synthetic',
        lifetimeSeconds: 15,
        notBeforeUnixSeconds: 100,
        notAfterUnixSeconds: 130,
      ),
      isTrue,
    );
  });

  test(
    'cancel is distinct from malformed success; selection reaches adapter',
    () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'open');
        expect(call.arguments, {'selection': 'current'});
        return null;
      });
      expect(await adapter.choose(currentSelection: 'current'), isNull);
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => {'name': 'Synthetic'},
      );
      await expectLater(
        adapter.choose(currentSelection: null),
        throwsA(isA<PlatformFailure>()),
      );
    },
  );
  test('transport error retains code and reselection details', () async {
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => throw PlatformException(
        code: 'file_access',
        message: '重新选择',
        details: {'canReselect': true},
      ),
    );
    await expectLater(
      adapter.choose(currentSelection: null),
      throwsA(
        isA<PlatformFailure>()
            .having((e) => e.code, 'code', 'file_access')
            .having((e) => e.details, 'details', {'canReselect': true}),
      ),
    );
  });
  test('close preserves stale rejection and exact selection', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'closeSelection');
      expect(call.arguments, {'selection': 'old'});
      return false;
    });
    expect(await adapter.close('old'), isFalse);
  });
  test('recent records reject duplicate identities', () async {
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => [
        {'id': 'same', 'name': 'Synthetic A'},
        {'id': 'same', 'name': 'Synthetic B'},
      ],
    );
    await expectLater(adapter.recent(), throwsA(isA<PlatformFailure>()));
  });
  test(
    'forget removes exact recent membership without closing selection',
    () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'forgetRecentVault');
        expect(call.arguments, {'id': 'synthetic-record'});
        return true;
      });
      await adapter.forgetRecent('synthetic-record');
    },
  );
  test('unimplemented host never reports success or empty records', () async {
    final services = createPlatformServices(TargetPlatform.iOS);
    expect(services.capabilities, isEmpty);
    await expectLater(
      services.locations.recent(),
      throwsA(isA<PlatformFailure>()),
    );
    await expectLater(
      services.runtime.initialize(),
      throwsA(isA<PlatformFailure>()),
    );
  });
  test(
    'composition can be replaced without host detection or runtime init',
    () async {
      final injected = PlatformServices(
        capabilities: {},
        locations: UnsupportedLocations(),
        runtime: UnsupportedRuntime(),
      );
      final container = ProviderContainer(
        overrides: [platformServicesProvider.overrideWithValue(injected)],
      );
      addTearDown(container.dispose);
      expect(
        identical(container.read(platformServicesProvider), injected),
        isTrue,
      );
    },
  );
}
