import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:keeplune/platform/composition.dart';
import 'package:keeplune/platform/document_files.dart';
import 'package:keeplune/platform/recovery_directory_access.dart';
import 'package:keeplune/bridge/recovery_state.dart';
import 'package:keeplune/src/rust/api.dart' as core;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Windows host opens a synthetic read-only vault', (_) async {
    const fixture = String.fromEnvironment('KEELUNE_SYNTHETIC_FIXTURE');
    expect(fixture, isNotEmpty);
    final services = createPlatformServices(TargetPlatform.windows);
    // An expired request exercises native dispatch without changing the
    // interactive user's system clipboard.
    const content = MethodChannel('dev.keeplune/content');
    expect(await content.invokeMethod<bool>('copySensitiveText', {
      'text': 'synthetic',
      'notAfterUnixSeconds': 1,
    }), isFalse);
    expect(await content.invokeMethod<int>('clipboardNoticeSeconds'), isNull);
    await services.requireCoreRuntime().initialize();
    final files = services.vaultFiles! as DocumentFiles;
    final original = await files.reopen(File(fixture).absolute.path);
    var selection = original;
    final host = core.createDocumentHost();
    try {
      final directory = await Directory.systemTemp.createTemp('keelune-creation-');
      addTearDown(() => directory.delete(recursive: true));
      final target = File('${directory.path}/new.kdbx');
      const windows = MethodChannel('dev.keeplune/windows');
      const attemptId = 'synthetic-creation';
      final scope = (await windows.invokeMapMethod<String, Object?>(
        'prepareCreationScope',
        {'host': host.toInt(), 'attempt': attemptId, 'filename': 'new.kdbx',
          'syntheticTarget': target.path},
      ))!;
      try {
        final registration = BigInt.from(scope['registration']! as int);
        final prepared = await core.prepareVaultCreation(
          hostHandle: host, registration: registration, title: 'Synthetic',
          password: 'fixture-only',
        );
        await core.runVaultCreation(hostHandle: host, request: prepared.request,
          registration: registration, reconcile: false);
        final activated = await services.vaultCreationAccess!.activate(
          host: host.toInt(), request: prepared.request.toInt(),
          registration: registration.toInt(), attempt: attemptId,
        );
        expect(activated.selection, target.path);
        expect(await target.exists(), isTrue);
        const clientPath = String.fromEnvironment('KEELUNE_KEEPASSXC_CLI');
        if (clientPath.isNotEmpty) {
          final client = await Process.start(
            clientPath, ['db-info', '--quiet', target.path],
          );
          final drained = Future.wait([client.stdout.drain<void>(), client.stderr.drain<void>()]);
          client.stdin.writeln('fixture-only');
          await client.stdin.close();
          expect(await client.exitCode, 0);
          await drained;
        }
        selection = await files.refresh(activated.selection);
      } finally {
        await services.vaultCreationAccess!.close(attemptId);
      }
      final source = await core.openDocumentSource(
        hostHandle: host,
        encryptedPath: selection.encryptedPath,
      );
      core.adoptVaultSource(candidateHost: host, candidateSource: source);
      final directories = DocumentRecoveryDirectoryAccess(
        files.requireRecoveryRead(), host, source,
      );
      final route = await prepareRecoveryForUnlock(
        selection: selection.id,
        readAccess: directories.borrowRead,
        cleanupAccess: null,
        isCurrent: () => true,
      );
      expect(route, VaultUnlockRoute.ordinary);
      final cleanup = await directories.borrowCleanup(files.recoveryCleanup!, selection.id);
      try {
        await expectLater(
          core.cleanupSavedRecovery(hostHandle: host, sourceHandle: source,
              registration: cleanup.registration),
          throwsA(core.BridgeRecoveryCleanupError.notFound),
        );
      } finally {
        await cleanup.release();
      }
      final attempt = core.prepareUnlockAttempt(
        hostHandle: host, sourceHandle: source,
      );
      final session = await core.unlockVault(
        hostHandle: host, sourceHandle: source, password: 'fixture-only',
        requestEditable: false, unlockAttempt: attempt,
      );
      expect(session.editable, isFalse);
      expect(session.vaultName, 'Synthetic');
      core.claimUnlockAttempt(
        hostHandle: host, sourceHandle: source, attempt: attempt,
        sessionHandle: session.sessionHandle, epoch: session.epoch,
      );
      expect((await core.hostStateTyped(hostHandle: host)).sessions, isNotEmpty);
      expect(await services.websiteLauncher!.open(
        host: host.toInt(),
        handle: session.sessionHandle.toInt(),
        epoch: session.epoch.toInt(),
        ticket: 1,
      ), isFalse);
      final locked = services.systemLockEvents!.first.then((_) {
        core.lockVaultSessions(hostHandle: host);
      });
      const channel = MethodChannel('dev.keeplune/session-lock');
      // The stream installs its native subscription asynchronously.
      await Future<void>.delayed(Duration.zero);
      await channel.invokeMethod<void>('postSyntheticSystemLock');
      await locked.timeout(const Duration(seconds: 10));
      expect((await core.hostStateTyped(hostHandle: host)).sessions, isEmpty);
    } finally {
      core.closeDocumentHost(hostHandle: host);
      await files.release(selection.id);
      if (original.id != selection.id) await files.release(original.id);
    }
  });
}
