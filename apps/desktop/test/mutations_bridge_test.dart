import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/platform/safe_write_access.dart';
import 'package:keeplune/bridge/editing_state.dart';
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

class MutationApi extends SyntheticRustApi {
  int calls = 0, reads = 0;
  String? endpoint;
  Object? payload;
  BigInt? expected;
  frb.BridgeSafeSaveRequest? request;
  frb.BridgeSafeSavePolicy? policy;
  frb.BridgeSaveError? failure;
  void Function()? completing;
  @override
  Future<frb.BridgeVaultSettings> crateApiQueryVaultSettings({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
  }) async {
    reads++;
    expect(hostHandle, BigInt.from(2));
    expect(sessionHandle, BigInt.one);
    expect(epoch, BigInt.one);
    return frb.BridgeVaultSettings(epoch: epoch, revision: BigInt.from(9));
  }

  Future<frb.BridgeSaveState> stage(
    String method,
    frb.BridgeSafeSaveRequest identity,
    BigInt revision,
    Object? value,
    frb.BridgeSafeSavePolicy backup,
  ) async {
    calls++;
    endpoint = method;
    request = identity;
    expected = revision;
    payload = value;
    policy = backup;
    if (failure != null) throw failure!;
    completing?.call();
    return frb.BridgeSaveState(
          epoch: identity.epoch,
          revision: revision + BigInt.one,
          savedRevision: BigInt.zero,
          phase: frb.BridgeSavePhase.dirty,
        );
  }

