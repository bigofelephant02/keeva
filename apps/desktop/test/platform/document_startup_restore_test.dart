import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keeplune/application/app_entry.dart';
import 'package:keeplune/main.dart' show KeepluneApp, VaultWindow, buildVaultWindow;
import 'package:keeplune/application/vault_navigation_location.dart';
import 'package:keeplune/application/vault_workspace_layout.dart' show VaultWorkspaceBody;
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
import 'package:keeplune/entry_avatar.dart';
import 'package:keeplune/entry_detail_layout.dart' show EntryDetailHeader;
import 'package:keeplune/vault_detail_field.dart';
import 'package:keeplune/application/vault_workspace_access.dart';
import 'package:keeplune/application/vault_window_scope.dart';
import 'package:keeplune/platform/contracts.dart';
import 'package:keeplune/platform/document_files.dart';
import 'package:keeplune/platform/preference_storage.dart';
import 'package:keeplune/preferences_dialog.dart' show AppPreferences;
import 'package:flutter/services.dart';
import 'package:keeplune/platform/linux_documents.dart';
import 'package:keeplune/platform/android_documents.dart';
import 'package:keeplune/src/rust/api.dart';
import 'package:keeplune/src/rust/frb_generated.dart';

import '../flutter_test_config.dart';
import '../synthetic_macos_host.dart' show SyntheticSecureInput;
import '../synthetic_recent_history.dart';

const location = (id: 'synthetic-id', name: 'Synthetic.kdbx');
final document = SelectedDocument(
  location.id,
  location.name,
  '/synthetic/vault.kdbx',
);

class _Preferences implements PreferenceStorage {
  const _Preferences([this.startup]);

  final Future<bool>? startup;

  @override
  Future<Map<String, dynamic>> read() async {
    final restore = startup;
    return restore == null ? {} : {'restoreRecentVault': await restore};
  }

  @override
  Future<Map<String, dynamic>> write(Map<String, dynamic> value) async => value;
}

SyntheticRecentHistory _documentHistory() => SyntheticRecentHistory(
  () async => [syntheticFileReference(location.id, location.name)],
);

class _Files implements DocumentFiles {
  int reopened = 0, chosen = 0;
  bool accessExpired = false;

  @override
  Future<SelectedDocument> reopen(String id, {String? currentSelection}) async {
    expect(id, location.id);
    reopened++;
    if (accessExpired) {
      throw const PlatformFailure('file_access', 'Synthetic file access expired');
    }
    return document;
  }

  @override
  Future<SelectedDocument> choose({String? currentSelection}) async {
    chosen++;
    return document;
  }

