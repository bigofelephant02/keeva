import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/bridge/session_write_state.dart';
import 'package:keeplune/bridge/vault_unlock.dart' show VaultUnlockReceipt;
import 'package:keeplune/application/window_session.dart';
import 'package:keeplune/application/vault_workspace_access.dart';
import 'package:keeplune/platform/recovery_directory_access.dart';
import 'package:keeplune/bridge/editing_state.dart';
import 'package:keeplune/src/rust/api.dart' as frb;
import 'package:keeplune/src/rust/frb_generated.dart';

import 'flutter_test_config.dart';

class StateApi extends SyntheticRustApi {
  int calls = 0, epoch = 1, abandoned = 0;
  bool save = false, dirty = true;
  Object? failure;
  void Function()? completing;
  @override
  Future<void> crateApiAbandonVaultUnlock({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
  }) async {
    expectSync(hostHandle, BigInt.two);
    expectSync(sessionHandle, BigInt.one);
    expectSync(epoch, BigInt.one);
    abandoned++;
  }

  @override
  Future<frb.BridgeRecoveryState> crateApiQueryRecoveryState({
    required BigInt hostHandle,
    required BigInt sourceHandle,
    required BigInt registration,
  }) async => frb.BridgeRecoveryState(
    host: hostHandle,
    source: sourceHandle,
    registration: registration,
    sourceEpoch: BigInt.one,
    disposition: frb.BridgeRecoveryDisposition.none,
  );

  @override
  Future<frb.BridgeSessionWriteState> crateApiQuerySessionWriteState({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
  }) async {
    calls++;
    expectSync(hostHandle, BigInt.two);
    expectSync(sessionHandle, BigInt.one);
    expectSync(epoch, BigInt.one);
    if (failure != null) throw failure!;
    completing?.call();
    return frb.BridgeSessionWriteState(
      epoch: BigInt.from(this.epoch),
      revision: BigInt.from(7),
      dirty: dirty,
      canSave: save,
      needsRecovery: false,
      readOnlyReasons: [frb.BridgeReadOnlyReason.writePermissionRequired],
    );
  }
}

