import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/platform/vault_creation_access.dart';
import 'package:keeplune/application/document_vaults.dart';
import 'package:keeplune/application/window_session.dart';
import 'package:keeplune/platform/document_files.dart';
import 'package:keeplune/platform/contracts.dart';
import 'package:keeplune/bridge/vault_creation.dart';
import 'package:keeplune/src/rust/api.dart' as frb;
import 'package:keeplune/src/rust/frb_generated.dart';

import 'flutter_test_config.dart';

class _CreationFiles implements DocumentFiles {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class CreationApi extends SyntheticRustApi {
  final events = <String>[];
  int closedHosts = 0;

  @override
  BigInt crateApiCreateDocumentHost() => BigInt.two;

  @override
  void crateApiCloseDocumentHost({required BigInt hostHandle}) {
    expect(hostHandle, BigInt.two);
    closedHosts++;
  }

  String expectedTitle = 'Synthetic Vault';
  Object? prepareError, queryError, runError, reconcileError, cancelError;
  frb.BridgeVaultCreationReceipt? prepared, queried, execution;
  frb.BridgeVaultCreationPhase reconcilePhase =
      frb.BridgeVaultCreationPhase.created;
  Future<void> Function()? duringPrepare, duringQuery, duringRun;
  frb.BridgeVaultCreationReceipt receipt(
    BigInt host,
    BigInt registration,
    frb.BridgeVaultCreationPhase phase,
  ) => frb.BridgeVaultCreationReceipt(
    host: host,
    registration: registration,
    request: BigInt.from(101),
    phase: phase,
  );
  @override
  Future<frb.BridgeVaultCreationReceipt> crateApiPrepareVaultCreation({
    required BigInt hostHandle,
    required BigInt registration,
    required String title,
    required String password,
  }) async {
    events.add('prepare');
    expect(hostHandle, BigInt.from(2));
    expect(registration, BigInt.from(103));
    expect(title, expectedTitle);
    expect(password == 'synthetic-only', isTrue);
    await duringPrepare?.call();
    if (prepareError != null) throw prepareError!;
    return prepared ??
        receipt(
          hostHandle,
          registration,
          frb.BridgeVaultCreationPhase.readyToCreate,
        );
  }

  @override
  Future<frb.BridgeVaultCreationReceipt> crateApiQueryVaultCreation({
    required BigInt hostHandle,
    required BigInt registration,
  }) async {
    events.add('query');
    await duringQuery?.call();
    if (queryError != null) throw queryError!;
    return queried ??
        receipt(
          hostHandle,
          registration,
          frb.BridgeVaultCreationPhase.readyToCreate,
        );
  }

  @override
  Future<frb.BridgeVaultCreationReceipt> crateApiRunVaultCreation({
    required BigInt hostHandle,
    required BigInt request,
    required BigInt registration,
    required bool reconcile,
  }) async {
    events.add(reconcile ? 'reconcile' : 'create');
    expect(hostHandle, BigInt.from(2));
    expect(request, BigInt.from(101));
    expect([103, 104], contains(registration.toInt()));
    await duringRun?.call();
    if (reconcile && reconcileError != null) throw reconcileError!;
    if (!reconcile && runError != null) throw runError!;
    return execution ??
        receipt(
          hostHandle,
          registration,
          reconcile ? reconcilePhase : frb.BridgeVaultCreationPhase.created,
        );
  }

