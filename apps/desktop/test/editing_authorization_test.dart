import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/platform/editing_authorization_access.dart';
import 'package:keeplune/bridge/editing_authorization.dart';
import 'package:keeplune/bridge/editing_state.dart';
import 'package:keeplune/src/rust/api.dart' as frb;
import 'package:keeplune/src/rust/frb_generated.dart';

import 'flutter_test_config.dart';

class AuthorizationApi extends SyntheticRustApi {
  int reads = 0, calls = 0, confirms = 0, abandons = 0;
  Object? fail, confirmFail;
  Future<void> Function()? during;
  bool reused = false;
  BigInt? previous;
  frb.BridgeEditingAuthorization? receipt;
  @override
  Future<frb.BridgeSessionWriteState> crateApiQuerySessionWriteState({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
  }) async {
    reads++;
    return frb.BridgeSessionWriteState(
      epoch: epoch,
      revision: BigInt.from(7),
      dirty: true,
      canSave: false,
      needsRecovery: false,
      readOnlyReasons: const [],
    );
  }

  @override
  Future<frb.BridgeEditingAuthorization> crateApiAuthorizeVaultEditing({
    required BigInt hostHandle,
    required BigInt sourceHandle,
    required BigInt registration,
    required BigInt sessionHandle,
    required BigInt epoch,
    required BigInt expectedRevision,
    BigInt? previousWriter,
    BigInt? previousAuthority,
  }) async {
    calls++;
    expect(hostHandle, BigInt.from(2));
    expect(sourceHandle, BigInt.from(3));
    expect(registration, BigInt.from(4));
    expect(sessionHandle, BigInt.one);
    expect(epoch, BigInt.one);
    expect(expectedRevision, BigInt.from(7));
    previous = previousAuthority;
    reused = previousWriter != null;
    await during?.call();
    if (fail != null) throw fail!;
    return receipt ??
        frb.BridgeEditingAuthorization(
          host: hostHandle,
          source: sourceHandle,
          registration: registration,
          sessionHandle: sessionHandle,
          epoch: epoch,
          writer: previousWriter ?? BigInt.from(17),
          authority: BigInt.from(23),
          revision: expectedRevision,
          savedRevision: BigInt.from(6),
          sourceEpoch: BigInt.from(2),
          reusedWriter: reused,
        );
  }

  @override
  Future<void> crateApiConfirmEditingAuthorization({
    required BigInt hostHandle,
    required BigInt sourceHandle,
    required BigInt registration,
    required BigInt sessionHandle,
    required BigInt epoch,
    required BigInt writer,
    required BigInt authority,
  }) async {
    confirms++;
    expect(hostHandle, BigInt.from(2));
    expect(sourceHandle, BigInt.from(3));
    expect(registration, BigInt.from(4));
    expect(sessionHandle, BigInt.one);
    expect(epoch, BigInt.one);
    expect(authority, BigInt.from(23));
    if (confirmFail != null) throw confirmFail!;
  }

