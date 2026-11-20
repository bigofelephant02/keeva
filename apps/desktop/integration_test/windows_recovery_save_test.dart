import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show ButtonStyleButton;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:keeplune/application/app_entry.dart';
import 'package:keeplune/bridge/editing_state.dart' show BridgeUnlockState;
import 'package:keeplune/bridge/safe_save.dart';
import 'package:keeplune/bridge/vault_unlock.dart';
import 'package:keeplune/main.dart' show KeepluneApp, buildVaultWindow;
import 'package:keeplune/platform/composition.dart';
import 'package:keeplune/platform/contracts.dart' show VaultLocation;
import 'package:keeplune/platform/attachment_staging_access.dart';
import 'package:keeplune/platform/core_runtime.dart';
import 'package:keeplune/platform/document_files.dart';
import 'package:keeplune/platform/editing_authorization_access.dart';
import 'package:keeplune/platform/safe_write_access.dart';
import 'package:keeplune/src/rust/api.dart' as core;


class _AttachmentChannel extends MethodChannel {
  const _AttachmentChannel(this.target) : super('dev.keeplune/windows');

  final String target;

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) {
    return super.invokeMethod<T>(method, {
      ...(arguments as Map<String, int>),
      'syntheticTarget': target,
    });
  }
}

class _ObservedAuthorization implements EditingAuthorizationAccess {
  _ObservedAuthorization(this.access);

  final EditingAuthorizationAccess access;
  int selections = 0;

  @override
  Future<EditingAuthorizationSelection?> select(
    String selection,
    BridgeUnlockState? session,
  ) {
    selections++;
    return access.select(selection, session);
  }

  @override
  Future<bool> adopt(
    String selection,
    String ticket,
    core.BridgeEditingAuthorization receipt,
  ) => access.adopt(selection, ticket, receipt);

  @override
  Future<bool> close(int registration, {required bool complete}) =>
      access.close(registration, complete: complete);
}