  @override
  Future<frb.BridgeSaveState> crateApiMutateEntries({
    required frb.BridgeSafeSaveRequest request,
    required BigInt expectedRevision,
    required List<frb.BridgeEntryMutation> operations,
    required frb.BridgeSafeSavePolicy policy,
  }) => stage('entries', request, expectedRevision, operations, policy);
  @override
  Future<frb.BridgeSaveState> crateApiMutateGroup({
    required frb.BridgeSafeSaveRequest request,
    required BigInt expectedRevision,
    required frb.BridgeGroupMutation mutation,
    required frb.BridgeSafeSavePolicy policy,
  }) => stage('group', request, expectedRevision, mutation, policy);
  @override
  Future<frb.BridgeSaveState> crateApiMutateMetadata({
    required frb.BridgeSafeSaveRequest request,
    required BigInt expectedRevision,
    required frb.BridgeVaultMetadataMutation mutation,
    required frb.BridgeSafeSavePolicy policy,
  }) => stage('metadata', request, expectedRevision, mutation, policy);
  @override
  Future<frb.BridgeSaveState> crateApiMutateEntryContent({
    required frb.BridgeSafeSaveRequest request,
    required BigInt expectedRevision,
    required frb.BridgeEntryContentMutation mutation,
    required frb.BridgeSafeSavePolicy policy,
  }) => stage('content', request, expectedRevision, mutation, policy);
  @override
  Future<frb.BridgeSaveState> crateApiEmptyRecycleBin({
    required frb.BridgeSafeSaveRequest request,
    required BigInt expectedRevision,
    required frb.BridgeSafeSavePolicy policy,
  }) => stage('empty', request, expectedRevision, null, policy);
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
  late MutationApi api;
  late bool current;
  late int revision;
  setUp(() {
    RustLib.dispose();
    api = MutationApi();
    RustLib.initMock(api: api);
    current = true;
    revision = 9;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'writeStatus') return null;
          if (call.method == 'editingState') {
            return {'revision': revision, 'authorized': true};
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
  Future<frb.BridgeSaveState> mutateEntries(List<frb.BridgeEntryMutation> operations) =>
      submitWorkspaceMutation(
        session,
        frb.BridgeWorkspaceMutation(entries: operations),
        access: () => macosSafeWriteAccess,
        readPolicy: readPolicy,
        expectedRevision: 9,
        isCurrent: () => current,
      );
  for (final kind in frb.BridgeEntryMutationKind.values) {
    test('typed entry ${kind.name} preserves payload and exact scope', () async {
      final entry = frb.BridgeEntryMutation(
        kind: kind,
        id: 'entry',
        targetGroup: kind == frb.BridgeEntryMutationKind.move ? 'target' : null,
        tags: switch (kind) {
          frb.BridgeEntryMutationKind.addTags ||
          frb.BridgeEntryMutationKind.removeTags => ['one', 'two'],
          _ => const [],
        },
      );
      final result = await mutateEntries([entry]);
      expect(result.phase, frb.BridgeSavePhase.dirty);
      expect(api.endpoint, 'entries');
      expect(api.expected, BigInt.from(9));
      expect(api.calls, 1);
      expect(api.request!.registration, BigInt.from(23));
      expect(api.policy!.automaticEnabled, false);
      expect(api.policy!.retentionLimit, 6);
      expect((api.payload as List<frb.BridgeEntryMutation>).single, same(entry));
    });
  }
  Future<frb.BridgeSaveState> mutateGroup(frb.BridgeGroupMutation mutation) =>
      submitWorkspaceMutation(
        session,
        frb.BridgeWorkspaceMutation(group: mutation),
        access: () => macosSafeWriteAccess,
        readPolicy: readPolicy,
        expectedRevision: 9,
        isCurrent: () => current,
      );
  for (final kind in frb.BridgeGroupMutationKind.values) {
    test('typed group ${kind.name}', () async {
      final mutation = frb.BridgeGroupMutation(
        kind: kind,
        id: kind == frb.BridgeGroupMutationKind.create ? null : 'group',
        parent: switch (kind) {
          frb.BridgeGroupMutationKind.create || frb.BridgeGroupMutationKind.move => 'parent',
          _ => null,
        },
        name: switch (kind) {
          frb.BridgeGroupMutationKind.create || frb.BridgeGroupMutationKind.rename => 'Name',
          _ => null,
        },
      );
      await mutateGroup(mutation);
      expect(api.endpoint, 'group');
      expect(api.calls, 1);
      expect(api.payload, same(mutation));
    });
  }
  test(
    'batch freezes multiple typed operations into one transaction',
    () async {
      await mutateEntries(const [
        frb.BridgeEntryMutation(kind: frb.BridgeEntryMutationKind.copy, id: 'one', tags: []),
        frb.BridgeEntryMutation(
          kind: frb.BridgeEntryMutationKind.move,
          id: 'two',
          targetGroup: 'target',
          tags: [],
        ),
      ]);
      expect(api.calls, 1);
      expect((api.payload as List).length, 2);
    },
  );
  test(
    'metadata preserves observed revision and signed unlimited values',
    () async {
      revision = 4;
      await submitWorkspaceMutation(
        session,
        const frb.BridgeWorkspaceMutation(
          metadata: frb.BridgeVaultMetadataMutation(
            name: 'Name',
            historyMaxItems: -1,
            historyMaxSize: 9223372036854775807,
            confirmHistoryPruning: true,
            recycleBinEnabled: false,
          ),
        ),
        access: () => macosSafeWriteAccess,
        readPolicy: readPolicy,
        expectedRevision: 4,
        isCurrent: () => current,
      );
      expect(api.reads, 0);
      expect(api.expected, BigInt.from(4));
      final value = api.payload as frb.BridgeVaultMetadataMutation;
      expect(value.historyMaxItems, -1);
      expect(value.historyMaxSize, 9223372036854775807);
      expect(value.confirmHistoryPruning, true);
      expect(value.recycleBinEnabled, false);
    },
  );
  for (final kind in frb.BridgeEntryContentMutationKind.values) {
    test('${kind.name} uses the observed revision', () async {
      final history = kind == frb.BridgeEntryContentMutationKind.restoreHistory ||
          kind == frb.BridgeEntryContentMutationKind.deleteHistory;
      final mutation = frb.BridgeEntryContentMutation(
        kind: kind,
        id: 'entry',
        index: history ? BigInt.from(2) : null,
        name: history ? null : 'field',
      );
      revision = 3;
      await submitWorkspaceMutation(
        session,
        frb.BridgeWorkspaceMutation(content: mutation),
        access: () => macosSafeWriteAccess,
        readPolicy: readPolicy,
        expectedRevision: 3,
        isCurrent: () => current,
      );
      expect(api.reads, 0);
      expect(api.expected, BigInt.from(3));
      expect(api.endpoint, 'content');
      expect(api.payload, same(mutation));
    });
  }
  test('empty recycle uses own typed endpoint', () async {
    await submitWorkspaceMutation(
      session,
      frb.BridgeWorkspaceMutation(
        recycle: frb.BridgeRecycleActionPlan(
          host: BigInt.from(session.host),
          session: BigInt.from(session.handle),
          epoch: BigInt.from(session.epoch),
          revision: BigInt.from(revision),
          action: frb.BridgeRecycleAction.empty,
          confirm: true,
          binDisabled: false,
          group: false,
          restoreRoot: false,
        ),
      ),
      access: () => macosSafeWriteAccess,
      readPolicy: readPolicy,
      isCurrent: () => current,
    );
    expect(api.endpoint, 'empty');
  });
  test('revocation after Rust acceptance never publishes late state', () async {
    api.completing = () => current = false;
    await expectLater(
      mutateEntries(const [
        frb.BridgeEntryMutation(kind: frb.BridgeEntryMutationKind.trash, id: 'one', tags: []),
      ]),
      throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'core_4')),
    );
    expect(api.calls, 1);
  });
  test('uncertain Rust receipt is surfaced without replay', () async {
    api.failure = frb.BridgeSaveError.commitUncertain;
    await expectLater(
      mutateGroup(const frb.BridgeGroupMutation(kind: frb.BridgeGroupMutationKind.rename, id: 'one', name: 'same')),
      throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'core_15')),
    );
    expect(api.calls, 1);
  });
  test('backup failure is stable and does not retry mutation', () async {
    api.failure = frb.BridgeSaveError.backupFailed;
    await expectLater(
      mutateEntries(const [
        frb.BridgeEntryMutation(kind: frb.BridgeEntryMutationKind.delete, id: 'one', tags: []),
      ]),
      throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'backup')),
    );
    expect(api.calls, 1);
  });
}
