import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/platform/safe_write_access.dart';
import 'package:keeplune/bridge/editing_state.dart';
import 'package:keeplune/bridge/structural_undo.dart';
import 'package:keeplune/bridge/mutations.dart';
import 'package:keeplune/src/rust/api.dart' as frb;
import 'package:keeplune/src/rust/frb_generated.dart';

import 'flutter_test_config.dart';

const macosSafeWriteAccess = MacosSafeWriteAccess(
  MethodChannel('dev.keeplune/core'),
);

frb.BridgeSafeSavePolicy readPolicy() => const frb.BridgeSafeSavePolicy(
  automaticEnabled: false,
  retentionLimit: 6,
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
  binding: BigInt.from(17),
  scope: frb.BridgeSafeSaveRequest(hostHandle: BigInt.two, writer: BigInt.from(17), sessionHandle: BigInt.one, epoch: BigInt.from(epoch), registration: BigInt.from(23)),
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
  int executions = 0, queries = 0;
  frb.BridgeSaveError? failure;
  void Function()? completing;
  @override
  Future<frb.BridgeStructuralHistory> crateApiQueryStructuralHistory({
    required frb.BridgeSafeSaveRequest request,
  }) async {
    queries++;
    expect(request.registration, BigInt.from(23));
    return state;
  }

  @override
  Future<frb.BridgeSaveState> crateApiExecuteStructuralHistory({
    required frb.BridgeSafeSaveRequest request,
    required frb.BridgeStructuralHistory expected,
    required frb.BridgeStructuralHistoryDirection direction,
    required frb.BridgeSafeSavePolicy policy,
  }) async {
    executions++;
    expect(request.hostHandle, BigInt.from(2));
    expect(request.writer, BigInt.from(17));
    expect(request.sessionHandle, BigInt.one);
    expect(request.epoch, BigInt.one);
    expect(request.registration, BigInt.from(23));
    expect(expected.revision, BigInt.from(7));
    expect(expected.cursor, BigInt.from(9));
    expect(direction, frb.BridgeStructuralHistoryDirection.undo);
    expect(policy.automaticEnabled, false);
    expect(policy.retentionLimit, 6);
    if (failure != null) throw failure!;
    completing?.call();
    return frb.BridgeSaveState(
          epoch: BigInt.one,
          revision: BigInt.from(8),
          savedRevision: BigInt.from(7),
          phase: frb.BridgeSavePhase.dirty,
        );
  }
}

class _UndoAccess implements SafeWriteAccess {
  _UndoAccess({this.failedClosures = 0});

  final int failedClosures;
  int opens = 0, closes = 0;

  @override
  Future<SafeWriteScope> scope(BridgeUnlockState session) {
    opens++;
    return macosSafeWriteAccess.scope(session);
  }

  @override
  Future<void> close(BridgeUnlockState session) async {
    if (++closes <= failedClosures) throw PlatformException(code: 'file_access');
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
          if (call.method == 'writeStatus') return null;
          if (call.method == 'editingState') {
            return {'revision': 7, 'authorized': true};
          }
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
  Future<int> execute(frb.BridgeStructuralHistory expected) async {
    final state = await submitWorkspaceMutation(
      session,
      frb.BridgeWorkspaceMutation(
        structural: frb.BridgeStructuralHistoryMutation(
          expected: expected,
          direction: frb.BridgeStructuralHistoryDirection.undo,
        ),
      ),
      access: () => macosSafeWriteAccess,
      readPolicy: readPolicy,
      isCurrent: () => current,
    );
    return state.revision.toInt();
  }

  test('query returns bounded safe availability and execute binds exact cursor/revision', () async {
    final value = await readStructuralHistory(
      session,
      access: macosSafeWriteAccess,
      isCurrent: () => current,
    );
    expect(value.undoCount, 1);
    expect(structuralActionTitle(value.undoKind), '移动条目');
    expect(
      await execute(value),
      8,
    );
    expect(api.executions, 1);
  });
  test('uncertain Rust receipt is surfaced without replay', () async {
    api.failure = frb.BridgeSaveError.commitUncertain;
    await expectLater(
      execute(history()),
      throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'core_15')),
    );
    expect(api.executions, 1);
  });
  test('structural read retries the exact previous scope before borrowing another', () async {
    final previous = _UndoAccess(failedClosures: 2);
    final next = _UndoAccess();
    Future<frb.BridgeStructuralHistory> read(SafeWriteAccess access) =>
        readStructuralHistory(session, access: access, isCurrent: () => current);
    final unavailable = throwsA(
      isA<PlatformException>().having((error) => error.code, 'code', 'core_13'),
    );

    await expectLater(read(previous), unavailable);
    await expectLater(read(next), unavailable);
    expect(api.queries, 1);
    expect(next.opens, 0);
    expect(next.closes, 0);

    expect((await read(next)).undoCount, 1);
    expect(previous.closes, 3);
    expect(next.opens, 1);
    expect(next.closes, 1);
  });
  test('lock during execute rejects late result', () async {
    api.completing = () => current = false;
    await expectLater(
      execute(history()),
      throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'core_4')),
    );
  });
  test('conflict maps stable error without retry', () async {
    api.failure = frb.BridgeSaveError.conflict;
    await expectLater(
      execute(history()),
      throwsA(
        isA<PlatformException>().having((e) => e.code, 'code', 'core_10'),
      ),
    );
    expect(api.executions, 1);
  });
}