Future<void> _runClient(
  String command,
  String path,
  String title, [
  List<String> tail = const [],
]) async {
  const clientPath = String.fromEnvironment('KEELUNE_KEEPASSXC_CLI');
  expect(clientPath, isNotEmpty);
  final client = await Process.start(clientPath, [
    command,
    '--quiet',
    path,
    title,
    ...tail,
  ]);
  final drained = Future.wait([
    client.stdout.drain<void>(),
    client.stderr.drain<void>(),
  ]);
  client.stdin.writeln('fixture-only');
  await client.stdin.close();
  expect(await client.exitCode, 0);
  await drained;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final platform = createPlatformServices(TargetPlatform.windows);
  final runtime = SharedCoreRuntime(platform.requireCoreRuntime());
  testWidgets('Windows opens the shared workspace with its writer connected', (
    tester,
  ) async {
    const fixture = String.fromEnvironment('KEELUNE_SYNTHETIC_FIXTURE');
    expect(fixture, isNotEmpty);
    await runtime.initialize();
    final source = File(fixture);
    final copy = await source.copy('${source.parent.path}/workspace.kdbx');
    final history = platform.recentHistory!;
    await history.remember(
      VaultLocation(selection: copy.path, name: 'Synthetic workspace'),
    );
    addTearDown(() async {
      await copy.delete();
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          platformServicesProvider.overrideWithValue(platform),
          sharedCoreRuntimeProvider.overrideWithValue(runtime),
        ],
        child: const KeepluneApp(home: AppEntry(buildWindow: buildVaultWindow)),
      ),
    );
    await tester.pumpAndSettle();
    final password = find.byKey(const Key('password'));
    for (
      var attempt = 0;
      attempt < 50 && password.evaluate().isEmpty;
      attempt++
    ) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(password, findsOneWidget);
    await tester.enterText(password, 'fixture-only');
    await tester.tap(find.byKey(const Key('unlock')));
    await tester.pumpAndSettle();
    final create = find.byKey(const Key('new-entry'));
    for (
      var attempt = 0;
      attempt < 50 && create.evaluate().isEmpty;
      attempt++
    ) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(create, findsOneWidget);
    final original = await copy.readAsBytes();
    await tester.tap(find.byKey(const Key('new-group')));
    await tester.pumpAndSettle();
    const title = 'Synthetic Windows workspace group';
    await tester.enterText(find.byKey(const Key('new-name')), title);
    await tester.pump();
    final createGroup = find.byKey(const Key('apply-create'));
    expect(tester.widget<ButtonStyleButton>(createGroup).onPressed, isNotNull);
    await tester.tap(createGroup);
    await tester.pumpAndSettle();
    final editor = find.byKey(const Key('new-name'));
    final failure = find.byKey(const Key('create-error'));
    final deadline = Stopwatch()..start();
    while (editor.evaluate().isNotEmpty &&
        failure.evaluate().isEmpty &&
        deadline.elapsed < const Duration(seconds: 20)) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(
      failure,
      findsNothing,
      reason: tester
          .widgetList<Text>(failure)
          .map((widget) => widget.data)
          .join(' '),
    );
    expect(editor, findsNothing);
    final group = find.text(title);
    for (var attempt = 0; attempt < 80 && group.evaluate().isEmpty; attempt++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(group, findsWidgets);
    expect(listEquals(await copy.readAsBytes(), original), isFalse);
    await _runClient('ls', copy.path, title);
    await const MethodChannel('dev.keeplune/window')
        .invokeMethod<void>('postSyntheticSystemLock');
    for (var attempt = 0; attempt < 50 && password.evaluate().isEmpty; attempt++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(password, findsOneWidget);
    expect(group, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets(
    'Windows restores a submitted synthetic save through Flutter and Rust',
    (_) async {
      const fixture = String.fromEnvironment('KEELUNE_SYNTHETIC_FIXTURE');
      expect(fixture, isNotEmpty);
      final appData = Directory(
        Platform.environment['KEELUNE_SYNTHETIC_APP_DATA']!,
      );
      final records = await Directory('${appData.path}/Recovery')
          .create(recursive: true);
      final fixtureFile = File(fixture);
      final original = await fixtureFile.copy(
        '${fixtureFile.parent.path}/恢复原库.kdbx',
      );
      final candidate = await fixtureFile.copy(
        '${fixtureFile.parent.path}/恢复草稿.kdbx',
      );
      const title = 'Synthetic recovered entry';
      await _runClient('add', candidate.path, title);
      final base = await original.readAsBytes();
      final updated = await candidate.readAsBytes();
      expect(updated, isNot(base));
      final resolved = await original.resolveSymbolicLinks();
      final prefix = String.fromCharCodes([92, 92, 63, 92]);
      final canonical = resolved.startsWith(prefix)
          ? resolved
          : prefix + resolved;
      final id = sha256.convert(utf8.encode(canonical));
      final header = ByteData(152)
        ..setUint64(104, 1, Endian.little)
        ..setUint64(112, updated.length, Endian.little);
      final envelope = header.buffer.asUint8List()
        ..setRange(0, 8, ascii.encode('KLDRAFT1'))
        ..setRange(8, 40, id.bytes)
        ..setRange(40, 72, sha256.convert(base).bytes)
        ..setRange(72, 104, sha256.convert(updated).bytes);
      envelope.setRange(
        120,
        152,
        sha256.convert([...envelope.take(120), ...updated]).bytes,
      );
      final draft = File('${records.path}/recovery-$id.klr');
      await draft.writeAsBytes([...envelope, ...updated], flush: true);

      await runtime.initialize();
      final host = core.createDocumentHost();
      try {
        final source = await core.openDocumentSource(
          hostHandle: host,
          encryptedPath: original.path,
        );
        core.adoptVaultSource(candidateHost: host, candidateSource: source);
        final unlocked = await unlockRecoveredDocument(
          host: host,
          source: source,
          selection: original.path,
          password: 'fixture-only',
          access: platform.vaultFiles! as DocumentRestoreAccess,
          isCurrent: () => true,
        );
        const policy = core.BridgeSafeSavePolicy(
          automaticEnabled: true,
          retentionLimit: 4,
        );
        final access = platform.documentRecoverySaveAccess!(
          unlocked.writer!,
        ) as ChannelSafeWriteAccess;
        final request = (await access.scope(unlocked.session)).request;
        final backupRoot = await Directory(
          '${appData.parent.path}/external-backups',
        ).create();
        final chosen = await core.changeWindowsBackupLocation(
          directory: appData.path,
          useDefault: false,
          choose: () => backupRoot.path,
        );
        expect(chosen?.available, isTrue);
        final offline = await backupRoot.rename('${backupRoot.path}.offline');
        final defaultBackupRoot = Directory('${appData.path}/Backups');
        Future<List<String>> defaultBackups() async {
          if (!await defaultBackupRoot.exists()) return [];
          final names = await defaultBackupRoot
              .list(recursive: true)
              .map((entry) => entry.path)
              .toList();
          return names..sort();
        }

        final backupsBefore = await defaultBackups();
        await expectLater(
          core.safeSave(
            request: request,
            policy: policy,
            expectedRevision: BigInt.one,
          ),
          throwsA(core.BridgeSaveError.backupFailed),
        );
        expect(await original.readAsBytes(), base);
        expect(await draft.readAsBytes(), [...envelope, ...updated]);
        expect(await defaultBackups(), backupsBefore);
        await offline.rename(backupRoot.path);
        final saved = await core.safeSave(
          request: request,
          policy: policy,
          expectedRevision: BigInt.one,
        );
        expect(saved.phase, core.BridgeSavePhase.clean);
        expect(saved.savedRevision, BigInt.one);
        expect(
          await access.refresh(
            unlocked.session,
            writer: unlocked.writer!,
            revision: 1,
          ),
          isTrue,
        );
        expect(await original.readAsBytes(), updated);
        final backups = await backupRoot
            .list()
            .where((entry) => entry.path.endsWith('.kdbx'))
            .toList();
        expect(backups, hasLength(1));
        expect(await File(backups.single.path).readAsBytes(), base);
        await _runClient('show', original.path, title);
        final entries = await core.queryEntryPage(
          hostHandle: host,
          sessionHandle: request.sessionHandle,
          epoch: request.epoch,
          offset: BigInt.zero,
          query: const core.BridgeEntryQuery(
            kind: core.BridgeEntryQueryKind.search,
            value: title,
          ),
        );
        const editedTitle = 'Synthetic edited entry';
        final edited = await core.commitEntryWorkspace(
          request: request,
          expectedRevision: BigInt.one,
          workspace: core.BridgeEntryWorkspace(
            id: entries.entries.single.id,
            fields: const [
              core.BridgeEntryFieldInput(
                name: 'Title',
                value: editedTitle,
                remove: false,
              ),
            ],
            removeAttachments: const [],
            attachmentTokens: const [],
          ),
        );
        expect(edited.state.phase, core.BridgeSavePhase.dirty);
        expect(edited.state.revision, BigInt.from(2));
        expect(await original.readAsBytes(), updated);
        final savedEdit = await core.safeSave(
          request: request,
          policy: policy,
          expectedRevision: BigInt.from(2),
        );
        expect(savedEdit.phase, core.BridgeSavePhase.clean);
        expect(savedEdit.savedRevision, BigInt.from(2));
        expect(
          await access.refresh(
            unlocked.session,
            writer: unlocked.writer!,
            revision: 2,
          ),
          isTrue,
        );
        await _runClient('show', original.path, editedTitle);
      } finally {
        core.closeDocumentHost(hostHandle: host);
      }
    },
  );
  testWidgets('Windows authorizes a fresh editor after ordinary unlock', (
    _,
  ) async {
    const fixture = String.fromEnvironment('KEELUNE_SYNTHETIC_FIXTURE');
    final appData = Directory(
      Platform.environment['KEELUNE_SYNTHETIC_APP_DATA']!,
    );
    await Directory('${appData.path}/Recovery').create(recursive: true);
    final fixtureFile = File(fixture);
    final file = await fixtureFile.copy(
      '${fixtureFile.parent.path}/普通密码库.kdbx',
    );
    final original = await file.readAsBytes();
    await runtime.initialize();
    final host = core.createDocumentHost();
    try {
      final source = await core.openDocumentSource(
        hostHandle: host,
        encryptedPath: file.path,
      );
      core.adoptVaultSource(candidateHost: host, candidateSource: source);
      final unlocked = await unlockDocumentVault(
        host: host,
        source: source,
        selection: file.path,
        password: 'fixture-only',
        editingAccess: platform.vaultFiles! as DocumentEditingAccess,
        isCurrent: () => true,
      );
      expect(unlocked.session.editable, isTrue);
      const policy = core.BridgeSafeSavePolicy(
        automaticEnabled: false,
        retentionLimit: 4,
      );
      final access = platform.documentEditingSaveAccess!(
        unlocked.writer!,
      ) as ChannelSafeWriteAccess;
      final request = (await access.scope(unlocked.session)).request;
      final attachment = File('${appData.parent.path}/synthetic.bin');
      const content = [1, 0, 42, 255];
      final staging = ChannelAttachmentStagingAccess(
        _AttachmentChannel(attachment.path),
        request,
      );
      final oversized = await attachment.open(mode: FileMode.write);
      await oversized.truncate(32 * 1024 * 1024 + 1);
      await oversized.close();
      await expectLater(
        staging.select(),
        throwsA(
          isA<PlatformException>().having(
            (error) => error.code,
            'code',
            'core_9',
          ),
        ),
      );
      await attachment.writeAsBytes(content);
      final staged = (await staging.select())!;
      expect(staged['name'], 'synthetic.bin');
      expect(staged['bytes'], content.length);
      final attachmentToken = staged['token']! as String;
      const title = 'Synthetic ordinary entry';
      final draft = await core.commitEntryWorkspace(
        request: request,
        expectedRevision: BigInt.zero,
        workspace: core.BridgeEntryWorkspace(
          fields: [
            core.BridgeEntryFieldInput(
              name: 'Keeplune.Type',
              value: 'login',
              remove: false,
            ),
            core.BridgeEntryFieldInput(
              name: 'Title',
              value: title,
              remove: false,
            ),
          ],
          removeAttachments: [],
          attachmentTokens: [attachmentToken],
        ),
      );
      expect(draft.state.phase, core.BridgeSavePhase.dirty);
      expect(await file.readAsBytes(), original);
      final authorization = _ObservedAuthorization(platform.editingAuthorizationAccess!);
      expect((await Process.run('attrib.exe', ['+R', file.path])).exitCode, 0);
      try {
        await expectLater(
          access.scope(unlocked.session),
          throwsA(isA<PlatformException>()),
        );
      } finally {
        expect(
          (await Process.run('attrib.exe', ['-R', file.path])).exitCode,
          0,
        );
      }
      final saved = await safeSaveVault(
        unlocked.session,
        expectedRevision: 1,
        access: () => access,
        readPolicy: () => policy,
        isCurrent: () => true,
        grant: authorization,
      );
      expect(authorization.selections, 1);
      expect(saved.phase, core.BridgeSavePhase.clean);
      await expectLater(
        core.safeSave(
          request: request,
          policy: policy,
          expectedRevision: BigInt.one,
        ),
        throwsA(core.BridgeSaveError.invalidHandle),
      );
      final refreshedRequest = (await access.scope(unlocked.session)).request;
      expect(refreshedRequest.registration, isNot(request.registration));
      await _runClient('show', file.path, title);
      final exported = File('${appData.parent.path}/exported.bin');
      await _runClient('attachment-export', file.path, title, [
        'synthetic.bin',
        exported.path,
      ]);
      expect(await exported.readAsBytes(), content);
      final pending = await core.commitEntryWorkspace(
        request: refreshedRequest,
        expectedRevision: BigInt.one,
        workspace: core.BridgeEntryWorkspace(
          id: draft.entryId,
          fields: const [
            core.BridgeEntryFieldInput(
              name: 'Title',
              value: 'Synthetic pending title',
              remove: false,
            ),
          ],
          removeAttachments: const [],
          attachmentTokens: const [],
        ),
      );
      expect(pending.state.phase, core.BridgeSavePhase.dirty);
      final resolved = await file.resolveSymbolicLinks();
      final prefix = String.fromCharCodes([92, 92, 63, 92]);
      final canonical = resolved.startsWith(prefix)
          ? resolved
          : prefix + resolved;
      final id = sha256.convert(utf8.encode(canonical));
      final record = File('${appData.path}/Recovery/recovery-$id.klr');
      final candidate = await record.readAsBytes();
      const externalTitle = 'Synthetic independent edit';
      await _runClient('add', file.path, externalTitle);
      final external = await file.readAsBytes();
      await expectLater(
        core.safeSave(
          request: refreshedRequest,
          policy: policy,
          expectedRevision: BigInt.from(2),
        ),
        throwsA(core.BridgeSaveError.conflict),
      );
      expect(await file.readAsBytes(), external);
      expect(await record.readAsBytes(), candidate);
      await _runClient('show', file.path, externalTitle);
      const clipboard = MethodChannel('dev.keeplune/content');
      final context = await clipboard.invokeMethod<String>('clipboardContext');
      expect(context, isNotEmpty);
      await const MethodChannel('dev.keeplune/window')
          .invokeMethod<void>('postSyntheticSystemLock');
      expect(await clipboard.invokeMethod<String>('clipboardContext'), isNot(context));
      expect(await clipboard.invokeMethod<bool>('copyText', {
        'context': context,
        'text': 'synthetic',
        'notAfterUnixSeconds': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 30,
      }), isFalse);
      await expectLater(
        core.safeSave(
          request: refreshedRequest,
          policy: policy,
          expectedRevision: BigInt.from(2),
        ),
        throwsA(anyOf(
          core.BridgeSaveError.invalidHandle,
          core.BridgeSaveError.locked,
          core.BridgeSaveError.staleEpoch,
        )),
      );
    } finally {
      core.closeDocumentHost(hostHandle: host);
    }
  });
}
