import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/platform/safe_write_access.dart';
import 'package:keeplune/bridge/editing_state.dart';
import 'package:keeplune/bridge/master_password.dart';
import 'package:keeplune/src/rust/api.dart' as frb;
import 'package:keeplune/src/rust/frb_generated.dart';

import 'flutter_test_config.dart';

final macosSafeWriteAccess = MacosSafeWriteAccess(
  const MethodChannel('dev.keeplune/core'),
  () async => const frb.BridgeSafeSavePolicy(
    automaticEnabled: false,
    retentionLimit: 6,
  ),
);

frb.BridgeSaveState state({
  int epoch = 1,
  int revision = 7,
  int saved = 7,
  frb.BridgeSavePhase phase = frb.BridgeSavePhase.clean,
}) => frb.BridgeSaveState(
  epoch: BigInt.from(epoch),
  revision: BigInt.from(revision),
  savedRevision: BigInt.from(saved),
  phase: phase,
);

class PasswordApi extends SyntheticRustApi {
  int calls = 0, reads = 0;
  frb.BridgeSaveState? response, queryResponse;
  frb.BridgeSaveError? failure;
  bool transportFailure = false;
  void Function()? completing;
  @override
  Future<frb.BridgeSaveState> crateApiQuerySaveState({
    required frb.BridgeSafeSaveRequest request,
  }) async {
    reads++;
    expectSync(request.registration, BigInt.from(23));
    return queryResponse ?? state();
  }

  @override
  Future<frb.BridgeSaveState> crateApiChangeMasterPassword({
    required frb.BridgeSafeSaveRequest request,
    required BigInt expectedRevision,
    required String newPassword,
    required frb.BridgeSafeSavePolicy policy,
  }) async {
    calls++;
    expectSync(request.hostHandle, BigInt.from(2));
    expectSync(request.writer, BigInt.from(17));
    expectSync(request.sessionHandle, BigInt.one);
    expectSync(request.epoch, BigInt.one);
    expectSync(request.registration, BigInt.from(23));
    expectSync(expectedRevision, BigInt.from(7));
    expectSync(newPassword == 'synthetic credential only', true);
    expectSync(policy.automaticEnabled, false);
    expectSync(policy.retentionLimit, 6);
    if (failure != null) throw failure!;
    if (transportFailure) throw StateError('PRIVATE_DIAGNOSTIC');
    completing?.call();
    return response ??
        state(revision: 8, saved: 7, phase: frb.BridgeSavePhase.dirty);
  }
}

const session = BridgeUnlockState(
  host: 2,
  handle: 1,
  epoch: 1,
  editable: true,
  selection: 'synthetic',
);
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dev.keeplune/core');
  late PasswordApi api;
  late bool current;
  setUp(() {
    RustLib.dispose();
    api = PasswordApi();
    RustLib.initMock(api: api);
    current = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          // Platform is asked for scope identity only: never a password command.
          expectSync(call.method, 'saveScopeIdentity');
          expectSync(call.arguments, {'handle': 1, 'epoch': 1});
          return {
            'host': 2,
            'writer': 17,
            'handle': 1,
            'epoch': 1,
            'registration': 23,
          };
        });
  });
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null),
  );
  Future<int> stage() => changeMasterPasswordCandidate(
    session,
    state(),
    'synthetic credential only',
    access: macosSafeWriteAccess,
    isCurrent: () => current,
  );
  test('typed query and password command bind full identity, policy and observed revision', () async {
    expect(
      (await readSaveState(session, access: macosSafeWriteAccess, isCurrent: () => current)).revision,
      BigInt.from(7),
    );
    expect(await stage(), 8);
    expect(api.reads, 1);
    expect(api.calls, 1);
  });
  for (final value in [state(epoch: 2), state(revision: -1), state(saved: 8)]) {
    test('invalid initial state is never accepted ${value.hashCode}', () async {
      api.queryResponse = value;
      await expectLater(
        readSaveState(session, access: macosSafeWriteAccess, isCurrent: () => current),
        throwsA(isA<PlatformException>()),
      );
      expect(api.calls, 0);
    });
  }
  for (final password in ['', List.filled(2049, '密').join()]) {
    test(
      'empty or oversized UTF8 password rejected without transport ${password.isEmpty}',
      () async {
        await expectLater(
          changeMasterPasswordCandidate(
            session,
            state(),
            password,
            access: macosSafeWriteAccess,
            isCurrent: () => current,
          ),
          throwsA(
            isA<PlatformException>().having(
              (e) => e.code,
              'code',
              'master_password_required',
            ),
          ),
        );
        expect(api.calls, 0);
      },
    );
  }
  test('an already dirty candidate cannot be silently rekeyed', () async {
    await expectLater(
      changeMasterPasswordCandidate(
        session,
        state(revision: 8, saved: 7, phase: frb.BridgeSavePhase.dirty),
        'synthetic credential only',
        access: macosSafeWriteAccess,
        isCurrent: () => current,
      ),
      throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'dirty')),
    );
    expect(api.calls, 0);
  });
  for (final value in [
    state(epoch: 2, revision: 8),
    state(revision: 9, saved: 7, phase: frb.BridgeSavePhase.dirty),
    state(revision: 8, saved: 6, phase: frb.BridgeSavePhase.dirty),
    state(revision: 8, saved: 7),
  ]) {
    test(
      'invalid acceptance proof cannot issue a save receipt ${value.hashCode}',
      () async {
        api.response = value;
        await expectLater(
          stage(),
          throwsA(
            isA<PlatformException>().having(
              (e) => e.code,
              'code',
              'credential_unconfirmed',
            ),
          ),
        );
        expect(api.calls, 1);
      },
    );
  }
  test('backup rejection is stable and does not retry mutation', () async {
    api.failure = frb.BridgeSaveError.backupFailed;
    await expectLater(
      stage(),
      throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'backup')),
    );
    expect(api.calls, 1);
  });
  test(
    'lost stage result is unconfirmed, not a license to submit again',
    () async {
      api.transportFailure = true;
      await expectLater(
        stage(),
        throwsA(
          isA<PlatformException>().having(
            (e) => e.code,
            'code',
            'credential_unconfirmed',
          ),
        ),
      );
      expect(api.calls, 1);
    },
  );
  test('lock revokes an accepted but late password result', () async {
    api.completing = () => current = false;
    await expectLater(
      stage(),
      throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'core_4')),
    );
    expect(api.calls, 1);
  });
}
