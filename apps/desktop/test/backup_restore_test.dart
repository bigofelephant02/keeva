import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/platform/safe_write_access.dart';
import 'package:keeplune/platform/linux_documents.dart';
import 'package:keeplune/application/vault_workspace_access.dart';
import 'package:keeplune/application/backup_browser_flow.dart';
import 'package:keeplune/bridge/backup_browser.dart';
import 'package:keeplune/bridge/backup_restore.dart';
import 'package:keeplune/bridge/editing_state.dart';
import 'package:keeplune/src/rust/api.dart' as frb;
import 'package:keeplune/src/rust/frb_generated.dart';

import 'flutter_test_config.dart';

class RestoreApi extends SyntheticRustApi {
  int calls = 0;
  Object? failure;
  Future<void> Function()? onRestore;
  frb.BridgeSafeSaveRequest? write;
  BigInt? revision;
  int? retention;
  frb.BridgeBackupRestoreResult? receipt;
  BigInt observedRevision = BigInt.from(8);
  bool canSave = true;

  @override
  Future<frb.BridgeSessionWriteState> crateApiQuerySessionWriteState({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
  }) async => frb.BridgeSessionWriteState(
    epoch: epoch,
    revision: observedRevision,
    dirty: false,
    canSave: canSave,
    needsRecovery: false,
    readOnlyReasons: const [],
  );

