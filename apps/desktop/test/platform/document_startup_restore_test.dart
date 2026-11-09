import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keeplune/application/app_entry.dart';
import 'package:keeplune/main.dart' show KeepluneApp, VaultWindow, buildVaultWindow;
import 'package:keeplune/application/vault_navigation_location.dart';
import 'package:keeplune/application/vault_workspace_layout.dart' show VaultWorkspaceBody, VaultWorkspaceToolbar;
import 'package:keeplune/application/action_registry.dart';
import 'package:keeplune/application/vault_session_surface.dart' show VaultSessionSurface, VaultSessionSurfaceState;
import 'package:keeplune/application/window_navigation.dart';
import 'package:keeplune/platform/composition.dart';
import 'package:keeplune/application/accepted_mutation_save.dart';
import 'package:keeplune/application/document_vaults.dart';
import 'package:keeplune/application/window_session.dart';
import 'package:keeplune/application/draft_history.dart';
import 'package:keeplune/application/draft_save.dart';
import 'package:keeplune/application/draft_submission.dart';
import 'package:keeplune/entry_templates.dart';
import 'package:keeplune/entry_detail_layout.dart' show EntryDetailHeader;
import 'package:keeplune/vault_detail_field.dart';
import 'package:keeplune/application/vault_workspace_access.dart';
import 'package:keeplune/application/vault_entry_page.dart';
import 'package:keeplune/platform/contracts.dart';
import 'package:keeplune/platform/document_files.dart';
import 'package:flutter/services.dart';
import 'package:keeplune/platform/linux_documents.dart';
import 'package:keeplune/platform/android_documents.dart';
import 'package:keeplune/src/rust/api.dart';
import 'package:keeplune/src/rust/frb_generated.dart';

import '../flutter_test_config.dart';

const location = RecentLocation(id: 'synthetic-id', name: 'Synthetic.kdbx');
final document = SelectedDocument(
  location.id,
  location.name,
  '/synthetic/vault.kdbx',
);

class _Files implements DocumentFiles {
  int reopened = 0;
  bool accessExpired = false;

  @override
  Future<List<RecentLocation>> recent() async => [location];

  @override
  Future<SelectedDocument> reopen(String id) async {
    expect(id, location.id);
    reopened++;
    if (accessExpired) {
      throw const PlatformFailure('file_access', 'Synthetic file access expired');
    }
    return document;
  }

  @override
  Future<String> remember(String selectionId) async => selectionId;

  @override
  Future<void> release(String id) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TwoRecentFiles extends _Files {
  static const next = RecentLocation(id: 'next', name: 'Next.kdbx');
  final records = [location, next];
  final openedIds = <String>[];
  final releasedIds = <String>[];
  Completer<void>? removal;

  @override
  Future<List<RecentLocation>> recent() async => List.of(records);

  @override
  Future<SelectedDocument?> choose() async =>
      SelectedDocument('temporary-grant', next.name, document.encryptedPath);

  @override
  Future<String> remember(String selectionId) async =>
      selectionId == 'temporary-grant' ? next.id : selectionId;


  @override
  Future<SelectedDocument> reopen(String id) async {
    openedIds.add(id);
    final record = records.singleWhere((item) => item.id == id);
    return SelectedDocument(record.id, record.name, document.encryptedPath);
  }

  @override
  Future<void> clearRecent() async => records.clear();

  @override
  Future<void> forget(String id) async {
    await removal?.future;
    records.removeWhere((item) => item.id == id);
  }

  @override
  Future<void> release(String id) async => releasedIds.add(id);
}

class _RecoveryFiles extends _Files implements DocumentRecoveryAccess {
  int closed = 0, cleanupClosed = 0;

  @override
  Future<SelectedDocument> refresh(String selectionId) async => document;

  @override
  Future<int?> openRecoveryRead(String selection, BigInt host, BigInt source) async {
    expect(selection, location.id);
    expect(host, BigInt.one);
    expect(source, BigInt.two);
    return 3;
  }

  @override
  Future<void> closeRecoveryRead(BigInt host, int registration) async {
    expect(host, BigInt.one);
    expect(registration, 3);
    closed++;
  }

  @override
  Future<int> openRestoreScope(String selection, BigInt host, BigInt source) async {
    expect(closed, greaterThan(cleanupClosed));
    return 4;
  }

  @override
  Future<void> closeRestoreScope(BigInt host, int registration) async {
    expect(registration, 4);
    cleanupClosed++;
  }
}

class _Runtime implements CoreRuntime {
  @override
  Future<void> initialize() async {}
}

class _Core extends SyntheticRustApi {
  int opened = 0, closed = 0;
  String? expectedPath;
  Completer<BigInt>? pendingOpen;

  @override
  BigInt crateApiCreateDocumentHost() => BigInt.one;

  @override
  Future<BigInt> crateApiOpenDocumentSource({
    required BigInt hostHandle,
    required String encryptedPath,
  }) async {
    expect(encryptedPath, expectedPath ?? document.encryptedPath);
    opened++;
    final pending = pendingOpen;
    return pending == null ? BigInt.two : await pending.future;
  }

  @override
  void crateApiCloseDocumentHost({required BigInt hostHandle}) {
    closed++;
  }
}

class _CreationCore extends _Core {
  int staged = 0;

  @override
  Future<void> crateApiStageNewDocument({
    required BigInt hostHandle,
    required String directory,
    required String title,
    required String password,
  }) async {
    expect(hostHandle, BigInt.one);
    expect(directory, '/synthetic/staging');
    expect(title, 'Synthetic');
    expect(password, 'synthetic-only');
    staged++;
  }
}

class _RecoveryCore extends _Core {
  _RecoveryCore({this.disposition = BridgeRecoveryDisposition.unsaved});

  final BridgeRecoveryDisposition disposition;
  int inspections = 0, unlocks = 0, cleanups = 0;

  @override
  Future<BridgeRecoveryState> crateApiQueryRecoveryState({
    required BigInt hostHandle,
    required BigInt sourceHandle,
    required BigInt registration,
  }) async {
    inspections++;
    return BridgeRecoveryState(
      host: hostHandle,
      source: sourceHandle,
      sourceEpoch: BigInt.one,
      registration: registration,
      disposition: disposition,
    );
  }

  @override
  Future<BridgeRecoveryCleanupResult> crateApiCleanupSavedRecovery({
    required BigInt hostHandle,
    required BigInt sourceHandle,
    required BigInt registration,
  }) async {
    expect(registration, BigInt.from(4));
    cleanups++;
    return BridgeRecoveryCleanupResult(
      host: hostHandle,
      source: sourceHandle,
      sourceEpoch: BigInt.one,
      registration: registration,
    );
  }

