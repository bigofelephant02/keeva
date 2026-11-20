import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/platform/safe_write_access.dart';
import 'package:keeplune/platform/editing_authorization_access.dart';
import 'package:keeplune/application/vault_workspace_access.dart';
import 'package:keeplune/platform/linux_documents.dart';
import 'package:keeplune/platform/document_files.dart';
import 'package:keeplune/bridge/vault_unlock.dart' show unlockRecoveredDocument;
import 'package:keeplune/bridge/editing_state.dart';
import 'package:keeplune/bridge/safe_save.dart';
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

class _FailingClose implements SafeWriteAccess {
  _FailingClose(this.access);
  final SafeWriteAccess access;

  @override
  Future<SafeWriteScope> scope(BridgeUnlockState session) =>
      access.scope(session);

  @override
  Future<void> close(BridgeUnlockState session) async {
    await access.close(session);
    throw PlatformException(code: 'close_ack_lost');
  }

}

class SaveApi extends SyntheticRustApi {
  int calls = 0, revisionReads = 0;
  BigInt? expected;
  frb.BridgeSaveError? failure;
  Future<frb.BridgeSaveState> Function()? complete;
  frb.BridgeSafeSavePolicy? policy;
  frb.BridgeSafeSaveRequest? request;
  @override
  Future<frb.BridgeSessionWriteState> crateApiQuerySessionWriteState({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
  }) async {
    revisionReads++;
    expect(hostHandle, BigInt.from(2));
    expect(sessionHandle, BigInt.one);
    expect(epoch, BigInt.one);
    return frb.BridgeSessionWriteState(
      epoch: epoch,
      revision: BigInt.from(4),
      dirty: true,
      canSave: true,
      needsRecovery: false,
      readOnlyReasons: const [],
    );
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

class RecoverySaveApi extends SaveApi {
  int abandoned = 0, retiredSessions = 0, claims = 0;
  bool rejectClaim = false;
  @override
  Future<void> claimSyntheticRecovery(frb.BridgeRecoveryUnlock receipt) async {
    claims++;
    if (rejectClaim) throw frb.BridgeReadError.staleEpoch;
  }
  @override
  Future<frb.BridgeSaveState> crateApiSafeSave({required frb.BridgeSafeSaveRequest request, required frb.BridgeSafeSavePolicy policy, required BigInt expectedRevision}) async {
    if (expectedRevision != observedRevision) throw frb.BridgeSaveError.conflict;
    return super.crateApiSafeSave(request: request, policy: policy, expectedRevision: expectedRevision);
  }

  BigInt observedRevision = BigInt.from(4);
  frb.BridgeRecoveryUnlockError? restoreFailure;
  @override
  Future<frb.BridgeRecoveryUnlock> crateApiRestoreVault({
    required BigInt hostHandle,
    required BigInt sourceHandle,
    required BigInt registration,
    required String password,
  }) async {
    if (restoreFailure case final error?) throw error;
    return frb.BridgeRecoveryUnlock(
    host: hostHandle,
    source: sourceHandle,
    registration: registration,
    sessionHandle: BigInt.one,
    epoch: BigInt.one,
    writer: BigInt.from(17),
    authority: BigInt.from(18),
  );
  }

  @override
  Future<frb.BridgeSessionWriteState> crateApiQuerySessionWriteState({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
  }) async => frb.BridgeSessionWriteState(
    epoch: epoch,
    revision: observedRevision,
    dirty: true,
    canSave: true,
    needsRecovery: false,
    readOnlyReasons: const [],
  );

  @override
  Future<void> crateApiAbandonVaultUnlock({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
  }) async {
    expect(hostHandle, BigInt.two);
    expect(sessionHandle, BigInt.one);
    expect(epoch, BigInt.one);
    retiredSessions++;
  }

  @override
  Future<void> crateApiAbandonRecoveryUnlock({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required BigInt writer,
  }) async {
    expect(hostHandle, BigInt.two);
    expect(sessionHandle, BigInt.one);
    expect(epoch, BigInt.one);
    expect(writer, BigInt.from(17));
    abandoned++;
  }
}

class _RenewalGrant implements EditingAuthorizationAccess {
  _RenewalGrant(this.onSelect);
  final void Function() onSelect;
  @override
  Future<EditingAuthorizationSelection?> select(String selection, BridgeUnlockState? session) async {
    onSelect();
    return const EditingSessionScope(source: 3, registration: 23, ticket: 'synthetic-grant');
  }
  @override
  Future<bool> adopt(String selection, String ticket, frb.BridgeEditingAuthorization receipt) async => true;
  @override
  Future<bool> close(int registration, {required bool complete}) async => true;
}

class _RenewalSaveApi extends RecoverySaveApi {
  @override
  Future<frb.BridgeEditingAuthorization> crateApiAuthorizeVaultEditing({
    required BigInt hostHandle, required BigInt sourceHandle, required BigInt registration,
    required BigInt sessionHandle, required BigInt epoch, required BigInt expectedRevision,
    BigInt? previousWriter, BigInt? previousAuthority,
  }) async {
    if (expectedRevision != observedRevision) throw frb.BridgeEditingAuthorizationError.conflict;
    return frb.BridgeEditingAuthorization(host: hostHandle, source: sourceHandle, registration: registration,
        sessionHandle: sessionHandle, epoch: epoch, writer: BigInt.from(17), authority: BigInt.from(18),
        revision: expectedRevision, savedRevision: BigInt.zero, sourceEpoch: BigInt.one, reusedWriter: false);
  }

  @override
  Future<void> crateApiConfirmEditingAuthorization({
    required BigInt hostHandle, required BigInt sourceHandle, required BigInt registration,
    required BigInt sessionHandle, required BigInt epoch, required BigInt writer, required BigInt authority,
  }) async {}
}

class RestoreAccess implements DocumentRestoreAccess {
  RestoreAccess({this.duringClose});
  final void Function()? duringClose;
  final calls = <String>[];

  @override
  Future<int> openRestoreScope(String selection, BigInt host, BigInt source) async {
    calls.add('open');
    return 30;
  }

  @override
  Future<void> closeRestoreScope(BigInt host, int registration) async {
    calls.add('close');
    expect(registration, 30);
    duringClose?.call();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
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
  late bool refreshAccepted;
  late List<Map<String, dynamic>> refreshArguments;
  Future<void> Function()? duringRefresh;
  Future<void> Function()? scopeWait;
  setUp(() {
    api = SaveApi();
    RustLib.dispose();
    RustLib.initMock(api: api);
    current = true;
    refreshed = 0;
    refreshFails = false;
    refreshAccepted = true;
    refreshArguments = [];
    duringRefresh = null;
    scopeWait = null;
    scope = {
      'host': 2,
      'writer': 17,
      'handle': 1,
      'epoch': 1,
      'registration': 23,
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
            final arguments = Map<String, dynamic>.from(call.arguments as Map);
            expect(arguments.keys.toSet(), {
              'host',
              'writer',
              'handle',
              'epoch',
              'revision',
            });
            expect(arguments['host'], 2);
            expect(arguments['writer'], 17);
            expect(arguments['handle'], 1);
            expect(arguments['epoch'], 1);
            expect(arguments['revision'], 4);
            refreshArguments.add(arguments);
            await duringRefresh?.call();
            if (refreshFails)
              throw PlatformException(
                code: 'private',
                message: 'private diagnostic',
              );
            return refreshAccepted;
          }
          fail('No legacy save fallback: ${call.method}');
        });
  });
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null),
  );
  Future<frb.BridgeSaveState> save() =>
      safeSaveVault(session, expectedRevision: 4, access: () => macosSafeWriteAccess, readPolicy: readPolicy, isCurrent: () => current);
  for (final revisionChanged in [false, true]) {
    test('workspace rechecks the revision after renewing write access: changed=$revisionChanged', () async {
      final rust = _RenewalSaveApi();
      RustLib.dispose();
      RustLib.initMock(api: rust);
      var renewals = 0, scopeRequests = 0;
      final authorizationChanges = <bool>[];
      scopeWait = () async {
        if (++scopeRequests == 1) throw PlatformException(code: 'grant_missing');
      };
      final workspace = RustVaultWorkspaceAccess(
        session,
        () => current,
        writeAccess: () => macosSafeWriteAccess,
        readSavePolicy: readPolicy,
        editingGrant: _RenewalGrant(() {
          renewals++;
          if (revisionChanged) rust.observedRevision += BigInt.one;
        }),
        onWriteAuthorizationChanged: authorizationChanges.add,
      );
      final save = workspace.saveWorkspace(expectedRevision: 4);
      if (revisionChanged) {
        await expectLater(save, throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'core_10')));
        expect(rust.calls, 0);
        expect(scopeRequests, 1);
        expect(authorizationChanges, isEmpty);
      } else {
        await save;
        expect(rust.calls, 1);
        expect(rust.expected, BigInt.from(4));
        expect(scopeRequests, 2);
        expect(authorizationChanges, [true]);
      }
      expect(renewals, 1);
    });
  }

  for (final (scopeError, expectedError) in [
    ('core_10', 'core_10'),
    ('core_14', 'core_14'),
    ('core_15', 'save_unconfirmed'),
    ('write_unavailable', 'save_scope_unavailable'),
  ]) {
    test('save scope failure $scopeError returns without another grant', () async {
      scopeWait = () async => throw PlatformException(code: scopeError);
      final saving = safeSaveVault(
        session,
        expectedRevision: 4,
        access: () => macosSafeWriteAccess,
        readPolicy: readPolicy,
        isCurrent: () => current,
        grant: _RenewalGrant(() => fail('This scope error cannot request a new grant')),
      );
      await expectLater(saving, throwsA(
        isA<PlatformException>().having((error) => error.code, 'code', expectedError),
      ));
      expect(api.calls, 0);
    });
  }

  for (final outcome in ['claimed', 'rejected', 'password', 'late lock', 'close failure']) {
    test('document recovery hands off only a current claimed session: $outcome', () async {
      final recovery = RecoverySaveApi()..rejectClaim = outcome == 'rejected';
      RustLib.dispose();
      RustLib.initMock(api: recovery);
      if (outcome == 'password') {
        recovery.restoreFailure = frb.BridgeRecoveryUnlockError.authenticationFailed;
      }
      final access = RestoreAccess(
        duringClose: switch (outcome) {
          'late lock' => () => current = false,
          'close failure' => () => throw PlatformException(code: 'file_access'),
          _ => null,
        },
      );
      final restore = unlockRecoveredDocument(
        host: BigInt.two,
        source: BigInt.from(3),
        selection: 'synthetic',
        password: 'synthetic-only',
        access: access,
        isCurrent: () => current,
      );
      if (outcome == 'claimed') {
        final restored = await restore;
        expect(restored.session.handle, 1);
        expect(restored.writer, 17);
      } else {
        final code = switch (outcome) {
          'password' => 'core_5',
          'close failure' => 'file_access',
          _ => 'core_4',
        };
        await expectLater(
          restore,
          throwsA(isA<PlatformException>().having((error) => error.code, 'code', code)),
        );
      }
      expect(access.calls, ['open', 'close']);
      expect(recovery.claims, outcome == 'password' ? 0 : 1);
      final revoked = ['rejected', 'late lock', 'close failure'].contains(outcome);
      expect(recovery.abandoned, revoked ? 1 : 0);
      expect(recovery.retiredSessions, revoked ? 1 : 0);
      expect(recovery.calls, 0);
    });
  }

  test('Linux scope reuses one registration and closes a late grant exactly once', () async {
    const linux = MethodChannel('test/linux-document-scope-race');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final pending = Completer<int>();
    final started = Completer<void>();
    final calls = <String>[];
    messenger.setMockMethodCallHandler(linux, (call) async {
      calls.add(call.method);
      if (call.method == 'prepareDocumentSaveScope') {
        started.complete();
        return pending.future;
      }
      expect(call.arguments, {
        'host': 2, 'handle': 1, 'epoch': 1, 'writer': 17, 'registration': 23,
      });
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(linux, null));
    final access = LinuxDocumentSafeWriteAccess(17, channel: linux);
    final stale = throwsA(
      isA<PlatformException>().having((error) => error.code, 'code', 'stale'),
    );
    final first = expectLater(access.scope(session), stale);
    final second = expectLater(access.scope(session), stale);
    await started.future;
    final close = access.close(session);
    pending.complete(23);
    await Future.wait([first, second, close]);
    await access.close(session);
    await expectLater(access.scope(session), stale);
    expect(calls, ['prepareDocumentSaveScope', 'closeDocumentSaveScope']);
  });

  test('Linux can close a refused grant and open a fresh scope', () async {
    const linux = MethodChannel('test/linux-document-scope-refused');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final pending = Completer<int>();
    final started = Completer<void>();
    final calls = <String>[];
    messenger.setMockMethodCallHandler(linux, (call) async {
      calls.add(call.method);
      if (call.method == 'prepareDocumentSaveScope') {
        if (!started.isCompleted) {
          started.complete();
          return pending.future;
        }
        return 24;
      }
      expect(call.method, 'closeDocumentSaveScope');
      expect(call.arguments, {
        'host': 2, 'handle': 1, 'epoch': 1, 'writer': 17, 'registration': 24,
      });
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(linux, null));

    final refused = LinuxDocumentSafeWriteAccess(17, channel: linux);
    final refusal = expectLater(
      refused.scope(session),
      throwsA(isA<PlatformException>().having((error) => error.code, 'code', 'file_access')),
    );
    await started.future;
    final closing = refused.close(session);
    final fresh = LinuxDocumentSafeWriteAccess(17, channel: linux);
    final next = fresh.scope(session);
    pending.completeError(PlatformException(
      code: 'file_access', details: 'save_scope_not_registered',
    ));
    await refusal;
    await closing;
    expect((await next).request.registration, BigInt.from(24));
    await fresh.close(session);
    expect(calls, [
      'prepareDocumentSaveScope', 'prepareDocumentSaveScope', 'closeDocumentSaveScope',
    ]);
  });

  test('Linux preserves an unconfirmed save-scope preparation failure', () async {
    const linux = MethodChannel('test/linux-document-scope-unconfirmed');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(linux, (call) async {
      expect(call.method, 'prepareDocumentSaveScope');
      throw PlatformException(code: 'file_access');
    });
    addTearDown(() => messenger.setMockMethodCallHandler(linux, null));
    final access = LinuxDocumentSafeWriteAccess(17, channel: linux);
    final unconfirmed = throwsA(
      isA<PlatformException>().having((error) => error.code, 'code', 'file_access'),
    );
    await expectLater(access.scope(session), unconfirmed);
    await expectLater(access.close(session), unconfirmed);
  });

  for (final outcome in ['saved', 'uncertain', 'revoked', 'close-revoked', 'close-error', 'uncertain-close-error']) {
    test('Linux document save closes the exact registration after $outcome', () async {
      const linux = MethodChannel('test/linux-document-save');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <String>[];
      var policy = const frb.BridgeSafeSavePolicy(
        automaticEnabled: false,
        retentionLimit: 12,
      );
      final identity = {'host': 2, 'handle': 1, 'epoch': 1, 'writer': 17};
      messenger.setMockMethodCallHandler(linux, (call) async {
        calls.add(call.method);
        if (call.method == 'prepareDocumentSaveScope') {
          expect(call.arguments, {...identity, 'selection': 'synthetic'});
          if (outcome == 'revoked') current = false;
          policy = const frb.BridgeSafeSavePolicy(
            automaticEnabled: true,
            retentionLimit: 6,
          );
          return 23;
        }
        expect(call.method, 'closeDocumentSaveScope');
        expect(call.arguments, {...identity, 'registration': 23});
        if (outcome == 'close-revoked') current = false;
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(linux, null));
      final uncertain = outcome.startsWith('uncertain');
      if (uncertain) api.failure = frb.BridgeSaveError.commitUncertain;
      final revoked = outcome.endsWith('revoked');
      final scope = LinuxDocumentSafeWriteAccess(
        17,
        channel: linux,
      );
      final saving = safeSaveVault(
        session,
        expectedRevision: 4,
        isCurrent: () => current,
        access: () => outcome.endsWith('close-error') ? _FailingClose(scope) : scope,
        readPolicy: () => policy,
      );
      if (!revoked && !uncertain && outcome != 'close-error') {
        expect((await saving).savedRevision, BigInt.from(4));
      } else {
        await expectLater(
          saving,
          throwsA(isA<PlatformException>().having(
            (error) => error.code, 'code', switch (outcome) {
              'close-error' => 'save_unconfirmed',
              _ => revoked ? 'core_4' : 'core_15',
            },
          )),
        );
      }
      expect(calls, ['prepareDocumentSaveScope', 'closeDocumentSaveScope']);
      expect(api.calls, outcome == 'revoked' ? 0 : 1);
      if (outcome != 'revoked') {
        expect(api.request?.registration, BigInt.from(23));
        expect(api.policy?.automaticEnabled, isTrue);
        expect(api.policy?.retentionLimit, 6);
      }
    });
  }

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
  ]) {
    test('invalid scope ${pair.$1} ${pair.$2} rejects', () async {
      scope[pair.$1] = pair.$2;
      await expectLater(save(), throwsA(isA<PlatformException>()));
      expect(api.calls, 0);
    });
  }
  test('document save scope binds the host and registered writer', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'saveScopeIdentity');
          expect(call.arguments, {'host': 2, 'handle': 1, 'epoch': 1});
          return scope;
        });
    final access = ChannelSafeWriteAccess(channel, expectedWriter: 17);
    expect((await access.scope(session)).request.writer, BigInt.from(17));
    scope['writer'] = 18;
    await expectLater(
      access.scope(session),
      throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'save_scope_invalid')),
    );
    expect(api.calls, 0);
  });

  test('revocation during settings read prevents the Rust save', () async {
    Future<frb.BridgeSafeSavePolicy> readRevokedPolicy() async {
      current = false;
      return const frb.BridgeSafeSavePolicy(
        automaticEnabled: true,
        retentionLimit: 6,
      );
    }
    await expectLater(
      safeSaveVault(session, expectedRevision: 4, access: () => macosSafeWriteAccess,
        readPolicy: readRevokedPolicy, isCurrent: () => current),
      throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'core_4')),
    );
    expect(api.calls, 0);
  });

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
    (frb.BridgeSaveError.externalModification, 'external_modification'),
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
  test('captured revision is checked again before saving and refreshing', () async {
    await safeSaveVault(session, expectedRevision: 4, access: () => macosSafeWriteAccess, readPolicy: readPolicy, isCurrent: () => current);
    expect(api.expected, BigInt.from(4));
    expect(api.revisionReads, 2);
    expect(refreshed, 1);
  });
  test(
    'stale captured revision stops before borrowing a writer',
    () async {
      await expectLater(
        safeSaveVault(session, expectedRevision: 3, access: () => macosSafeWriteAccess, readPolicy: readPolicy, isCurrent: () => current),
        throwsA(
          isA<PlatformException>().having(
            (e) => e.code,
            'code',
            'core_10',
          ),
        ),
      );
      expect(api.expected, isNull);
      expect(api.calls, 0);
      expect(api.revisionReads, 1);
      expect(refreshed, 0);
    },
  );
  test('lock during optional refresh cannot publish the save into a replacement operation', () async {
    duringRefresh = () async {
      current = false;
    };
    await expectLater(
      save(),
      throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'core_4')),
    );
    expect(api.calls, 1);
    expect(refreshed, 1);
  });
  test('Rust proof rejection of optional bookmark refresh never replays a confirmed save', () async {
    refreshAccepted = false;
    expect((await save()).phase, frb.BridgeSavePhase.clean);
    expect(api.calls, 1);
    expect(refreshed, 1);
  });
}
