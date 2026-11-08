import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/bridge/recovery_copy.dart';
import 'package:keeplune/platform/recovery_copy_access.dart';
import 'package:keeplune/application/vault_copy_flow.dart';
import 'package:keeplune/bridge/reconcile_output.dart';
import 'package:keeplune/src/rust/api.dart' as frb;
import 'package:keeplune/src/rust/frb_generated.dart';

import 'flutter_test_config.dart';

class RecoveryCopyApi extends SyntheticRustApi {
  final events = <String>[];
  int source = 1;
  Object? prepareError, confirmError, cancelError, runError, finishError;
  bool ready = false, badResult = false, badCompletion = false;
  Future<void> Function()? duringRun, duringFinish;
  frb.BridgeRecoveryCopyReceipt? receipt;
  Future<void> Function()? duringPrepare, duringConfirm;
  @override
  Future<frb.BridgeRecoveryCopyReceipt> crateApiPrepareRecoveryCopy({
    required BigInt hostHandle,
    required BigInt sourceHandle,
    required BigInt registration,
    required String password,
  }) async {
    events.add('prepare');
    expect([
      hostHandle,
      sourceHandle,
      registration,
    ], [2, source, 79].map(BigInt.from).toList());
    expect(
      password == 'synthetic-only',
      isTrue,
      reason: 'fresh authentication must reach the typed Rust port',
    );
    await duringPrepare?.call();
    if (prepareError != null) throw prepareError!;
    return receipt ??
        frb.BridgeRecoveryCopyReceipt(
          host: hostHandle,
          source: sourceHandle,
          registration: registration,
          request: BigInt.from(81),
          revision: BigInt.from(7),
        );
  }

  @override
  Future<void> crateApiConfirmRecoveryCopy({
    required BigInt hostHandle,
    required BigInt sourceHandle,
    required BigInt registration,
    required BigInt request,
  }) async {
    events.add('confirm');
    expect([
      hostHandle,
      sourceHandle,
      registration,
      request,
    ], [2, source, 79, 81].map(BigInt.from).toList());
    await duringConfirm?.call();
    if (confirmError != null) throw confirmError!;
  }

  @override
  Future<frb.BridgeRecoveryCopyResult> crateApiRunRecoveryCopy({
    required BigInt hostHandle,
    required BigInt sourceHandle,
    required BigInt request,
    required BigInt registration,
    required BigInt expectedRevision,
    required bool reconcile,
  }) async {
    events.add(reconcile ? 'check' : 'create');
    expect([
      hostHandle,
      sourceHandle,
      request,
      expectedRevision,
    ], [2, source, 81, 7].map(BigInt.from).toList());
    expect(registration, anyOf(BigInt.from(83), BigInt.from(84)));
    await duringRun?.call();
    if (runError != null) throw runError!;
    return frb.BridgeRecoveryCopyResult(
      host: hostHandle,
      source: sourceHandle,
      request: badResult ? BigInt.from(99) : request,
      registration: registration,
      revision: expectedRevision,
      outcome: ready && reconcile
          ? frb.BridgeRecoveryCopyOutcome.readyToCreate
          : frb.BridgeRecoveryCopyOutcome.created,
    );
  }

  @override
  Future<frb.BridgeRecoveryCopyCompletion> crateApiFinishRecoveryCopy({
    required BigInt hostHandle,
    required BigInt sourceHandle,
    required BigInt request,
    required BigInt registration,
    required BigInt expectedRevision,
  }) async {
    events.add('finish');
    expect([
      hostHandle,
      sourceHandle,
      request,
      registration,
      expectedRevision,
    ], [2, source, 81, 85, 7].map(BigInt.from).toList());
    await duringFinish?.call();
    if (finishError != null) throw finishError!;
    return frb.BridgeRecoveryCopyCompletion(
      host: hostHandle,
      source: sourceHandle,
      request: badCompletion ? BigInt.from(99) : request,
      registration: registration,
      revision: expectedRevision,
    );
  }

