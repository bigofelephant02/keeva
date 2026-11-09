import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/bridge/recovery_discard.dart';
import 'package:keeplune/platform/recovery_discard_access.dart';
import 'package:keeplune/src/rust/api.dart' as frb;
import 'package:keeplune/src/rust/frb_generated.dart';

import 'flutter_test_config.dart';

class DiscardApi extends SyntheticRustApi {
  final events = <String>[];
  int sourceHandle = 1;
  Object? prepareError, executeError, cancelError;
  frb.BridgeRecoveryDiscardTicket? receipt;
  frb.BridgeRecoveryDiscardExecution? execution;
  Future<void> Function()? duringPrepare, duringExecute;
  @override
  Future<frb.BridgeRecoveryDiscardTicket> crateApiPrepareRecoveryDiscard({
    required BigInt hostHandle,
    required BigInt source,
    required BigInt registration,
  }) async {
    events.add('prepare');
    expect([
      hostHandle,
      source,
      registration,
    ], [2, sourceHandle, 96].map(BigInt.from));
    await duringPrepare?.call();
    if (prepareError != null) throw prepareError!;
    return receipt ??
        frb.BridgeRecoveryDiscardTicket(
          host: hostHandle,
          source: source,
          registration: registration,
          ticket: BigInt.from(97),
        );
  }

  @override
  Future<frb.BridgeRecoveryDiscardExecution> crateApiExecuteRecoveryDiscard({
    required BigInt hostHandle,
    required BigInt ticket,
    required BigInt registration,
  }) async {
    events.add('execute');
    expect([hostHandle, ticket, registration], [2, 97, 96].map(BigInt.from));
    await duringExecute?.call();
    if (executeError != null) throw executeError!;
    return execution ??
        frb.BridgeRecoveryDiscardExecution(
          host: hostHandle,
          ticket: ticket,
          registration: registration,
          revoked: true,
          error: null,
        );
  }

