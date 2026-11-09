import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/platform/safe_write_access.dart';
import 'package:keeplune/bridge/editing_state.dart';
import 'package:keeplune/bridge/structural_undo.dart';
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

frb.BridgeStructuralHistory history({
  int epoch = 1,
  int revision = 7,
  int saved = 7,
  int cursor = 9,
  bool pending = false,
  frb.BridgeStructuralHistoryBlocked blocked =
      frb.BridgeStructuralHistoryBlocked.none,
}) => frb.BridgeStructuralHistory(
  epoch: BigInt.from(epoch),
  revision: BigInt.from(revision),
  savedRevision: BigInt.from(saved),
  cursor: BigInt.from(cursor),
  canUndo: true,
  canRedo: false,
  pending: pending,
  undoKind: frb.BridgeStructuralActionKind.entryMove,
  redoKind: null,
  undoCount: 1,
  redoCount: 0,
  blocked: blocked,
);

class UndoApi extends SyntheticRustApi {
  late frb.BridgeStructuralHistory state = history();
  int executions = 0;
  frb.BridgeSaveState? response;
  frb.BridgeSaveError? failure;
  void Function()? completing;
  @override
  Future<frb.BridgeStructuralHistory> crateApiQueryStructuralHistory({
    required frb.BridgeSafeSaveRequest request,
  }) async {
    expect(request.registration, BigInt.from(23));
    return state;
  }

  @override
  Future<frb.BridgeSaveState> crateApiExecuteStructuralHistory({
    required frb.BridgeSafeSaveRequest request,
    required BigInt expectedRevision,
    required BigInt cursor,
    required frb.BridgeStructuralHistoryDirection direction,
    required frb.BridgeSafeSavePolicy policy,
  }) async {
    executions++;
    expect(request.hostHandle, BigInt.from(2));
    expect(request.writer, BigInt.from(17));
    expect(request.sessionHandle, BigInt.one);
    expect(request.epoch, BigInt.one);
    expect(request.registration, BigInt.from(23));
    expect(expectedRevision, BigInt.from(7));
    expect(cursor, BigInt.from(9));
    expect(direction, frb.BridgeStructuralHistoryDirection.undo);
    expect(policy.automaticEnabled, false);
    expect(policy.retentionLimit, 6);
    if (failure != null) throw failure!;
    completing?.call();
    return response ??
        frb.BridgeSaveState(
          epoch: BigInt.one,
          revision: BigInt.from(8),
          savedRevision: BigInt.from(7),
          phase: frb.BridgeSavePhase.dirty,
        );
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
  late UndoApi api;
  late bool current;
  setUp(() {
    RustLib.dispose();
    api = UndoApi();
    RustLib.initMock(api: api);
    current = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'saveScopeIdentity');
          expect(call.arguments, {'handle': 1, 'epoch': 1});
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
  test('query returns bounded safe availability and execute binds exact cursor/revision', () async {
    final value = await readStructuralHistory(
      session,
      access: macosSafeWriteAccess,
      isCurrent: () => current,
    );
    expect(value.undoCount, 1);
    expect(structuralActionTitle(value.undoKind), '移动条目');
    expect(
      await executeStructuralHistory(
        session,
        value,
        frb.BridgeStructuralHistoryDirection.undo,
        access: macosSafeWriteAccess,
        isCurrent: () => current,
      ),
      8,
    );
    expect(api.executions, 1);
  });
  for (final state in [
    history(epoch: 2),
    history(cursor: -1),
    history(saved: 8),
    history(revision: -1),
  ]) {
    test('invalid query proof rejected ${state.hashCode}', () async {
      api.state = state;
      await expectLater(
        readStructuralHistory(session, access: macosSafeWriteAccess, isCurrent: () => current),
        throwsA(isA<PlatformException>()),
      );
    });
  }
  for (final blocked in [
    frb.BridgeStructuralHistoryBlocked.unsavedChanges,
    frb.BridgeStructuralHistoryBlocked.commitUncertain,
  ]) {
    test('blocked $blocked never executes an inverse', () async {
      await expectLater(
        executeStructuralHistory(
          session,
          history(blocked: blocked),
          frb.BridgeStructuralHistoryDirection.undo,
          access: macosSafeWriteAccess,
          isCurrent: () => current,
        ),
        throwsA(isA<PlatformException>()),
      );
      expect(api.executions, 0);
    });
  }
  test('staged operation cannot execute again', () async {
    await expectLater(
      executeStructuralHistory(
        session,
        history(pending: true),
        frb.BridgeStructuralHistoryDirection.undo,
        access: macosSafeWriteAccess,
        isCurrent: () => current,
      ),
      throwsA(isA<PlatformException>()),
    );
    expect(api.executions, 0);
  });
  test('foreign revision cannot acknowledge this inverse', () async {
    api.response = frb.BridgeSaveState(
      epoch: BigInt.one,
      revision: BigInt.from(9),
      savedRevision: BigInt.from(7),
      phase: frb.BridgeSavePhase.dirty,
    );
    await expectLater(
      executeStructuralHistory(
        session,
        history(),
        frb.BridgeStructuralHistoryDirection.undo,
        access: macosSafeWriteAccess,
        isCurrent: () => current,
      ),
      throwsA(
        isA<PlatformException>().having(
          (e) => e.code,
          'code',
          'undo_unconfirmed',
        ),
      ),
    );
  });
  test('lock during execute rejects late result', () async {
    api.completing = () => current = false;
    await expectLater(
      executeStructuralHistory(
        session,
        history(),
        frb.BridgeStructuralHistoryDirection.undo,
        access: macosSafeWriteAccess,
        isCurrent: () => current,
      ),
      throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'core_4')),
    );
  });
  test('conflict maps stable error without retry', () async {
    api.failure = frb.BridgeSaveError.conflict;
    await expectLater(
      executeStructuralHistory(
        session,
        history(),
        frb.BridgeStructuralHistoryDirection.undo,
        access: macosSafeWriteAccess,
        isCurrent: () => current,
      ),
      throwsA(
        isA<PlatformException>().having((e) => e.code, 'code', 'core_10'),
      ),
    );
    expect(api.executions, 1);
  });
}