const session = BridgeUnlockState(
  host: 2,
  handle: 1,
  epoch: 1,
  editable: false,
  selection: 'synthetic',
);
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late StateApi api;
  late bool current;
  setUp(() {
    RustLib.dispose();
    api = StateApi();
    RustLib.initMock(api: api);
    current = true;
  });
  Future<frb.BridgeSessionWriteState> read() =>
      readSessionWriteState(session, isCurrent: () => current);
  test('read-only session reads typed dirty and permission reasons without a writer', () async {
    final s = await read();
    expect(s.dirty, true);
    expect(s.canSave, false);
    expect(s.readOnlyReasons, [
      frb.BridgeReadOnlyReason.writePermissionRequired,
    ]);
  });
  test('before and after request revocation refuses publication', () async {
    current = false;
    await expectLater(read(), throwsA(isA<PlatformException>()));
    expect(api.calls, 0);
    current = true;
    api.completing = () => current = false;
    await expectLater(read(), throwsA(isA<PlatformException>()));
  });
  test('a clean state cannot authorize leaving if observation retires its session', () async {
    api.dirty = false;
    final workspace = RustVaultWorkspaceAccess(session, () => current);
    final finished = await workspace.finishSubmittedChanges(
      isCommandCurrent: () => true,
      onObserved: (_) => current = false,
      saveRevision: (_) async => fail('a retired session cannot save'),
    );
    expect(finished, isFalse);
    expect(api.calls, 1);
  });

  test('a session without a workspace cannot finish a vault switch', () async {
    final controller = WindowSessionController();
    addTearDown(controller.dispose);
    expect(await controller.finishSubmittedChanges(isCurrent: () => true), isTrue);

    controller.value = controller.value.withSession(session);
    expect(await controller.finishSubmittedChanges(isCurrent: () => true), isFalse);
    expect(api.calls, 0);
  });

  Future<PublishedVaultUnlock?> confirmUnlock(
    WindowSessionController controller, {
    required Future<VaultUnlockReceipt> Function() authenticate,
    required Future<void> Function(VaultUnlockReceipt) reject,
    required bool Function() isCurrent,
  }) {
    controller.advance();
    return controller.unlockWorkspace(
      usingPassword: true,
      isCurrent: isCurrent,
      initialize: null,
      onConflict: (_) async => fail('unexpected conflict'),
      prepareSource: (_, _) => (
        isCurrent: () => true,
        readRecovery: RecoveryDirectoryAccess.prepared((selection) async => RecoveryDirectoryLease(
          selection: selection,
          host: BigInt.two,
          source: BigInt.from(3),
          registration: BigInt.from(4),
          release: () async {},
        )),
        cleanupRecovery: null,
        prepareQuickMetadata: null,
        closeSource: null,
        rejectUnlock: reject,
        bindWriter: (_, _) => null,
        bindWorkspace: (receipt, current, _) => RustVaultWorkspaceAccess(receipt.session, current),
        authenticate: (_, _, {required allowWriter}) => authenticate(),
        authorizeRecovery: null,
        authenticateRecovery: null,
      ),
    );
  }

  test('workspace publication cancels a revoked unlock but reports live failure', () async {
    final controller = WindowSessionController()
      ..clearSession(selection: (id: session.selection, filename: null));
    addTearDown(controller.dispose);
    var rejected = 0;
    Future<PublishedVaultUnlock?> confirm() => confirmUnlock(
      controller,
      authenticate: () async => const VaultUnlockReceipt(session, vaultName: 'Synthetic'),
      isCurrent: () => current,
      reject: (_) async {
        rejected++;
        expect(api.abandoned, rejected);
      },
    );
    var published = false;
    controller.addListener(() {
      if (controller.value.session == null) return;
      published = true;
      expect(controller.vaultTitle, 'Synthetic');
      expect(controller.workspace?.active, isTrue);
    });

    api.completing = () => controller.clearSession(revokePending: true);
    expect(await confirm(), isNull);
    expect(controller.value.session, isNull);

    api.completing = () => controller.clearSession(selection: (id: 'other-source', filename: null));
    expect(await confirm(), isNull);
    expect(controller.value.session, isNull);

    controller.clearSession(selection: (id: session.selection, filename: null));
    api.completing = null;
    expect(await confirm(), isNotNull);
    expect(controller.value.session, same(session));
    expect(published, isTrue);
    expect(rejected, 2);
    expect(api.abandoned, 2);

    controller.clearSession(revokePending: true);
    api.failure = frb.BridgeReadError.internal;
    await expectLater(confirm(), throwsA(isA<PlatformException>()));
    expect(controller.value.session, isNull);
    expect(rejected, 3);
  });
  test('a rejected unlock surfaces a missing platform revocation', () async {
    final controller = WindowSessionController()
      ..clearSession(selection: (id: session.selection, filename: null));
    addTearDown(controller.dispose);

    await expectLater(
      confirmUnlock(
        controller,
        isCurrent: () => true,
        authenticate: () async {
          controller.clearSession(revokePending: true);
          return const VaultUnlockReceipt(session, vaultName: 'Synthetic');
        },
        reject: (_) async => throw UnimplementedError('synthetic revocation'),
      ),
      throwsA(isA<UnimplementedError>()),
    );
    expect(api.abandoned, 1);
    expect(controller.value.session, isNull);
  });

  test(
    'epoch mismatch and inconsistent save/restrictions refuse results',
    () async {
      api.epoch = 2;
      await expectLater(read(), throwsA(isA<PlatformException>()));
      api.epoch = 1;
      api.save = true;
      await expectLater(read(), throwsA(isA<PlatformException>()));
    },
  );
  test('transport and typed failures never expose exception details', () async {
    for (final failure in [
      frb.BridgeReadError.conflict,
      frb.BridgeReadError.internal,
      StateError('PRIVATE_STATE_DETAIL'),
    ]) {
      api.failure = failure;
      try {
        await read();
        fail('must fail');
      } on PlatformException catch (e) {
        expect(e.toString(), isNot(contains('PRIVATE_STATE_DETAIL')));
        expect(e.details, isNull);
      }
    }
  });
}
