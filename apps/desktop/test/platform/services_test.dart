import 'dart:async';

import 'package:keeplune/platform/rust_pane_widths.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/platform/android_documents.dart';
import 'package:keeplune/platform/content_actions.dart';
import 'package:keeplune/platform/contracts.dart';
import 'package:keeplune/platform/composition.dart';
import 'package:keeplune/platform/macos_services.dart';
import 'package:keeplune/platform/preference_storage.dart';
import 'package:keeplune/platform/vault_creation_access.dart';
import 'package:keeplune/src/rust/api.dart' as core;
import 'package:keeplune/src/rust/frb_generated.dart';

import '../flutter_test_config.dart' show SyntheticRustApi;

class _FailingPaneWidthWriter implements core.BridgePaneWidthWriter {
  @override
  BigInt begin() => BigInt.one;

  @override
  Future<void> write({
    required String directory,
    required BigInt ticket,
    required core.BridgePaneWidths widths,
  }) async => throw core.BridgeReadError.storageUnavailable;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FailingPaneWidthApi extends SyntheticRustApi {
  @override
  core.BridgePaneWidthWriter crateApiBridgePaneWidthWriterNew() =>
      _FailingPaneWidthWriter();

  @override
  Future<core.BridgePaneWidthState> crateApiWorkspacePaneWidths({
    required String directory,
    required FutureOr<String?> Function() legacy,
  }) async => throw core.BridgeReadError.invalidDatabase;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/platform-contract');
  const adapter = MacosVaultLocations(channel);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('Android system lock failure reaches the stream listener', () async {
    const lockChannel = MethodChannel('dev.keeplune/session-lock');
    messenger.setMockMethodCallHandler(lockChannel, (call) async {
      if (call.method == 'listen') {
        await messenger.handlePlatformMessage(
          lockChannel.name,
          const StandardMethodCodec().encodeErrorEnvelope(code: 'system_lock_unavailable'),
          (_) {},
        );
        return null;
      }
      expect(call.method, 'cancel');
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(lockChannel, null));
    await expectLater(
      createPlatformServices(TargetPlatform.android).systemLockEvents!.first,
      throwsA(
        isA<PlatformException>().having(
          (error) => error.code,
          'code',
          'system_lock_unavailable',
        ),
      ),
    );
  });

  test(
    'preference storage distinguishes no record from a missing provider',
    () async {
      const json = JsonPreferenceReader(channel);
      const native = ChannelPreferenceReader(channel);
      messenger.setMockMethodCallHandler(channel, (_) async => null);
      expect(await json.read(), isEmpty);
      await expectLater(native.read(), throwsA(isA<PlatformException>()));

      messenger.setMockMethodCallHandler(
        channel,
        (_) async => '{"different":true}',
      );
      await expectLater(native.read(), throwsA(isA<PlatformException>()));

      messenger.setMockMethodCallHandler(channel, null);
      await expectLater(json.read(), throwsA(isA<UnimplementedError>()));
      await expectLater(native.read(), throwsA(isA<UnimplementedError>()));
    },
  );

  test(
    'only the native window host opens a separate settings window',
    () async {
      const core = MethodChannel('dev.keeplune/core');
      final calls = <String>[];
      messenger.setMockMethodCallHandler(core, (call) async {
        calls.add(call.method);
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(core, null));
      await createPlatformServices(TargetPlatform.macOS)
          .settingsPresentation
          .openWindow!();
      expect(calls, ['showSettingsWindow']);
      expect(
        createPlatformServices(TargetPlatform.linux)
            .settingsPresentation
            .openWindow,
        isNull,
      );
      expect(
        createPlatformServices(TargetPlatform.android)
            .settingsPresentation
            .openWindow,
        isNull,
      );
    },
  );

  test(
    'a rejected settings window request reports a platform failure',
    () async {
      messenger.setMockMethodCallHandler(channel, (_) async => false);
      await expectLater(
        openMacosPreferencesWindow(channel),
        throwsA(isA<PlatformException>()),
      );
    },
  );

  test(
    'scoped vault revocation reports missing methods and actual lock errors',
    () async {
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
    },
  );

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
    await expectLater(
      requestMacosApplicationExit(channel),
      throwsA(isA<PlatformException>()),
    );
    await expectLater(
      window.present(presentation),
      throwsA(isA<PlatformException>()),
    );

    messenger.setMockMethodCallHandler(channel, (_) async => true);
    await requestMacosApplicationExit(channel);
    await window.present(presentation);
  });

  test('every supported host uses shared Rust pane persistence', () {
    for (final platform in [
      TargetPlatform.macOS,
      TargetPlatform.linux,
      TargetPlatform.android,
    ]) {
      expect(
        createPlatformServices(platform).paneWidthStorage,
        isA<RustPaneWidths>(),
      );
    }
  });

  test('pane width storage forwards Rust failures as platform exceptions', () async {
    RustLib.dispose();
    RustLib.initMock(api: _FailingPaneWidthApi());
    addTearDown(() {
      RustLib.dispose();
      RustLib.initMock(api: SyntheticRustApi());
    });
    final storage = RustPaneWidths(directory: () async => 'synthetic-dir');
    await expectLater(
      storage.readPaneWidths(),
      throwsA(isA<PlatformException>().having((error) => error.code, 'code', 'invalidDatabase')),
    );
    await expectLater(
      storage.writePaneWidths((sidebar: 220, entries: 368)),
      throwsA(isA<PlatformException>().having((error) => error.code, 'code', 'storageUnavailable')),
    );
  });

  test('Windows supplies clipboard, system lock and backup capabilities', () {
    final services = createPlatformServices(TargetPlatform.windows);
    expect(services.clipboard, isA<GuardedSensitiveClipboard>());
    expect(services.systemLockEvents, isNotNull);
    expect(services.backupLocationAccess, isNotNull);
  });

  test('Android omits unavailable platform capabilities', () {
    final services = createPlatformServices(TargetPlatform.android);
    expect(services.clipboard, isNull);
    expect(services.systemLockEvents, isNotNull);
    expect(services.backupLocationAccess, isNull);
  });

  for (final platform in [
    TargetPlatform.macOS,
    TargetPlatform.linux,
    TargetPlatform.windows,
  ]) {
    test(
      '${platform.name} composes a clipboard that revokes pending reads',
      () async {
        const core = MethodChannel('dev.keeplune/core');
        const content = MethodChannel('dev.keeplune/content');
        final transport = platform == TargetPlatform.macOS ? core : content;
        final calls = <String>[];
        messenger.setMockMethodCallHandler(transport, (call) async {
          calls.add(call.method);
          if (call.method == 'copyText') {
            final args = call.arguments as Map;
            expect(args['context'], 'synthetic-generation');
            expect(
              (args['notAfterUnixSeconds'] as int) -
                  (args['notBeforeUnixSeconds'] as int),
              15,
            );
          }
          return switch (call.method) {
            'clipboardContext' => 'synthetic-generation',
            'copyText' => true,
            'clearSensitiveClipboard' => true,
            'clipboardNoticeSeconds' => null,
            _ => fail('Unexpected clipboard operation'),
          };
        });
        addTearDown(() => messenger.setMockMethodCallHandler(transport, null));

        final clipboard =
            createPlatformServices(platform).clipboard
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
          'clipboardContext',
          'clearSensitiveClipboard',
          'clipboardContext',
          'copyText',
          'clipboardNoticeSeconds',
        ]);
      },
    );
  }

  test('Linux sends the captured context when a queued copy reaches the host', () async {
    const channel = MethodChannel('dev.keeplune/content');
    var nativeContext = 'before-lock';
    final writeStarted = Completer<void>();
    final deliverWrite = Completer<void>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'clipboardContext') return nativeContext;
      if (call.method == 'copyText') {
        final context = (call.arguments as Map)['context'];
        expect(context, 'before-lock');
        writeStarted.complete();
        await deliverWrite.future;
        return context == nativeContext;
      }
      fail('Unexpected clipboard operation');
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final clipboard = createPlatformServices(TargetPlatform.linux).clipboard!
        as GuardedSensitiveClipboard;
    final copy = clipboard.withCopyAuthority((current) async {
      expect(current(), isTrue);
      return clipboard.copy('synthetic');
    });
    await writeStarted.future;
    nativeContext = 'after-lock';
    deliverWrite.complete();
    expect(await copy, isFalse);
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
  test(
    'macOS open and reopen return candidates that require exact adoption',
    () async {
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return switch (call.method) {
          'open' => {'name': 'Synthetic.kdbx', 'selection': 'picked'},
          'reopenFileReference' => {
            'name': 'Recent.kdbx',
            'selection': 'reopened',
          },
          'adoptSelection' => (call.arguments as Map)['selection'] == 'picked',
          _ => fail('unexpected vault location call'),
        };
      });
      final picked = await adapter.choose(currentSelection: 'old');
      final reopened = await adapter.reopen(
        'recent-id',
        currentSelection: 'old',
      );
      expect(calls.map((call) => call.method), ['open', 'reopenFileReference']);
      expect(calls[1].arguments, {
        'selection': 'old',
        'reference': 'recent-id',
      });

      await (picked as PreparedVaultLocation).adopt();
      await expectLater(
        (reopened as PreparedVaultLocation).adopt(),
        throwsA(
          isA<PlatformFailure>().having((error) => error.code, 'code', 'stale'),
        ),
      );
      expect(calls.skip(2).map((call) => call.arguments), [
        {'selection': 'picked'},
        {'selection': 'reopened'},
      ]);
    },
  );
  test('release accepts an already retired exact selection', () async {
    var macosReleased = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'closeSelection');
      expect(call.arguments, {'selection': 'old'});
      final released = !macosReleased;
      macosReleased = true;
      return released;
    });
    await adapter.release('old');
    await adapter.release('old');

    const androidChannel = MethodChannel('dev.keeplune/documents');
    const android = AndroidDocumentFiles();
    var androidReleased = false;
    messenger.setMockMethodCallHandler(androidChannel, (call) async {
      expect(call.method, 'release');
      expect(call.arguments, {'id': 'old'});
      final released = !androidReleased;
      androidReleased = true;
      return released;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(androidChannel, null));
    await android.release('old');
    await android.release('old');
  });
  test(
    'macOS creation returns the same prepared location contract as opening',
    () async {
      final creation = ChannelVaultCreationAccess(
        channel,
        bindLocation: adapter.prepareCandidate,
      );
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return switch (call.method) {
          'activateCreatedVault' => {
            'name': 'Created.kdbx',
            'selection': 'created',
          },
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
    },
  );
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
      (call) async {
        expect(call.method, 'retainFileReference');
        expect(call.arguments, {'selection': 'synthetic-selection', 'reference': 'synthetic-reference'});
        return [
          {'id': 'same', 'name': 'Synthetic A'},
          {'id': 'same', 'name': 'Synthetic B'},
        ];
      },
    );
    await expectLater(
      adapter.retainFileReference('synthetic-selection', expectedReference: 'synthetic-reference'),
      throwsA(isA<PlatformFailure>()),
    );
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
      final injected = PlatformServices();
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
