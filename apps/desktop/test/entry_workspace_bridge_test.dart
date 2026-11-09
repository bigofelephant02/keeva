import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/platform/safe_write_access.dart';
import 'package:keeplune/application/draft_history.dart';
import 'package:keeplune/application/draft_submission.dart';
import 'package:keeplune/bridge/editing_state.dart';
import 'package:keeplune/bridge/entry_workspace.dart';
import 'package:keeplune/entry_templates.dart';
import 'package:keeplune/src/rust/api.dart' as frb;
import 'package:keeplune/src/rust/frb_generated.dart';

import 'flutter_test_config.dart';

final macosSafeWriteAccess = MacosSafeWriteAccess(
  const MethodChannel('dev.keeplune/core'),
  () async => const frb.BridgeSafeSavePolicy(
    automaticEnabled: true,
    retentionLimit: 12,
  ),
);

class WorkspaceApi extends SyntheticRustApi {
  frb.BridgeEntryWorkspace? payload;
  frb.BridgeSaveState? response;
  String returnedId = 'entry';
  frb.BridgeSaveError? failure;
  bool transportFailure = false;
  void Function()? completing;
  List<String>? discarded;
  int calls = 0;
  frb.BridgeSaveState get accepted =>
      response ??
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
  Future<frb.BridgeSaveState> crateApiAddEntryAttachment({
    required frb.BridgeSafeSaveRequest request,
    required BigInt expectedRevision,
    required String id,
    required String attachmentToken,
  }) async {
    check(request, expectedRevision);
    expectSync(id, 'entry');
    expectSync(attachmentToken, 'opaque-token');
    return accepted;
  }

  @override
  Future<void> crateApiDiscardStagedAttachments({
    required frb.BridgeSafeSaveRequest request,
    required List<String> tokens,
  }) async {
    discarded = tokens;
  }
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
  creating: creating,
  id: creating ? null : 'entry',
  revision: 7,
  initialGroup: 'root',
  initialTags: [],
  rootGroup: 'root',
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
  Future<WorkspaceCommitReceipt> commit({bool creating = false}) =>
      commitEntryWorkspace(
        session,
        7,
        draft(creating: creating),
        access: macosSafeWriteAccess,
        isCurrent: () => current,
      );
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
  for (final testCase in <String, frb.BridgeSaveState>{
    'epoch': frb.BridgeSaveState(
      epoch: BigInt.two,
      revision: BigInt.from(8),
      savedRevision: BigInt.from(7),
      phase: frb.BridgeSavePhase.dirty,
    ),
    'revision': frb.BridgeSaveState(
      epoch: BigInt.one,
      revision: BigInt.from(9),
      savedRevision: BigInt.from(7),
      phase: frb.BridgeSavePhase.dirty,
    ),
    'saved': frb.BridgeSaveState(
      epoch: BigInt.one,
      revision: BigInt.from(8),
      savedRevision: BigInt.from(6),
      phase: frb.BridgeSavePhase.dirty,
    ),
    'phase': frb.BridgeSaveState(
      epoch: BigInt.one,
      revision: BigInt.from(8),
      savedRevision: BigInt.from(7),
      phase: frb.BridgeSavePhase.clean,
    ),
  }.entries) {
    test('rejects unconfirmed ${testCase.key} without fallback', () async {
      api.response = testCase.value;
      await expectLater(
        commit(),
        throwsA(
          isA<PlatformException>().having(
            (e) => e.code,
            'code',
            'workspace_unconfirmed',
          ),
        ),
      );
      expect(api.calls, 1);
    });
  }
  test('edit cannot accept a different entry identity', () async {
    api.returnedId = 'other';
    await expectLater(commit(), throwsA(isA<PlatformException>()));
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
          access: macosSafeWriteAccess,
          isCurrent: () => current,
        ),
        8,
      );
      expect(api.calls, 1);
    },
  );
  test('typed discard releases only explicit tokens', () async {
    await discardWorkspaceAttachmentTokens(session, [
      'opaque-token',
    ], access: macosSafeWriteAccess, isCurrent: () => current);
    expect(api.discarded, ['opaque-token']);
  });
  test('retired session never prepares a fresh scope for old tokens', () async {
    current = false;
    await expectLater(
      discardWorkspaceAttachmentTokens(session, [
        'old',
      ], access: macosSafeWriteAccess, isCurrent: () => current),
      throwsA(isA<PlatformException>()),
    );
    expect(api.discarded, isNull);
  });
}
