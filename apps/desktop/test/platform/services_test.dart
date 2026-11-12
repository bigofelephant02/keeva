import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/platform/content_actions.dart';
import 'package:keeplune/platform/contracts.dart';
import 'package:keeplune/platform/composition.dart';
import 'package:keeplune/platform/macos_services.dart';
import 'package:keeplune/platform/preference_storage.dart';
import 'package:keeplune/platform/session_lock_events.dart';
import 'package:keeplune/platform/vault_creation_access.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/platform-contract');
  const adapter = MacosVaultLocations(channel);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('system lock activation failure reaches the stream listener', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'listen') {
        throw PlatformException(code: 'session_lock_unavailable');
      }
      expect(call.method, 'cancel');
      return null;
    });
    await expectLater(
      receiveSessionLockEvents(channel).first,
      throwsA(isA<PlatformException>().having((error) => error.code, 'code', 'session_lock_unavailable')),
    );
  });

  test('preference storage distinguishes no record from a missing provider', () async {
    const json = JsonPreferenceStorage(channel);
    const native = ChannelPreferenceReader(channel);
    messenger.setMockMethodCallHandler(channel, (_) async => null);
    expect(await json.read(), isEmpty);
    await expectLater(native.read(), throwsA(isA<PlatformException>()));
    await expectLater(json.write({}), throwsA(isA<PlatformException>()));

    messenger.setMockMethodCallHandler(channel, (_) async => '{"different":true}');
    await expectLater(json.write({}), throwsA(isA<PlatformException>()));
    await expectLater(native.read(), throwsA(isA<PlatformException>()));

    messenger.setMockMethodCallHandler(channel, null);
    await expectLater(json.read(), throwsA(isA<UnimplementedError>()));
    await expectLater(json.write({}), throwsA(isA<UnimplementedError>()));
    await expectLater(native.read(), throwsA(isA<UnimplementedError>()));
  });

  test('only the native window host opens a separate settings window', () async {
    const core = MethodChannel('dev.keeplune/core');
    final calls = <String>[];
    messenger.setMockMethodCallHandler(core, (call) async {
      calls.add(call.method);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(core, null));
    await createPlatformServices(TargetPlatform.macOS).settingsPresentation.openWindow!();
    expect(calls, ['showSettingsWindow']);
    expect(createPlatformServices(TargetPlatform.linux).settingsPresentation.openWindow, isNull);
    expect(createPlatformServices(TargetPlatform.android).settingsPresentation.openWindow, isNull);
  });

  test('macOS window layout distinguishes empty storage and failed writes', () async {
    final window = MacosWorkspaceWindow(channel);
    messenger.setMockMethodCallHandler(channel, (call) async {
      return switch (call.method) {
        'windowPaneWidths' => null,
        'setWindowPaneWidths' => false,
        _ => fail('Unexpected window layout call'),
      };
    });
    expect(await window.readPaneWidths(), isNull);
    await expectLater(
      window.writePaneWidths((sidebar: 236, entries: 312)),
      throwsA(isA<PlatformException>()),
    );
  });

  test('a rejected settings window request reports a platform failure', () async {
    messenger.setMockMethodCallHandler(channel, (_) async => false);
    await expectLater(
      openMacosPreferencesWindow(channel),
      throwsA(isA<PlatformException>()),
    );
  });

  test('scoped vault revocation reports missing methods and actual lock errors', () async {
    await expectLater(
      revokeMacosVaultSessions(channel),
      throwsA(isA<UnimplementedError>()),
    );
    messenger.setMockMethodCallHandler(channel, (_) async {
      throw PlatformException(code: 'core_15');
    });
    await expectLater(
      revokeMacosVaultSessions(channel),
      throwsA(isA<PlatformException>()),
    );
  });

  test('macOS exit and window presentation require acknowledgement', () async {
    final window = MacosWorkspaceWindow(channel);
    const WorkspaceWindowPresentation presentation = (
      selection: null,
      session: null,
      blocked: false,
      documentEdited: false,
      vaultName: null,
      commandAvailability: {},
      quickUnlock: {},
      entryActionStamp: 0,
      undoTitle: '',
      redoTitle: '',
    );
    messenger.setMockMethodCallHandler(channel, (_) async => false);
    await expectLater(requestMacosApplicationExit(channel), throwsA(isA<PlatformException>()));
    await expectLater(window.present(presentation), throwsA(isA<PlatformException>()));

    messenger.setMockMethodCallHandler(channel, (_) async => true);
    await requestMacosApplicationExit(channel);
    await window.present(presentation);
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
          return stored;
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
    await expectLater(reopened.readPaneWidths(), throwsA(isA<PlatformException>()));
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
        if (call.method == 'copyText' || call.method == 'copySensitiveText') {
          final args = call.arguments as Map;
          expect((args['notAfterUnixSeconds'] as int) - (args['notBeforeUnixSeconds'] as int), 15);
        }
        return switch (call.method) {
          'clipboardContext' => 'synthetic-generation',
          'copyText' || 'copySensitiveText' => true,
          'clearSensitiveClipboard' => true,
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
        return clipboard.copy('synthetic', lifetimeSeconds: 15);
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
  test('macOS open and reopen return candidates that require exact adoption', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'open' => {'name': 'Synthetic.kdbx', 'selection': 'picked'},
        'reopenFileReference' => {'name': 'Recent.kdbx', 'selection': 'reopened'},
        'adoptSelection' => (call.arguments as Map)['selection'] == 'picked',
        _ => fail('unexpected vault location call'),
      };
    });
    final picked = await adapter.choose(currentSelection: 'old');
    final reopened = await adapter.reopen('recent-id', currentSelection: 'old');
    expect(calls.map((call) => call.method), ['open', 'reopenFileReference']);
    expect(calls[1].arguments, {'selection': 'old', 'reference': 'recent-id'});

    await (picked as PreparedVaultLocation).adopt();
    await expectLater(
      (reopened as PreparedVaultLocation).adopt(),
      throwsA(isA<PlatformFailure>().having((error) => error.code, 'code', 'stale')),
    );
    expect(calls.skip(2).map((call) => call.arguments), [
      {'selection': 'picked'},
      {'selection': 'reopened'},
    ]);
  });
  test('release accepts an already retired exact selection', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'closeSelection');
      expect(call.arguments, {'selection': 'old'});
      return false;
    });
    await adapter.release('old');
  });
  test('macOS creation returns the same prepared location contract as opening', () async {
    final creation = ChannelVaultCreationAccess(
      channel, bindLocation: adapter.prepareCandidate,
    );
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'activateCreatedVault' => {'name': 'Created.kdbx', 'selection': 'created'},
        'adoptSelection' => true,
        _ => fail('unexpected creation location call'),
      };
    });

    final location = await creation.activate(
      host: 2,
      request: 101,
      registration: 103,
      attempt: 'creation-attempt',
    );
    expect(calls.single.method, 'activateCreatedVault');
    expect(calls.single.arguments, {
      'host': 2,
      'request': 101,
      'registration': 103,
      'attempt': 'creation-attempt',
    });
    expect(location.name, 'Created.kdbx');
    await (location as PreparedVaultLocation).adopt();
    expect(calls.last.method, 'adoptSelection');
    expect(calls.last.arguments, {'selection': 'created'});
  });
  test('missing picker implementation is distinct from cancellation', () async {
    messenger.setMockMethodCallHandler(channel, null);
    await expectLater(
      adapter.choose(currentSelection: null),
      throwsA(isA<UnimplementedError>()),
    );
  });
  test('file reference capture rejects list payloads', () async {
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => [
        {'id': 'same', 'name': 'Synthetic A'},
        {'id': 'same', 'name': 'Synthetic B'},
      ],
    );
    await expectLater(adapter.retainFileReference('synthetic-selection'), throwsA(isA<PlatformFailure>()));
  });
  test('unimplemented host never reports success or empty records', () async {
    final services = createPlatformServices(TargetPlatform.iOS);
    expect(services.hasSystemAppMenu, isFalse);
    expect(services.vaultFiles, isNull);
    expect(services.requireVaultFiles, throwsA(isA<UnimplementedError>()));
    expect(services.runtime, isNull);
    expect(services.requireCoreRuntime, throwsA(isA<UnimplementedError>()));
  });
  test(
    'composition can be replaced without host detection or runtime init',
    () async {
      final injected = PlatformServices(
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