  @override
  Future<BridgeVaultUnlock> crateApiUnlockDocumentSource({
    required BigInt hostHandle,
    required BigInt sourceHandle,
    required String password,
    required bool requestEditable,
  }) async {
    unlocks++;
    throw BridgeReadError.authenticationFailed;
  }
}

class _ResumeCore extends _RecoveryCore {
  int saves = 0;

  @override
  Future<BridgeRecoveryUnlock> crateApiRestoreVault({
    required BigInt hostHandle,
    required BigInt sourceHandle,
    required BigInt registration,
    required String password,
  }) async => BridgeRecoveryUnlock(
    host: hostHandle,
    source: sourceHandle,
    registration: registration,
    sessionHandle: BigInt.one,
    epoch: BigInt.one,
    writer: BigInt.from(8),
    authority: BigInt.from(9),
  );

  @override
  Future<BridgeSessionWriteState> crateApiQuerySessionWriteState({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
  }) async => BridgeSessionWriteState(
    epoch: epoch,
    revision: BigInt.one,
    dirty: true,
    canSave: true,
    needsRecovery: false,
    readOnlyReasons: const [],
  );

  @override
  Future<BridgeSaveState> crateApiSafeSave({
    required BridgeSafeSaveRequest request,
    required BridgeSafeSavePolicy policy,
    required BigInt expectedRevision,
  }) async {
    expect(request.writer, BigInt.from(8));
    expect(expectedRevision, BigInt.one);
    saves++;
    return BridgeSaveState(
      epoch: request.epoch,
      revision: expectedRevision,
      savedRevision: expectedRevision,
      phase: BridgeSavePhase.clean,
    );
  }

  @override
  Future<BridgeEntryPage> crateApiQueryEntryPage({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required BigInt offset,
    required BridgeEntryQuery query,
  }) async {
    expect(saves, 1);
    return BridgeEntryPage(
      epoch: epoch,
      revision: BigInt.one,
      offset: offset,
      total: BigInt.zero,
      entries: const [],
    );
  }
}

class _EditingFiles extends _RecoveryFiles implements DocumentEditingAccess {
  bool denyWriteScope = false;
  SelectedDocument? refreshed;
  bool denyRefresh = false;
  int refreshes = 0;
  final released = <String>[];

  @override
  Future<SelectedDocument> refresh(String selectionId) async {
    refreshes++;
    if (denyRefresh) throw const PlatformFailure('file_access', 'Synthetic denial');
    return refreshed ?? await super.refresh(selectionId);
  }

  @override
  Future<void> release(String id) async => released.add(id);


  @override
  Future<int> openRestoreScope(String selection, BigInt host, BigInt source) {
    if (denyWriteScope) {
      throw PlatformException(code: 'file_access');
    }
    return super.openRestoreScope(selection, host, source);
  }

  @override
  Future<bool> claimEditing(BridgeEditingAuthorization receipt) async {
    expect(receipt.registration, BigInt.from(4));
    expect(receipt.writer, BigInt.from(8));
    return true;
  }
}

class _EditingCore extends _ResumeCore {
  int commits = 0;

  @override
  Future<BridgeEntryWorkspaceResult> crateApiCommitEntryWorkspace({
    required BridgeSafeSaveRequest request,
    required BigInt expectedRevision,
    required BridgeEntryWorkspace workspace,
  }) async {
    commits++;
    expect(request.writer, BigInt.from(8));
    expect(expectedRevision, BigInt.zero);
    expect(workspace.fields.single.name, 'Title');
    return BridgeEntryWorkspaceResult(
      state: BridgeSaveState(
        epoch: request.epoch,
        revision: BigInt.one,
        savedRevision: BigInt.zero,
        phase: BridgeSavePhase.dirty,
      ),
      entryId: 'entry',
    );
  }

  @override
  BridgeRecoveryDisposition get disposition => BridgeRecoveryDisposition.none;

  @override
  Future<BridgeVaultUnlock> crateApiUnlockDocumentSource({
    required BigInt hostHandle,
    required BigInt sourceHandle,
    required String password,
    required bool requestEditable,
  }) async {
    expect(requestEditable, isTrue);
    return BridgeVaultUnlock(
      host: hostHandle,
      source: sourceHandle,
      sessionHandle: BigInt.one,
      epoch: BigInt.one,
      editable: true,
      vaultName: 'Synthetic',
    );
  }

  @override
  Future<BridgeEditingAuthorization> crateApiAuthorizeVaultEditing({
    required BigInt hostHandle,
    required BigInt sourceHandle,
    required BigInt registration,
    required BigInt sessionHandle,
    required BigInt epoch,
    required BigInt expectedRevision,
    BigInt? previousWriter,
    BigInt? previousAuthority,
  }) async => BridgeEditingAuthorization(
    host: hostHandle,
    source: sourceHandle,
    registration: registration,
    sessionHandle: sessionHandle,
    epoch: epoch,
    writer: BigInt.from(8),
    authority: BigInt.from(9),
    revision: expectedRevision,
    savedRevision: BigInt.zero,
    sourceEpoch: BigInt.one,
    reusedWriter: false,
  );

  @override
  Future<void> crateApiConfirmEditingAuthorization({
    required BigInt hostHandle,
    required BigInt sourceHandle,
    required BigInt registration,
    required BigInt sessionHandle,
    required BigInt epoch,
    required BigInt writer,
    required BigInt authority,
  }) async {
    expect(writer, BigInt.from(8));
  }

  @override
  Future<BridgeGroupPage> crateApiQueryGroupPage({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required BigInt offset,
  }) async => BridgeGroupPage(
    epoch: epoch,
    revision: BigInt.one,
    offset: offset,
    total: BigInt.zero,
    groups: const [],
  );

  @override
  Future<BridgeEntryPage> crateApiQueryEntryPage({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required BigInt offset,
    required BridgeEntryQuery query,
  }) async => BridgeEntryPage(
    epoch: epoch,
    revision: BigInt.one,
    offset: offset,
    total: BigInt.zero,
    entries: const [],
  );
}

class _ReadOnlyDetailCore extends _EditingCore {
  static const entryId = 'synthetic-login';
  static const username = 'synthetic@example.invalid';
  int hostChecks = 0;
  bool hostUnlocked = true;

  @override
  Future<BridgeHostState> crateApiHostStateTyped({required BigInt hostHandle}) async {
    expect(hostHandle, BigInt.one);
    hostChecks++;
    return BridgeHostState(
      generation: BigInt.one,
      sessions: [
        BridgeHostSession(
          handle: BigInt.one,
          epoch: BigInt.one,
          unlocked: hostUnlocked,
        ),
      ],
    );
  }

  @override
  Future<BridgeVaultUnlock> crateApiUnlockDocumentSource({
    required BigInt hostHandle,
    required BigInt sourceHandle,
    required String password,
    required bool requestEditable,
  }) async {
    expect(requestEditable, isFalse);
    return BridgeVaultUnlock(
      host: hostHandle,
      source: sourceHandle,
      sessionHandle: BigInt.one,
      epoch: BigInt.one,
      editable: false,
      vaultName: 'Synthetic',
    );
  }