  @override
  Future<void> crateApiCancelRecoveryDiscard({
    required BigInt hostHandle,
    required BigInt ticket,
  }) async {
    events.add('cancel');
    expect(hostHandle, BigInt.from(2));
    expect(ticket, BigInt.from(97));
    if (cancelError != null) throw cancelError!;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dev.keeplune/core');
  late DiscardApi api;
  late bool current, revoked;
  late List<MethodCall> native;
  late Map<String, dynamic> scope;
  Object? scopeError, revokeError, endError;
  Future<void> Function()? duringScope;
  String? attempt;
  setUp(() {
    api = DiscardApi();
    RustLib.dispose();
    RustLib.initMock(api: api);
    current = true;
    revoked = true;
    native = [];
    scopeError = null;
    revokeError = null;
    endError = null;
    duringScope = null;
    attempt = null;
    scope = {
      'host': 2,
      'source': 1,
      'registration': 96,
      'selection': 'synthetic-source',
    };
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          native.add(call);
          final args = call.arguments as Map;
          switch (call.method) {
            case 'prepareRecoveryDiscardScope':
              expect(args.keys.toSet(), {'selection', 'attempt'});
              expect(args['selection'], 'synthetic-source');
              attempt = args['attempt'] as String;
              await duringScope?.call();
              if (scopeError != null) throw scopeError!;
              return {...scope, 'ticket': scope['ticket'] ?? attempt};
            case 'endRecoveryDiscardScope':
              expect(args, {'attempt': attempt});
              if (endError != null) throw endError!;
              return true;
            case 'revokeDiscardPresentation':
              expect(args, {
                'host': 2,
                'source': 1,
                'registration': 96,
                'selection': 'synthetic-source',
                'attempt': attempt,
                'ticket': 97,
              });
              if (revokeError != null) throw revokeError!;
              return revoked;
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
  Future<RecoveryDiscardRequest> prepare() => prepareRecoveryDiscard(
    access: const ChannelRecoveryDiscardAccess(channel),
    selection: 'synthetic-source',
    isCurrent: () => current,
  );
  Matcher failure(String code) =>
      isA<PlatformException>().having((error) => error.code, 'code', code);
  int calls(String name) => native.where((call) => call.method == name).length;

  test(
    'cancel closes exact Rust confirmation without execution or revocation',
    () async {
      final request = await prepare();
      expect(request.ticket, 97);
      await request.close();
      await request.close();
      expect(api.events, ['prepare', 'cancel']);
      expect(calls('revokeDiscardPresentation'), 0);
      expect(calls('endRecoveryDiscardScope'), 1);
    },
  );
  test(
    'confirmed execute withdraws exact platform state once and closes',
    () async {
      final request = await prepare();
      await request.execute();
      await expectLater(request.execute(), throwsA(failure('core_4')));
      await request.close();
      expect(api.events, ['prepare', 'execute', 'cancel']);
      expect(calls('revokeDiscardPresentation'), 1);
    },
  );
  test(
    'detached recovery can prepare with the explicit zero source handle',
    () async {
      api.sourceHandle = 0;
      scope['source'] = 0;
      final request = await prepare();
      expect(request.source, 0);
      await request.close();
      expect(api.events, ['prepare', 'cancel']);
    },
  );
  test(
    'lock during execution never accepts success into a replacement operation',
    () async {
      final request = await prepare();
      api.duringExecute = () async {
        current = false;
      };
      await expectLater(request.execute(), throwsA(failure('core_4')));
      expect(calls('revokeDiscardPresentation'), 1);
      await request.close();
    },
  );
  test('stale before prepare never acquires platform permission', () async {
    current = false;
    await expectLater(prepare(), throwsA(failure('core_4')));
    expect(native, isEmpty);
    expect(api.events, isEmpty);
  });
  test(
    'lost platform prepare acknowledgement closes caller-known attempt',
    () async {
      scopeError = PlatformException(code: 'lost');
      await expectLater(prepare(), throwsA(failure('lost')));
      expect(api.events, isEmpty);
      expect(calls('endRecoveryDiscardScope'), 1);
    },
  );
  test('lock during platform prepare prevents typed preparation', () async {
    duringScope = () async {
      current = false;
    };
    await expectLater(prepare(), throwsA(failure('core_4')));
    expect(api.events, isEmpty);
    expect(calls('endRecoveryDiscardScope'), 1);
  });
  for (final invalid in [
    'host',
    'source',
    'registration',
    'selection',
    'ticket',
  ]) {
    test(
      'invalid $invalid scope never reaches Rust and always closes',
      () async {
        scope[invalid] = invalid == 'selection' || invalid == 'ticket'
            ? 'wrong'
            : -1;
        await expectLater(prepare(), throwsA(failure('core_15')));
        expect(api.events, isEmpty);
        expect(calls('endRecoveryDiscardScope'), 1);
      },
    );
  }
  test(
    'typed NotFound is distinct from uncertainty and releases platform',
    () async {
      api.prepareError = frb.BridgeRecoveryDiscardError.notFound;
      await expectLater(prepare(), throwsA(failure('core_11')));
      expect(api.events, ['prepare']);
      expect(calls('endRecoveryDiscardScope'), 1);
    },
  );
  test('lock during typed prepare cancels returned exact ticket', () async {
    api.duringPrepare = () async {
      current = false;
    };
    await expectLater(prepare(), throwsA(failure('core_4')));
    expect(api.events, ['prepare', 'cancel']);
    expect(calls('endRecoveryDiscardScope'), 1);
  });
  test(
    'forged preparation tuple closes own scope without trusting its ticket',
    () async {
      api.receipt = frb.BridgeRecoveryDiscardTicket(
        host: BigInt.from(3),
        source: BigInt.one,
        registration: BigInt.from(96),
        ticket: BigInt.from(97),
      );
      await expectLater(prepare(), throwsA(failure('core_4')));
      expect(api.events, ['prepare']);
      expect(calls('endRecoveryDiscardScope'), 1);
    },
  );
  test('close failures preserve the original failed preparation', () async {
    api.prepareError = frb.BridgeRecoveryDiscardError.notFound;
    endError = PlatformException(code: 'close');
    await expectLater(prepare(), throwsA(failure('core_11')));
  });
  test('lock before confirm prevents destructive execution', () async {
    final request = await prepare();
    current = false;
    await expectLater(request.execute(), throwsA(failure('core_4')));
    await request.close();
    expect(api.events, ['prepare', 'cancel']);
    expect(calls('revokeDiscardPresentation'), 0);
  });
  for (final proof in [true, false]) {
    test(
      'lost execution acknowledgement probes exact revoke proof=$proof without reexecution',
      () async {
        final request = await prepare();
        revoked = proof;
        api.executeError = PlatformException(code: 'lost');
        await expectLater(request.execute(), throwsA(failure('core_15')));
        await expectLater(request.execute(), throwsA(failure('core_4')));
        await request.close();
        expect(api.events, ['prepare', 'execute', 'cancel']);
        expect(calls('revokeDiscardPresentation'), 1);
      },
    );
  }
  test('forged execution tuple cannot authorize reload and still checks own revoke', () async {
    final request = await prepare();
    api.execution = frb.BridgeRecoveryDiscardExecution(
      host: BigInt.from(3),
      ticket: BigInt.from(97),
      registration: BigInt.from(96),
      revoked: true,
      error: null,
    );
    await expectLater(request.execute(), throwsA(failure('core_15')));
    expect(calls('revokeDiscardPresentation'), 1);
    await request.close();
  });
  test(
    'a new platform session rejects old exact revocation and prevents reload',
    () async {
      final request = await prepare();
      revoked = false;
      await expectLater(request.execute(), throwsA(failure('core_4')));
      expect(calls('revokeDiscardPresentation'), 1);
      await request.close();
    },
  );
  test(
    'retirement failure after Rust lock still hides the revoked presentation',
    () async {
      final request = await prepare();
      api.execution = frb.BridgeRecoveryDiscardExecution(
        host: BigInt.from(2),
        ticket: BigInt.from(97),
        registration: BigInt.from(96),
        revoked: true,
        error: frb.BridgeRecoveryDiscardError.storageUnavailable,
      );
      await expectLater(request.execute(), throwsA(failure('core_13')));
      expect(calls('revokeDiscardPresentation'), 1);
      await request.close();
    },
  );
  test(
    'a conflict before Rust lock does not hide current platform session',
    () async {
      final request = await prepare();
      api.execution = frb.BridgeRecoveryDiscardExecution(
        host: BigInt.from(2),
        ticket: BigInt.from(97),
        registration: BigInt.from(96),
        revoked: false,
        error: frb.BridgeRecoveryDiscardError.conflict,
      );
      await expectLater(request.execute(), throwsA(failure('core_10')));
      expect(calls('revokeDiscardPresentation'), 0);
      await request.close();
    },
  );
  test('success without Rust revoke proof is rejected', () async {
    final request = await prepare();
    api.execution = frb.BridgeRecoveryDiscardExecution(
      host: BigInt.from(2),
      ticket: BigInt.from(97),
      registration: BigInt.from(96),
      revoked: false,
      error: null,
    );
    await expectLater(request.execute(), throwsA(failure('core_15')));
    await request.close();
  });
  test('cancel transport failure still ends exact scope', () async {
    final request = await prepare();
    api.cancelError = PlatformException(code: 'cancel');
    await request.close();
    expect(calls('endRecoveryDiscardScope'), 1);
  });
}
