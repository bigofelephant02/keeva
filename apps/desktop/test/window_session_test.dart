import 'dart:async';

import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/application/window_session.dart';
import 'package:keeplune/application/vault_workspace_access.dart';
import 'package:keeplune/bridge/editing_state.dart';
import 'package:keeplune/platform/contracts.dart' show VaultLocation;
import 'package:keeplune/src/rust/api.dart' show BridgeWindowLockEvent;

const session = BridgeUnlockState(
  host: 2,
  handle: 1,
  epoch: 1,
  editable: true,
  selection: 'synthetic-source',
);

void main() {
  test('close approval expires when the selection changes within the same operation', () async {
    final controller = WindowSessionController();
    addTearDown(controller.dispose);
    final preparation = Completer<bool>();
    final approval = controller.approveWindowClose(
      conflictExit: false,
      isWindowActive: () => true,
      prepareClose: (_) => preparation.future,
      saveSubmitted: (_) async => throw StateError('a stale close must not save'),
      retireDocument: () async => throw StateError('a stale close must not retire'),
    );
    final operation = controller.value.operation;
    controller.publishSelection(const VaultLocation(
      selection: 'replacement',
      name: 'Replacement.kdbx',
    ));
    expect(controller.value.operation, operation);
    preparation.complete(true);
    expect(await approval, isFalse);
  });

  test('refreshing the selected file retains its title and navigation', () {
    var resets = 0;
    final controller = WindowSessionController(resetNavigation: () => resets++);
    addTearDown(controller.dispose);
    controller.publishSelection(const VaultLocation(
      selection: 'synthetic-source',
      name: 'Original.kdbx',
    ));
    controller.vaultTitle = 'Synthetic title';

    controller.publishSelection(
      const VaultLocation(selection: 'synthetic-source', name: 'Refreshed.kdbx'),
      refreshing: true,
    );

    expect(controller.selectedFilename, 'Refreshed.kdbx');
    expect(controller.vaultTitle, 'Synthetic title');
    expect(resets, 1);
  });

  test('late unlock cannot publish after a lock operation supersedes it', () {
    final container = ProviderContainer.test();
    final controller = container.read(windowSessionProvider);
    final unlocking = controller.advance();
    controller.retireSession(retainSelection: true);
    expect(controller.value.publish(session, operation: unlocking), isNull);
    expect(container.read(windowSessionProvider).value.session, isNull);
    final reopening = controller.advance();
    expect(controller.value.publish(session, operation: reopening)?.session, same(session));
    expect(controller.value.publish(session, operation: unlocking), isNull);
  });

  test('retirement publishes a single state even if source cleanup fails', () async {
    final container = ProviderContainer.test();
    final controller = container.read(windowSessionProvider);
    controller.value = WindowSession(operation: controller.value.operation + 1, session: session);
    final operation = controller.advance(createWorkspace: RustVaultWorkspaceAccess.new);
    final access = controller.workspace!;
    var revoked = false;
    final updates = <WindowSession>[];
    container.listen(windowSessionProvider, (_, controller) => updates.add(controller.value));

    final cleanupFailure = PlatformException(code: 'vault_revocation_unconfirmed');
    await controller.finishLock(
      event: BridgeWindowLockEvent.manual,
      retire: () {
        controller.retireSession(
          retainSelection: true,
          revokeCapabilities: () {
            expect(access.active, isFalse);
            expect(controller.workspace, isNull);
            expect(controller.value.session, isNull);
            revoked = true;
          },
        );
        return cleanupFailure;
      },
      isWindowActive: () => true,
      revoke: null,
      onRevoking: (_) {},
      onFailure: (failure) => expect(failure, same(cleanupFailure)),
      inspectRecovery: null,
    );
    expect(revoked, isTrue);
    expect(updates.single.operation, operation + 1);
    expect(updates.single.session, isNull);
  });

  test('unconfirmed host lock does not inspect or reopen recovery', () async {
    final controller = WindowSessionController();
    addTearDown(controller.dispose);
    controller.publishSelection(const VaultLocation(
      selection: 'synthetic', name: 'Synthetic.kdbx',
    ));
    PlatformException? failure;
    await controller.finishLock(
      event: BridgeWindowLockEvent.manual,
      retire: () {
        controller.retireSession(retainSelection: true);
        return null;
      },
      isWindowActive: () => true,
      revoke: () async => throw StateError('synthetic revocation failure'),
      onRevoking: (_) {},
      onFailure: (error) => failure = error,
      inspectRecovery: () async => fail('Retirement must be confirmed first'),
    );
    expect(failure?.code, 'vault_revocation_unconfirmed');
    expect(controller.canAuthenticateSelection, isFalse);
  });

  test('late lock failure cannot invalidate a replacement selection', () async {
    final controller = WindowSessionController();
    addTearDown(controller.dispose);
    controller.publishSelection(const VaultLocation(
      selection: 'old-selection',
      name: 'Original.kdbx',
    ));
    final revocation = Completer<void>();
    final started = Completer<void>();
    final lock = controller.finishLock(
      event: BridgeWindowLockEvent.manual,
      retire: () {
        controller.retireSession(retainSelection: true);
        return null;
      },
      isWindowActive: () => true,
      revoke: () {
        started.complete();
        return revocation.future;
      },
      onRevoking: (_) {},
      onFailure: (_) => fail('The retired selection cannot report a failure'),
      inspectRecovery: null,
    );
    await started.future;
    final operation = controller.value.operation;
    controller.publishSelection(const VaultLocation(
      selection: 'new-selection',
      name: 'Replacement.kdbx',
    ));
    expect(controller.value.operation, operation);
    revocation.completeError(StateError('Synthetic revocation failure'));
    await lock;
    expect(controller.canAuthenticateSelection, isTrue);
  });

  test('selection replacement publishes its new file label with no old session', () {
    final controller = WindowSessionController();
    addTearDown(controller.dispose);
    controller.clearSession(
      selection: (id: session.selection, filename: 'Original.kdbx'),
    );
    final started = controller.advance();
    controller.value = controller.value.withSession(session);
    controller.vaultTitle = 'Original title';
    controller.advance(createWorkspace: RustVaultWorkspaceAccess.new);
    final access = controller.workspace!;
    final observed = <(String?, String?, BridgeUnlockState?)>[];
    controller.addListener(() {
      observed.add((controller.selectedSource, controller.selectedFilename, controller.value.session));
      expect(controller.vaultTitle, isNull);
      expect(access.active, isFalse);
    });

    controller.clearSession(
      revokePending: true,
      selection: (id: 'new-selection', filename: 'Replacement.kdbx'),
    );
    expect(observed, [('new-selection', 'Replacement.kdbx', null)]);
    expect(controller.value.publish(session, operation: started), isNull);
  });

  test('typed session identity is stable across window operations', () {
    final container = ProviderContainer.test();
    final controller = container.read(windowSessionProvider);
    controller.value = WindowSession(
      operation: controller.value.operation + 1,
      session: const BridgeUnlockState(
        host: 1, handle: 1, epoch: 9, editable: true, selection: 'synthetic-source',
      ),
    );
    final captured = container.read(windowSessionProvider).value.session!;
    controller.advance();
    expect(
      identical(captured, container.read(windowSessionProvider).value.session),
      isTrue,
    );
    controller.clearSession();
    expect(container.read(windowSessionProvider).value.session, isNull);
    controller.value = WindowSession(operation: controller.value.operation + 1, session: session);
    expect(
      identical(captured, container.read(windowSessionProvider).value.session),
      isFalse,
    );
  });

  test('workspace access is reused only while its window session is current', () {
    final container = ProviderContainer.test();
    final controller = container.read(windowSessionProvider);
    controller.value = WindowSession(operation: controller.value.operation + 1, session: session);

    controller.advance(createWorkspace: RustVaultWorkspaceAccess.new);
    final first = controller.workspace!;
    expect(controller.workspace, same(first));
    expect(first.active, isTrue);

    controller.advance();
    expect(first.active, isFalse);
    expect(controller.workspace, isNull);
    controller.advance(createWorkspace: RustVaultWorkspaceAccess.new);
    final next = controller.workspace!;
    expect(next, isNot(same(first)));
    expect(next.active, isTrue);

    controller.clearSession(revokePending: true);
    expect(next.active, isFalse);
    expect(controller.workspace, isNull);
  });

  test('advancing with a retained session publishes its new workspace atomically', () {
    final controller = WindowSessionController();
    addTearDown(controller.dispose);
    controller.value = WindowSession(operation: controller.value.operation + 1, session: session);
    controller.advance(createWorkspace: RustVaultWorkspaceAccess.new);
    final old = controller.workspace!;
    controller.addListener(() {
      expect(old.active, isFalse);
      expect(controller.workspace?.session, same(session));
      expect(controller.workspace?.active, isTrue);
    });

    controller.advanceKeepingWorkspace();
  });

  test('window scope does not share its session or operation counter', () {
    final first = ProviderContainer.test();
    final second = ProviderContainer.test();
    final controller = first.read(windowSessionProvider);
    controller.value = WindowSession(operation: controller.value.operation + 1, session: session);
    expect(second.read(windowSessionProvider).value.session, isNull);
    expect(second.read(windowSessionProvider).value.operation, 0);
  });
}