  @override
  Future<void> release(String id) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RecoveryFiles extends _Files implements DocumentRecoveryAccess, DocumentRestoreScopeAccess {
  int closed = 0, cleanupClosed = 0;

  @override
  Future<SelectedDocument> refresh(String selectionId) async => document;

  @override
  Future<int> openRecoveryRead(String selection, BigInt host, BigInt source) async {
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
  int opened = 0, closed = 0, locked = 0;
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

  @override
  void crateApiLockVaultSessions({required BigInt hostHandle}) {
    locked++;
  }

  @override
  void crateApiAdoptVaultSource({
    required BigInt candidateHost,
    required BigInt candidateSource,
    BigInt? previousHost,
  }) {
    if (previousHost != null) closed++;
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
  Future<BridgeVaultUnlock> crateApiUnlockVault({
    required BigInt unlockAttempt,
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
    dirty: saves == 0,
    canSave: true,
    canEditGroupTags: true,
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
  Future<void> release(String id) async {
    released.add(id);
  }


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
  Future<BridgeVaultUnlock> crateApiUnlockVault({
    required BigInt unlockAttempt,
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
  Future<BridgeVaultUnlock> crateApiUnlockVault({
    required BigInt unlockAttempt,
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
    canEditGroupTags: false,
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
  Future<BridgeVaultUnlock> crateApiUnlockVault({
    required BigInt unlockAttempt,
    required BigInt hostHandle,
    required BigInt sourceHandle,
    required String password,
    required bool requestEditable,
  }) async {
    expect(requestEditable, authorized);
    return BridgeVaultUnlock(
      host: hostHandle,
      source: sourceHandle,
      sessionHandle: BigInt.one,
      epoch: BigInt.one,
      editable: authorized,
      vaultName: 'Synthetic',
    );
  }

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
    canEditGroupTags: authorized,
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
    if (workspace.id == null) {
      expect(workspace.fields.singleWhere((field) => field.name == 'Title').value, 'Saved synthetic entry');
      writes.add(('commit', request.registration.toInt()));
    } else {
      expect(workspace.id, 'synthetic-entry');
      expect(workspace.fields, isEmpty);
      expect(workspace.attachmentTokens, ['synthetic-token']);
      writes.add(('attachment', request.registration.toInt()));
    }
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
  Future<void> crateApiAbandonVaultUnlock({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
  }) async {
    expect((hostHandle, sessionHandle, epoch), (BigInt.one, BigInt.one, BigInt.one));
  }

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

WindowSessionController _testWindowSession() {
  final window = WindowSessionController();
  addTearDown(window.dispose);
  return window;
}

void main() {
  test('Android temporary access opens a vault without advertising a recent record', () async {
    RustLib.dispose();
    RustLib.initMock(api: _Core());
    const channel = MethodChannel('dev.keeplune/documents');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async => switch (call.method) {
      'choose' => {'id': document.id, 'name': document.name, 'path': document.encryptedPath},
      'release' => true,
      _ => fail('Unexpected Android document command'),
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final window = _testWindowSession();
    final model = DocumentVaults(
      const AndroidDocumentFiles(),
      recentHistory: SyntheticRecentHistory(() async => [], onRemember: (_) async {
        throw const PlatformFailure('recent', '未能保存最近记录');
      }),
      windowSession: window,
      resolveConflict: (_) async => fail('unexpected save conflict'),
      prepareReplacement: (current) => window.finishSubmittedChanges(isCurrent: current),
    );
    addTearDown(model.dispose);

    expect(await model.vaultOpenFlow.requestOpen(), isTrue);
    expect(model.name, document.name);
    expect(model.error, '未能保存最近记录');
  });

  test('a missing Android document release reports an unimplemented capability', () async {
    const channel = MethodChannel('dev.keeplune/documents');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async {
      throw MissingPluginException();
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    const files = AndroidDocumentFiles();

    await expectLater(
      files.release(document.id),
      throwsA(isA<UnimplementedError>()),
    );
  });

  test('Android creation requires a create-only destination adapter', () async {
    final window = _testWindowSession();
    final model = DocumentVaults(
      const AndroidDocumentFiles(),
      windowSession: window,
      resolveConflict: (_) async => fail('unexpected save conflict'),
      prepareReplacement: (current) => window.finishSubmittedChanges(isCurrent: current),
    );
    addTearDown(model.dispose);

    await expectLater(
      model.create('Synthetic', 'synthetic-only'),
      throwsA(isA<UnimplementedError>()),
    );
    expect(model.name, isNull);
    expect(model.busy, isFalse);
  });

  test('rejected document unlock closes its Rust host and supports reselection', () async {
    final window = WindowSessionController();
    addTearDown(window.dispose);
    RustLib.dispose();
    final core = _RejectPublicationCore(window);
    RustLib.initMock(api: core);
    final files = _EditingFiles();
    final model = DocumentVaults(
      files,
      windowSession: window,
      resolveConflict: (_) async => fail('unexpected save conflict'),
      prepareReplacement: (current) => window.finishSubmittedChanges(isCurrent: current),
      editingSaveAccess: (writer) => LinuxDocumentSafeWriteAccess(
        writer,
        () => const BridgeSafeSavePolicy(automaticEnabled: false, retentionLimit: 5),
      ),
    );
    addTearDown(model.dispose);
    expect(await model.vaultOpenFlow.requestOpen(), isTrue);

    expect(await model.unlock('synthetic-only'), isFalse);
    expect(model.workspace, isNull);
    expect(model.error, '本次授权已失效，请重新打开密码库核对；保留的修改不会被清空');
    expect(core.closed, 2);
    core.reject = false;
    expect(await model.vaultOpenFlow.requestOpen(), isTrue);
    final reopened = await model.unlock('synthetic-only');
    expect(reopened, isTrue, reason: model.error);
    expect(model.workspace?.active, isTrue);
    expect(core.closed, 3);
  });

  test('startup exposes reselection when recent file access is lost', () async {
    RustLib.dispose();
    RustLib.initMock(api: _Core());
    final files = _Files()..accessExpired = true;
    final window = _testWindowSession();
    final model = DocumentVaults(
      files,
      recentHistory: _documentHistory(),
      windowSession: window,
      resolveConflict: (_) async => fail('unexpected save conflict'),
      prepareReplacement: (current) => window.finishSubmittedChanges(isCurrent: current),
    );
    addTearDown(model.dispose);

    await model.vaultOpenFlow.restore(
      readPreference: () async => true,
      active: () => true,
      changed: () {},
      canReopen: () => !model.busy,
    );
    expect(model.canReselect, isTrue);
    expect(model.name, isNull);

    files.accessExpired = false;
    expect(await model.vaultOpenFlow.requestOpen(), isTrue);
    expect(model.canReselect, isFalse);
    expect(model.name, location.name);
  });

  test('authenticated database name survives lock and clears on reselection', () async {
    RustLib.dispose();
    final core = _EditingCore();
    RustLib.initMock(api: core);
    final window = WindowSessionController();
    addTearDown(window.dispose);
    final model = DocumentVaults(
      _EditingFiles(),
      windowSession: window,
      resolveConflict: (_) async => fail('unexpected save conflict'),
      prepareReplacement: (current) => window.finishSubmittedChanges(isCurrent: current),
      editingSaveAccess: (writer) => LinuxDocumentSafeWriteAccess(
        writer,
        () => const BridgeSafeSavePolicy(automaticEnabled: true, retentionLimit: 12),
      ),
    );
    addTearDown(model.dispose);
    expect(await model.vaultOpenFlow.requestOpen(), isTrue);
    expect(model.name, location.name);
    expect(await model.unlock('synthetic-password'), isTrue, reason: model.error);
    expect(model.name, 'Synthetic');
    final session = window.value.session!;
    window.updateVaultTitle(session, 'Renamed synthetic');
    final closedBeforeLock = core.closed;
    model.retire();
    expect(core.locked, 1);
    expect(core.closed, closedBeforeLock);
    window.updateVaultTitle(session, 'Retired title');
    expect(model.name, 'Renamed synthetic');
    expect(await model.vaultOpenFlow.requestOpen(), isTrue);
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
      windowSession: controller,
      resolveConflict: (_) async => fail('unexpected save conflict'),
      prepareReplacement: (current) => controller.finishSubmittedChanges(isCurrent: current),
      editingSaveAccess: (writer) => LinuxDocumentSafeWriteAccess(
        writer,
        () => const BridgeSafeSavePolicy(automaticEnabled: true, retentionLimit: 12),
      ),
    );

    expect(await model.vaultOpenFlow.requestOpen(), isTrue);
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

  test('failed write authorization cannot publish a read-only session', () async {
    final core = _EditingCore();
    RustLib.dispose();
    RustLib.initMock(api: core);
    final files = _EditingFiles()..denyWriteScope = true;
    final window = _testWindowSession();
    final model = DocumentVaults(
      files,
      windowSession: window,
      resolveConflict: (_) async => fail('unexpected save conflict'),
      prepareReplacement: (current) => window.finishSubmittedChanges(isCurrent: current),
      editingSaveAccess: (_) => throw StateError('No writer was authorized'),
    );
    addTearDown(model.dispose);

    expect(await model.vaultOpenFlow.requestOpen(), isTrue);
    expect(await model.unlock('synthetic-password'), isFalse);
    expect(model.unlocked, isFalse);
    expect(model.workspace, isNull);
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
    final window = _testWindowSession();
    final model = DocumentVaults(
      files,
      windowSession: window,
      resolveConflict: (_) async => fail('unexpected save conflict'),
      prepareReplacement: (current) => window.finishSubmittedChanges(isCurrent: current),
      editingSaveAccess: (writer) => LinuxDocumentSafeWriteAccess(
        writer,
        () => const BridgeSafeSavePolicy(automaticEnabled: true, retentionLimit: 12),
        channel: channel,
      ),
    );
    addTearDown(model.dispose);

    expect(await model.vaultOpenFlow.requestOpen(), isTrue);
    expect(await model.unlock('synthetic-password'), isTrue, reason: model.error);
    final access = model.workspace;
    final previous = files.chosen;
    expect(await model.vaultOpenFlow.requestOpen(), isFalse);
    expect(files.chosen, previous);
    expect(model.workspace, same(access));
    expect(core.saves, 0);

    canSave = true;
    expect(await model.vaultOpenFlow.requestOpen(), isTrue, reason: model.error);
    expect(core.saves, 1);
    expect(files.chosen, previous + 1);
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
    final window = _testWindowSession();
    final model = DocumentVaults(
      files,
      windowSession: window,
      resolveConflict: (_) async => fail('unexpected save conflict'),
      prepareReplacement: (current) => window.finishSubmittedChanges(isCurrent: current),
      editingSaveAccess: (writer) =>
          LinuxDocumentSafeWriteAccess(writer, () => const BridgeSafeSavePolicy(automaticEnabled: true, retentionLimit: 12)),
    );
    addTearDown(model.dispose);
    expect(await model.vaultOpenFlow.requestOpen(), isTrue);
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
      save: (revision) async {
        await access.saveWorkspace(expectedRevision: revision);
      },
      onAccepted: (_) {},
    );
    expect(result, DraftSaveResult.saved);
    expect(core.commits, 1);
    expect(core.saves, 1);
    expect(saves, [
      'prepareDocumentSaveScope', 'closeDocumentSaveScope',
      'prepareDocumentSaveScope', 'closeDocumentSaveScope',
    ]);

    model.retire();
    await expectLater(access.saveWorkspace(expectedRevision: 1), throwsA(isA<PlatformException>()));
    expect(core.saves, 1);
    expect(saves.length, 4);
  });

  test('missing recovery capability fails before ordinary authentication', () async {
    final core = _RecoveryCore(disposition: BridgeRecoveryDisposition.none);
    RustLib.dispose();
    RustLib.initMock(api: core);
    final window = _testWindowSession();
    final model = DocumentVaults(
      _Files(),
      windowSession: window,
      resolveConflict: (_) async => fail('unexpected save conflict'),
      prepareReplacement: (current) => window.finishSubmittedChanges(isCurrent: current),
    );
    addTearDown(model.dispose);

    expect(await model.vaultOpenFlow.requestOpen(), isTrue);
    await expectLater(
      model.unlock('synthetic-only'),
      throwsA(isA<UnimplementedError>()),
    );
    expect(model.unlocked, isFalse);
    expect(core.unlocks, 0);
  });

  test('pending recovery prevents ordinary unlock and closes its read grant', () async {
    final core = _RecoveryCore();
    final files = _RecoveryFiles();
    RustLib.dispose();
    RustLib.initMock(api: core);
    final window = _testWindowSession();
    final model = DocumentVaults(
      files,
      windowSession: window,
      resolveConflict: (_) async => fail('unexpected save conflict'),
      prepareReplacement: (current) => window.finishSubmittedChanges(isCurrent: current),
    );
    addTearDown(model.dispose);

    expect(await model.vaultOpenFlow.requestOpen(), isTrue);
    expect(await model.unlock('synthetic-password'), isFalse);
    expect(model.error, contains('上次修改仍保留在恢复记录中'));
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
    final window = _testWindowSession();
    final model = DocumentVaults(
      files,
      windowSession: window,
      resolveConflict: (_) async => fail('unexpected save conflict'),
      prepareReplacement: (current) => window.finishSubmittedChanges(isCurrent: current),
    );
    addTearDown(model.dispose);

    expect(await model.vaultOpenFlow.requestOpen(), isTrue);
    expect(await model.unlock('synthetic-password'), isFalse);
    expect(model.error, contains('请检查主密码'));
    expect(core.inspections, 1);
    expect(core.cleanups, 1);
    expect(files.cleanupClosed, 1);
    expect(core.unlocks, 1);
  });

  test('Linux imports both old paths and reopens by the selected reference', () async {
    final directory = await Directory.systemTemp.createTemp('keelune-recent-id-');
    addTearDown(() => directory.delete(recursive: true));
    final path = (await File('${directory.path}/synthetic.kdbx').writeAsBytes([0])).path;
    const channel = MethodChannel('dev.keeplune/linux-documents');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'readLastOpened');
      return jsonEncode([path, '$path.older']);
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    const files = LinuxDocumentFiles();
    final imported = await files.legacyFileReferences();
    expect(imported.map((item) => item.reference), [path, '$path.older']);
    expect((await files.reopen(imported.last.reference)).encryptedPath, '$path.older');
  });

  test('document conflict revokes the source before requesting exit', () async {
    final core = _RecoveryCore(disposition: BridgeRecoveryDisposition.conflict);
    RustLib.dispose();
    RustLib.initMock(api: core);
    var exits = 0;
    late int closedAtConfirmation;
    final window = WindowSessionController();
    addTearDown(window.dispose);
    late final DocumentVaults model;
    model = DocumentVaults(
      _RecoveryFiles(),
      windowSession: window,
      prepareReplacement: (current) => window.finishSubmittedChanges(isCurrent: current),
      resolveConflict: (current) => window.resolveSaveConflict(
        isCurrent: current,
        confirmExit: (isCurrent) async {
          expect(isCurrent(), isTrue);
          closedAtConfirmation = core.closed;
          return true;
        },
        retirement: (
          retire: model.retire,
          confirmHost: null,
          readLockedRecovery: null,
        ),
        exit: () async {
          expect(core.closed, closedAtConfirmation + 1);
          expect(core.unlocks, 0);
          exits++;
        },
      ),
    );
    addTearDown(model.dispose);

    expect(await model.vaultOpenFlow.requestOpen(), isTrue);
    await model.unlock('synthetic-password');
    expect(exits, 1);
  });

  test('a document conflict reports missing exit before locking the window', () async {
    final core = _RecoveryCore(disposition: BridgeRecoveryDisposition.conflict);
    RustLib.dispose();
    RustLib.initMock(api: core);
    final window = WindowSessionController();
    addTearDown(window.dispose);
    final model = DocumentVaults.forWindow(
      files: _RecoveryFiles(),
      services: PlatformServices(),
      windowSession: window,
      initializeWorkspace: (_) async => fail('conflict must not initialize a workspace'),
      prepareReplacement: (current) => window.finishSubmittedChanges(isCurrent: current),
      clipboardSeconds: () => const AppPreferences().clipboardSeconds,
      readSavePolicy: () async => fail('unexpected save policy read'),
      resolveConflict: (current) => window.resolveSaveConflict(
        isCurrent: current,
        confirmExit: (_) async => true,
        retirement: (
          retire: ({required retainSelection}) =>
              fail('missing exit must not revoke the source'),
          confirmHost: null,
          readLockedRecovery: null,
        ),
        exit: null,
      ),
    );
    addTearDown(model.dispose);
    expect(await model.vaultOpenFlow.requestOpen(), isTrue);
    final operation = window.value.operation;

    await expectLater(
      model.unlock('synthetic-password'),
      throwsA(isA<UnimplementedError>()),
    );
    // Starting authentication advances the operation once. The failed exit
    // must not advance it again by retiring the window session.
    expect(window.value.operation, operation + 1);
    expect(core.unlocks, 0);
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
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'choose':
          return selection;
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
    final window = _testWindowSession();
    final model = DocumentVaults(
      const LinuxDocumentFiles(),
      windowSession: window,
      resolveConflict: (_) async => fail('unexpected save conflict'),
      prepareReplacement: (current) => window.finishSubmittedChanges(isCurrent: current),
      recoverySaveAccess: (writer) => LinuxDocumentSafeWriteAccess(
        writer, () => const BridgeSafeSavePolicy(automaticEnabled: true, retentionLimit: 12),
      ),
    );
    addTearDown(model.dispose);

    expect(await model.vaultOpenFlow.requestOpen(), isTrue);
    expect(await model.unlock('synthetic-password'), isTrue, reason: model.error);
    expect(model.unlocked, isTrue);
    expect(core.unlocks, 0);
    expect(core.saves, 1);
    expect(calls, [
      'prepareDocumentRecoveryReadScope',
      'closeDocumentRecoveryReadScope',
      'prepareDocumentRestoreScope',
      'closeDocumentRestoreScope',
      'prepareDocumentSaveScope',
      'closeDocumentSaveScope',
    ]);

    final workspace = model.workspace as RustVaultWorkspaceAccess;
    await workspace.saveWorkspace(expectedRevision: 1);
    expect(core.saves, 2);
    expect(calls.skip(6), ['prepareDocumentSaveScope', 'closeDocumentSaveScope']);
  });

  test('lock revokes an in-flight startup source before its result arrives', () async {
    final core = _Core()..pendingOpen = Completer<BigInt>();
    RustLib.dispose();
    RustLib.initMock(api: core);
    final window = _testWindowSession();
    final model = DocumentVaults(
      _Files(),
      recentHistory: _documentHistory(),
      windowSession: window,
      resolveConflict: (_) async => fail('unexpected save conflict'),
      prepareReplacement: (current) => window.finishSubmittedChanges(isCurrent: current),
    );
    addTearDown(model.dispose);

    final loading = model.vaultOpenFlow.restore(
      readPreference: () async => true,
      active: () => true,
      changed: () {},
      canReopen: () => !model.busy,
    );
    await Future<void>.delayed(Duration.zero);
    expect(core.opened, 1);
    model.retire();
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
    tester.view.physicalSize = const Size(1120, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    RustLib.dispose();
    RustLib.initMock(api: _WorkspaceSaveCore(authorized: true));
    final locks = StreamController<Object?>();
    addTearDown(locks.close);
    final services = PlatformServices(
      runtime: _Runtime(),
      secureInput: const SyntheticSecureInput(),
      vaultFiles: _EditingFiles(),
      recentHistory: _documentHistory(),
      systemLockEvents: locks.stream,
      preferences: const _Preferences(),
      documentEditingSaveAccess: LinuxDocumentSafeWriteAccess.new,
    );
    await tester.pumpWidget(ProviderScope(
      overrides: [platformServicesProvider.overrideWithValue(services)],
      child: const KeepluneApp(
        home: AppEntry(
          buildWindow: buildVaultWindow,
        ),
      ),
    ));
    await tester.pumpAndSettle();

    final shell = find.byType(VaultSessionSurface);
    final lockedShell = tester.state<VaultSessionSurfaceState>(shell);
    final draftScope = ProviderScope.containerOf(tester.element(shell), listen: false);
    final entry = find.byType(VaultWindow);
    final window = ProviderScope.containerOf(tester.element(entry), listen: false);
    final navigation = window.read(windowNavigationProvider.notifier);
    await tester.enterText(find.byKey(const Key('password')), 'synthetic-only');
    await tester.tap(find.byKey(const Key('unlock')));
    await tester.pumpAndSettle();
    expect(tester.state<VaultSessionSurfaceState>(shell), same(lockedShell));
    expect(
      ProviderScope.containerOf(tester.element(shell), listen: false),
      same(draftScope),
    );
    final workspace = find.byType(VaultWindow);
    expect(workspace, findsOneWidget);
    expect(find.byKey(const Key('list-to-groups')), findsNothing);
    await tester.tap(find.byKey(const Key('workspace-sidebar')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('sidebar-pane')), findsOneWidget);
    expect(find.byKey(const Key('groups-to-list')), findsNothing);
    await tester.tap(find.byKey(const Key('workspace-sidebar')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('filter')), findsOneWidget);
    final contentScope = ProviderScope.containerOf(tester.element(workspace), listen: false);
    expect(contentScope.read(windowNavigationProvider.notifier), same(navigation));
    final controller = contentScope.read(windowSessionProvider);
    controller.updateVaultTitle(controller.value.session!, 'Renamed synthetic');
    await tester.pumpAndSettle();
    expect(controller.vaultTitle, 'Renamed synthetic');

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
        case 'stageAttachment':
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
    final window = _testWindowSession();
    final model = DocumentVaults(
      _EditingFiles(),
      windowSession: window,
      resolveConflict: (_) async => fail('unexpected save conflict'),
      prepareReplacement: (current) => window.finishSubmittedChanges(isCurrent: current),
      editingSaveAccess: (writer) => LinuxDocumentSafeWriteAccess(
        writer,
        () => const BridgeSafeSavePolicy(automaticEnabled: true, retentionLimit: 12),
        channel: channel,
      ),
    );
    addTearDown(model.dispose);
    expect(await model.vaultOpenFlow.requestOpen(), isTrue);
    expect(await model.unlock('synthetic-only'), isTrue, reason: model.error);
    final workspace = model.workspace! as RustVaultWorkspaceAccess;
    final revision = await workspace.withStagedEntryAttachment(
      'synthetic-entry',
      0,
      isSelected: () => true,
      use: (accept) async {
        final accepted = await accept();
        expect(active, isNull);
        await workspace.saveWorkspace(expectedRevision: accepted);
        return accepted;
      },
    );
    expect(revision, 1);
    expect(core.writes, [('attachment', 1), ('save', 2)]);
    expect(active, isNull);
  });

  for (final platform in [
    TargetPlatform.linux,
    TargetPlatform.android,
    TargetPlatform.windows,
  ]) {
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
        runtime: _Runtime(),
        secureInput: platform == TargetPlatform.windows
            ? content.secureInput
            : const SyntheticSecureInput(),
        vaultFiles: _RecoveryFiles(),
        recentHistory: _documentHistory(),
        preferences: const _Preferences(),
        clipboard: content.clipboard,
        websiteLauncher: content.websiteLauncher,
      );
      const channel = MethodChannel('dev.keeplune/content');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final handoffs = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method != 'clearSensitiveClipboard') handoffs.add(call);
        if (call.method == 'clipboardNoticeSeconds') return null;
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
      if (platform == TargetPlatform.windows) {
        expect(find.byKey(const Key('password')), findsNothing);
        expect(
          find.text('当前平台暂不支持安全输入'),
          findsOneWidget,
        );
        expect(handoffs, isEmpty);
        return;
      }
      await tester.enterText(find.byKey(const Key('password')), 'synthetic-only');
      await tester.tap(find.byKey(const Key('unlock')));
      await tester.pumpAndSettle();
      final row = find.byKey(const Key('entry-0'));
      expect(find.descendant(of: row, matching: find.byType(EntryAvatar)), findsOneWidget);
      expect(find.text('电子'), findsNothing);
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(find.descendant(
        of: find.byType(EntryDetailHeader),
        matching: find.byType(EntryAvatar),
      ), findsOneWidget);
      final username = find.byWidgetPredicate((widget) => widget is VaultDetailField && widget.name == 'UserName');
      final copy = find.descendant(of: username, matching: find.byTooltip('复制'));
      if (platform == TargetPlatform.linux) {
        await tester.tap(copy);
        await tester.pumpAndSettle();
      } else {
        expect(copy, findsNothing);
      }
      await tester.tap(find.byKey(const Key('open-entry-url')));
      await tester.pumpAndSettle();
      expect(handoffs.map((call) => call.method), [
        if (platform == TargetPlatform.linux) ...[
          'copySensitiveText',
          'clipboardNoticeSeconds',
        ],
        'openPreparedWebsite',
      ]);
      if (platform == TargetPlatform.linux) {
        expect((handoffs.first.arguments as Map)['text'], _ReadOnlyDetailCore.username);
      }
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
      final files = _EditingFiles();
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
        if (call.method == 'stageAttachment') {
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
        runtime: _Runtime(),
        secureInput: const SyntheticSecureInput(),
        vaultFiles: files,
        recentHistory: _documentHistory(),
        systemLockEvents: locks.stream,
        preferences: const _Preferences(),
        documentEditingSaveAccess: authorized
            ? (writer, policy) => LinuxDocumentSafeWriteAccess(writer, policy, channel: channel)
            : null,
      );
      await tester.pumpWidget(ProviderScope(
        overrides: [platformServicesProvider.overrideWithValue(services)],
        child: const KeepluneApp(home: AppEntry(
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
        expect(create, findsNothing);
        expect(find.byKey(const Key('workspace-Title')), findsNothing);
        expect(find.text('只读'), findsOneWidget);
        expect(issued, 0);
        return;
      }
      await tester.tap(create);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('entry-template-login')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('workspace-Title')), 'Saved synthetic entry');
      final editorScroll = find.descendant(
        of: find.byKey(const Key('workspace-scroll')),
        matching: find.byType(Scrollable),
      ).first;
      FocusManager.instance.primaryFocus?.unfocus();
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
      await tester.tap(create);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('entry-template-login')));
      await tester.pumpAndSettle();
      final title = find.byKey(const Key('workspace-Title'));
      await tester.enterText(title, 'Unsubmitted synthetic entry');
      locks.add(null);
      await tester.pumpAndSettle();
      expect(find.byType(VaultWindow), findsOneWidget);
      expect(find.byType(VaultWorkspaceBody), findsNothing);
      await unlock();
      expect(find.byType(VaultWindow), findsOneWidget);
      expect(title, findsNothing);
      expect(find.text('Unsubmitted synthetic entry'), findsNothing);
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
      late DocumentVaults model;
      await tester.pumpWidget(ProviderScope(
        overrides: [
          platformServicesProvider.overrideWithValue(
            PlatformServices(
              secureInput: const SyntheticSecureInput(),
              preferences: _Preferences(preferences.future),
            ),
          ),
          documentVaultFactoryProvider.overrideWithValue((window, resolveConflict, _, prepareReplacement) {
            return model = DocumentVaults(
              files,
              recentHistory: _documentHistory(),
              windowSession: window,
              resolveConflict: resolveConflict,
              prepareReplacement: prepareReplacement,
            );
          }),
        ],
        child: const KeepluneApp(home: VaultWindowScope(child: VaultWindow())),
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
        await model.vaultOpenFlow.requestOpen();
        await tester.pumpAndSettle();
      }
      expect(files.reopened, restore ? 1 : 0);
      expect(files.chosen, restore ? 0 : 1);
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