  @override
  Future<void> crateApiCancelRecoveryCopy({
    required BigInt hostHandle,
    required BigInt request,
  }) async {
    events.add('cancel');
    expect([hostHandle, request], [2, 81].map(BigInt.from).toList());
    if (cancelError != null) throw cancelError!;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dev.keeplune/core');
  late RecoveryCopyApi api;
  late bool current, adopt, nullScope;
  late List<MethodCall> native;
  late Map<String, dynamic> scope;
  String? attempt;
  Object? scopeError,
      adoptError,
      endError,
      outputError,
      checkError,
      completionError,
      hideError,
      openError;
  late bool cancelDestination, cancelCheck;
  bool? hidden;
  late Map<String, dynamic> outputScope, checkScope, completionScope;
  Map<String, dynamic>? opened;
  Future<void> Function()? duringOutput, duringOpen, duringCompletion;
  Future<void> Function()? duringScope, duringAdopt;
  setUp(() {
    api = RecoveryCopyApi();
    RustLib.dispose();
    RustLib.initMock(api: api);
    current = true;
    adopt = true;
    nullScope = false;
    native = [];
    attempt = null;
    scopeError = null;
    adoptError = null;
    endError = null;
    outputError = null;
    checkError = null;
    completionError = null;
    hideError = null;
    openError = null;
    cancelDestination = false;
    cancelCheck = false;
    hidden = true;
    duringOutput = null;
    duringCompletion = null;
    duringOpen = null;
    outputScope = {};
    checkScope = {};
    completionScope = {};
    opened = {'selection': 'saved-copy', 'name': 'Synthetic recovered copy'};
    duringScope = null;
    duringAdopt = null;
    scope = {
      'host': 2,
      'source': 1,
      'registration': 79,
      'selection': 'synthetic-source',
    };
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          native.add(call);
          final args = Map<String, dynamic>.from(call.arguments as Map);
          // This handler is the complete Native surface of the protocol.
          expect(args.containsKey('password'), isFalse);
          switch (call.method) {
            case 'prepareRecoveryCopyScope':
              expect(args.keys.toSet(), {
                'selection',
                'confirmation',
                'attempt',
              });
              expect(args['selection'], 'synthetic-source');
              expect(args['confirmation'], 97);
              attempt = args['attempt'] as String;
              expect(attempt!.startsWith('recovery-copy-'), isTrue);
              await duringScope?.call();
              if (scopeError != null) throw scopeError!;
              return nullScope
                  ? null
                  : {...scope, 'ticket': scope['ticket'] ?? attempt};
            case 'adoptRecoveryCopyRequest':
              expect(args, {
                'host': 2,
                'source': api.source,
                'registration': 79,
                'request': 81,
                'ticket': attempt,
              });
              await duringAdopt?.call();
              if (adoptError != null) throw adoptError!;
              return adopt;
            case 'endRecoveryCopyAuthentication':
              expect(args['ticket'], attempt);
              expect(
                args.keys.toSet(),
                args.containsKey('abandonRequest')
                    ? {'ticket', 'abandonRequest'}
                    : {'ticket'},
              );
              if (args.containsKey('abandonRequest'))
                expect(args['abandonRequest'], 81);
              if (endError != null) throw endError!;
              return true;
            case 'prepareRecoveryCopyOutputScope':
              expect(args, {
                'host': 2,
                'selection': 'synthetic-source',
                'request': 81,
              });
              await duringOutput?.call();
              if (outputError != null) throw outputError!;
              return cancelDestination
                  ? null
                  : {
                      'host': 2,
                      'source': api.source,
                      'request': 81,
                      'handle': 0,
                      'epoch': 0,
                      'registration': 83,
                      'selection': 'synthetic-source',
                      'ticket': 'copy-output',
                      ...outputScope,
                    };
            case 'prepareRecoveryCopyCheckScope':
              expect(args, {'ticket': 'copy-output', 'request': 81});
              if (checkError != null) throw checkError!;
              return cancelCheck
                  ? null
                  : {
                      'host': 2,
                      'source': api.source,
                      'request': 81,
                      'handle': 0,
                      'epoch': 0,
                      'registration': 84,
                      'selection': 'synthetic-source',
                      'ticket': 'copy-output',
                      ...checkScope,
                    };
            case 'prepareRecoveryCopyCompletion':
              await duringCompletion?.call();
              expect(args, {'ticket': 'copy-output', 'request': 81});
              if (completionError != null) throw completionError!;
              return {
                'host': 2,
                'source': api.source,
                'request': 81,
                'handle': 0,
                'epoch': 0,
                'registration': 85,
                'selection': 'synthetic-source',
                'ticket': 'copy-output',
                ...completionScope,
              };
            case 'hideRecoveryCopyPresentation':
              expect(args, {'ticket': 'copy-output', 'request': 81});
              if (hideError != null) throw hideError!;
              return hidden;
            case 'openRecoveryCopy':
              expect(args, {'ticket': 'copy-output', 'request': 81});
              await duringOpen?.call();
              if (openError != null) throw openError!;
              return opened;
            case 'endRecoveryCopySelection':
              expect(
                args,
                args.containsKey('ticket')
                    ? {'request': 81, 'ticket': 'copy-output'}
                    : {'request': 81},
              );
              return true;
            default:
              fail('Unexpected Native recovery copy route');
          }
        });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    RustLib.dispose();
    RustLib.initMock(api: SyntheticRustApi());
  });
  Future<RecoveryCopyRequest> prepare() => prepareSelectedRecoveryCopy(
    access: const ChannelRecoveryCopyAccess(channel),
    selection: 'synthetic-source',
    confirmationTicket: 97,
    password: 'synthetic-only',
    isCurrent: () => current,
  );
  List<String> routes() => native.map((call) => call.method).toList();
  Map<String, dynamic> end() =>
      Map<String, dynamic>.from(native.last.arguments as Map);
  for (final source in [0, 1]) {
    test(
      'source $source authenticates directly in Rust and transfers exact owner before scope-only end',
      () async {
        api.source = source;
        scope['source'] = source;
        final request = await prepare();
        expect(request, isA<RecoveryCopyRequest>());
        expect(api.events, ['prepare', 'confirm']);
        expect(routes(), [
          'prepareRecoveryCopyScope',
          'adoptRecoveryCopyRequest',
          'endRecoveryCopyAuthentication',
        ]);
        expect(end(), {'ticket': attempt});
      },
    );
  }
  test('wrong credentials create no prepared copy and do not enter Native authentication', () async {
    api.prepareError = frb.BridgeRecoveryCopyError.invalidCredentials;
    await expectLater(
      prepare(),
      throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'core_5')),
    );
    expect(api.events, ['prepare']);
    expect(routes(), [
      'prepareRecoveryCopyScope',
      'endRecoveryCopyAuthentication',
    ]);
    expect(end(), {'ticket': attempt});
  });
  test(
    'missing observation or retired source never allocates a Native attempt',
    () async {
      await expectLater(
        prepareSelectedRecoveryCopy(
          access: const ChannelRecoveryCopyAccess(channel),
          selection: '',
          confirmationTicket: 97,
          password: 'synthetic-only',
          isCurrent: () => true,
        ),
        throwsA(isA<PlatformException>()),
      );
      await expectLater(
        prepareSelectedRecoveryCopy(
          access: const ChannelRecoveryCopyAccess(channel),
          selection: 'synthetic-source',
          confirmationTicket: 0,
          password: 'synthetic-only',
          isCurrent: () => true,
        ),
        throwsA(isA<PlatformException>()),
      );
      current = false;
      await expectLater(prepare(), throwsA(isA<PlatformException>()));
      expect(native, isEmpty);
      expect(api.events, isEmpty);
    },
  );
  for (final lostAck in [false, true]) {
    test(
      'scope DTO ${lostAck ? 'lost ACK' : 'missing reply'} is released by its known attempt',
      () async {
        if (lostAck)
          scopeError = PlatformException(code: 'synthetic-scope-ack');
        else
          nullScope = true;
        await expectLater(prepare(), throwsA(isA<PlatformException>()));
        expect(api.events, isEmpty);
        expect(routes(), [
          'prepareRecoveryCopyScope',
          'endRecoveryCopyAuthentication',
        ]);
        expect(end(), {'ticket': attempt});
      },
    );
  }
  for (final field in [
    'host',
    'source',
    'registration',
    'selection',
    'ticket',
  ]) {
    test(
      'invalid scope $field cannot start authentication and cannot redirect cleanup',
      () async {
        scope[field] = switch (field) {
          'host' => 0,
          'source' => -1,
          'registration' => 0,
          'selection' => 'foreign-source',
          _ => 'foreign-attempt',
        };
        await expectLater(prepare(), throwsA(isA<PlatformException>()));
        expect(api.events, isEmpty);
        expect(end(), {'ticket': attempt});
      },
    );
  }
  test(
    'lost prepare ACK ends scope-owned pending work without guessing a request',
    () async {
      api.prepareError = StateError('synthetic lost prepare ACK');
      await expectLater(prepare(), throwsA(isA<PlatformException>()));
      expect(api.events, ['prepare']);
      expect(end(), {'ticket': attempt});
    },
  );
  for (final field in [
    'host',
    'source',
    'registration',
    'request',
    'revision',
  ]) {
    test(
      'wrong typed receipt $field cannot adopt or cancel an unrelated request',
      () async {
        api.receipt = frb.BridgeRecoveryCopyReceipt(
          host: BigInt.from(field == 'host' ? 9 : 2),
          source: BigInt.from(field == 'source' ? 9 : 1),
          registration: BigInt.from(field == 'registration' ? 9 : 79),
          request: field == 'request' ? BigInt.zero : BigInt.from(99),
          revision: field == 'revision' ? -BigInt.one : BigInt.from(7),
        );
        await expectLater(prepare(), throwsA(isA<PlatformException>()));
        expect(api.events, ['prepare']);
        expect(end(), {'ticket': attempt});
        expect(routes(), isNot(contains('adoptRecoveryCopyRequest')));
      },
    );
  }
  for (final lostAck in [false, true]) {
    test(
      'adopt ${lostAck ? 'lost ACK' : 'refusal'} cancels only the known authenticated request',
      () async {
        adopt = false;
        if (lostAck)
          adoptError = PlatformException(code: 'synthetic-adopt-ack');
        await expectLater(prepare(), throwsA(isA<PlatformException>()));
        expect(api.events, ['prepare', 'cancel']);
        expect(end(), {'ticket': attempt, 'abandonRequest': 81});
      },
    );
  }
  test('lost confirm ACK cancels even after observer adoption', () async {
    api.confirmError = StateError('synthetic confirm ACK loss');
    await expectLater(prepare(), throwsA(isA<PlatformException>()));
    expect(api.events, ['prepare', 'confirm', 'cancel']);
    expect(end(), {'ticket': attempt, 'abandonRequest': 81});
  });
  for (final stage in ['scope', 'prepare', 'adopt', 'confirm']) {
    test(
      'lock or source replacement during $stage never transfers a late result',
      () async {
        switch (stage) {
          case 'scope':
            duringScope = () async {
              current = false;
            };
          case 'prepare':
            api.duringPrepare = () async {
              current = false;
            };
          case 'adopt':
            duringAdopt = () async {
              current = false;
            };
          case 'confirm':
            api.duringConfirm = () async {
              current = false;
            };
        }
        await expectLater(
          prepare(),
          throwsA(
            isA<PlatformException>().having((e) => e.code, 'code', 'core_4'),
          ),
        );
        if (stage == 'scope') {
          expect(api.events, isEmpty);
          expect(end(), {'ticket': attempt});
        } else {
          expect(api.events.last, 'cancel');
          expect(end(), {'ticket': attempt, 'abandonRequest': 81});
        }
      },
    );
  }
  test('cancel ACK loss still releases the exact attempt', () async {
    adopt = false;
    api.cancelError = StateError('synthetic cancel ACK loss');
    await expectLater(prepare(), throwsA(isA<PlatformException>()));
    expect(api.events, ['prepare', 'cancel']);
    expect(end(), {'ticket': attempt, 'abandonRequest': 81});
  });
  test(
    'scope-only end ACK loss does not cancel a successfully transferred owner',
    () async {
      endError = PlatformException(code: 'synthetic-end-ack');
      final request = await prepare();
      expect(request, isA<RecoveryCopyRequest>());
      expect(api.events, ['prepare', 'confirm']);
      expect(end(), {'ticket': attempt});
    },
  );
  for (final source in [0, 1]) {
    test(
      'source $source creates finishes and opens only by the exact typed receipt',
      () async {
        api.source = source;
        scope['source'] = source;
        final request = await prepare();
        expect(request.source, source);
        expect(request.revision, BigInt.from(7));
        expect(await request.selectDestination(), isTrue);
        expect(
          await request.run(reconcile: false),
          frb.BridgeRecoveryCopyOutcome.created,
        );
        expect(api.events, ['prepare', 'confirm', 'create']);
        expect(routes(), isNot(contains('prepareRecoveryCopyCompletion')));
        var closing = 0;
        await request.finish(
          onClosing: () {
            closing++;
            expect(native.last.method, 'hideRecoveryCopyPresentation');
          },
        );
        expect(closing, 1);
        expect(api.events.last, 'finish');
        expect(request.copyAvailable, isTrue);
        expect(routes(), isNot(contains('openRecoveryCopy')));
        expect((await request.openSavedCopy()).selection, 'saved-copy');
        await request.close();
        await request.close();
        expect(api.events.where((e) => e == 'cancel').length, 1);
        expect(native.last.method, 'endRecoveryCopySelection');
      },
    );
  }
  test('the shared copy flow finishes and opens an authenticated recovery copy', () async {
    final request = await prepare();
    addTearDown(request.close);
    expect(await request.selectDestination(), isTrue);
    var closing = 0;
    final result = await runVaultCopy(
      run: (reconcile) => request.run(reconcile: reconcile),
      readyToCreate: frb.BridgeRecoveryCopyOutcome.readyToCreate,
      finish: request.finish,
      open: request.openSavedCopy,
      regrant: request.selectCheckScope,
      copyAvailable: () => request.copyAvailable,
      isCurrent: () => current,
      onClosing: () {
        expect(native.last.method, 'hideRecoveryCopyPresentation');
        closing++;
      },
      presentRetry: (_) async => fail('Unexpected retry'),
    );
    expect(result?.selection, 'saved-copy');
    expect(closing, 1);
    expect(api.events, ['prepare', 'confirm', 'create', 'finish']);
  });

  test('cancelled destination preserves the draft and closes the exact pending owner', () async {
    final request = await prepare();
    cancelDestination = true;
    expect(await request.selectDestination(), isFalse);
    await request.close();
    expect(api.events, ['prepare', 'confirm', 'cancel']);
    expect(native.last.arguments, {'request': 81});
  });
  test(
    'lost output scope ACK releases by known request without guessing a ticket',
    () async {
      final request = await prepare();
      outputError = PlatformException(code: 'synthetic-output-ack');
      await expectLater(
        request.selectDestination(),
        throwsA(isA<PlatformException>()),
      );
      await request.close();
      expect(api.events, ['prepare', 'confirm', 'cancel']);
      expect(native.last.arguments, {'request': 81});
    },
  );
  for (final key in ['source', 'request', 'handle', 'epoch']) {
    test(
      'foreign output $key cannot execute and cannot redirect cleanup',
      () async {
        final request = await prepare();
        outputScope[key] = 99;
        await expectLater(
          request.selectDestination(),
          throwsA(isA<PlatformException>()),
        );
        await request.close();
        expect(api.events, ['prepare', 'confirm', 'cancel']);
        expect(native.last.arguments, {'request': 81});
      },
    );
  }
  test('uncertain create checks same destination; absence requires another explicit create', () async {
    final request = await prepare();
    await request.selectDestination();
    api.runError = StateError('synthetic lost create ACK');
    await expectLater(
      request.run(reconcile: false),
      throwsA(
        isA<PlatformException>().having(
          (e) => e.code,
          'code',
          'save_as_pending',
        ),
      ),
    );
    expect(api.events, ['prepare', 'confirm', 'create']);
    api.runError = null;
    api.ready = true;
    expect(await request.selectCheckScope(), isTrue);
    expect(
      await request.run(reconcile: true),
      frb.BridgeRecoveryCopyOutcome.readyToCreate,
    );
    expect(api.events, ['prepare', 'confirm', 'create', 'check']);
    expect(routes(), isNot(contains('prepareRecoveryCopyCompletion')));
    api.ready = false;
    expect(
      await request.run(reconcile: false),
      frb.BridgeRecoveryCopyOutcome.created,
    );
    expect(api.events, ['prepare', 'confirm', 'create', 'check', 'create']);
    await request.close();
  });
  test('cancelled or lost regrant acknowledgement never creates or retargets a copy', () async {
    final request = await prepare();
    await request.selectDestination();
    cancelCheck = true;
    expect(await request.selectCheckScope(), isFalse);
    expect(api.events, ['prepare', 'confirm']);
    cancelCheck = false;
    checkError = PlatformException(code: 'synthetic-check-ack');
    await expectLater(
      request.selectCheckScope(),
      throwsA(isA<PlatformException>()),
    );
    expect(api.events, ['prepare', 'confirm']);
    await request.close();
    expect(native.last.arguments, {'request': 81, 'ticket': 'copy-output'});
  });
  test('foreign check ticket cannot retarget the pinned output', () async {
    final request = await prepare();
    await request.selectDestination();
    checkScope['ticket'] = 'foreign-output';
    await expectLater(
      request.selectCheckScope(),
      throwsA(isA<PlatformException>()),
    );
    await request.close();
    expect(api.events, ['prepare', 'confirm', 'cancel']);
    expect(native.last.arguments, {'request': 81, 'ticket': 'copy-output'});
  });
  for (final bad in [false, true]) {
    test(
      'finish ${bad ? 'wrong receipt' : 'lost ACK'} never auto-opens but permits explicit saved-copy open',
      () async {
        final request = await prepare();
        await request.selectDestination();
        await request.run(reconcile: false);
        api.badCompletion = bad;
        if (!bad) api.finishError = StateError('synthetic lost finish reply');
        await expectLater(
          request.finish(onClosing: () {}),
          throwsA(
            isA<PlatformException>().having(
              (e) => e.code,
              'code',
              'save_as_pending',
            ),
          ),
        );
        expect(request.copyAvailable, isTrue);
        expect(routes(), isNot(contains('openRecoveryCopy')));
        expect((await request.openSavedCopy()).selection, 'saved-copy');
        await request.close();
        expect(api.events.where((e) => e == 'create').length, 1);
      },
    );
  }
  test('hide refusal does not call typed finish or open', () async {
    final request = await prepare();
    await request.selectDestination();
    await request.run(reconcile: false);
    hidden = false;
    var closing = 0;
    await expectLater(
      request.finish(onClosing: () => closing++),
      throwsA(isA<PlatformException>()),
    );
    expect(closing, 0);
    expect(api.events, isNot(contains('finish')));
    expect(routes(), isNot(contains('openRecoveryCopy')));
    await request.close();
  });
  test('open failure never repeats creation; successful source handoff may retire old selection', () async {
    final request = await prepare();
    await request.selectDestination();
    await request.run(reconcile: false);
    await request.finish(onClosing: () {});
    openError = PlatformException(code: 'synthetic-open');
    await expectLater(
      request.openSavedCopy(),
      throwsA(isA<PlatformException>()),
    );
    openError = null;
    opened = {
      'selection': 'synthetic-source',
      'name': 'Synthetic recovered copy',
    };
    await expectLater(
      request.openSavedCopy(),
      throwsA(
        isA<PlatformException>().having(
          (e) => e.code,
          'code',
          'saved_not_opened',
        ),
      ),
    );
    opened = {'selection': 'saved-copy', 'name': 'Synthetic recovered copy'};
    duringOpen = () async {
      current = false;
    };
    expect((await request.openSavedCopy()).selection, 'saved-copy');
    expect(api.events, ['prepare', 'confirm', 'create', 'finish']);
    await request.close();
  });
  for (final stage in ['output', 'run', 'finish']) {
    test(
      'late lock during $stage cannot publish and still allows exact cleanup',
      () async {
        final request = await prepare();
        if (stage == 'output')
          duringOutput = () async {
            current = false;
          };
        else {
          await request.selectDestination();
          if (stage == 'run')
            api.duringRun = () async {
              current = false;
            };
          else {
            await request.run(reconcile: false);
            api.duringFinish = () async {
              current = false;
            };
          }
        }
        await expectLater(
          stage == 'output'
              ? request.selectDestination()
              : stage == 'run'
              ? request.run(reconcile: false)
              : request.finish(onClosing: () {}),
          throwsA(isA<PlatformException>()),
        );
        expect(routes(), isNot(contains('openRecoveryCopy')));
        await request.close();
        expect(api.events.last, 'cancel');
      },
    );
  }
  Future<void> finishAutomatically(RecoveryCopyRequest request) =>
      finishOutputWithRetry(
        finish: () => request.finish(onClosing: () {}),
        isCurrent: () => current,
      );

  for (final source in [0, 1]) {
    test(
      'source $source lost finish ACK completes on the same request without another create or chooser',
      () async {
        api.source = source;
        scope['source'] = source;
        final request = await prepare();
        await request.selectDestination();
        await request.run(reconcile: false);
        api.duringFinish = () async {
          api.finishError =
              api.events.where((event) => event == 'finish').length == 1
              ? StateError('synthetic lost finish ACK')
              : null;
        };
        await finishAutomatically(request);
        expect(api.events, [
          'prepare',
          'confirm',
          'create',
          'finish',
          'finish',
        ]);
        expect(
          routes()
              .where((route) => route == 'prepareRecoveryCopyOutputScope')
              .length,
          1,
        );
        expect(
          routes()
              .where((route) => route == 'prepareRecoveryCopyCompletion')
              .length,
          2,
        );
        expect(routes(), isNot(contains('prepareRecoveryCopyCheckScope')));
        expect((await request.openSavedCopy()).selection, 'saved-copy');
        await request.close();
      },
    );
  }
  test('transient completion-scope failure is retried without another output destination', () async {
    final request = await prepare();
    await request.selectDestination();
    await request.run(reconcile: false);
    duringCompletion = () async {
      completionError =
          routes()
                  .where((route) => route == 'prepareRecoveryCopyCompletion')
                  .length ==
              1
          ? PlatformException(code: 'file_access')
          : null;
    };
    await finishAutomatically(request);
    expect(api.events.where((event) => event == 'finish').length, 1);
    expect(
      routes()
          .where((route) => route == 'prepareRecoveryCopyCompletion')
          .length,
      2,
    );
    expect(
      routes()
          .where((route) => route == 'prepareRecoveryCopyOutputScope')
          .length,
      1,
    );
    expect(routes(), isNot(contains('prepareRecoveryCopyCheckScope')));
    await request.close();
  });
  test('persistent finish failure retains explicit saved-copy opening after two attempts', () async {
    final request = await prepare();
    await request.selectDestination();
    await request.run(reconcile: false);
    api.finishError = StateError('synthetic persistent finish failure');
    await expectLater(
      finishAutomatically(request),
      throwsA(isA<PlatformException>()),
    );
    expect(api.events.where((event) => event == 'finish').length, 2);
    expect(api.events.where((event) => event == 'create').length, 1);
    expect(request.copyAvailable, true);
    expect((await request.openSavedCopy()).selection, 'saved-copy');
    await request.close();
  });
  test('persistent preflight failure never invents a completed private scope or opens a copy', () async {
    final request = await prepare();
    await request.selectDestination();
    await request.run(reconcile: false);
    completionError = PlatformException(code: 'file_access');
    await expectLater(
      finishAutomatically(request),
      throwsA(isA<PlatformException>()),
    );
    expect(
      routes()
          .where((route) => route == 'prepareRecoveryCopyCompletion')
          .length,
      2,
    );
    expect(api.events.where((event) => event == 'finish'), isEmpty);
    expect(request.copyAvailable, false);
    expect(routes(), isNot(contains('openRecoveryCopy')));
    await request.close();
  });
  for (final error in [
    frb.BridgeRecoveryCopyError.invalidHandle,
    frb.BridgeRecoveryCopyError.locked,
    frb.BridgeRecoveryCopyError.staleEpoch,
  ]) {
    test(
      'typed revoked finish $error is normalized and never retried',
      () async {
        final request = await prepare();
        await request.selectDestination();
        await request.run(reconcile: false);
        api.finishError = error;
        await expectLater(
          finishAutomatically(request),
          throwsA(
            isA<PlatformException>().having((e) => e.code, 'code', 'core_4'),
          ),
        );
        expect(api.events.where((event) => event == 'finish').length, 1);
        expect(
          routes()
              .where((route) => route == 'prepareRecoveryCopyCompletion')
              .length,
          1,
        );
        expect(routes(), isNot(contains('openRecoveryCopy')));
        await request.close();
      },
    );
  }
  for (final code in ['stale', 'closed', 'locked']) {
    test(
      'Native revoked finish $code never requests another private scope',
      () async {
        final request = await prepare();
        await request.selectDestination();
        await request.run(reconcile: false);
        completionError = PlatformException(code: code);
        await expectLater(
          finishAutomatically(request),
          throwsA(
            isA<PlatformException>().having((e) => e.code, 'code', 'core_4'),
          ),
        );
        expect(
          routes()
              .where((route) => route == 'prepareRecoveryCopyCompletion')
              .length,
          1,
        );
        expect(api.events.where((event) => event == 'finish'), isEmpty);
        await request.close();
      },
    );
  }
  for (final lockOn in [1, 2]) {
    test(
      'lock on finish attempt $lockOn stops retry and prevents opening',
      () async {
        final request = await prepare();
        await request.selectDestination();
        await request.run(reconcile: false);
        api.duringFinish = () async {
          final calls = api.events.where((event) => event == 'finish').length;
          if (calls == lockOn) current = false;
          api.finishError = calls == 1
              ? StateError('synthetic lost finish ACK')
              : null;
        };
        await expectLater(
          finishAutomatically(request),
          throwsA(
            isA<PlatformException>().having((e) => e.code, 'code', 'core_4'),
          ),
        );
        expect(api.events.where((event) => event == 'finish').length, lockOn);
        expect(routes(), isNot(contains('openRecoveryCopy')));
        expect(api.events.where((event) => event == 'create').length, 1);
        await request.close();
      },
    );
  }
}
