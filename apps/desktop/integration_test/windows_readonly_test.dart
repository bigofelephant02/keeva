import 'dart:async';
import 'dart:io';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:keeplune/application/app_entry.dart';
import 'package:keeplune/application/document_vaults.dart';
import 'package:keeplune/application/window_session.dart';
import 'package:keeplune/main.dart' show KeepluneApp, buildVaultWindow;
import 'package:keeplune/platform/composition.dart';
import 'package:keeplune/platform/document_files.dart';
import 'package:keeplune/platform/contracts.dart';
import 'package:keeplune/platform/core_runtime.dart';
import 'package:keeplune/platform/rust_recent_vaults.dart';
import 'package:keeplune/platform/recovery_directory_access.dart';
import 'package:keeplune/platform/preference_storage.dart';
import 'package:keeplune/platform/vault_creation_access.dart';
import 'package:keeplune/bridge/recovery_state.dart';
import 'package:keeplune/bridge/editing_state.dart';
import 'package:keeplune/platform/safe_write_access.dart';
import 'package:keeplune/src/rust/api.dart' as core;

class _SyntheticCreationChannel extends MethodChannel {
  const _SyntheticCreationChannel(this.target) : super('dev.keeplune/windows');

  final String target;

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) {
    if (method == 'prepareCreationScope') {
      arguments = <String, Object?>{
        ...(arguments as Map<String, Object?>),
        'syntheticTarget': target,
      };
    }
    return super.invokeMethod<T>(method, arguments);
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final production = createPlatformServices(TargetPlatform.windows);
  final runtime = SharedCoreRuntime(production.requireCoreRuntime());

  testWidgets('Windows selected QR image reaches the Rust decoder', (_) async {
    await runtime.initialize();
    final images = production.totpQrImages!;
    expect(await images.select(), 'otpauth://totp/Synthetic?secret=JBSWY3DPEHPK3PXP');
    await expectLater(images.paste(), throwsA(isA<PlatformException>()));
  });

  testWidgets('Windows creation form publishes through the native create-only scope', (tester) async {
    final directory = await Directory.systemTemp.createTemp('keelune-create-form-');
    addTearDown(() => directory.delete(recursive: true));
    final target = File('${directory.path}/created.kdbx');
    final services = PlatformServices(
      runtime: runtime,
      vaultFiles: production.vaultFiles,
      secureInput: production.secureInput,
      clipboard: production.clipboard,
      recentHistory: RustRecentVaults(
        directory: () async => directory.path,
        files: production.vaultFiles! as VaultFileReferenceAccess,
      ),
      preferences: RustPreferenceStorage(
        directory: () async => directory.path,
        legacy: const JsonPreferenceReader(MethodChannel('dev.keeplune/windows')),
        clearClipboard: () async {},
      ),
      vaultCreationAccess: ChannelVaultCreationAccess(_SyntheticCreationChannel(target.path)),
    );
    await tester.pumpWidget(ProviderScope(
      overrides: [platformServicesProvider.overrideWithValue(services)],
      child: const KeepluneApp(home: AppEntry(buildWindow: buildVaultWindow)),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('新建密码库'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('vault-name')), 'Synthetic Created');
    await tester.enterText(find.byKey(const Key('vault-password')), 'fixture-only');
    await tester.enterText(find.byKey(const Key('vault-confirmation')), 'fixture-only');
    await tester.tap(find.byKey(const Key('create-vault')));
    await tester.pumpAndSettle();
    final unlock = find.byKey(const Key('password'));
    for (var attempt = 0; attempt < 80 && unlock.evaluate().isEmpty; attempt++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(unlock, findsOneWidget);
    expect(await target.exists(), isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('Windows unlock form reaches the real Rust document host', (tester) async {
    const fixture = String.fromEnvironment('KEELUNE_SYNTHETIC_FIXTURE');
    expect(fixture, isNotEmpty);
    await runtime.initialize();
    final directory = await Directory.systemTemp.createTemp('keelune-form-');
    addTearDown(() => directory.delete(recursive: true));
    final history = RustRecentVaults(
      directory: () async => directory.path,
      files: production.vaultFiles! as VaultFileReferenceAccess,
    );
    final selected = await (production.vaultFiles! as DocumentFiles).reopen(fixture);
    await history.remember(VaultLocation(selection: selected.id, name: selected.name));
    final services = PlatformServices(
      runtime: runtime,
      vaultFiles: production.vaultFiles,
      recentHistory: history,
      secureInput: production.secureInput,
      clipboard: production.clipboard,
      preferences: RustPreferenceStorage(
        directory: () async => directory.path,
        legacy: const JsonPreferenceReader(MethodChannel('dev.keeplune/windows')),
        clearClipboard: () async {},
      ),
    );
    await tester.pumpWidget(ProviderScope(
      overrides: [platformServicesProvider.overrideWithValue(services)],
      child: const KeepluneApp(home: AppEntry(buildWindow: buildVaultWindow)),
    ));
    await tester.pumpAndSettle();
    final password = find.byKey(const Key('password'));
    for (var attempt = 0; attempt < 50 && password.evaluate().isEmpty; attempt++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(password, findsOneWidget);
    final editor = find.descendant(of: password, matching: find.byType(EditableText));
    expect(tester.widget<EditableText>(editor).obscureText, isTrue);
    await tester.enterText(password, 'fixture-only');
    await tester.tap(find.byKey(const Key('unlock')));
    await tester.pumpAndSettle();
    final entry = find.text('Synthetic mail');
    for (var attempt = 0; attempt < 50 && entry.evaluate().isEmpty; attempt++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(entry, findsOneWidget);
    expect(password, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('Windows recent reopen preserves an externally moved vault', (_) async {
    const fixture = String.fromEnvironment('KEELUNE_SYNTHETIC_FIXTURE');
    expect(fixture, isNotEmpty);
    await runtime.initialize();
    final directory = await Directory.systemTemp.createTemp('keelune-recent-moved-');
    addTearDown(() => directory.delete(recursive: true));

    const name = 'synthetic.kdbx';
    final original = await File(fixture).copy('${directory.path}/$name');
    final previous = await original.readAsBytes();
    final scope = sha256.convert(utf8.encode(name));
    final digest = sha256.convert(previous);
    final journal = [
      ...ascii.encode('KLSTORE2'),
      ...scope.bytes,
      1,
      ...digest.bytes,
      ...digest.bytes,
    ];
    final intent = await File('${directory.path}/.keeplune-transaction.intent')
        .writeAsBytes([...journal, ...sha256.convert(journal).bytes], flush: true);
    final staged = await File('${directory.path}/.keeplune-transaction.new')
        .writeAsBytes(previous, flush: true);
    final backup = await File('${directory.path}/.keeplune-backup-$scope.kdbx')
        .writeAsBytes(previous, flush: true);

    final files = production.vaultFiles! as DocumentFiles;
    final history = RustRecentVaults(
      directory: () async => directory.path,
      files: files as VaultFileReferenceAccess,
    );
    await history.remember(VaultLocation(selection: original.path, name: name));
    final moved = await original.rename('${directory.path}/externally-moved.kdbx');
    final window = WindowSessionController();
    final model = DocumentVaults(
      files,
      windowSession: window,
      recentHistory: history,
      resolveConflict: (_) async => fail('unexpected save conflict dialog'),
      prepareReplacement: (_) async => true,
    );
    addTearDown(() {
      model.dispose();
      window.dispose();
    });
    await model.vaultOpenFlow.refreshRecent();
    final recent = model.vaultOpenFlow.recentVaults.single;
    expect(await model.vaultOpenFlow.requestRecent(recent.id), isFalse);
    expect(model.error, contains('备份和恢复记录已保留'));
    expect(model.canReselect, isFalse);
    expect(await original.exists(), isFalse);
    expect(await moved.readAsBytes(), previous);
    expect(await backup.readAsBytes(), previous);
    expect(await staged.exists(), isTrue);
    expect(await intent.exists(), isTrue);
  });

  testWidgets('Windows host opens a synthetic read-only vault', (_) async {
    const fixture = String.fromEnvironment('KEELUNE_SYNTHETIC_FIXTURE');
    expect(fixture, isNotEmpty);
    const windowChannel = MethodChannel('dev.keeplune/window');
    final client = (await windowChannel
        .invokeMapMethod<String, Object?>('inspectSyntheticWindow'))!;
    expect(client['visible'], isFalse);
    expect(client['width'], greaterThan(0));
    expect(client['height'], greaterThan(0));
    for (final appearance in ['dark', 'light', 'system']) {
      expect(await windowChannel.invokeMethod<bool>('applyAppearance', appearance), isTrue);
    }
    final services = createPlatformServices(TargetPlatform.windows);
    // An expired request exercises native dispatch without changing the
    // interactive user's system clipboard.
    const content = MethodChannel('dev.keeplune/content');
    expect(await content.invokeMethod<bool>('copySensitiveText', {
      'text': 'synthetic',
      'notAfterUnixSeconds': 1,
    }), isFalse);
    expect(await content.invokeMethod<int>('clipboardNoticeSeconds'), isNull);
    await runtime.initialize();
    final files = services.vaultFiles! as DocumentFiles;
    final original = await files.reopen(File(fixture).absolute.path);
    var selection = original;
    final host = core.createDocumentHost();
    try {
      final directory = await Directory.systemTemp.createTemp('keelune-creation-');
      addTearDown(() => directory.delete(recursive: true));
      final target = File('${directory.path}/new.kdbx');
      const clientPath = String.fromEnvironment('KEELUNE_KEEPASSXC_CLI');
      const attachmentName = 'synthetic-attachment.bin';
      const entryTitle = 'Synthetic attachment entry';
      const attachmentBytes = [7, 0, 255, 42];
      Future<void> runClient(List<String> arguments) async {
        final client = await Process.start(clientPath, arguments);
        final drained = Future.wait([
          client.stdout.drain<void>(), client.stderr.drain<void>(),
        ]);
        client.stdin.writeln('fixture-only');
        await client.stdin.close();
        expect(await client.exitCode, 0);
        await drained;
      }
      const windows = MethodChannel('dev.keeplune/windows');
      final metadata = Directory('${directory.path}/metadata');
      final externalBackup = await Directory('${directory.path}/backup').create();
      Future<Map<String, Object?>?> backupLocation(String method, {String? target}) =>
          windows.invokeMapMethod<String, Object?>(method, {
            'syntheticRoot': metadata.path,
            'syntheticTarget': target,
          });
      final defaultBackup = (await backupLocation('readBackupLocation'))!;
      expect(defaultBackup['isDefault'], isTrue);
      expect(defaultBackup['available'], isTrue);
      final selectedBackup = (await backupLocation(
        'chooseBackupLocation', target: externalBackup.path,
      ))!;
      expect(selectedBackup['path'], externalBackup.path);
      expect(selectedBackup['isDefault'], isFalse);
      expect(selectedBackup['available'], isTrue);
      expect(await backupLocation('chooseBackupLocation'), isNull);
      await externalBackup.delete();
      final offlineBackup = (await backupLocation('readBackupLocation'))!;
      expect(offlineBackup['path'], selectedBackup['path']);
      expect(offlineBackup['isDefault'], isFalse);
      expect(offlineBackup['available'], isFalse);
      expect(await backupLocation('useDefaultBackupLocation'), defaultBackup);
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
        if (clientPath.isNotEmpty) {
          await runClient(['db-info', '--quiet', target.path]);
          final attachment = await File('${directory.path}/import.bin')
              .writeAsBytes(attachmentBytes);
          await runClient(['add', '--quiet', target.path, entryTitle]);
          await runClient([
            'attachment-import', '--quiet', target.path, entryTitle,
            attachmentName, attachment.path,
          ]);
        }
        selection = await files.refresh(activated.selection);
      } finally {
        await services.vaultCreationAccess!.close(attemptId);
      }
      RustRecentVaults recent() => RustRecentVaults(
        directory: () async => metadata.path,
        files: services.vaultFiles! as VaultFileReferenceAccess,
      );
      final firstRecent = await recent().remember(VaultLocation(selection: selection.id, name: selection.name));
      final alias = '${directory.path}/NEW.KDBX';
      if (await File(alias).exists()) {
        await recent().remember(VaultLocation(selection: alias, name: 'NEW.KDBX'));
      }
      final records = await recent().read();
      expect(records.single.reference, firstRecent.reference);
      final reopened = await files.reopen(records.single.reference);
      expect(await File(reopened.encryptedPath).readAsBytes(), await target.readAsBytes());
      await recent().remove(records.single.reference);
      expect(await recent().read(), isEmpty);
      final source = await core.openDocumentSource(
        hostHandle: host,
        encryptedPath: selection.encryptedPath,
      );
      core.adoptVaultSource(candidateHost: host, candidateSource: source);
      final directories = DocumentRecoveryDirectoryAccess(
        files.requireRecoveryRead(), host, source,
      );
      final root = await windows.invokeMethod<String>('entryMetadataDirectory');
      final recovery = await Directory('$root/Recovery').create(recursive: true);
      final resolved = await File(selection.encryptedPath).resolveSymbolicLinks();
      final prefix = String.fromCharCodes([92, 92, 63, 92]);
      final canonical = resolved.startsWith(prefix) ? resolved : prefix + resolved;
      final identity = sha256.convert(utf8.encode(canonical));
      final encrypted = await target.readAsBytes();
      final base = sha256.convert(await File(fixture).readAsBytes());
      final candidate = sha256.convert(encrypted);
      final header = ByteData(152)
        ..setUint64(104, 1, Endian.little)
        ..setUint64(112, encrypted.length, Endian.little);
      final envelope = header.buffer.asUint8List()
        ..setRange(0, 8, ascii.encode('KLDRAFT1'))
        ..setRange(8, 40, identity.bytes)
        ..setRange(40, 72, base.bytes)
        ..setRange(72, 104, candidate.bytes);
      envelope.setRange(120, 152, sha256.convert([...envelope.take(120), ...encrypted]).bytes);
      final name = 'recovery-$identity.klr';
      final record = File('${recovery.path}/$name');
      final fingerprint = sha256.convert([...envelope, ...encrypted]);
      final archive = File('${recovery.path}/$name.$fingerprint.retired');
      final lockFile = File('${recovery.path}/$name.lock');
      addTearDown(() async {
        for (final file in [record, archive, lockFile]) {
          if (await file.exists()) await file.delete();
        }
      });
      await record.writeAsBytes([...envelope, ...encrypted], flush: true);
      Future<List<core.BridgeUnlockStep>> inspectUnlock() async {
        final steps = <core.BridgeUnlockStep>[];
        final result = await core.runUnlockWorkflow(
          usingPassword: true,
          refreshSource: () => core.BridgeUnlockPreflight.ready,
          prepareSource: () => core.BridgeUnlockPreflight.ready,
          readRecovery: () => readRecoveryState(
            selection: selection.id,
            access: directories.borrowRead,
            isCurrent: () => true,
          ),
          perform: (step) async {
            steps.add(step);
            if (step == core.BridgeUnlockStep.retireSavedRecovery) {
              await retireSavedRecoveryForUnlock(
                selection: selection.id,
                access: (id) => directories.borrowCleanup(files.recoveryCleanup!, id),
                isCurrent: () => true,
              );
            }
            return core.BridgeUnlockStepResult.done;
          },
          isCurrent: () => true,
        );
        expect(result, core.BridgeUnlockWorkflowResult.published);
        return steps;
      }

      final first = await inspectUnlock();
      expect(first, [
        core.BridgeUnlockStep.prepareQuickMetadata,
        core.BridgeUnlockStep.retireSavedRecovery,
        core.BridgeUnlockStep.authenticateWithWriter,
        core.BridgeUnlockStep.publishOrdinary,
        core.BridgeUnlockStep.finishPresentation,
      ]);
      expect(await record.exists(), isFalse);
      expect(await archive.exists(), isTrue);
      expect(await target.readAsBytes(), encrypted);
      expect(await inspectUnlock(), [
        core.BridgeUnlockStep.prepareQuickMetadata,
        core.BridgeUnlockStep.authenticateWithWriter,
        core.BridgeUnlockStep.publishOrdinary,
        core.BridgeUnlockStep.finishPresentation,
      ]);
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
        requestEditable: true, unlockAttempt: attempt,
      );
      expect(session.editable, isFalse);
      expect(session.vaultName, 'Synthetic');
      core.claimUnlockAttempt(
        hostHandle: host, sourceHandle: source, attempt: attempt,
        sessionHandle: session.sessionHandle, epoch: session.epoch,
      );
      expect((await core.hostStateTyped(hostHandle: host)).sessions, isNotEmpty);
      const policy = core.BridgeSafeSavePolicy(automaticEnabled: true, retentionLimit: 4);
      final denied = isA<PlatformException>()
          .having((error) => error.code, 'code', 'write_unavailable');
      final saveAccess = ChannelSafeWriteAccess(windows, () => policy, expectedWriter: 1);
      final opened = BridgeUnlockState(
        host: host.toInt(), handle: session.sessionHandle.toInt(),
        epoch: session.epoch.toInt(), editable: false, selection: selection.id,
      );
      await expectLater(saveAccess.scope(opened), throwsA(denied));
      await expectLater(
        saveAccess.refresh(opened, writer: 1, revision: 0),
        throwsA(denied),
      );
      await expectLater(
        core.safeSave(
          request: core.BridgeSafeSaveRequest(
            hostHandle: host, writer: BigInt.one,
            sessionHandle: session.sessionHandle, epoch: session.epoch,
            registration: BigInt.one,
          ),
          policy: const core.BridgeSafeSavePolicy(automaticEnabled: true, retentionLimit: 4),
          expectedRevision: BigInt.zero,
        ),
        throwsA(core.BridgeSaveError.unsupportedFormat),
      );
      expect(await target.readAsBytes(), encrypted);
      expect(services.attachmentExportAccess, isNotNull);
      final output = File('${directory.path}/synthetic-attachment.bin');
      Future<Map<String, Object?>> openExportScope() async => (await windows.invokeMapMethod<String, Object?>(
        'prepareAttachmentExportScope',
        {
          'host': host.toInt(),
          'handle': session.sessionHandle.toInt(),
          'epoch': session.epoch.toInt(),
          'suggestedName': 'synthetic:attachment?.bin',
          'syntheticTarget': output.path,
        },
      ))!;
      if (clientPath.isNotEmpty) {
        final entries = await core.queryEntryPage(
          hostHandle: host, sessionHandle: session.sessionHandle,
          epoch: session.epoch, offset: BigInt.zero,
          query: const core.BridgeEntryQuery(kind: core.BridgeEntryQueryKind.search, value: entryTitle),
        );
        var registration = BigInt.zero;
        expect(await core.runAttachmentExport(
          host: host, session: session.sessionHandle, epoch: session.epoch,
          entryId: entries.entries.single.id, attachmentName: attachmentName,
          revision: entries.revision,
          open: () async {
            final scope = await openExportScope();
            registration = BigInt.from(scope['registration']! as int);
            return core.BridgeAttachmentExportScope(
              host: BigInt.from(scope['host']! as int),
              session: BigInt.from(scope['handle']! as int),
              epoch: BigInt.from(scope['epoch']! as int),
              registration: registration,
            );
          },
          close: () async => (await windows.invokeMethod<bool>('closeAttachmentExportScope', {
            'host': host.toInt(), 'registration': registration.toInt(),
          })) == true,
          isCurrent: () => true,
        ), isTrue);
        expect(await output.readAsBytes(), attachmentBytes);
        await output.delete();
      }
      final exportScope = await openExportScope();
      expect(exportScope['host'], host.toInt());
      expect(exportScope['handle'], session.sessionHandle.toInt());
      expect(exportScope['epoch'], session.epoch.toInt());
      expect(await output.exists(), isFalse);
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
      expect(await windows.invokeMethod<bool>('closeAttachmentExportScope', {
        'host': host.toInt(), 'registration': exportScope['registration'],
      }), isFalse);
      final events = StreamIterator(services.systemLockEvents!);
      try {
        for (final message in [
          'postSyntheticSessionDisconnect',
          'postSyntheticRemoteDisconnect',
          'postSyntheticSuspend',
          'postSyntheticSessionEnd',
        ]) {
          final received = events.moveNext();
          await Future<void>.delayed(Duration.zero);
          await channel.invokeMethod<void>(message);
          expect(await received.timeout(const Duration(seconds: 10)), isTrue,
              reason: message);
        }
      } finally {
        await events.cancel();
      }
      final detachWindow = services.workspaceWindow!.handleEvents(
        onCloseRequested: (conflictExit) async {
          expect(conflictExit, isTrue);
          return false;
        },
      );
      try {
        const window = MethodChannel('dev.keeplune/window');
        expect(await window.invokeMethod<bool>('interfaceState', <String, Object?>{}), isTrue);
        await expectLater(
          services.applicationExit!(),
          throwsA(isA<PlatformException>().having(
            (error) => error.code, 'code', 'window_close_unavailable',
          )),
        );
      } finally {
        detachWindow();
      }
    } finally {
      core.closeDocumentHost(hostHandle: host);
      await files.release(selection.id);
      if (original.id != selection.id) await files.release(original.id);
    }
  });
}
