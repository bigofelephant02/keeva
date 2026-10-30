import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/bridge/editing_state.dart';
import 'package:keeplune/bridge/safe_save.dart';
import 'package:keeplune/src/rust/api.dart' as frb;
import 'package:keeplune/src/rust/frb_generated.dart';

import 'flutter_test_config.dart';

class SaveApi extends SyntheticRustApi {
  int calls = 0, revisionReads = 0;
  BigInt? expected;
  frb.BridgeSaveError? failure;
  Future<frb.BridgeSaveState> Function()? complete;
  frb.BridgeSafeSavePolicy? policy;
  frb.BridgeSafeSaveRequest? request;
  @override
  Future<frb.BridgeVaultSettings> crateApiQueryVaultSettings({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
  }) async {
    revisionReads++;
    return frb.BridgeVaultSettings(epoch: epoch, revision: BigInt.from(4));
  }

  @override
  Future<frb.BridgeSaveState> crateApiSafeSave({
    required frb.BridgeSafeSaveRequest request,
    required frb.BridgeSafeSavePolicy policy,
    required BigInt expectedRevision,
  }) async {
    calls++;
    expected = expectedRevision;
    this.request = request;
    this.policy = policy;
    if (failure != null) throw failure!;
    return complete == null ? clean() : complete!();
  }
}

frb.BridgeSaveState clean({
  int epoch = 1,
  int revision = 4,
  int saved = 4,
  frb.BridgeSavePhase phase = frb.BridgeSavePhase.clean,
}) => frb.BridgeSaveState(
  epoch: BigInt.from(epoch),
  revision: BigInt.from(revision),
  savedRevision: BigInt.from(saved),
  phase: phase,
);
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
  late SaveApi api;
  late Map<String, dynamic> scope;
  late bool current;
  late int refreshed;
  late bool refreshFails;
  Future<void> Function()? scopeWait;
  setUp(() {
    api = SaveApi();
    RustLib.dispose();
    RustLib.initMock(api: api);
    current = true;
    refreshed = 0;
    refreshFails = false;
    scopeWait = null;
    scope = {
      'host': 2,
      'writer': 17,
      'handle': 1,
      'epoch': 1,
      'registration': 23,
      'backupEnabled': false,
      'backupLimit': 6,
    };
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'saveScopeIdentity') {
            expect(call.arguments, {'handle': 1, 'epoch': 1});
            await scopeWait?.call();
            return scope;
          }
          if (call.method == 'refreshSavedLocation') {
            refreshed++;
            expect(call.arguments, {'handle': 1, 'epoch': 1, 'revision': 4});
            if (refreshFails)
              throw PlatformException(
                code: 'private',
                message: 'private diagnostic',
              );
            return true;
          }
          fail('No legacy save fallback: ${call.method}');
        });
  });
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null),
  );
  Future<frb.BridgeSaveState> save() =>
      safeSaveVault(session, isCurrent: () => current);
  test(
    'exact capability and configured backup policy reach typed Rust',
    () async {
      await save();
      expect(api.calls, 1);
      expect(api.request!.hostHandle, BigInt.from(2));
      expect(api.request!.writer, BigInt.from(17));
      expect(api.request!.registration, BigInt.from(23));
      expect(api.policy!.automaticEnabled, false);
      expect(api.policy!.retentionLimit, 6);
      expect(refreshed, 1);
    },
  );
  for (final key in [
    'host',
    'writer',
    'handle',
    'epoch',
    'registration',
    'backupEnabled',
    'backupLimit',
  ]) {
    test('missing $key rejects before write', () async {
      scope.remove(key);
      await expectLater(
        save(),
        throwsA(
          isA<PlatformException>().having(
            (e) => e.code,
            'code',
            'save_scope_invalid',
          ),
        ),
      );
      expect(api.calls, 0);
    });
  }
  for (final pair in [
    ('host', 3),
    ('handle', 2),
    ('epoch', 2),
    ('writer', 0),
    ('registration', -1),
    ('backupLimit', 0),
    ('backupLimit', 0x100000000),
  ]) {
    test('invalid scope ${pair.$1} ${pair.$2} rejects', () async {
      scope[pair.$1] = pair.$2;
      await expectLater(save(), throwsA(isA<PlatformException>()));
      expect(api.calls, 0);
    });
  }
  test('revoked while native scope is pending never writes', () async {
    scopeWait = () async {
      current = false;
    };
    await expectLater(
      save(),
      throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'core_4')),
    );
    expect(api.calls, 0);
  });
  for (final state in [
    clean(epoch: 2),
    clean(revision: 5),
    clean(phase: frb.BridgeSavePhase.uncertain),
    clean(revision: -1, saved: -1),
  ]) {
    test(
      'invalid commit proof cannot report success ${state.hashCode}',
      () async {
        api.complete = () async => state;
        await expectLater(
          save(),
          throwsA(
            isA<PlatformException>().having(
              (e) => e.code,
              'code',
              'save_unconfirmed',
            ),
          ),
        );
        expect(refreshed, 0);
      },
    );
  }
  for (final pair in [
    (frb.BridgeSaveError.backupFailed, 'backup'),
    (frb.BridgeSaveError.commitUncertain, 'core_15'),
    (frb.BridgeSaveError.conflict, 'core_10'),
    (frb.BridgeSaveError.storageUnavailable, 'core_13'),
  ]) {
    test('stable ${pair.$1.name} error without retry', () async {
      api.failure = pair.$1;
      await expectLater(
        save(),
        throwsA(
          isA<PlatformException>().having((e) => e.code, 'code', pair.$2),
        ),
      );
      expect(api.calls, 1);
      expect(refreshed, 0);
    });
  }
  test(
    'optional refresh failure does not undo confirmed persistence',
    () async {
      refreshFails = true;
      expect((await save()).phase, frb.BridgeSavePhase.clean);
      expect(api.calls, 1);
    },
  );
  test('revocation during commit suppresses metadata refresh', () async {
    api.complete = () async {
      current = false;
      return clean();
    };
    await expectLater(
      save(),
      throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'core_4')),
    );
    expect(refreshed, 0);
  });
  test('captured revision never queries a newer candidate', () async {
    await safeSaveVault(session, expectedRevision: 4, isCurrent: () => current);
    expect(api.expected, BigInt.from(4));
    expect(api.revisionReads, 0);
  });
  test(
    'captured revision cannot acknowledge another committed candidate',
    () async {
      await expectLater(
        safeSaveVault(session, expectedRevision: 3, isCurrent: () => current),
        throwsA(
          isA<PlatformException>().having(
            (e) => e.code,
            'code',
            'save_unconfirmed',
          ),
        ),
      );
      expect(api.expected, BigInt.from(3));
      expect(api.revisionReads, 0);
      expect(refreshed, 0);
    },
  );
}
