import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/platform/safe_write_access.dart';
import 'package:keeplune/application/vault_workspace_access.dart';
import 'package:keeplune/platform/linux_documents.dart';
import 'package:keeplune/platform/document_files.dart';
import 'package:keeplune/bridge/document_restore.dart';
import 'package:keeplune/bridge/editing_state.dart';
import 'package:keeplune/bridge/safe_save.dart';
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

class _FailingClose implements SafeWriteAccess {
  _FailingClose(this.access);
  final SafeWriteAccess access;

  @override
  ReadSavePolicy get readPolicy => access.readPolicy;

  @override
  Future<SafeWriteScope> scope(BridgeUnlockState session) =>
      access.scope(session);

  @override
  Future<void> close(BridgeUnlockState session) async {
    await access.close(session);
    throw PlatformException(code: 'close_ack_lost');
  }

  @override
  Future<void> refresh(
    BridgeUnlockState session, {
    required int writer,
    required int revision,
    required String? name,
    required bool nameVerified,
  }) => access.refresh(
    session,
    writer: writer,
    revision: revision,
    name: name,
    nameVerified: nameVerified,
  );
}

class SaveApi extends SyntheticRustApi {
  int calls = 0, revisionReads = 0;
  BigInt? expected;
  frb.BridgeVaultSettings? afterSaveMetadata;
  Object? afterSaveReadError;
  Future<void> Function()? duringAfterSaveRead;
  String? vaultName = 'Synthetic Vault';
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
    expect(hostHandle, BigInt.from(2));
    expect(sessionHandle, BigInt.one);
    expect(epoch, BigInt.one);
    if (calls > 0) {
      await duringAfterSaveRead?.call();
      if (afterSaveReadError != null) throw afterSaveReadError!;
      if (afterSaveMetadata != null) return afterSaveMetadata!;
    }
    return frb.BridgeVaultSettings(
      epoch: epoch,
      revision: BigInt.from(4),
      name: vaultName,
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
  int abandoned = 0;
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

class RestoreAccess implements DocumentRestoreAccess {
  RestoreAccess(this.accept, {this.duringClose});
  final void Function()? duringClose;
  final bool accept;
  final calls = <String>[];

  @override
  Future<int> openRestoreScope(String selection, BigInt host, BigInt source) async {
    calls.add('open');
    return 30;
  }

  @override
  Future<bool> claimRecovery(frb.BridgeRecoveryUnlock receipt) async {
    calls.add('claim');
    expect(receipt.registration, BigInt.from(30));
    return accept;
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
              'vaultName',
              'vaultNameVerified',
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
      safeSaveVault(session, access: macosSafeWriteAccess, isCurrent: () => current);
  for (final revisionChanged in [false, true]) {
    test('workspace rechecks the revision after renewing write access: changed=$revisionChanged', () async {
      final rust = RecoverySaveApi();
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
        authorizeWrite: () async {
          renewals++;
          if (revisionChanged) rust.observedRevision += BigInt.one;
          return true;
        },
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

  for (final outcome in ['saved', 'rejected', 'uncertain', 'password', 'late lock']) {
    test('document recovery only publishes a confirmed save: $outcome', () async {
      final recovery = RecoverySaveApi();
      RustLib.dispose();
      RustLib.initMock(api: recovery);
      if (outcome == 'uncertain') recovery.failure = frb.BridgeSaveError.commitUncertain;
      if (outcome == 'password') {
        recovery.restoreFailure = frb.BridgeRecoveryUnlockError.authenticationFailed;
      }
      final access = RestoreAccess(
        outcome != 'rejected',
        duringClose: outcome == 'late lock' ? () => current = false : null,
      );
      const linux = MethodChannel('test/linux-recovery-save');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final saves = <String>[];
      messenger.setMockMethodCallHandler(linux, (call) async {
        saves.add(call.method);
        return call.method == 'prepareDocumentSaveScope' ? 23 : true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(linux, null));

      final restore = restoreDocumentAndSave(
        host: BigInt.two,
        source: BigInt.from(3),
        selection: 'synthetic',
        password: 'synthetic-only',
        access: access,
        saveAccess: (writer) => LinuxDocumentSafeWriteAccess(
          writer, () => const frb.BridgeSafeSavePolicy(automaticEnabled: true, retentionLimit: 12), channel: linux,
        ),
        isCurrent: () => current,
      );
      if (outcome == 'saved') {
        final restored = await restore;
        expect(restored.unlock.sessionHandle, BigInt.one);
        expect(restored.writer, 17);
      } else {
        final code = switch (outcome) {
          'password' => 'core_5',
          'uncertain' => 'core_15',
          _ => 'core_4',
        };
        await expectLater(
          restore,
          throwsA(isA<PlatformException>().having((error) => error.code, 'code', code)),
        );
      }
      final attemptedSave = outcome != 'rejected' && outcome != 'password';
      expect(access.calls, ['open', if (outcome != 'password') 'claim', 'close']);
      expect(recovery.abandoned, ['rejected', 'uncertain'].contains(outcome) ? 1 : 0);
      expect(recovery.calls, attemptedSave ? 1 : 0);
      expect(saves, !attemptedSave
          ? isEmpty
          : ['prepareDocumentSaveScope', 'closeDocumentSaveScope']);
    });
  }

  test('Linux scope reuses one registration and closes a late grant exactly once', () async {
    const linux = MethodChannel('test/linux-document-scope-race');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final pending = Completer<int>();
    final calls = <String>[];
    messenger.setMockMethodCallHandler(linux, (call) async {
      calls.add(call.method);
      if (call.method == 'prepareDocumentSaveScope') return pending.future;
      expect(call.arguments, {
        'host': 2, 'handle': 1, 'epoch': 1, 'writer': 17, 'registration': 23,
      });
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(linux, null));
    final access = LinuxDocumentSafeWriteAccess(17, () => const frb.BridgeSafeSavePolicy(automaticEnabled: true, retentionLimit: 12), channel: linux);
    final stale = throwsA(
      isA<PlatformException>().having((error) => error.code, 'code', 'stale'),
    );
    final first = expectLater(access.scope(session), stale);
    final second = expectLater(access.scope(session), stale);
    final close = access.close(session);
    pending.complete(23);
    await Future.wait([first, second, close]);
    await access.close(session);
    await expectLater(access.scope(session), stale);
    expect(calls, ['prepareDocumentSaveScope', 'closeDocumentSaveScope']);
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
        () => policy,
        channel: linux,
      );
      final saving = safeSaveVault(
        session,
        expectedRevision: 4,
        isCurrent: () => current,
        access: outcome.endsWith('close-error') ? _FailingClose(scope) : scope,
      );
      if (!revoked && !uncertain) {
        expect((await saving).savedRevision, BigInt.from(4));
      } else {
        await expectLater(
          saving,
          throwsA(isA<PlatformException>().having(
            (error) => error.code, 'code', revoked ? 'core_4' : 'core_15',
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
  test('revocation during settings read prevents the Rust save', () async {
    final access = MacosSafeWriteAccess(channel, () async {
      current = false;
      return const frb.BridgeSafeSavePolicy(
        automaticEnabled: true,
        retentionLimit: 6,
      );
    });
    await expectLater(
      safeSaveVault(session, access: access, isCurrent: () => current),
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
  test('captured revision skips preflight and only reads exact saved title afterwards', () async {
    await safeSaveVault(session, expectedRevision: 4, access: macosSafeWriteAccess, isCurrent: () => current);
    expect(api.expected, BigInt.from(4));
    expect(api.revisionReads, 1);
    expect(refreshArguments.single['vaultName'], 'Synthetic Vault');
    expect(refreshArguments.single['vaultNameVerified'], true);
  });
  test(
    'captured revision cannot acknowledge another committed candidate',
    () async {
      await expectLater(
        safeSaveVault(session, expectedRevision: 3, access: macosSafeWriteAccess, isCurrent: () => current),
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
  test('confirmed title is read after persistence and passed with exact writer identity', () async {
    final result = await save();
    expect(result.phase, frb.BridgeSavePhase.clean);
    expect(api.revisionReads, 2);
    expect(refreshArguments.single['vaultName'], 'Synthetic Vault');
    expect(refreshArguments.single['vaultNameVerified'], true);
    expect(api.calls, 1);
  });
  test(
    'verified absent vault name remains distinguishable from an unread title',
    () async {
      api.vaultName = null;
      expect((await save()).phase, frb.BridgeSavePhase.clean);
      expect(refreshArguments.single['vaultName'], null);
      expect(refreshArguments.single['vaultNameVerified'], true);
      expect(api.calls, 1);
    },
  );
  for (final error in [
    frb.BridgeReadError.internal,
    frb.BridgeReadError.staleEpoch,
    PlatformException(code: 'transport'),
  ]) {
    test(
      'title read failure $error still refreshes the saved bookmark without replaying save',
      () async {
        api.afterSaveReadError = error;
        expect((await save()).phase, frb.BridgeSavePhase.clean);
        expect(api.calls, 1);
        expect(refreshed, 1);
        expect(refreshArguments.single['vaultNameVerified'], false);
        expect(refreshArguments.single['vaultName'], null);
      },
    );
  }
  for (final metadata in [
    frb.BridgeVaultSettings(
      epoch: BigInt.from(2),
      revision: BigInt.from(4),
      name: 'wrong epoch',
    ),
    frb.BridgeVaultSettings(
      epoch: BigInt.one,
      revision: BigInt.from(5),
      name: 'newer mutation',
    ),
    frb.BridgeVaultSettings(
      epoch: BigInt.one,
      revision: BigInt.from(3),
      name: 'old mutation',
    ),
    frb.BridgeVaultSettings(
      epoch: BigInt.one,
      revision: BigInt.from(-1),
      name: 'invalid revision',
    ),
  ]) {
    test(
      'mismatched title ${metadata.name} is never published for the saved revision',
      () async {
        api.afterSaveMetadata = metadata;
        expect((await save()).revision, BigInt.from(4));
        expect(api.calls, 1);
        expect(refreshed, 1);
        expect(refreshArguments.single['vaultNameVerified'], false);
        expect(refreshArguments.single['vaultName'], null);
      },
    );
  }
  test('over-limit typed title cannot prevent bookmark refresh or change save success', () async {
    api.afterSaveMetadata = frb.BridgeVaultSettings(
      epoch: BigInt.one,
      revision: BigInt.from(4),
      name: List.filled(10923, '库').join(),
    );
    expect((await save()).phase, frb.BridgeSavePhase.clean);
    expect(refreshArguments.single['vaultNameVerified'], false);
    expect(refreshArguments.single['vaultName'], null);
    expect(api.calls, 1);
  });
  test('lock during saved title read suppresses every platform refresh without another write', () async {
    api.duringAfterSaveRead = () async {
      current = false;
    };
    await expectLater(
      save(),
      throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'core_4')),
    );
    expect(api.calls, 1);
    expect(refreshed, 0);
  });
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