  @override
  Future<BridgeSessionWriteState> crateApiQuerySessionWriteState({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
  }) async => BridgeSessionWriteState(
    epoch: epoch,
    revision: BigInt.one,
    dirty: false,
    canSave: false,
    needsRecovery: false,
    readOnlyReasons: const [],
  );

  @override
  Future<BridgeEntryPage> crateApiQueryEntryPage({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required BigInt offset,
    required BridgeEntryQuery query,
  }) async => BridgeEntryPage(
    epoch: epoch,
    revision: BigInt.one,
    offset: offset,
    total: BigInt.one,
    entries: const [
      BridgeEntrySummary(
        id: entryId,
        title: '电子邮件 · 合成',
        username: username,
        iconIndex: 19,
      ),
    ],
  );

  @override
  Future<BridgeEntryDetail> crateApiQueryEntryDetail({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required String entryId,
  }) async => BridgeEntryDetail(
    epoch: epoch,
    revision: BigInt.one,
    id: entryId,
    fields: const [
      BridgeEntryField(name: 'UserName', protected: false, empty: false),
      BridgeEntryField(name: 'URL', protected: false, empty: false),
    ],
    tags: const [],
    inheritedTags: const [],
  );

  @override
  Future<BridgeEntryFieldValue> crateApiQueryEntryField({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required String entryId,
    required String fieldName,
    required BigInt expectedRevision,
  }) async => BridgeEntryFieldValue(
    epoch: epoch,
    revision: expectedRevision,
    value: switch (fieldName) {
      'UserName' => username,
      'URL' => 'https://example.invalid',
      _ => throw BridgeReadError.notFound,
    },
  );

  @override
  Future<BridgeWebsiteLaunch> crateApiPrepareEntryWebsite({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required String entryId,
    required BigInt expectedRevision,
  }) async {
    expect(entryId, _ReadOnlyDetailCore.entryId);
    expect(expectedRevision, BigInt.one);
    return BridgeWebsiteLaunch(epoch: epoch, revision: expectedRevision, launchToken: BigInt.from(42));
  }
}

class _WorkspaceSaveCore extends _EditingCore {
  _WorkspaceSaveCore({required this.authorized});

  final bool authorized;

  final writes = <(String, int)>[];

  @override
  Future<BridgeEntryPage> crateApiQueryEntryPage({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required BigInt offset,
    required BridgeEntryQuery query,
  }) async => BridgeEntryPage(
    epoch: epoch,
    revision: BigInt.from(saves),
    offset: offset,
    total: BigInt.from(saves),
    entries: [
      if (saves > 0)
        const BridgeEntrySummary(id: 'synthetic-entry', title: 'Saved synthetic entry'),
    ],
  );

  @override
  Future<BridgeEntryDetail> crateApiQueryEntryDetail({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required String entryId,
  }) async => BridgeEntryDetail(
    epoch: epoch,
    revision: BigInt.from(saves),
    id: entryId,
    fields: const [],
    tags: const [],
    inheritedTags: const [],
  );

  @override
  Future<BridgeVaultSettings> crateApiQueryVaultSettings({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
  }) async => BridgeVaultSettings(epoch: epoch, revision: BigInt.from(saves), name: 'Synthetic');

  @override
  Future<BridgeStructuralHistory> crateApiQueryStructuralHistory({
    required BridgeSafeSaveRequest request,
  }) async => throw BridgeSaveError.internal;

  @override
  Future<BridgeSaveState> crateApiAddEntryAttachment({
    required BridgeSafeSaveRequest request,
    required BigInt expectedRevision,
    required String id,
    required String attachmentToken,
  }) async {
    expect(expectedRevision, BigInt.zero);
    expect(id, 'synthetic-entry');
    expect(attachmentToken, 'synthetic-token');
    writes.add(('attachment', request.registration.toInt()));
    commits++;
    return BridgeSaveState(
      epoch: request.epoch,
      revision: BigInt.one,
      savedRevision: BigInt.zero,
      phase: BridgeSavePhase.dirty,
    );
  }

  @override
  Future<BridgeSaveState> crateApiSafeSave({
    required BridgeSafeSaveRequest request,
    required BridgeSafeSavePolicy policy,
    required BigInt expectedRevision,
  }) async {
    writes.add(('save', request.registration.toInt()));
    return super.crateApiSafeSave(
      request: request, policy: policy, expectedRevision: expectedRevision,
    );
  }

  @override
  Future<BridgeSessionWriteState> crateApiQuerySessionWriteState({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
  }) async => BridgeSessionWriteState(
    epoch: epoch,
    revision: BigInt.from(commits),
    dirty: commits != saves,
    canSave: authorized,
    needsRecovery: false,
    readOnlyReasons: const [],
  );

  @override
  Future<BridgeSaveState> crateApiQuerySaveState({
    required BridgeSafeSaveRequest request,
  }) async {
    writes.add(('read', request.registration.toInt()));
    return BridgeSaveState(
      epoch: request.epoch,
      revision: BigInt.from(commits),
      savedRevision: BigInt.from(saves),
      phase: commits == saves ? BridgeSavePhase.clean : BridgeSavePhase.dirty,
    );
  }

  @override
  Future<BridgeEntryWorkspaceResult> crateApiCommitEntryWorkspace({
    required BridgeSafeSaveRequest request,
    required BigInt expectedRevision,
    required BridgeEntryWorkspace workspace,
  }) async {
    expect(request.writer, BigInt.from(8));
    expect(expectedRevision, BigInt.zero);
    expect(workspace.id, isNull);
    expect(workspace.fields.singleWhere((field) => field.name == 'Title').value, 'Saved synthetic entry');
    writes.add(('commit', request.registration.toInt()));
    commits++;
    return BridgeEntryWorkspaceResult(
      state: BridgeSaveState(
        epoch: request.epoch,
        revision: BigInt.one,
        savedRevision: BigInt.zero,
        phase: BridgeSavePhase.dirty,
      ),
      entryId: 'synthetic-entry',
    );
  }
}

class _RejectPublicationCore extends _EditingCore {
  _RejectPublicationCore(this.window);

  final WindowSessionController window;
  bool reject = true;