  @override
  Future<void> crateApiAbandonEditingAuthorization({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required BigInt writer,
    required BigInt authority,
    required bool reusedWriter,
  }) async {
    abandons++;
    expect(hostHandle, BigInt.from(2));
    expect(sessionHandle, BigInt.one);
    expect(epoch, BigInt.one);
    expect(authority, BigInt.from(23));
    expect(reusedWriter, reused);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dev.keeplune/core');
  const session = BridgeUnlockState(
    host: 2,
    handle: 1,
    epoch: 1,
    editable: true,
    selection: 'synthetic',
  );
  late AuthorizationApi api;
  late bool current, cancel, adopt, failComplete, failCancel, grantOnly;
  late List<String> nativeCalls;
  late Map<String, dynamic> scope;
  Future<void> Function()? duringPanel;
  setUp(() {
    api = AuthorizationApi();
    RustLib.dispose();
    RustLib.initMock(api: api);
    current = true;
    cancel = false;
    adopt = true;
    failComplete = false;
    failCancel = false;
    grantOnly = false;
    duringPanel = null;
    nativeCalls = [];
    scope = {
      'host': 2,
      'source': 3,
      'handle': 1,
      'epoch': 1,
      'registration': 4,
      'selection': 'synthetic',
      'ticket': 'opaque-ticket',
    };
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'selectVaultWriteScope':
              nativeCalls.add('select');
              expect(
                call.arguments,
                grantOnly
                    ? {'selection': 'synthetic'}
                    : {
                        'selection': 'synthetic',
                        'host': 2,
                        'handle': 1,
                        'epoch': 1,
                      },
              );
              await duringPanel?.call();
              return cancel
                  ? null
                  : grantOnly
                  ? {'selection': 'synthetic', 'grantOnly': true}
                  : scope;
            case 'adoptEditingAuthorization':
              nativeCalls.add('adopt');
              final args = call.arguments as Map;
              expect(args['registration'], 4);
              expect(args['ticket'], 'opaque-ticket');
              expect(args['host'], 2);
              expect(args['source'], 3);
              expect(args['handle'], 1);
              expect(args['epoch'], 1);
              expect(args['authority'], 23);
              expect(args['reusedWriter'], api.reused);
              expect(args.keys.toSet(), {
                'selection',
                'ticket',
                'registration',
                'host',
                'source',
                'handle',
                'epoch',
                'writer',
                'authority',
                'reusedWriter',
              });
              return adopt;
            case 'closeEditingAuthorizationScope':
              final args = call.arguments as Map;
              expect(args['registration'], 4);
              nativeCalls.add(args['complete'] == true ? 'complete' : 'cancel');
              if (args['complete'] == true ? failComplete : failCancel)
                throw PlatformException(
                  code: 'private',
                  message: 'private diagnostic',
                );
              return true;
            default:
              fail(
                'No legacy authorization/business or credentials on platform: ${call.method}',
              );
          }
        });
  });
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null),
  );
  Future<bool> authorize() => authorizeVaultEditing(
    access: const ChannelEditingAuthorizationAccess(channel),
    selection: 'synthetic',
    session: session,
    isCurrent: () => current,
  );
  Matcher code(String value) =>
      throwsA(isA<PlatformException>().having((e) => e.code, 'code', value));
  test('first bind confirms only after observer adoption and completes capability transfer', () async {
    expect(await authorize(), isTrue);
    expect(api.calls, 1);
    expect(api.confirms, 1);
    expect(api.abandons, 0);
    expect(nativeCalls, ['select', 'adopt', 'complete']);
    expect(api.reads, 2);
  });
  test('regrant preserves original authority and dirty revision rechecked by Rust after platform preparation', () async {
    scope['previousWriter'] = 21;
    scope['previousAuthority'] = 22;
    expect(await authorize(), isTrue);
    expect(api.previous, BigInt.from(22));
    expect(api.reused, isTrue);
    expect(api.reads, 2);
  });
  test('locked restoration grant selects only directory and never invents a session', () async {
    grantOnly = true;
    expect(
      await authorizeVaultEditing(
        access: const ChannelEditingAuthorizationAccess(channel),
        selection: 'synthetic',
        session: null,
        isCurrent: () => current,
      ),
      isTrue,
    );
    expect(api.reads + api.calls + api.confirms + api.abandons, 0);
    expect(nativeCalls, ['select']);
  });
  test('cancel does not dispatch a business command', () async {
    cancel = true;
    expect(await authorize(), isFalse);
    expect(api.calls, 0);
    expect(nativeCalls, ['select']);
  });
  test(
    'lock during panel closes this scope before any Rust business dispatch',
    () async {
      duringPanel = () async {
        current = false;
      };
      await expectLater(authorize(), code('core_4'));
      expect(api.calls, 0);
      expect(nativeCalls, ['select', 'cancel']);
    },
  );
  test('Rust revocation takes precedence over a late panel failure', () async {
    duringPanel = () async {
      current = false;
      throw PlatformException(code: 'private');
    };
    await expectLater(authorize(), code('core_4'));
    expect(api.calls, 0);
    expect(nativeCalls, ['select']);
  });
  test(
    'partial previous cookie refuses rather than binding another writer',
    () async {
      scope['previousWriter'] = 21;
      await expectLater(authorize(), code('core_4'));
      expect(api.calls, 0);
      expect(nativeCalls, ['select', 'cancel']);
    },
  );
  test('unconfirmed withdrawal of a malformed scope reports uncertainty', () async {
    scope['epoch'] = 99;
    failCancel = true;
    await expectLater(authorize(), code('core_15'));
    expect(api.calls, 0);
    expect(nativeCalls, ['select', 'cancel']);
  });
  test('lost successful DTO closes registration-owned result without guessing a writer', () async {
    api.fail = PlatformException(
      code: 'private',
      message: 'private diagnostic',
    );
    await expectLater(authorize(), code('core_15'));
    expect(api.abandons, 0);
    expect(api.confirms, 0);
    expect(nativeCalls, ['select', 'cancel']);
  });
  test('failed observer installation abandons exact returned authority before closing', () async {
    adopt = false;
    await expectLater(authorize(), code('core_4'));
    expect(api.abandons, 1);
    expect(api.confirms, 0);
    expect(nativeCalls, ['select', 'adopt', 'cancel']);
  });
  test('lost confirmation ACK explicitly abandons known receipt', () async {
    api.confirmFail = StateError('synthetic transport');
    await expectLater(authorize(), code('core_15'));
    expect(api.confirms, 1);
    expect(api.abandons, 1);
    expect(nativeCalls, ['select', 'adopt', 'cancel']);
  });
  test('late scope finalization failure does not return granted', () async {
    failComplete = true;
    await expectLater(authorize(), code('core_15'));
    expect(api.abandons, 1);
    expect(nativeCalls, ['select', 'adopt', 'complete', 'cancel']);
  });
  test(
    'late receipt after source revocation abandons before observer adoption',
    () async {
      api.during = () async {
        current = false;
      };
      await expectLater(authorize(), code('core_4'));
      expect(api.abandons, 1);
      expect(nativeCalls, ['select', 'cancel']);
    },
  );
  test(
    'forged receipt never targets another writer for explicit abandon',
    () async {
      api.receipt = frb.BridgeEditingAuthorization(
        host: BigInt.from(99),
        source: BigInt.from(3),
        registration: BigInt.from(4),
        sessionHandle: BigInt.one,
        epoch: BigInt.one,
        writer: BigInt.from(17),
        authority: BigInt.from(23),
        revision: BigInt.from(7),
        savedRevision: BigInt.from(6),
        sourceEpoch: BigInt.from(2),
        reusedWriter: false,
      );
      await expectLater(authorize(), code('core_15'));
      expect(api.abandons, 0);
      expect(nativeCalls, ['select', 'cancel']);
    },
  );
  test('revoked observer cannot transfer ownership', () async {
    api.confirmFail = frb.BridgeEditingAuthorizationError.staleEpoch;
    await expectLater(authorize(), code('core_4'));
    expect(api.abandons, 1);
    expect(nativeCalls, ['select', 'adopt', 'cancel']);
  });
  test(
    'version conflict retains the fixed revision and does not retry',
    () async {
      api.fail = frb.BridgeEditingAuthorizationError.conflict;
      await expectLater(authorize(), code('core_10'));
      expect(api.calls, 1);
      expect(api.abandons, 0);
      expect(nativeCalls, ['select', 'cancel']);
    },
  );
}
