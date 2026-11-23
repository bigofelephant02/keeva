import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/bridge/recovery_state.dart';
import 'package:keeplune/platform/recovery_directory_access.dart';
import 'package:keeplune/src/rust/api.dart' as frb;
import 'package:keeplune/src/rust/frb_generated.dart';

import 'flutter_test_config.dart';

class RecoveryStateApi extends SyntheticRustApi {
  int calls = 0;
  Object? error;
  Future<void> Function()? during;
  frb.BridgeRecoveryState? result;
  frb.BridgeRecoveryDisposition disposition =
      frb.BridgeRecoveryDisposition.none;
  @override
  Future<frb.BridgeRecoveryState> crateApiQueryRecoveryState({
    required BigInt hostHandle,
    required BigInt sourceHandle,
    required BigInt registration,
  }) async {
    calls++;
    expect(hostHandle, BigInt.from(2));
    expect(sourceHandle, BigInt.from(3));
    expect(registration, BigInt.from(4));
    await during?.call();
    if (error != null) throw error!;
    return result ??
        frb.BridgeRecoveryState(
          host: hostHandle,
          source: sourceHandle,
          registration: registration,
          sourceEpoch: BigInt.one,
          disposition: disposition,
        );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dev.keeplune/core');
  late RecoveryStateApi api;
  late bool current, unavailable;
  late Map<String, dynamic> scope;
  late List<int> closed;
  Future<void> Function()? duringPrepare;
  Object? prepareError;
  bool malformed = false;
  setUp(() {
    api = RecoveryStateApi();
    RustLib.dispose();
    RustLib.initMock(api: api);
    current = true;
    unavailable = false;
    duringPrepare = null;
    prepareError = null;
    malformed = false;
    closed = [];
    scope = {
      'host': 2,
      'source': 3,
      'registration': 4,
      'selection': 'synthetic',
    };
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'refreshRecoverySource') return true;
          if (call.method == 'prepareRecoveryReadScope') {
            expect(call.arguments, {'selection': 'synthetic'});
            await duringPrepare?.call();
            if (prepareError != null) throw prepareError!;
            if (malformed) return 'invalid scope';
            return unavailable ? null : scope;
          }
          if (call.method == 'closeRecoveryReadScope') {
            closed.add((call.arguments as Map)['registration'] as int);
            return true;
          }
          fail('Unexpected product platform business call: ${call.method}');
        });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    RustLib.dispose();
    RustLib.initMock(api: SyntheticRustApi());
  });
  Future<VaultRecoveryStatus> read() =>
      readRecoveryState(
        selection: 'synthetic',
        access: const ChannelRecoveryDirectoryAccess(channel).borrowRead,
        isCurrent: () => current,
      );
  test('source access loss keeps the reselect error before recovery lookup', () async {
    prepareError = PlatformException(
      code: 'file_access',
      message: '无法访问文件，请重新选择',
      details: const {'canReselect': true},
    );
    await expectLater(
      read(),
      throwsA(isA<PlatformException>()
          .having((error) => error.code, 'code', 'file_access')
          .having((error) => error.details, 'details', {'canReselect': true})),
    );
    expect(api.calls, 0);
    expect(closed, isEmpty);
  });
  for (final revoke in [false, true]) {
    test('failed cleanup cannot turn a saved record into ordinary unlock: revoke=$revoke', () async {
      api.disposition = frb.BridgeRecoveryDisposition.alreadySaved;
      await read();
      final result = retireSavedRecoveryForUnlock(
        selection: 'synthetic',
        access: RecoveryDirectoryAccess.prepared((selection) async {
          expect(selection, 'synthetic');
          expect(closed, [4]);
          if (revoke) current = false;
          throw PlatformException(code: 'cleanup_failed');
        }),
        isCurrent: () => current,
      );
      await expectLater(
        result,
        throwsA(isA<PlatformException>().having(
          (error) => error.code,
          'code',
          revoke ? 'core_4' : 'recovery_unavailable',
        )),
      );
    });
  }
  test('revoked recovery request keeps the Rust stale result', () async {
    final result = retireSavedRecoveryForUnlock(
      selection: 'synthetic',
      access: RecoveryDirectoryAccess.prepared((selection) async {
        current = false;
        throw UnimplementedError('synthetic directory access');
      }),
      isCurrent: () => current,
    );
    await expectLater(
      result,
      throwsA(isA<PlatformException>().having(
        (error) => error.code,
        'code',
        'core_4',
      )),
    );
  });
  for (final (disposition, expected) in [
    (frb.BridgeRecoveryDisposition.none, VaultRecoveryStatus.none),
    (frb.BridgeRecoveryDisposition.unsaved, VaultRecoveryStatus.unsaved),
    (frb.BridgeRecoveryDisposition.alreadySaved, VaultRecoveryStatus.alreadySaved),
    (frb.BridgeRecoveryDisposition.conflict, VaultRecoveryStatus.conflict),
  ]) {
    test(
      'typed recovery disposition $disposition is scoped and closed',
      () async {
        api.disposition = disposition;
        expect(await read(), expected);
        expect(api.calls, 1);
        expect(closed, [4]);
      },
    );
  }
  test('unregistered recovery provider fails explicitly', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await expectLater(read(), throwsA(isA<UnimplementedError>()));
    expect(api.calls, 0);
    expect(closed, isEmpty);
  });

  test('missing private scope blocks inspection without dispatching a Rust query', () async {
    unavailable = true;
    await expectLater(read(), throwsA(isA<PlatformException>()));
    expect(api.calls, 0);
    expect(closed, isEmpty);
  });
  for (final badShape in [false, true]) {
    test(
      'platform ${badShape ? 'malformed scope' : 'failure'} blocks inspection safely',
      () async {
        malformed = badShape;
        if (!badShape)
          prepareError = PlatformException(
            code: 'file',
            message: 'private file path',
          );
        await expectLater(
          read(),
          throwsA(
            isA<PlatformException>().having(
              (e) => e.code,
              'code',
              'recovery_unavailable',
            ),
          ),
        );
        expect(api.calls, 0);
        expect(closed, isEmpty);
      },
    );
  }
  test('source changes during preparation close exact registration', () async {
    duringPrepare = () async {
      current = false;
    };
    await expectLater(
      read(),
      throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'core_4')),
    );
    expect(api.calls, 0);
    expect(closed, [4]);
  });
  test('lock while returning a document lease discards its recovery result', () async {
    var releases = 0;
    await expectLater(
      readRecoveryState(
        selection: 'synthetic',
        access: RecoveryDirectoryAccess.prepared((selection) async => RecoveryDirectoryLease(
          selection: selection,
          host: BigInt.two,
          source: BigInt.from(3),
          registration: BigInt.from(4),
          release: () async {
            releases++;
            current = false;
          },
        )),
        isCurrent: () => current,
      ),
      throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'core_4')),
    );
    expect(api.calls, 1);
    expect(releases, 1);
  });

  test('foreign selection is not queried', () async {
    scope['selection'] = 'new-selection';
    await expectLater(read(), throwsA(isA<PlatformException>()));
    expect(api.calls, 0);
    expect(closed, [4]);
  });
  test('late typed result after lock is not accepted', () async {
    api.during = () async {
      current = false;
    };
    await expectLater(
      read(),
      throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'core_4')),
    );
    expect(closed, [4]);
  });
  for (final error in [
    frb.BridgeRecoveryStateError.storageUnavailable,
    frb.BridgeRecoveryStateError.recoveryRequired,
    StateError('private transport detail'),
  ]) {
    test('inspection failure $error cannot become no record', () async {
      api.error = error;
      await expectLater(
        read(),
        throwsA(
          isA<PlatformException>().having(
            (e) => e.code,
            'code',
            'recovery_unavailable',
          ),
        ),
      );
      expect(closed, [4]);
    });
  }
  for (final field in ['host', 'source', 'registration', 'epoch']) {
    test('wrong typed $field receipt is refused', () async {
      api.result = frb.BridgeRecoveryState(
        host: BigInt.from(field == 'host' ? 9 : 2),
        source: BigInt.from(field == 'source' ? 9 : 3),
        registration: BigInt.from(field == 'registration' ? 9 : 4),
        sourceEpoch: field == 'epoch' ? BigInt.zero : BigInt.one,
        disposition: frb.BridgeRecoveryDisposition.none,
      );
      await expectLater(read(), throwsA(isA<PlatformException>()));
      expect(closed, [4]);
    });
  }
}