  @override
  Future<BridgeSessionWriteState> crateApiQuerySessionWriteState({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
  }) {
    if (reject) window.clearSession(selection: (id: 'different-selection', filename: null));
    return super.crateApiQuerySessionWriteState(
      hostHandle: hostHandle,
      sessionHandle: sessionHandle,
      epoch: epoch,
    );
  }
}

void main() {
  test('Android temporary access opens a vault without advertising a recent record', () async {
    RustLib.dispose();
    RustLib.initMock(api: _Core());
    const channel = MethodChannel('dev.keeplune/documents');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async => switch (call.method) {
      'choose' => {'id': document.id, 'name': document.name, 'path': document.encryptedPath},
      'remember' => throw PlatformException(code: 'recent', message: '未能保存最近记录'),
      'recent' => <Object?>[],
      'release' => null,
      _ => fail('Unexpected Android document command'),
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final model = DocumentVaults(const AndroidDocumentFiles(), _Runtime());
    addTearDown(model.dispose);

    expect(await model.open(), isTrue);
    expect(model.name, document.name);
    expect(model.error, isNull);
    expect(model.recent, isEmpty);
    expect(model.recentError, '未能保存最近记录');
  });

  test('uncertain Android publication closes creation without offering a second write', () async {
    RustLib.dispose();
    final core = _CreationCore();
    RustLib.initMock(api: core);
    const channel = MethodChannel('dev.keeplune/documents');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return switch (call.method) {
        'stage' => {'id': 'staged', 'directory': '/synthetic/staging'},
        'publish' => throw PlatformException(
          code: documentPublicationUncertain,
          message: '请检查所选位置',
        ),
        'release' => throw PlatformException(code: 'synthetic_cleanup_failure'),
        _ => fail('Unexpected Android document command'),
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final model = DocumentVaults(const AndroidDocumentFiles(), _Runtime());
    addTearDown(model.dispose);

    expect(
      await model.create('Synthetic', 'synthetic-only'),
      VaultCreationOutcome.checkDestination,
    );
    expect(model.error, '请检查所选位置');
    expect(model.name, isNull);
    expect(core.staged, 1);
    expect(core.closed, 1);
    expect(core.opened, 0);
    expect(calls, ['stage', 'publish', 'release']);
  });

  test('rejected document unlock closes its Rust host and can be retried', () async {
    final window = WindowSessionController();
    addTearDown(window.dispose);
    RustLib.dispose();
    final core = _RejectPublicationCore(window);
    RustLib.initMock(api: core);
    final files = _EditingFiles();
    final model = DocumentVaults(
      files,
      _Runtime(),
      windowSession: window,
      editingSaveAccess: (writer) => LinuxDocumentSafeWriteAccess(
        writer,
        () => const BridgeSafeSavePolicy(automaticEnabled: false, retentionLimit: 5),
      ),
    );
    addTearDown(model.dispose);
    expect(await model.openRecent(location.id), isTrue);

    expect(await model.unlock('synthetic-only'), isFalse);
    expect(model.workspace, isNull);
    expect(model.error, '解锁操作已失效，请重试');
    expect(core.closed, 2);
    core.reject = false;
    final reopened = await model.unlock('synthetic-only');
    expect(reopened, isTrue, reason: model.error);
    expect(model.workspace?.active, isTrue);
    expect(core.closed, 2);
  });

  test('clearing recent records leaves the selected vault available', () async {
    RustLib.dispose();
    RustLib.initMock(api: _Core());
    final files = _TwoRecentFiles();
    final model = DocumentVaults(files, _Runtime());
    addTearDown(model.dispose);

    expect(await model.openRecent(location.id), isTrue);
    await model.clearRecent();
    expect(model.recent, isEmpty);
    expect(model.name, location.name);
    expect(files.releasedIds, isEmpty);
  });

  test('startup exposes reselection when recent file access is lost', () async {
    RustLib.dispose();
    RustLib.initMock(api: _Core());
    final files = _Files()..accessExpired = true;
    final model = DocumentVaults(files, _Runtime());
    addTearDown(model.dispose);

    await model.loadRecent(restoreOnStartup: true);
    expect(model.canReselect, isTrue);
    expect(model.name, isNull);
    expect(model.recent, [location]);

    files.accessExpired = false;
    expect(await model.openRecent(location.id), isTrue);
    expect(model.canReselect, isFalse);
    expect(model.name, location.name);
  });

  test('authenticated database name survives lock and clears on reselection', () async {
    RustLib.dispose();
    RustLib.initMock(api: _EditingCore());
    final model = DocumentVaults(
      _EditingFiles(),
      _Runtime(),
      editingSaveAccess: (writer) => LinuxDocumentSafeWriteAccess(
        writer,
        () => const BridgeSafeSavePolicy(automaticEnabled: true, retentionLimit: 12),
      ),
    );
    addTearDown(model.dispose);
    expect(await model.openRecent(location.id), isTrue);
    expect(model.name, location.name);
    expect(await model.unlock('synthetic-password'), isTrue, reason: model.error);
    expect(model.name, 'Synthetic');
    final workspace = model.workspace! as RustVaultWorkspaceAccess;
    workspace.onVaultRenamed?.call('Renamed synthetic');
    model.lock();
    workspace.onVaultRenamed?.call('Retired title');
    expect(model.name, 'Renamed synthetic');
    expect(await model.openRecent(location.id), isTrue);
    expect(model.name, location.name);
  });

  test('forget uses the persisted identity even when the recent list has a different first item', () async {
    RustLib.dispose();
    RustLib.initMock(api: _Core());
    final files = _TwoRecentFiles();
    final model = DocumentVaults(files, _Runtime());
    addTearDown(model.dispose);

    expect(await model.open(), isTrue);
    expect(model.recent.first, location);
    await model.forgetRecent(_TwoRecentFiles.next.id);
    expect(files.releasedIds, ['temporary-grant']);
    expect(files.openedIds, [location.id]);
    expect(model.name, location.name);
  });

  test('document session retires on dispose while the window owns its controller', () async {
    RustLib.dispose();
    final core = _EditingCore();
    RustLib.initMock(api: core);
    final controller = WindowSessionController();
    addTearDown(controller.dispose);
    final model = DocumentVaults(
      _EditingFiles(),
      _Runtime(),
      windowSession: controller,
      editingSaveAccess: (writer) => LinuxDocumentSafeWriteAccess(
        writer,
        () => const BridgeSafeSavePolicy(automaticEnabled: true, retentionLimit: 12),
      ),
    );

    expect(await model.openRecent(location.id), isTrue);
    expect(await model.unlock('synthetic-password'), isTrue, reason: model.error);
    expect(controller.value.session, isNotNull);

    final operation = controller.value.operation;
    final closedBefore = core.closed;
    final closedAtPublication = <int>[];
    void observe() => closedAtPublication.add(core.closed);
    controller.addListener(observe);
    model.dispose();
    controller.removeListener(observe);
    expect(closedAtPublication, [closedBefore + 1]);
    expect(controller.value.session, isNull);
    expect(controller.value.operation, operation + 1);
    expect(controller.advance(), operation + 2);
  });

  for (final interrupted in [false, true]) {
    test('forget current recent vault with lock interruption: $interrupted', () async {
      RustLib.dispose();
      RustLib.initMock(api: _Core());
      final files = _TwoRecentFiles();
      final model = DocumentVaults(files, _Runtime());
      addTearDown(model.dispose);
      expect(await model.openRecent(location.id), isTrue);

      if (interrupted) files.removal = Completer<void>();
      final removal = model.forgetRecent(location.id);
      if (interrupted) {
        model.lock();
        files.removal!.complete();
      }
      await removal;

      expect(model.recent, [_TwoRecentFiles.next]);
      expect(model.unlocked, isFalse);
      expect(model.name, interrupted ? location.name : _TwoRecentFiles.next.name);
      expect(files.openedIds, [location.id, if (!interrupted) _TwoRecentFiles.next.id]);
      expect(files.releasedIds, [if (!interrupted) location.id]);
    });
  }

  for (final outcome in ['reopened', 'denied', 'uncertain']) {
    test('document backup restore retires the old vault: $outcome', () async {
      final core = _EditingCore();
      RustLib.dispose();
      RustLib.initMock(api: core);
      final files = _EditingFiles();
      final model = DocumentVaults(
        files,
        _Runtime(),
        editingSaveAccess: (writer) => LinuxDocumentSafeWriteAccess(
          writer,
          () => const BridgeSafeSavePolicy(automaticEnabled: true, retentionLimit: 12),
        ),
      );
      addTearDown(model.dispose);
      expect(await model.openRecent(location.id), isTrue);
      expect(await model.unlock('synthetic-password'), isTrue, reason: model.error);
      final access = model.workspace! as RustVaultWorkspaceAccess;
      final refreshesBefore = files.refreshes;
      files.refreshed = SelectedDocument(location.id, 'Restored.kdbx', 'restored.kdbx');
      core.expectedPath = 'restored.kdbx';
      files.denyRefresh = outcome == 'denied';

      final reopened = await access.onBackupRestored!(uncertain: outcome == 'uncertain');
      expect(reopened, outcome == 'reopened');
      expect(access.active, isFalse);
      expect(model.unlocked, isFalse);
      expect(model.workspace, isNull);
      expect(files.released, [if (outcome != 'reopened') location.id]);
      expect(files.refreshes, refreshesBefore + (outcome == 'uncertain' ? 0 : 1));
      if (outcome == 'reopened') {
        expect(model.name, 'Restored.kdbx');
        expect(model.error, isNull);
      } else {
        expect(model.name, isNull);
        expect(model.error, contains('核对内容'));
        core.expectedPath = null;
        expect(await model.openRecent(location.id), isTrue, reason: model.error);
        expect(model.name, location.name);
      }
    });
  }

  test('missing write scope preserves the unlocked browsing session', () async {
    final core = _EditingCore();
    RustLib.dispose();
    RustLib.initMock(api: core);
    final files = _EditingFiles()..denyWriteScope = true;
    final model = DocumentVaults(
      files,
      _Runtime(),
      editingSaveAccess: (_) => throw StateError('No writer was authorized'),
    );
    addTearDown(model.dispose);

    expect(await model.openRecent(location.id), isTrue);
    expect(await model.unlock('synthetic-password'), isTrue, reason: model.error);
    expect(model.unlocked, isTrue);
    final access = model.workspace! as RustVaultWorkspaceAccess;
    expect(access.active, isTrue);
    expect(access.writeAccess, isNull);
  });

  test('switching a document vault saves the submitted revision before choosing a file', () async {
    final core = _EditingCore();
    RustLib.dispose();
    RustLib.initMock(api: core);
    final files = _EditingFiles();
    const channel = MethodChannel('test/document-switch-save');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var canSave = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'prepareDocumentSaveScope':
          return canSave ? 6 : null;
        case 'closeDocumentSaveScope':
          return true;
        default:
          fail('unexpected save scope method');
      }
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final model = DocumentVaults(
      files,
      _Runtime(),
      editingSaveAccess: (writer) => LinuxDocumentSafeWriteAccess(
        writer,
        () => const BridgeSafeSavePolicy(automaticEnabled: true, retentionLimit: 12),
        channel: channel,
      ),
    );
    addTearDown(model.dispose);

    expect(await model.openRecent(location.id), isTrue);
    expect(await model.unlock('synthetic-password'), isTrue, reason: model.error);
    final access = model.workspace;
    final previous = files.reopened;
    expect(await model.openRecent(location.id), isFalse);
    expect(files.reopened, previous);
    expect(model.workspace, same(access));
    expect(core.saves, 0);

    canSave = true;
    expect(await model.openRecent(location.id), isTrue, reason: model.error);
    expect(core.saves, 1);
    expect(files.reopened, previous + 1);
    expect(model.unlocked, isFalse);
  });

  test('document workspace saves only with its confirmed writer and live session', () async {
    final core = _EditingCore();
    RustLib.dispose();
    RustLib.initMock(api: core);
    final files = _EditingFiles();
    const channel = MethodChannel('dev.keeplune/linux-documents');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final saves = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      saves.add(call.method);
      expect((call.arguments as Map)['writer'], 8);
      return call.method == 'prepareDocumentSaveScope' ? 5 : true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final model = DocumentVaults(
      files,
      _Runtime(),
      editingSaveAccess: (writer) =>
          LinuxDocumentSafeWriteAccess(writer, () => const BridgeSafeSavePolicy(automaticEnabled: true, retentionLimit: 12)),
    );
    addTearDown(model.dispose);
    expect(await model.openRecent(location.id), isTrue);
    expect(await model.unlock('synthetic-password'), isTrue, reason: model.error);
    expect(files.cleanupClosed, 1);
    final access = model.workspace! as RustVaultWorkspaceAccess;
    final draft = DraftSubmission(
      draft: WorkspaceDraft(
        fields: const [
          DraftFieldState(
            name: 'Title',
            protected: false,
            value: 'Synthetic title',
            original: 'Previous title',
            removed: false,
            isNew: false,
          ),
        ],
        group: null,
        template: EntryTemplate.login,
        tags: const [],
      ),
      creating: false,
      id: 'entry',
      revision: 0,
      initialGroup: null,
      initialTags: const [],
      rootGroup: null,
      attachmentTokens: const [],
      removedAttachments: const [],
    );
    final result = await const DraftSaveCoordinator().run(
      submission: draft,
      receipt: AcceptedMutationSaveCoordinator(),
      isCurrent: () => access.active,
      validateTotp: (_) async => true,
      accept: (submission) async => (await access.commitDraft(
        0,
        submission,
        isSelected: () => true,
      )).revision,
      save: (revision) => access.saveDocument(BigInt.from(revision)),
      onAccepted: (_) {},
    );
    expect(result, DraftSaveResult.saved);
    expect(core.commits, 1);
    expect(core.saves, 1);
    expect(saves, [
      'prepareDocumentSaveScope', 'closeDocumentSaveScope',
      'prepareDocumentSaveScope', 'closeDocumentSaveScope',
    ]);

    model.lock();
    await expectLater(access.saveDocument(BigInt.one), throwsA(isA<PlatformException>()));
    expect(core.saves, 1);
    expect(saves.length, 4);
  });

  test('pending recovery prevents ordinary unlock and closes its read grant', () async {
    final core = _RecoveryCore();
    final files = _RecoveryFiles();
    RustLib.dispose();
    RustLib.initMock(api: core);
    final model = DocumentVaults(files, _Runtime());
    addTearDown(model.dispose);

    expect(await model.openRecent(location.id), isTrue);
    expect(await model.unlock('synthetic-password'), isFalse);
    expect(model.error, contains('待处理的恢复记录'));
    expect(model.unlocked, isFalse);
    expect(core.inspections, 1);
    expect(core.unlocks, 0);
    expect(files.closed, 1);
  });

  test('already saved recovery is retired before ordinary authentication', () async {
    final core = _RecoveryCore(disposition: BridgeRecoveryDisposition.alreadySaved);
    final files = _RecoveryFiles();
    RustLib.dispose();
    RustLib.initMock(api: core);
    final model = DocumentVaults(files, _Runtime());
    addTearDown(model.dispose);

    expect(await model.openRecent(location.id), isTrue);
    expect(await model.unlock('synthetic-password'), isFalse);
    expect(model.error, contains('请检查主密码'));
    expect(core.inspections, 1);
    expect(core.cleanups, 1);
    expect(files.cleanupClosed, 1);
    expect(core.unlocks, 1);
  });

  test('Linux reopens an old stored path by its stable recent ID', () async {
    final directory = await Directory.systemTemp.createTemp('keelune-recent-id-');
    addTearDown(() => directory.delete(recursive: true));
    final path = (await File('${directory.path}/synthetic.kdbx').writeAsBytes([0])).path;
    const channel = MethodChannel('dev.keeplune/linux-documents');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var stored = jsonEncode([path]);
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'readRecent':
          return stored;
        case 'writeRecent':
          stored = call.arguments as String;
          return null;
        default:
          fail('unexpected recent storage call');
      }
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    const files = LinuxDocumentFiles();
    final id = (await files.recent()).single.id;

    expect(id, isNot(contains(path)));
    expect((await files.reopen(id)).encryptedPath, path);
    expect(await files.remember(path), id);
    expect((await files.recent()).single.id, id);
    expect(stored, jsonEncode([path]));
    await files.forget(id);
    expect(await files.recent(), isEmpty);
  });

  test('Linux document unlock sends exact recovery and save identities', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final directory = await Directory.systemTemp.createTemp('keelune-resume-');
    addTearDown(() => directory.delete(recursive: true));
    final fixture = await File('${directory.path}/synthetic.kdbx').writeAsBytes([0]);
    final selection = fixture.path;
    final core = _ResumeCore()..expectedPath = selection;
    RustLib.dispose();
    RustLib.initMock(api: core);
    const channel = MethodChannel('dev.keeplune/linux-documents');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <String>[];
    String? recent;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'choose':
          return selection;
        case 'readRecent':
          return recent;
        case 'writeRecent':
          recent = call.arguments as String;
          return null;
      }
      calls.add(call.method);
      const source = {'host': 1, 'source': 2};
      const writer = {'host': 1, 'handle': 1, 'epoch': 1, 'writer': 8};
      switch (call.method) {
        case 'prepareDocumentRecoveryReadScope':
          expect(call.arguments, {...source, 'selection': selection});
          return 3;
        case 'closeDocumentRecoveryReadScope':
          expect(call.arguments, {'host': 1, 'registration': 3});
          return true;
        case 'prepareDocumentRestoreScope':
          expect(call.arguments, {...source, 'selection': selection});
          return 4;
        case 'claimDocumentRecovery':
          expect(call.arguments, {...source, ...writer, 'registration': 4, 'authority': 9});
          return true;
        case 'prepareDocumentSaveScope':
          expect(call.arguments, {...writer, 'selection': selection});
          return 5;
        case 'closeDocumentSaveScope':
          expect(call.arguments, {...writer, 'registration': 5});
          return true;
        case 'closeDocumentRestoreScope':
          expect(call.arguments, {'host': 1, 'registration': 4});
          return true;
        default:
          fail('Unexpected document method: ${call.method}');
      }
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final model = DocumentVaults(
      const LinuxDocumentFiles(),
      _Runtime(),
      recoverySaveAccess: (writer) => LinuxDocumentSafeWriteAccess(
        writer, () => const BridgeSafeSavePolicy(automaticEnabled: true, retentionLimit: 12),
      ),
      editingSaveAccess: (writer) => LinuxDocumentSafeWriteAccess(
        writer, () => const BridgeSafeSavePolicy(automaticEnabled: true, retentionLimit: 12),
      ),
    );
    addTearDown(model.dispose);

    expect(await model.open(), isTrue);
    expect(await model.unlock('synthetic-password'), isTrue, reason: model.error);
    expect(model.unlocked, isTrue);
    expect(core.unlocks, 0);
    expect(core.saves, 1);
    expect(calls, [
      'prepareDocumentRecoveryReadScope',
      'closeDocumentRecoveryReadScope',
      'prepareDocumentRestoreScope',
      'claimDocumentRecovery',
      'prepareDocumentSaveScope',
      'closeDocumentSaveScope',
      'closeDocumentRestoreScope',
    ]);

    final workspace = model.workspace as RustVaultWorkspaceAccess;
    await workspace.saveDocument(BigInt.one);
    expect(core.saves, 2);
    expect(calls.skip(7), ['prepareDocumentSaveScope', 'closeDocumentSaveScope']);
  });

  test('lock revokes an in-flight startup source before its result arrives', () async {
    final core = _Core()..pendingOpen = Completer<BigInt>();
    RustLib.dispose();
    RustLib.initMock(api: core);
    final model = DocumentVaults(_Files(), _Runtime());
    addTearDown(model.dispose);

    final loading = model.loadRecent(restoreOnStartup: true);
    await Future<void>.delayed(Duration.zero);
    expect(core.opened, 1);
    model.lock();
    expect(core.closed, 1);
    core.pendingOpen!.complete(BigInt.two);
    await loading;

    expect(model.name, isNull);
    expect(model.unlocked, isFalse);
    expect(core.closed, 1);
  });

  testWidgets('the application window retains sidebar preference after locking a document', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(700, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    RustLib.dispose();
    RustLib.initMock(api: _WorkspaceSaveCore(authorized: true));
    final locks = StreamController<Object?>();
    addTearDown(locks.close);
    const channel = MethodChannel('dev.keeplune/linux-documents');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var backupScopes = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'prepareDocumentBackupReadScope');
      expect((call.arguments as Map)['selection'], location.id);
      backupScopes++;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final services = PlatformServices(
      capabilities: {PlatformCapability.coreRuntime},
      locations: UnsupportedLocations(),
      runtime: _Runtime(),
      documentFiles: _EditingFiles(),
      systemLockEvents: locks.stream,
      documentEditingSaveAccess: LinuxDocumentSafeWriteAccess.new,
      documentBackupReadAccess: LinuxDocumentBackupReadAccess.new,
    );
    await tester.pumpWidget(ProviderScope(
      overrides: [platformServicesProvider.overrideWithValue(services)],
      child: const MaterialApp(
        home: AppEntry(
          buildWindow: buildVaultWindow,
        ),
      ),
    ));
    await tester.pumpAndSettle();

    final shell = find.byType(VaultSessionSurface);
    final lockedShell = tester.state<VaultSessionSurfaceState>(shell);
    final entry = find.byType(VaultEntryPage);
    final window = ProviderScope.containerOf(tester.element(entry), listen: false);
    final navigation = window.read(windowNavigationProvider.notifier);
    await tester.enterText(find.byKey(const Key('password')), 'synthetic-only');
    await tester.tap(find.byKey(const Key('unlock')));
    await tester.pumpAndSettle();
    expect(tester.state<VaultSessionSurfaceState>(shell), same(lockedShell));
    final workspace = find.byType(VaultWindow);
    expect(workspace, findsOneWidget);
    expect(find.byKey(const Key('list-to-groups')), findsNothing);
    await tester.tap(find.byKey(const Key('workspace-sidebar')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('sidebar-pane')), findsOneWidget);
    expect(find.byKey(const Key('groups-to-list')), findsNothing);
    await tester.tap(find.byKey(const Key('workspace-vault-actions')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('浏览备份…'));
    await tester.pumpAndSettle();
    expect(find.text('密码库备份'), findsOneWidget);
    expect(find.text('还没有自动备份。'), findsOneWidget);
    expect(backupScopes, 1);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('workspace-vault-actions')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('切换密码库…'));
    await tester.pumpAndSettle();
    expect(find.text('最近打开的密码库'), findsOneWidget);
    expect(find.text('Synthetic.kdbx'), findsWidgets);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('workspace-sidebar')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('filter')), findsOneWidget);
    final contentScope = ProviderScope.containerOf(tester.element(workspace), listen: false);
    expect(contentScope.read(windowNavigationProvider.notifier), same(navigation));
    final view = tester.widget<VaultWindow>(workspace);
    final access = view.unlockedAccess as RustVaultWorkspaceAccess;
    access.onVaultRenamed?.call('Renamed synthetic');
    await tester.pumpAndSettle();
    expect(tester.widget<VaultWindow>(workspace).unlockedTitle, 'Renamed synthetic');
    expect(find.text('Renamed synthetic'), findsWidgets);

    navigation.toggleSidebar(WorkspacePaneMode.wide, hasSelection: false);
    navigation.chooseLocation(
      VaultNavigationLocation.forGroup('synthetic-group'),
      showContent: false,
    );
    locks.add(null);
    await tester.pumpAndSettle();
    expect(workspace, findsOneWidget);
    expect(find.byType(VaultWorkspaceBody), findsNothing);
    expect(tester.state<VaultSessionSurfaceState>(shell), same(lockedShell));
    expect(find.text('Renamed synthetic'), findsWidgets);
    expect(window.read(windowNavigationProvider).location.group, isNull);
    expect(window.read(windowNavigationProvider).sidebarVisible, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('Linux attachment acceptance returns its registration before borrowing the save registration', () async {
    final core = _WorkspaceSaveCore(authorized: true);
    RustLib.dispose();
    RustLib.initMock(api: core);
    const channel = MethodChannel('test/attachment-save-handoff');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    int? active;
    var issued = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      final args = call.arguments as Map;
      expect(args['writer'], 8);
      switch (call.method) {
        case 'prepareDocumentSaveScope':
          expect(active, isNull);
          return active = ++issued;
        case 'stageDocumentAttachment':
          expect(args['registration'], active);
          return {'name': 'synthetic.bin', 'bytes': 0, 'token': 'synthetic-token'};
        case 'closeDocumentSaveScope':
          expect(args['registration'], active);
          active = null;
          return true;
        default:
          fail('unexpected attachment operation');
      }
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final model = DocumentVaults(
      _EditingFiles(),
      _Runtime(),
      editingSaveAccess: (writer) => LinuxDocumentSafeWriteAccess(
        writer,
        () => const BridgeSafeSavePolicy(automaticEnabled: true, retentionLimit: 12),
        channel: channel,
      ),
    );
    addTearDown(model.dispose);
    expect(await model.openRecent(location.id), isTrue);
    expect(await model.unlock('synthetic-only'), isTrue, reason: model.error);
    final workspace = model.workspace! as RustVaultWorkspaceAccess;
    final revision = await workspace.withStagedEntryAttachment(
      'synthetic-entry',
      0,
      isSelected: () => true,
      use: (accept) async {
        final accepted = await accept();
        expect(active, isNull);
        await workspace.saveDocument(BigInt.from(accepted));
        return accepted;
      },
    );
    expect(revision, 1);
    expect(core.writes, [('attachment', 1), ('save', 2)]);
    expect(active, isNull);
  });

  for (final platform in [TargetPlatform.linux, TargetPlatform.android]) {
    testWidgets('read-only document detail uses shared login actions on $platform', (tester) async {
      tester.view.physicalSize = const Size(1120, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      RustLib.dispose();
      final core = _ReadOnlyDetailCore();
      RustLib.initMock(api: core);
      final content = createPlatformServices(platform);
      final services = PlatformServices(
        capabilities: {PlatformCapability.coreRuntime},
        locations: UnsupportedLocations(),
        runtime: _Runtime(),
        documentFiles: _RecoveryFiles(),
        clipboard: content.clipboard,
        websiteLauncher: content.websiteLauncher,
        manualBackupAccess: content.manualBackupAccess,
      );
      const channel = MethodChannel('dev.keeplune/content');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final handoffs = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method != 'clearSensitiveClipboard') handoffs.add(call);
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(ProviderScope(
        overrides: [platformServicesProvider.overrideWithValue(services)],
        child: const KeepluneApp(home: AppEntry(
          buildWindow: buildVaultWindow,
        )),
      ));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('password')), 'synthetic-only');
      await tester.tap(find.byKey(const Key('unlock')));
      await tester.pumpAndSettle();
      final toolbar = tester.widget<VaultWorkspaceToolbar>(find.byType(VaultWorkspaceToolbar));
      expect(toolbar.commands.isEnabled(AppCommand.manualBackup), platform == TargetPlatform.linux);
      final row = find.byKey(const Key('entry-0'));
      expect(find.descendant(of: row, matching: find.byIcon(Icons.key_rounded)), findsOneWidget);
      expect(find.text('电子'), findsNothing);
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(find.descendant(
        of: find.byType(EntryDetailHeader),
        matching: find.byIcon(Icons.key_rounded),
      ), findsOneWidget);
      final username = find.byWidgetPredicate((widget) => widget is VaultDetailField && widget.name == 'UserName');
      await tester.tap(find.descendant(of: username, matching: find.byTooltip('复制')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('open-entry-url')));
      await tester.pumpAndSettle();
      expect(handoffs.map((call) => call.method), ['copySensitiveText', 'openPreparedWebsite']);
      expect((handoffs.first.arguments as Map)['text'], _ReadOnlyDetailCore.username);
      expect(handoffs.last.arguments, {'host': 1, 'handle': 1, 'epoch': 1, 'ticket': 42});

      final previousChecks = core.hostChecks;
      core.hostUnlocked = false;
      if (platform == TargetPlatform.linux) {
        await tester.pump(const Duration(seconds: 1));
      } else {
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      }
      await tester.pumpAndSettle();
      expect(core.hostChecks, greaterThan(previousChecks));
      expect(find.byKey(const Key('password')), findsOneWidget);
      expect(row, findsNothing);
    });
  }

  for (final authorized in [true, false]) {
    testWidgets('the production workspace uses the confirmed document writer: $authorized', (tester) async {
      tester.view.physicalSize = const Size(1200, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final core = _WorkspaceSaveCore(authorized: authorized);
      RustLib.dispose();
      RustLib.initMock(api: core);
      final files = _EditingFiles()..denyWriteScope = !authorized;
      final locks = StreamController<Object?>();
      addTearDown(locks.close);
      const channel = MethodChannel('test/production-document-writer');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var issued = 0;
      int? cancelledPickerRegistration;
      final active = <int>{};
      final released = <int>{};
      messenger.setMockMethodCallHandler(channel, (call) async {
        final args = call.arguments as Map;
        expect(args['writer'], 8);
        if (call.method == 'prepareDocumentSaveScope') {
          expect(active, isEmpty, reason: 'Rust permits one registration per writer');
          final registration = ++issued;
          active.add(registration);
          return registration;
        }
        if (call.method == 'stageDocumentAttachment') {
          cancelledPickerRegistration = args['registration'] as int;
          expect(active, {cancelledPickerRegistration});
          return null;
        }
        expect(call.method, 'closeDocumentSaveScope');
        final registration = args['registration'] as int;
        expect(active.remove(registration), isTrue);
        released.add(registration);
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final services = PlatformServices(
        capabilities: {PlatformCapability.coreRuntime},
        locations: UnsupportedLocations(),
        runtime: _Runtime(),
        documentFiles: files,
        systemLockEvents: locks.stream,
        documentEditingSaveAccess: (writer, policy) =>
            LinuxDocumentSafeWriteAccess(writer, policy, channel: channel),
      );
      await tester.pumpWidget(ProviderScope(
        overrides: [platformServicesProvider.overrideWithValue(services)],
        child: const MaterialApp(home: AppEntry(
          buildWindow: buildVaultWindow,
        )),
      ));
      await tester.pumpAndSettle();
      Future<void> unlock() async {
        await tester.enterText(find.byKey(const Key('password')), 'synthetic-only');
        await tester.tap(find.byKey(const Key('unlock')));
        await tester.pumpAndSettle();
      }
      await unlock();
      expect(find.byType(VaultWindow), findsOneWidget);
      final create = find.byKey(const Key('new-entry'));
      if (!authorized) {
        await tester.tap(create);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('workspace-Title')), findsNothing);
        expect(find.text('只读'), findsOneWidget);
        expect(issued, 0);
        return;
      }
      await tester.tap(create);
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('workspace-Title')), 'Saved synthetic entry');
      final extras = find.text('补充信息');
      final editorScroll = find.descendant(
        of: find.byKey(const Key('workspace-scroll')),
        matching: find.byType(Scrollable),
      ).first;
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(extras, 250, scrollable: editorScroll);
      await tester.pumpAndSettle();
      await tester.tap(extras);
      await tester.pumpAndSettle();
      final addAttachment = find.byKey(const Key('workspace-add-attachment'));
      await tester.scrollUntilVisible(addAttachment, 250, scrollable: editorScroll);
      await tester.pumpAndSettle();
      await tester.tap(addAttachment);
      await tester.pumpAndSettle();
      expect(cancelledPickerRegistration, isNotNull);
      final save = find.byKey(const Key('workspace-save'));
      await tester.ensureVisible(save);
      await tester.pumpAndSettle();
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(core.commits, 1);
      expect(core.saves, 1);
      expect(save, findsNothing);
      expect(core.writes.map((step) => step.$1), ['read', 'commit', 'save']);
      expect(core.writes[1].$2, cancelledPickerRegistration);
      expect(core.writes[2].$2, isNot(cancelledPickerRegistration));
      expect(core.writes.every((step) => released.contains(step.$2)), isTrue);
      expect(active, isEmpty);
      expect(find.byType(VaultWindow), findsOneWidget);
      expect(find.text('Saved synthetic entry'), findsWidgets);
      locks.add(null);
      await tester.pumpAndSettle();
      expect(find.byType(VaultWindow), findsOneWidget);
      expect(find.byType(VaultWorkspaceBody), findsNothing);
      await unlock();
      expect(find.byType(VaultWindow), findsOneWidget);
      expect(core.saves, 1);
      expect(find.text('Saved synthetic entry'), findsWidgets);
    });
  }

  for (final restore in [true, false]) {
    testWidgets('startup restores only when the saved preference is $restore', (
      tester,
    ) async {
      final core = _Core();
      RustLib.dispose();
      RustLib.initMock(api: core);
      final files = _Files();
      final preferences = Completer<bool>();
      final model = DocumentVaults(
        files,
        _Runtime(),
        restoreRecentOnStartup: () => preferences.future,
      );
      await tester.pumpWidget(KeepluneApp(
        home: VaultEntryPage(
          buildWindow: buildVaultWindow,
          createUseCase: () => model,
        ),
      ));
      await tester.pump();
      expect(files.reopened, 0);
      expect(model.restoring, isTrue);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      preferences.complete(restore);
      await tester.pumpAndSettle();

      expect(model.restoring, isFalse);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(core.opened, restore ? 1 : 0);
      expect(model.unlocked, isFalse);
      if (!restore) {
        expect(model.name, isNull);
        await model.openRecent(location.id);
        await tester.pumpAndSettle();
      }
      expect(files.reopened, 1);
      expect(model.name, location.name);
      expect(find.text('解锁密码库'), findsWidgets);
      final input = tester.state<EditableTextState>(find.byType(EditableText));
      expect(input.widget.focusNode.hasFocus, isTrue);
      expect(input.widget.obscureText, isTrue);
      expect(model.unlocked, isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(core.closed, 1);
    });
  }
}
