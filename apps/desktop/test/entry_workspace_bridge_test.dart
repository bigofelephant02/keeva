import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/application/accepted_mutation_save.dart';
import 'package:keeplune/platform/safe_write_access.dart';
import 'package:keeplune/application/draft_history.dart';
import 'package:keeplune/application/draft_submission.dart';
import 'package:keeplune/bridge/editing_state.dart';
import 'package:keeplune/bridge/entry_workspace.dart';
import 'package:keeplune/entry_templates.dart';
import 'package:keeplune/src/rust/api.dart' as frb;
import 'package:keeplune/src/rust/frb_generated.dart';

import 'flutter_test_config.dart';

const macosSafeWriteAccess = MacosSafeWriteAccess(
  MethodChannel('dev.keeplune/core'),
);

class WorkspaceApi extends SyntheticRustApi {
  frb.BridgeEntryWorkspace? payload;
  String returnedId = 'entry';
  frb.BridgeSaveError? failure;
  bool transportFailure = false;
  void Function()? completing;
  List<String>? discarded;
  int calls = 0;
  frb.BridgeSaveState get accepted =>
      frb.BridgeSaveState(
        epoch: BigInt.one,
        revision: BigInt.from(8),
        savedRevision: BigInt.from(7),
        phase: frb.BridgeSavePhase.dirty,
      );
  void check(frb.BridgeSafeSaveRequest request, BigInt revision) {
    expectSync(request.hostHandle, BigInt.from(2));
    expectSync(request.writer, BigInt.from(17));
    expectSync(request.sessionHandle, BigInt.one);
    expectSync(request.epoch, BigInt.one);
    expectSync(request.registration, BigInt.from(23));
    expectSync(revision, BigInt.from(7));
    calls++;
    if (failure != null) throw failure!;
    if (transportFailure) throw StateError('PRIVATE_DIAGNOSTIC');
    completing?.call();
  }

  @override
  Future<frb.BridgeEntryDetail> crateApiQueryEntryDetail({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required String entryId,
  }) async => frb.BridgeEntryDetail(
    historyMutationAllowed: true,
    epoch: epoch,
    revision: BigInt.from(7),
    id: entryId,
    fields: const [
      frb.BridgeEntryField(name: 'Title', protected: false, empty: false),
      frb.BridgeEntryField(name: 'Password', protected: true, empty: false),
      frb.BridgeEntryField(name: 'remove', protected: true, empty: false),
    ],
    tags: const [],
    location: const frb.BridgeEntryLocation(group: 'root', name: 'Root', recycled: false),
  );

  @override
  Future<frb.BridgeEntryFieldValue> crateApiQueryEntryField({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required String entryId,
    required String fieldName,
    required BigInt expectedRevision,
  }) async => frb.BridgeEntryFieldValue(
    epoch: epoch,
    revision: expectedRevision,
    value: fieldName == 'Title' ? 'old' : 'unchanged',
  );

  @override
  Future<frb.BridgeEntryWorkspaceResult> crateApiCommitEntryWorkspace({
    required frb.BridgeSafeSaveRequest request,
    required BigInt expectedRevision,
    required frb.BridgeEntryWorkspace workspace,
  }) async {
    check(request, expectedRevision);
    payload = workspace;
    return frb.BridgeEntryWorkspaceResult(state: accepted, entryId: returnedId);
  }

  @override
  Future<void> crateApiDiscardStagedAttachments({
    required frb.BridgeSafeSaveRequest request,
    required List<String> tokens,
  }) async {
    discarded = tokens;
  }
}

class _UnconfirmedDraftCleanupApi extends WorkspaceApi {
  @override
  Future<frb.BridgeDraftCommitResult> crateApiRunDraftWorkspaceCommit({
    required frb.BridgeEditingSessionIdentity session,
    required BigInt revision,
    required frb.BridgeDraftWorkspaceSubmission draft,
    frb.BridgeSafeSaveRequest? retained,
    String? selection,
    required FutureOr<frb.BridgeSaveGrantReply> Function(String) selectGrant,
    required FutureOr<String?> Function(String, frb.BridgeEditingAuthorization) adoptGrant,
    required FutureOr<String?> Function(BigInt, bool) closeGrant,
    required FutureOr<frb.BridgeSaveScopeReply> Function() open,
    required FutureOr<bool> Function() close,
    required FutureOr<bool> Function() current,
  }) async => frb.BridgeDraftCommitResult(
    unchanged: false,
    receipt: frb.BridgeEntryWorkspaceResult(state: accepted, entryId: returnedId),
    failure: 'save_grant_unconfirmed',
  );
}