  @override
  Future<frb.BridgeBackupRestoreResult> crateApiRestoreVerifiedBackup({
    required frb.BridgeSafeSaveRequest request,
    required frb.BridgeBackupReadRequest read,
    required BigInt verifiedToken,
    required BigInt expectedRevision,
    required int retentionLimit,
    required String password,
  }) async {
    calls++;
    write = request;
    revision = expectedRevision;
    retention = retentionLimit;
    expect(password, 'synthetic-existing-only');
    await onRestore?.call();
    if (failure != null) throw failure!;
    return receipt ??
        frb.BridgeBackupRestoreResult(
          host: request.hostHandle,
          writer: request.writer,
          sessionHandle: request.sessionHandle,
          epoch: request.epoch,
          readRegistration: read.registration,
          verifiedToken: verifiedToken,
        );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dev.keeplune/core');
  const session = BridgeUnlockState(
    host: 2,
    handle: 1,
    epoch: 3,
    editable: true,
    selection: 'synthetic',
  );
  late RestoreApi api;
  late BackupReadScope read;
  late frb.BridgeBackupVerification verification;
  late bool current;
  late int scopeCalls;
  setUp(() {
    api = RestoreApi();
    RustLib.dispose();
    RustLib.initMock(api: api);
    current = true;
    scopeCalls = 0;
    read = BackupReadScope(
      frb.BridgeBackupReadRequest(
        hostHandle: BigInt.from(2),
        sourceHandle: BigInt.from(4),
        sourceEpoch: BigInt.from(5),
        registration: BigInt.from(6),
        sessionHandle: BigInt.one,
        epoch: BigInt.from(3),
      ),
    );
    verification = frb.BridgeBackupVerification(
      registration: BigInt.from(6),
      sourceEpoch: BigInt.from(5),
      total: BigInt.one,
      verifiedToken: BigInt.from(7),
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          // The platform may lend scopes, but must never receive a password or restore command.
          expect(call.method, 'saveScopeIdentity');
          expect(call.arguments, {'handle': 1, 'epoch': 3});
          scopeCalls++;
          return {
            'host': 2,
            'writer': 17,
            'handle': 1,
            'epoch': 3,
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
  Future<void> restore() => restoreVerifiedBackup(
    session: session,
    read: read,
    verification: verification,
    expectedRevision: BigInt.from(8),
    password: 'synthetic-existing-only',
    access: macosSafeWriteAccess,
    isCurrent: () => current,
  );
  Matcher code(String value) =>
      throwsA(isA<PlatformException>().having((e) => e.code, 'code', value));

  test('a failed reopen never closes a selection adopted in the meantime', () async {
    var current = true;
    var closed = false;
    final reopened = await reopenRestoredVault(
      uncertain: false,
      isCurrent: () => current,
      reopen: () async {
        current = false;
        throw PlatformException(code: 'file_access');
      },
      closeUncertain: () async { closed = true; },
    );
    expect(reopened, isFalse);
    expect(closed, isFalse);
  });

  test('document restore rejects a changed revision and closes its exact write grant', () async {
    const linux = MethodChannel('test/document-backup-restore');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <String>[];
    messenger.setMockMethodCallHandler(linux, (call) async {
      calls.add(call.method);
      final args = call.arguments as Map;
      expect(args['host'], 2);
      expect(args['writer'], 17);
      expect(args.containsKey('password'), isFalse);
      if (call.method == 'prepareDocumentSaveScope') return 23;
      expect(args['registration'], 23);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(linux, null));
    final access = RustVaultWorkspaceAccess(
      session,
      () => current,
      writeAccess: () => LinuxDocumentSafeWriteAccess(
        17, () => const frb.BridgeSafeSavePolicy(automaticEnabled: true, retentionLimit: 6), channel: linux,
      ),
    );
    final confirmed = await access.documentCleanRevision();
    Future<void> run() => access.restoreBackup(
      read, verification, 'synthetic-existing-only', confirmed,
      isCommandCurrent: () => true,
    );
    api.observedRevision += BigInt.one;
    await expectLater(run(), code('core_10'));
    expect(calls, isEmpty);
    expect(api.calls, 0);
    api.observedRevision = confirmed;
    await run();
    expect(api.calls, 1);
    expect(api.revision, confirmed);
    expect(calls, ['prepareDocumentSaveScope', 'closeDocumentSaveScope']);
  });

  test('renewed restore authorization cannot write a revision changed during renewal', () async {
    final confirmed = api.observedRevision;
    api.canSave = false;
    var renewals = 0;
    final workspace = RustVaultWorkspaceAccess(
      session,
      () => current,
      writeAccess: () => macosSafeWriteAccess,
      authorizeWrite: () async {
        renewals++;
        api.canSave = true;
        api.observedRevision += BigInt.one;
        return true;
      },
    );
    await expectLater(
      workspace.restoreBackup(
        read, verification, 'synthetic-existing-only', confirmed,
        isCommandCurrent: () => current,
      ),
      code('core_10'),
    );
    expect(renewals, 1);
    expect(scopeCalls, 0);
    expect(api.calls, 0);
  });

  for (final revoke in [false, true]) {
    test('mutation never borrows a scope after authorization changes its target: $revoke', () async {
      final revision = api.observedRevision;
      api.canSave = false;
      var renewals = 0;
      final workspace = RustVaultWorkspaceAccess(
        session,
        () => current,
        writeAccess: () => macosSafeWriteAccess,
        authorizeWrite: () async {
          renewals++;
          api.canSave = true;
          if (revoke) {
            current = false;
          } else {
            api.observedRevision += BigInt.one;
          }
          return true;
        },
      );
      expect(await workspace.documentCleanRevision(), revision);
      expect(renewals, 0);
      await expectLater(
        workspace.mutateStructure(
          {'kind': 'empty_recycle_bin'},
          revision.toInt(),
          isCurrent: () => current,
        ),
        code(revoke ? 'core_4' : 'core_10'),
      );
      expect(renewals, 1);
      expect(scopeCalls, 0);
    });
  }

  test('typed restore carries frozen revision and retention even when automatic backup disabled', () async {
    await restore();
    expect(api.calls, 1);
    expect(api.revision, BigInt.from(8));
    expect(api.retention, 6);
    expect(api.write!.registration, BigInt.from(23));
    expect(scopeCalls, 1);
  });
  test(
    'stale read verification rejects before borrowing write authority',
    () async {
      verification = frb.BridgeBackupVerification(
        registration: BigInt.from(99),
        sourceEpoch: BigInt.from(5),
        total: BigInt.one,
        verifiedToken: BigInt.from(7),
      );
      await expectLater(restore(), code('core_4'));
      expect(scopeCalls, 0);
      expect(api.calls, 0);
    },
  );
  test('revoked operation never dispatches', () async {
    current = false;
    await expectLater(restore(), code('core_4'));
    expect(api.calls, 0);
  });
  for (final entry in {
    frb.BridgeBackupRestoreError.authenticationFailed: 'core_5',
    frb.BridgeBackupRestoreError.conflict: 'core_10',
    frb.BridgeBackupRestoreError.backupFailed: 'core_14',
    frb.BridgeBackupRestoreError.commitUncertain: 'core_15',
    frb.BridgeBackupRestoreError.internal: 'core_15',
  }.entries) {
    test('typed ${entry.key.name} maps without retry', () async {
      api.failure = entry.key;
      await expectLater(restore(), code(entry.value));
      expect(api.calls, 1);
    });
  }
  test('unknown transport failure cannot prove original file intact', () async {
    api.failure = StateError('synthetic transport failure');
    await expectLater(restore(), code('core_15'));
    expect(api.calls, 1);
  });
  test(
    'untyped platform exception after dispatch is uncertain and sanitized',
    () async {
      api.failure = PlatformException(
        code: 'private',
        message: 'private diagnostic',
      );
      await expectLater(restore(), code('core_15'));
      expect(api.calls, 1);
    },
  );
  test('late successful receipt is uncertain, never retried', () async {
    api.onRestore = () async {
      current = false;
    };
    await expectLater(restore(), code('core_15'));
    expect(api.calls, 1);
  });
  test('receipt for another verification is uncertain', () async {
    api.receipt = frb.BridgeBackupRestoreResult(
      host: BigInt.from(2),
      writer: BigInt.from(17),
      sessionHandle: BigInt.one,
      epoch: BigInt.from(3),
      readRegistration: BigInt.from(6),
      verifiedToken: BigInt.from(99),
    );
    await expectLater(restore(), code('core_15'));
    expect(api.calls, 1);
  });
}
