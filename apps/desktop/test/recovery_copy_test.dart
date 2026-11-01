import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/bridge/recovery_copy.dart';
import 'package:keeplune/src/rust/api.dart' as frb;
import 'package:keeplune/src/rust/frb_generated.dart';

import 'flutter_test_config.dart';

class RecoveryCopyApi extends SyntheticRustApi {
  final events = <String>[];
  int source = 1;
  Object? prepareError, confirmError, cancelError;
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
  Object? scopeError, adoptError, endError;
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
              expect(args.keys.toSet(), {'selection', 'ticket', 'attempt'});
              expect(args['selection'], 'synthetic-source');
              expect(args['ticket'], 'observation-ticket');
              attempt = args['attempt'] as String;
              expect(attempt!.startsWith('observation-ticket-'), isTrue);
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
  Future<bool> prepare() => prepareSelectedRecoveryCopy(
    channel: channel,
    selection: 'synthetic-source',
    confirmationTicket: 'observation-ticket',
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
        expect(await prepare(), isTrue);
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
          channel: channel,
          selection: '',
          confirmationTicket: 'observation-ticket',
          password: 'synthetic-only',
          isCurrent: () => true,
        ),
        throwsA(isA<PlatformException>()),
      );
      await expectLater(
        prepareSelectedRecoveryCopy(
          channel: channel,
          selection: 'synthetic-source',
          confirmationTicket: '',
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
      expect(await prepare(), isTrue);
      expect(api.events, ['prepare', 'confirm']);
      expect(end(), {'ticket': attempt});
    },
  );
}
