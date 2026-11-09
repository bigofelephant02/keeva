import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/platform/safe_write_access.dart';
import 'package:keeplune/bridge/editing_state.dart';
import 'package:keeplune/bridge/mutations.dart';
import 'package:keeplune/src/rust/api.dart' as frb;
import 'package:keeplune/src/rust/frb_generated.dart';

import 'flutter_test_config.dart';

class MutationApi extends SyntheticRustApi {
  int calls = 0, reads = 0;
  String? endpoint;
  Object? payload;
  BigInt? expected;
  frb.BridgeSafeSaveRequest? request;
  frb.BridgeSafeSavePolicy? policy;
  frb.BridgeSaveError? failure;
  frb.BridgeSaveState? response;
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
    return response ??
        frb.BridgeSaveState(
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
  setUp(() {
    RustLib.dispose();
    api = MutationApi();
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
            'backupEnabled': false,
            'backupLimit': 6,
          };
        });
  });
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null),
  );
  Future<frb.BridgeSaveState> mutate(Map<String, dynamic> command) =>
      mutateVault(session, command, access: macosSafeWriteAccess, isCurrent: () => current);
  for (final kind in [
    'copy_entry',
    'move_entry',
    'add_tags',
    'remove_tags',
    'trash_entry',
    'restore_entry',
    'delete_entry',
  ]) {
    test('typed entry $kind preserves payload and exact scope', () async {
      final result = await mutate({
        'kind': kind,
        'id': 'entry',
        if (kind == 'move_entry') 'group': 'target',
        if (['add_tags', 'remove_tags'].contains(kind)) 'tags': ['one', 'two'],
      });
      expect(result.phase, frb.BridgeSavePhase.dirty);
      expect(api.endpoint, 'entries');
      expect(api.expected, BigInt.from(9));
      expect(api.calls, 1);
      expect(api.request!.registration, BigInt.from(23));
      expect(api.policy!.automaticEnabled, false);
      expect(api.policy!.retentionLimit, 6);
      final entry = (api.payload as List<frb.BridgeEntryMutation>).single;
      expect(entry.id, 'entry');
      if (kind == 'move_entry') expect(entry.targetGroup, 'target');
      if (kind.contains('tags')) expect(entry.tags, ['one', 'two']);
    });
  }
  Future<frb.BridgeSaveState> mutateGroup(frb.BridgeGroupMutation mutation) =>
      mutateVaultGroup(
        session,
        mutation,
        access: macosSafeWriteAccess,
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
        tags: kind == frb.BridgeGroupMutationKind.rename ? ['group-tag'] : null,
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
      await mutate({
        'kind': 'batch',
        'operations': [
          {'kind': 'copy_entry', 'id': 'one'},
          {'kind': 'move_entry', 'id': 'two', 'group': 'target'},
        ],
      });
      expect(api.calls, 1);
      expect((api.payload as List).length, 2);
    },
  );
  test(
    'metadata preserves observed revision and signed unlimited values',
    () async {
      await mutateVaultMetadata(
        session,
        const frb.BridgeVaultMetadataMutation(
          name: 'Name',
          historyMaxItems: -1,
          historyMaxSize: 9223372036854775807,
          confirmHistoryPruning: true,
          recycleBinEnabled: false,
        ),
        access: macosSafeWriteAccess,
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
  for (final kind in [
    'restore_history',
    'delete_history',
    'remove_attachment',
    'remove_field',
  ]) {
    test(
      '$kind uses observed revision without replacing it with fresh state',
      () async {
        await mutate({
          'kind': kind,
          'id': 'entry',
          'revision': 3,
          if (['restore_history', 'delete_history'].contains(kind))
            'index': 2
          else
            'name': 'field',
        });
        expect(api.reads, 0);
        expect(api.expected, BigInt.from(3));
        expect(api.endpoint, 'content');
        if (kind == 'delete_history') {
          final deletion = api.payload as frb.BridgeEntryContentMutation;
          expect(
            deletion.kind,
            frb.BridgeEntryContentMutationKind.deleteHistory,
          );
          expect(deletion.index, BigInt.from(2));
          expect(deletion.name, isNull);
        }
      },
    );
  }
  test('empty recycle uses own typed endpoint', () async {
    await mutate({'kind': 'empty_recycle_bin'});
    expect(api.endpoint, 'empty');
  });
  var invalidIndex = 0;
  for (final command in <Map<String, dynamic>>[
    {'kind': 'batch', 'operations': []},
    {
      'kind': 'batch',
      'operations': List.generate(
        101,
        (i) => {'kind': 'copy_entry', 'id': '$i'},
      ),
    },
    {'kind': 'trash_entry', 'id': 'one', 'unexpected': true},
    {'kind': 'create_entry', 'id': 'one'},
    {'kind': 'restore_history', 'id': 'one', 'index': 1},
  ]) {
    test(
      'invalid command is rejected before a mutation ${invalidIndex++}',
      () async {
        await expectLater(mutate(command), throwsA(isA<PlatformException>()));
        expect(api.calls, 0);
      },
    );
  }
  test('revocation after Rust acceptance never publishes late state', () async {
    api.completing = () => current = false;
    await expectLater(
      mutate({'kind': 'trash_entry', 'id': 'one'}),
      throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'core_4')),
    );
    expect(api.calls, 1);
  });
  for (final phase in [
    frb.BridgeSavePhase.clean,
    frb.BridgeSavePhase.uncertain,
  ]) {
    test('unconfirmed $phase result cannot acknowledge mutation', () async {
      api.response = frb.BridgeSaveState(
        epoch: BigInt.one,
        revision: BigInt.from(10),
        savedRevision: BigInt.zero,
        phase: phase,
      );
      await expectLater(
        mutate({'kind': 'trash_entry', 'id': 'one'}),
        throwsA(
          isA<PlatformException>().having(
            (e) => e.code,
            'code',
            'mutation_unconfirmed',
          ),
        ),
      );
    });
  }
  test('a later competing revision cannot acknowledge this mutation', () async {
    api.response = frb.BridgeSaveState(
      epoch: BigInt.one,
      revision: BigInt.from(11),
      savedRevision: BigInt.zero,
      phase: frb.BridgeSavePhase.dirty,
    );
    await expectLater(
      mutateGroup(const frb.BridgeGroupMutation(
        kind: frb.BridgeGroupMutationKind.rename,
        id: 'one',
        name: 'same',
      )),
      throwsA(
        isA<PlatformException>().having(
          (e) => e.code,
          'code',
          'mutation_unconfirmed',
        ),
      ),
    );
  });
  test('backup failure is stable and does not retry mutation', () async {
    api.failure = frb.BridgeSaveError.backupFailed;
    await expectLater(
      mutate({'kind': 'delete_entry', 'id': 'one'}),
      throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'backup')),
    );
    expect(api.calls, 1);
  });
}