  @override
  Future<void> crateApiCancelVaultCreation({
    required BigInt hostHandle,
    required BigInt request,
  }) async {
    events.add('cancel');
    expect(hostHandle, BigInt.from(2));
    expect(request, BigInt.from(101));
    if (cancelError != null) throw cancelError!;
  }
}

void main() {
  test('an uncertain creation without a retained request requires checking the destination', () {
    expect(
      nextVaultCreationOutcome(null, failure: PlatformException(code: 'core_15')),
      VaultCreationOutcome.checkDestination,
    );
  });

  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dev.keeplune/core');
  late CreationApi api;
  late bool current, cancelTarget, documentHost;
  late List<MethodCall> native;
  late Map<String, dynamic> scope;
  late Map<String, dynamic> renewed;
  Map<String, dynamic>? opened;
  Object? scopeError, renewError, openError, endError;
  Future<void> Function()? duringScope, duringRenew, duringOpen;
  String? attempt, selected;
  String enteredTitle = 'Synthetic Vault';
  String expectedFilename = 'Synthetic Vault.kdbx';
  setUp(() {
    api = CreationApi();
    RustLib.dispose();
    RustLib.initMock(api: api);
    current = true;
    cancelTarget = false;
    documentHost = false;
    native = [];
    attempt = null;
    selected = 'synthetic-source';
    enteredTitle = 'Synthetic Vault';
    expectedFilename = 'Synthetic Vault.kdbx';
    scopeError = null;
    renewError = null;
    openError = null;
    endError = null;
    duringScope = null;
    duringRenew = null;
    duringOpen = null;
    scope = {
      'host': 2,
      'registration': 103,
      'selection': 'synthetic-source',
    };
    renewed = {...scope, 'registration': 104};
    opened = {'name': 'synthetic.kdbx', 'selection': 'created-source'};
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          native.add(call);
          final args = call.arguments as Map;
          expect(args.containsKey('password'), false);
          expect(args.containsKey('title'), false);
          switch (call.method) {
            case 'prepareCreationScope':
              expect(args.keys.toSet(), {'selection', 'filename', 'attempt', if (documentHost) 'host'});
              if (documentHost) expect(args['host'], 2);
              expect(args['selection'], selected);
              expect(args['filename'], expectedFilename);
              attempt = args['attempt'] as String;
              await duringScope?.call();
              if (scopeError != null) throw scopeError!;
              return cancelTarget
                  ? null
                  : {...scope, 'ticket': scope['ticket'] ?? attempt};
            case 'renewCreationScope':
              expect(args, {'host': 2, 'request': 101, 'attempt': attempt});
              await duringRenew?.call();
              if (renewError != null) throw renewError!;
              return {...renewed, 'ticket': renewed['ticket'] ?? attempt};
            case 'activateCreatedVault':
              expect(args.keys.toSet(), {
                'host',
                'request',
                'registration',
                'attempt',
              });
              expect(args['host'], 2);
              expect(args['request'], 101);
              expect(args['attempt'], attempt);
              expect([103, 104], contains(args['registration']));
              await duringOpen?.call();
              if (openError != null) throw openError!;
              return opened;
            case 'endCreationScope':
              expect(args, {'attempt': attempt});
              if (endError != null) throw endError!;
              return true;
            default:
              fail('Unexpected platform business route');
          }
        });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    RustLib.dispose();
    RustLib.initMock(api: SyntheticRustApi());
  });
  Future<VaultCreationRequest?> prepare() => prepareVaultCreation(
    access: const ChannelVaultCreationAccess(MethodChannel('dev.keeplune/core')),
    selection: selected,
    title: enteredTitle,
    password: 'synthetic-only',
    isCurrent: () => current,
  );
  Matcher failure(String code) =>
      isA<PlatformException>().having((error) => error.code, 'code', code);
  int calls(String name) => native.where((call) => call.method == name).length;

  test('document creation retries the same destination and candidate', () async {
    documentHost = true;
    selected = null;
    scope['selection'] = null;
    api.runError = frb.BridgeVaultCreationError.commitUncertain;
    api.reconcilePhase = frb.BridgeVaultCreationPhase.readyToCreate;
    final window = WindowSessionController();
    addTearDown(window.dispose);
    final model = DocumentVaults(
      _CreationFiles(),
      windowSession: window,
      resolveConflict: (_) async => fail('unexpected save conflict'),
      prepareReplacement: (current) => window.finishSubmittedChanges(isCurrent: current),
      creationAccess: const ChannelVaultCreationAccess(channel),
    );
    addTearDown(model.dispose);
    expect(
      (await model.create(enteredTitle, 'synthetic-only'))?.outcome,
      VaultCreationOutcome.retrySameDestination,
    );
    expect(api.events, ['prepare', 'create', 'reconcile']);
    expect(api.closedHosts, 0);
    expect(calls('prepareCreationScope'), 1);

    api.runError = null;
    opened = null;
    expect(
      (await model.create(enteredTitle, 'synthetic-only'))?.outcome,
      VaultCreationOutcome.checkDestination,
    );
    expect(api.events, ['prepare', 'create', 'reconcile', 'create', 'cancel']);
    expect(api.closedHosts, 1);
    expect(calls('prepareCreationScope'), 1);
    expect(calls('activateCreatedVault'), 1);
  });

  test('closing a creation attempt during preparation ends the exact scope', () async {
    final creation = VaultCreationAttempt(
      access: const ChannelVaultCreationAccess(channel),
      selection: selected,
      isCurrent: () => current,
    );
    api.duringPrepare = creation.close;
    await expectLater(
      creation.run(
        title: enteredTitle,
        password: 'synthetic-only',
        canOpen: () => current,
      ),
      throwsA(isA<PlatformException>().having((failure) => failure.code, 'code', 'core_4')),
    );
    expect(api.events, ['prepare', 'cancel']);
    expect(native.map((call) => call.method), ['prepareCreationScope', 'endCreationScope']);
  });

  test('creation sends secrets only to Rust and chooses one target', () async {
    final request = (await prepare())!;
    expect(await request.createOrCheck(), true);
    final location = await request.openCreated();
    expect(location.selection, 'created-source');
    await request.close();
    await request.close();
    expect(api.events, ['prepare', 'create', 'cancel']);
    expect(calls('prepareCreationScope'), 1);
    expect(calls('renewCreationScope'), 0);
    expect(calls('endCreationScope'), 1);
  });
  test(
    'welcome creation supports an explicit absent source selection',
    () async {
      selected = null;
      scope['selection'] = null;
      final request = (await prepare())!;
      expect(await request.createOrCheck(), true);
      expect((await request.openCreated()).selection, 'created-source');
      await request.close();
    },
  );
  test(
    'suggested filename treats title separators as text rather than a path',
    () async {
      enteredTitle = 'Synthetic/Path';
      api.expectedTitle = enteredTitle;
      expectedFilename = 'Synthetic-Path.kdbx';
      final request = (await prepare())!;
      await request.close();
      expect(calls('prepareCreationScope'), 1);
    },
  );

  test(
    'canceling the target does not prepare credentials or create a file',
    () async {
      cancelTarget = true;
      expect(await prepare(), isNull);
      expect(api.events, isEmpty);
      expect(calls('endCreationScope'), 1);
    },
  );
  test('confirmed creation does not open after the presentation retires', () async {
    final request = (await prepare())!;
    expect(await request.createAndOpen(canOpen: () => false), isNull);
    expect(request.created, isTrue);
    expect(calls('activateCreatedVault'), 0);
    expect((await request.createAndOpen(canOpen: () => true))?.selection, 'created-source');
    expect(calls('activateCreatedVault'), 1);
    await request.close();
    expect(api.events, ['prepare', 'create', 'cancel']);
  });

  test('canceling a prepared candidate never writes or opens', () async {
    final request = (await prepare())!;
    await request.close();
    expect(api.events, ['prepare', 'cancel']);
    expect(calls('activateCreatedVault'), 0);
  });
  test(
    'lost preparation reply queries the same candidate without a second KDF',
    () async {
      api.prepareError = PlatformException(code: 'lost');
      final request = (await prepare())!;
      expect(await request.createOrCheck(), true);
      await request.close();
      expect(api.events, ['prepare', 'query', 'create', 'cancel']);
      expect(calls('prepareCreationScope'), 1);
    },
  );
  test(
    'lost create reply is automatically reconciled at the original target once',
    () async {
      api.runError = frb.BridgeVaultCreationError.commitUncertain;
      final request = (await prepare())!;
      expect(await request.createOrCheck(), true);
      await request.close();
      expect(api.events, ['prepare', 'create', 'reconcile', 'cancel']);
      expect(calls('prepareCreationScope'), 1);
      expect(calls('renewCreationScope'), 0);
    },
  );
  test('confirmed absence never automatically repeats creation', () async {
    api.runError = frb.BridgeVaultCreationError.commitUncertain;
    api.reconcilePhase = frb.BridgeVaultCreationPhase.readyToCreate;
    final request = (await prepare())!;
    await expectLater(
      request.createAndOpen(canOpen: () => true),
      throwsA(failure('creation_not_written')),
    );
    expect(calls('activateCreatedVault'), 0);
    expect(api.events, ['prepare', 'create', 'reconcile']);
    api.runError = null;
    expect(await request.createOrCheck(), true);
    await request.close();
    expect(api.events, ['prepare', 'create', 'reconcile', 'create', 'cancel']);
    expect(calls('prepareCreationScope'), 1);
  });
  test('still-uncertain reconciliation never loops or creates again', () async {
    api.runError = frb.BridgeVaultCreationError.commitUncertain;
    api.reconcileError = frb.BridgeVaultCreationError.commitUncertain;
    final request = (await prepare())!;
    await expectLater(request.createOrCheck(), throwsA(failure('core_15')));
    expect(api.events, ['prepare', 'create', 'reconcile']);
    api.reconcileError = null;
    expect(await request.createOrCheck(), true);
    expect(api.events, ['prepare', 'create', 'reconcile', 'reconcile']);
    await request.close();
  });
  test(
    'a Created result is reused rather than executing another creation',
    () async {
      final request = (await prepare())!;
      expect(await request.createOrCheck(), true);
      expect(await request.createOrCheck(), true);
      expect(api.events, ['prepare', 'create']);
      await request.close();
    },
  );
  test(
    'renewed scope requires full candidate reconciliation before opening',
    () async {
      final request = (await prepare())!;
      expect(await request.createOrCheck(), true);
      await request.renewScope();
      await expectLater(request.openCreated(), throwsA(failure('core_15')));
      expect(await request.createOrCheck(), true);
      await request.openCreated();
      await request.close();
      expect(api.events, ['prepare', 'create', 'reconcile', 'cancel']);
      expect(calls('prepareCreationScope'), 1);
      expect(calls('renewCreationScope'), 1);
    },
  );
  test('stale before preparation never asks for a target', () async {
    current = false;
    await expectLater(prepare(), throwsA(failure('core_4')));
    expect(native, isEmpty);
    expect(api.events, isEmpty);
  });
  test('lock during target selection prevents credential dispatch', () async {
    duringScope = () async {
      current = false;
    };
    await expectLater(prepare(), throwsA(failure('core_4')));
    expect(api.events, isEmpty);
    expect(calls('endCreationScope'), 1);
  });
  test('lost target ACK closes the caller-known attempt', () async {
    scopeError = PlatformException(code: 'lost');
    await expectLater(prepare(), throwsA(failure('lost')));
    expect(api.events, isEmpty);
    expect(calls('endCreationScope'), 1);
  });
  test('a lost target reply still reports missing scope withdrawal', () async {
    scopeError = PlatformException(code: 'lost');
    endError = MissingPluginException();
    await expectLater(prepare(), throwsA(isA<UnimplementedError>()));
    expect(api.events, isEmpty);
    expect(calls('endCreationScope'), 1);
  });
  for (final key in [
    'host',
    'registration',
    'selection',
    'ticket',
  ]) {
    test('invalid $key target reply never reaches Rust', () async {
      scope[key] = key == 'selection' || key == 'ticket' ? 'wrong' : 0;
      final code = key == 'selection' || key == 'ticket' ? 'core_15' : 'core_1';
      await expectLater(prepare(), throwsA(failure(code)));
      expect(api.events, isEmpty);
      expect(calls('endCreationScope'), 1);
    });
  }
  test('a stale Rust preparation is not queried or retried', () async {
    api.prepareError = frb.BridgeVaultCreationError.staleEpoch;
    await expectLater(prepare(), throwsA(failure('core_4')));
    expect(api.events, ['prepare']);
    expect(calls('endCreationScope'), 1);
  });
  test('lock during preparation cancels exact returned request', () async {
    api.duringPrepare = () async {
      current = false;
    };
    await expectLater(prepare(), throwsA(failure('core_4')));
    expect(api.events, ['prepare', 'cancel']);
  });
  test('failed query preserves the original preparation error', () async {
    api.prepareError = frb.BridgeVaultCreationError.resourceLimit;
    api.queryError = frb.BridgeVaultCreationError.notFound;
    await expectLater(prepare(), throwsA(failure('core_9')));
    expect(api.events, ['prepare', 'query']);
  });
  test('forged preparation tuple never authorizes create or cancellation of an unrelated ticket', () async {
    api.prepared = frb.BridgeVaultCreationReceipt(
      host: BigInt.from(3),
      request: BigInt.from(101),
      registration: BigInt.from(103),
      phase: frb.BridgeVaultCreationPhase.readyToCreate,
    );
    await expectLater(prepare(), throwsA(failure('core_15')));
    expect(api.events, ['prepare']);
    expect(calls('endCreationScope'), 1);
  });
  test('lock during create never reconciles or opens late results', () async {
    final request = (await prepare())!;
    api.duringRun = () async {
      current = false;
    };
    await expectLater(request.createOrCheck(), throwsA(failure('core_4')));
    expect(api.events, ['prepare', 'create']);
    expect(calls('activateCreatedVault'), 0);
    await request.close();
  });
  test('forged execution tuple is never accepted or opened', () async {
    final request = (await prepare())!;
    api.execution = frb.BridgeVaultCreationReceipt(
      host: BigInt.from(3),
      request: BigInt.from(101),
      registration: BigInt.from(103),
      phase: frb.BridgeVaultCreationPhase.created,
    );
    await expectLater(request.createOrCheck(), throwsA(failure('core_15')));
    expect(api.events, ['prepare', 'create', 'reconcile']);
    expect(calls('activateCreatedVault'), 0);
    await request.close();
  });
  test('opening before confirmed creation is forbidden', () async {
    final request = (await prepare())!;
    await expectLater(request.openCreated(), throwsA(failure('core_15')));
    expect(calls('activateCreatedVault'), 0);
    await request.close();
  });
  test('source activation may replace the old selection without a false stale error', () async {
    final request = (await prepare())!;
    await request.createOrCheck();
    duringOpen = () async {
      current = false;
    };
    expect((await request.openCreated()).selection, 'created-source');
    await request.close();
  });
  test('a saved file that cannot be opened remains explicitly saved', () async {
    final request = (await prepare())!;
    await request.createOrCheck();
    opened = null;
    await expectLater(
      request.openCreated(),
      throwsA(failure('created_not_opened')),
    );
    expect(request.created, true);
    await request.close();
    expect(api.events, ['prepare', 'create', 'cancel']);
  });
  test('creation activation codes supply phase-specific feedback without native text', () async {
    final request = (await prepare())!;
    expect(await request.createOrCheck(), isTrue);
    openError = PlatformException(code: 'stale');
    await expectLater(
      request.openCreated(),
      throwsA(isA<PlatformException>()
          .having((error) => error.code, 'code', 'stale')
          .having((error) => error.message, 'message', '创建操作已失效，请重试')),
    );

    openError = PlatformException(code: vaultCreatedNotOpenedCode);
    await expectLater(
      request.openCreated(),
      throwsA(isA<PlatformException>()
          .having((error) => error.code, 'code', vaultCreatedNotOpenedCode)
          .having((error) => error.message, 'message', vaultCreatedNotOpened().message)),
    );
    expect(request.created, isTrue);
    expect(api.events, ['prepare', 'create']);
    await request.close();
  });
  test(
    'late renew cannot accept another target or open a new source',
    () async {
      final request = (await prepare())!;
      duringRenew = () async {
        current = false;
      };
      await expectLater(request.renewScope(), throwsA(failure('core_4')));
      expect(calls('activateCreatedVault'), 0);
      expect(calls('endCreationScope'), 1);
      await request.close();
      expect(calls('endCreationScope'), 1);
    },
  );
  test('a granted destination reports missing platform withdrawal', () async {
    final request = (await prepare())!;
    endError = MissingPluginException();
    await expectLater(request.close(), throwsA(isA<UnimplementedError>()));
    expect(calls('endCreationScope'), 1);
  });

  test('cancel failure still ends the exact destination scope', () async {
    final request = (await prepare())!;
    api.cancelError = PlatformException(code: 'cancel');
    endError = PlatformException(code: 'end');
    await expectLater(
      request.close(),
      throwsA(failure('creation_retirement_unconfirmed')),
    );
    expect(calls('endCreationScope'), 1);
  });

  test('missing Rust cancellation still ends the destination scope', () async {
    final request = (await prepare())!;
    api.cancelError = UnimplementedError('Synthetic missing cancellation');
    await expectLater(request.close(), throwsA(isA<UnimplementedError>()));
    expect(calls('endCreationScope'), 1);
  });
}