const session = BridgeUnlockState(
  host: 2,
  handle: 1,
  epoch: 1,
  editable: true,
  selection: 'synthetic',
);
DraftSubmission draft({bool creating = false}) => DraftSubmission(
  draft: WorkspaceDraft(
    fields: const [
      DraftFieldState(
        name: 'Title',
        protected: false,
        value: 'changed',
        original: 'old',
        removed: false,
        isNew: false,
      ),
      DraftFieldState(
        name: 'Password',
        protected: true,
        value: 'unchanged',
        original: 'unchanged',
        removed: false,
        isNew: false,
      ),
      DraftFieldState(
        name: 'custom',
        protected: false,
        value: 'new',
        original: '',
        removed: false,
        isNew: true,
      ),
      DraftFieldState(
        name: 'remove',
        protected: true,
        value: 'discarded',
        original: 'discarded',
        removed: true,
        isNew: false,
      ),
    ],
    group: 'other',
    template: EntryTemplate.login,
    tags: ['tag'],
  ),
  id: creating ? null : 'entry',
  attachmentTokens: ['opaque-token'],
  removedAttachments: creating ? [] : ['old.bin'],
);
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dev.keeplune/core');
  late WorkspaceApi api;
  late bool current;
  setUp(() {
    RustLib.dispose();
    api = WorkspaceApi();
    RustLib.initMock(api: api);
    current = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'writeStatus') return null;
          if (call.method == 'editingState') {
            return {'revision': 7, 'authorized': true};
          }
          expectSync(call.method, 'saveScopeIdentity');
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
  Future<WorkspaceCommitReceipt> commit({bool creating = false}) async {
    final scope = await macosSafeWriteAccess.scope(session);
    return (await commitEntryWorkspace(
        session,
        7,
        draft(creating: creating),
        access: () => macosSafeWriteAccess,
        retainedScope: scope,
        isCurrent: () => current,
      ))!;
  }
  test(
    'edit sends deltas and attachment tokens in one scoped typed operation',
    () async {
      expect((await commit()).revision, 8);
      final p = api.payload!;
      expect(p.id, 'entry');
      expect(p.group, 'other');
      expect(p.tags, ['tag']);
      expect(p.fields.map((f) => f.name), ['Title', 'custom', 'remove']);
      expect(p.fields.first.protected, isNull);
      expect(p.fields[1].protected, false);
      expect(p.fields.last.remove, true);
      expect(p.fields.last.value, isEmpty);
      expect(p.removeAttachments, ['old.bin']);
      expect(p.attachmentTokens, ['opaque-token']);
      expect(api.calls, 1);
    },
  );
  test(
    'create sends whole unremoved fields and returns the actual new identity',
    () async {
      api.returnedId = 'new-core-entry';
      expect((await commit(creating: true)).entryId, 'new-core-entry');
      expect(api.payload!.id, isNull);
      expect(api.payload!.fields.map((f) => f.name), [
        'Title',
        'Password',
        'custom',
      ]);
      expect(api.payload!.fields[1].protected, true);
    },
  );
  test('uncertain Rust receipt is surfaced without replay', () async {
    api.failure = frb.BridgeSaveError.commitUncertain;
    await expectLater(
      commit(),
      throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'core_15')),
    );
    expect(api.calls, 1);
  });
  test('unconfirmed grant cleanup preserves acceptance and blocks persisting the draft', () async {
    RustLib.dispose();
    RustLib.initMock(api: _UnconfirmedDraftCleanupApi());
    final coordinator = AcceptedMutationSaveCoordinator();
    final accepted = <int>[];
    Future<bool> save() => coordinator.run(
      isCurrent: () => current,
      execute: () async {
        final receipt = await commitEntryWorkspace(
          session, 7, draft(),
          access: () => macosSafeWriteAccess,
          isCurrent: () => current,
          onCommitted: (value) => coordinator.recordAccepted(
            value.revision,
            onAccepted: accepted.add,
          ),
        );
        return receipt?.revision;
      },
      save: (_) async => fail('an unconfirmed grant cannot write the draft'),
    );
    await expectLater(save(), throwsA(
      isA<PlatformException>().having((error) => error.code, 'code', 'save_grant_unconfirmed'),
    ));
    expect(accepted, [8]);
    expect(coordinator.pendingRevision, 8);
    expect(coordinator.retryBlocked, isTrue);
    expect(await save(), isFalse);
  });
  test(
    'transport diagnostics are hidden and mutation is not replayed',
    () async {
      api.transportFailure = true;
      await expectLater(
        commit(),
        throwsA(
          isA<PlatformException>()
              .having((e) => e.code, 'code', 'workspace_unconfirmed')
              .having((e) => e.message, 'message', isNot(contains('PRIVATE'))),
        ),
      );
      expect(api.calls, 1);
    },
  );
  test('late acceptance is revoked', () async {
    api.completing = () => current = false;
    await expectLater(
      commit(),
      throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'core_4')),
    );
  });
  test(
    'standalone attachment acceptance is exact revision and scoped',
    () async {
      expect(
        await addEntryAttachment(
          session,
          7,
          'entry',
          'opaque-token',
          scope: await macosSafeWriteAccess.scope(session),
          isCurrent: () => current,
        ),
        8,
      );
      expect(api.payload?.id, 'entry');
      expect(api.payload?.fields, isEmpty);
      expect(api.payload?.attachmentTokens, ['opaque-token']);
      expect(api.calls, 1);
    },
  );
  test('typed discard releases only explicit tokens on the captured grant', () async {
    final staging = await macosSafeWriteAccess.attachmentStaging(session);
    current = false;
    await staging.discard(['opaque-token']);
    expect(api.discarded, ['opaque-token']);
  });
}
