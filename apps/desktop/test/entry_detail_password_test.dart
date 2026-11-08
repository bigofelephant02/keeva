import 'dart:async';

import 'package:keeplune/credentials_dialog.dart';
import 'package:keeplune/vault_sidebar.dart';
import 'package:keeplune/bridge/vault_settings.dart';
import 'package:keeplune/application/action_registry.dart';
import 'package:keeplune/application/window_session.dart';
import 'package:keeplune/main.dart' show buildUnlockedVaultWorkspace;
import 'package:keeplune/application/accepted_mutation_save.dart';
import 'package:keeplune/bridge/entry_page.dart' as page;
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:keeplune/application/draft_submission.dart';
import 'package:keeplune/bridge/editing_state.dart';
import 'package:keeplune/bridge/entry_workspace.dart';
import 'package:keeplune/entry_workspace.dart';
import 'package:keeplune/totp_setup_dialog.dart';
import 'package:keeplune/platform/safe_write_access.dart';
import 'package:keeplune/platform/linux_documents.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keeplune/application/document_entry_editor.dart';
import 'package:keeplune/entry_presentation.dart';
import 'package:keeplune/application/vault_workspace_access.dart';
import 'package:keeplune/application/workspace_entry_detail.dart';
import 'package:keeplune/application/vault_workspace_page.dart';
import 'package:keeplune/src/rust/api.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

class _UsernameOnlyAccess implements VaultWorkspaceAccess {
  _UsernameOnlyAccess({this.recycled = false, this.website = false});

  final bool recycled, website;
  bool failDetail = false;
  final reads = <String>[];
  final copies = <(String, String, int)>[];
  final launches = <(String, int)>[];

  @override
  bool get active => true;

  @override
  bool get canCopy => true;

  @override
  bool get canOpenWebsite => website;

  @override
  Future<bool> openWebsite(
    String id,
    int revision, {
    required bool Function() isSelected,
  }) async {
    if (!isSelected()) return false;
    launches.add((id, revision));
    return true;
  }

  @override
  Future<BridgeEntryDetail> detail(String id) async {
    if (failDetail) throw PlatformException(code: 'unavailable');
    return BridgeEntryDetail(
      epoch: BigInt.one,
      revision: BigInt.one,
      id: id,
      fields: [
        const BridgeEntryField(name: 'UserName', protected: false, empty: false),
        const BridgeEntryField(name: 'Password', protected: true, empty: true),
        if (website)
          const BridgeEntryField(name: 'URL', protected: false, empty: false),
        const BridgeEntryField(name: entryTypeField, protected: false, empty: false),
        if (recycled)
          const BridgeEntryField(name: 'otp', protected: true, empty: false),
      ],
      location: recycled
          ? const BridgeEntryLocation(group: 'trash', name: '回收站', recycled: true)
          : null,
      tags: const [],
      inheritedTags: recycled ? const ['工作'] : const [],
    );
  }

  @override
  Future<String> field(
    String id,
    String name,
    int revision, {
    bool Function()? isSelected,
  }) async {
    reads.add(name);
    return name == 'URL' ? 'https://example.invalid' : 'synthetic-user';
  }

  @override
  Future<bool> copyField(
    String id,
    String name,
    int revision, {
    required bool Function() isSelected,
  }) async {
    if (!isSelected()) return false;
    copies.add((id, name, revision));
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _DelayedDetailAccess extends _UsernameOnlyAccess {
  final oldSelection = Completer<void>();

  @override
  Future<BridgeEntryDetail> detail(String id) async {
    if (id == 'old') await oldSelection.future;
    return super.detail(id);
  }
}

class _EditableAccess extends RustVaultWorkspaceAccess {
  _EditableAccess({this.recycled = false, SafeWriteAccess? access}) : super(
    const BridgeUnlockState(
      host: 1, handle: 2, epoch: 3, editable: true, selection: 'synthetic',
    ),
    () => true,
    writeAccess: () => access ?? LinuxDocumentSafeWriteAccess(4, () => const BridgeSafeSavePolicy(automaticEnabled: true, retentionLimit: 12)),
  );

  final bool recycled;
  int commits = 0, saves = 0, recycleMutations = 0;
  String? saveErrorCode;

  @override
  Future<BigInt> documentCleanRevision() async => BigInt.one;

  @override
  Future<BridgeEntryDetail> detail(String id) async => BridgeEntryDetail(
    epoch: BigInt.from(3),
    revision: BigInt.one,
    id: id,
    fields: const [BridgeEntryField(name: 'Title', protected: false, empty: false)],
    location: recycled
        ? const BridgeEntryLocation(group: 'trash', name: '回收站', recycled: true)
        : const BridgeEntryLocation(group: 'source', name: 'Source', recycled: false),
    tags: const [],
    inheritedTags: const [],
  );

  @override
  Future<({List<DraftFieldValue> fields, BridgeAttachmentPage attachments})?> loadDraft(
    String id,
    int revision,
    List<DraftFieldMetadata> metadata, {
    required bool Function() isSelected,
  }) async => (
    fields: [(name: 'Title', protected: false, value: 'Original title')],
    attachments: BridgeAttachmentPage(
      epoch: BigInt.from(3), revision: BigInt.one,
      total: BigInt.zero, offset: BigInt.zero, attachments: const [],
    ),
  );

  @override
  Future<WorkspaceCommitReceipt> commitDraft(
    int revision,
    DraftSubmission submission, {
    required bool Function() isSelected,
    AttachmentWriteAccess? attachmentAccess,
  }) async {
    commits++;
    expect(revision, 1);
    if (submission.creating) {
      expect(submission.id, isNull);
      expect(submission.draft.group, 'target');
      expect(submission.draft.fields.singleWhere((field) => field.name == 'Title').value, 'New title');
      expect(submission.draft.fields.singleWhere((field) => field.name == entryTypeField).value, 'login');
      return const WorkspaceCommitReceipt(2, 'created-entry');
    }
    expect(
      {for (final field in submission.changed) field.name: field.value},
      {'Title': 'Edited title', entryTypeField: 'login'},
    );
    expect(submission.groupChanged, isTrue);
    expect(submission.draft.group, 'target');
    expect(submission.attachmentTokens, ['opaque']);
    final grant = await attachmentAccess!.scope(session);
    expect(grant?['registration'], 9);
    return const WorkspaceCommitReceipt(2, 'synthetic-entry');
  }

  @override
  Future<Map<String, dynamic>> mutateDocumentEntry(
    String id,
    int revision,
    String kind, {
    String? destination,
    required bool Function() isSelected,
  }) async {
    expect(
      (id, revision, kind, destination),
      ('synthetic-entry', 1, recycled ? 'restore_entry' : 'move_entry',
       recycled ? null : 'target'),
    );
    expect(isSelected(), isTrue);
    recycleMutations++;
    return {'dirty': true, 'revision': 2};
  }

  @override
  Future<void> saveDocument(BigInt revision, {bool Function()? isCommandCurrent}) async {
    expect(revision, BigInt.two);
    saves++;
    if (saveErrorCode case final code?) throw PlatformException(code: code);
    if (saves == 1) throw PlatformException(code: 'save', message: '请重试保存');
  }
}

class _PagedDraftAttachmentAccess extends _EditableAccess {
  final requestedOffsets = <int>[];

  @override
  Future<({List<DraftFieldValue> fields, BridgeAttachmentPage attachments})?> loadDraft(
    String id,
    int revision,
    List<DraftFieldMetadata> metadata, {
    required bool Function() isSelected,
  }) async => (
    fields: [(name: 'Title', protected: false, value: 'Synthetic title')],
    attachments: await attachments(id, revision, 0),
  );

  @override
  Future<BridgeAttachmentPage> attachments(String id, int revision, int offset) async {
    expect(id, 'synthetic-entry');
    expect(revision, 1);
    requestedOffsets.add(offset);
    return BridgeAttachmentPage(
      epoch: BigInt.from(3),
      revision: BigInt.one,
      total: BigInt.two,
      offset: BigInt.from(offset),
      attachments: [
        BridgeAttachmentSummary(name: 'synthetic-$offset.txt', bytes: BigInt.one),
      ],
    );
  }
}

class _GroupMoveAccess extends _EditableAccess {
  _GroupMoveAccess({this.emptyBin = false, this.rename = false});

  final bool emptyBin, rename;
  int groupMoves = 0;

  @override
  Future<page.BridgeEntryPage> entries(
    int offset, {String query = '', String? group, String? tag}
  ) async => const page.BridgeEntryPage(epoch: 3, total: 0, entries: []);

  @override
  Future<BridgeGroupPage> groups(int offset) async {
    BridgeGroupSummary summary(String id, String? parent, int depth) =>
        BridgeGroupSummary(
          id: id, parent: parent, name: id, path: id, tags: const [],
          depth: depth, hasChildren: id == 'root' || id == 'moving',
          entries: BigInt.zero, recycleBin: id == 'bin', recycled: id == 'bin',
        );
    final groups = [
      summary('root', null, 0),
      summary('moving', 'root', 1),
      summary('child', 'moving', 2),
      summary('target', 'root', 1),
      if (emptyBin) summary('bin', 'root', 1),
    ];
    return BridgeGroupPage(
      epoch: BigInt.from(3), revision: BigInt.one, offset: BigInt.zero,
      total: BigInt.from(groups.length), groups: groups,
    );
  }

  @override
  Future<Map<String, dynamic>> mutateStructure(
    Map<String, dynamic> mutation,
    int? revision, {
    required bool Function() isCurrent,
  }) async {
    expect(isCurrent(), isTrue);
    expect(revision, 1);
    expect(mutation, emptyBin
        ? {'kind': 'empty_recycle_bin'}
        : rename
        ? {'kind': 'rename_group', 'id': 'moving', 'name': 'Renamed', 'tags': ['alpha', 'beta']}
        : {'kind': 'move_group', 'id': 'moving', 'parent': 'target'});
    groupMoves++;
    return {'dirty': true, 'revision': 2};
  }
}

class _StructuralHistoryAccess extends _GroupMoveAccess {
  int inverses = 0;
  final saveRevisions = <int>[];

  @override
  Future<BridgeStructuralHistory> structuralHistory({
    required bool Function() isCommandCurrent,
  }) async => BridgeStructuralHistory(
    epoch: BigInt.from(3),
    revision: BigInt.one,
    savedRevision: BigInt.one,
    cursor: BigInt.one,
    canUndo: saveRevisions.isEmpty,
    canRedo: saveRevisions.length == 2,
    pending: false,
    undoKind: BridgeStructuralActionKind.groupMove,
    redoKind: BridgeStructuralActionKind.groupMove,
    undoCount: 1,
    redoCount: 1,
    blocked: BridgeStructuralHistoryBlocked.none,
  );

  @override
  Future<bool> applyStructuralHistory({
    required BridgeStructuralHistory expected,
    required bool redo,
    required AcceptedMutationSaveCoordinator coordinator,
    required bool Function() isCommandCurrent,
    Future<void> Function()? beforeExecute,
    void Function(int revision)? onAccepted,
  }) => coordinator.run(
    isCurrent: isCommandCurrent,
    execute: () async {
      expect(redo, isFalse);
      expect(expected.cursor, BigInt.one);
      inverses++;
      return 2;
    },
    save: (revision) async {
      saveRevisions.add(revision);
      if (saveRevisions.length == 1) throw PlatformException(code: 'core_13');
    },
  );
}

class _HistoryAccess extends _EditableAccess {
  int historyMutations = 0;

  @override
  Future<BridgeHistoryPage> history(String id, int revision, int offset) async =>
      BridgeHistoryPage(
        epoch: BigInt.from(3), revision: BigInt.one, total: BigInt.one,
        offset: BigInt.zero,
        history: [
          BridgeHistorySummary(
            index: BigInt.zero, modified: null, fields: BigInt.zero,
            attachments: BigInt.zero,
          ),
        ],
      );

  @override
  Future<BridgeHistoryDetail> historyDetail(String id, int revision, int index) async =>
      BridgeHistoryDetail(
        epoch: BigInt.from(3), revision: BigInt.one, index: BigInt.zero, fields: const [],
      );

  @override
  Future<int> mutateHistory(
    String id, int revision, int index, {
    required bool deleting,
    required bool Function() isSelected,
  }) async {
    expect((id, revision, index, deleting), ('synthetic-entry', 1, 0, false));
    expect(isSelected(), isTrue);
    historyMutations++;
    return 2;
  }
}

class _AttachmentAccess extends _EditableAccess {
  _AttachmentAccess({this.adding = false});

  final bool adding;
  int removals = 0, additions = 0;
  bool get hasAttachment => adding ? saves >= 2 : saves < 2;

  @override
  Future<int?> addDocumentAttachment(
    String id, int revision, {required bool Function() isSelected}
  ) async {
    expect((id, revision), ('synthetic-entry', 1));
    expect(isSelected(), isTrue);
    additions++;
    return 2;
  }

  @override
  Future<BridgeAttachmentPage> attachments(String id, int revision, int offset) async =>
      BridgeAttachmentPage(
        epoch: BigInt.from(3), revision: BigInt.one,
        total: hasAttachment ? BigInt.one : BigInt.zero,
        offset: BigInt.zero,
        attachments: [
          if (hasAttachment) BridgeAttachmentSummary(name: 'fixture.bin', bytes: BigInt.one),
        ],
      );

  @override
  Future<Map<String, dynamic>> mutateStructure(
    Map<String, dynamic> mutation, int? revision, {
    required bool Function() isCurrent,
  }) async {
    expect(isCurrent(), isTrue);
    expect(revision, 1);
    expect(mutation, {
      'kind': 'remove_attachment', 'id': 'synthetic-entry',
      'name': 'fixture.bin', 'revision': 1,
    });
    removals++;
    return {'dirty': true, 'revision': 2};
  }
}

class _VaultSettingsAccess extends _GroupMoveAccess {
  int metadataMutations = 0, credentialMutations = 0;
  String? savedTitle;

  @override
  void Function(String) get onVaultRenamed => (title) => savedTitle = title;

  @override
  Future<BridgeSaveState> credentialState({bool Function()? isCommandCurrent}) async => BridgeSaveState(
    epoch: BigInt.from(3),
    revision: BigInt.one,
    savedRevision: BigInt.one,
    phase: BridgeSavePhase.clean,
  );

  @override
  Future<int> changeMasterPassword(
    BridgeSaveState expected, String password, {
    required bool Function() isSelected,
  }) async {
    expect(isSelected(), isTrue);
    expect(expected.revision, BigInt.one);
    expect(password == 'synthetic-password', isTrue);
    credentialMutations++;
    return 2;
  }

  @override
  Future<VaultSettingsSnapshot> settings() async => VaultSettingsSnapshot.fromFrb(
    BridgeVaultSettings(epoch: BigInt.from(3), revision: BigInt.one, name: 'Synthetic'),
    session,
  )!;

  @override
  Future<Map<String, dynamic>> mutateStructure(
    Map<String, dynamic> mutation, int? revision, {
    required bool Function() isCurrent,
  }) async {
    expect(isCurrent(), isTrue);
    expect(revision, 1);
    expect(mutation, {'kind': 'edit_metadata', 'revision': 1, 'name': 'Renamed vault'});
    metadataMutations++;
    return {'dirty': true, 'revision': 2};
  }
}

class _ShortcutEntryAccess extends _VaultSettingsAccess {
  _ShortcutEntryAccess({required this.writable});

  final bool writable;
  bool recycleBinEnabled = true;

  @override
  Future<VaultSettingsSnapshot> settings() async => VaultSettingsSnapshot.fromFrb(
    BridgeVaultSettings(
      epoch: BigInt.from(3),
      revision: BigInt.one,
      recycleBinEnabled: recycleBinEnabled,
    ),
    session,
  )!;

  @override
  SafeWriteAccess Function()? get writeAccess =>
      writable ? super.writeAccess : null;

  @override
  Future<page.BridgeEntryPage> entries(
    int offset, {String query = '', String? group, String? tag}
  ) async => const page.BridgeEntryPage(
    epoch: 3,
    total: 1,
    revision: 1,
    entries: [{'id': 'synthetic-entry', 'title': 'Synthetic entry'}],
  );
}

class _FailedGroupReadAccess extends _ShortcutEntryAccess {
  _FailedGroupReadAccess() : super(writable: false);

  int groupReads = 0;

  @override
  Future<BridgeGroupPage> groups(int offset) {
    if (++groupReads == 1) throw StateError('Synthetic group read failure');
    return super.groups(offset);
  }
}

class _PagedGroupAccess extends _GroupMoveAccess {
  _PagedGroupAccess({required this.writable});
  final bool writable;
  final offsets = <int>[];

  @override
  SafeWriteAccess Function()? get writeAccess =>
      writable ? super.writeAccess : null;

  @override
  Future<BridgeGroupPage> groups(int offset) async {
    offsets.add(offset);
    return BridgeGroupPage(
      epoch: BigInt.from(3),
      revision: BigInt.one,
      total: BigInt.from(101),
      offset: BigInt.from(offset),
      groups: [
        for (var index = offset; index < (offset + 100).clamp(0, 101); index++)
          BridgeGroupSummary(
            id: 'synthetic-$index',
            parent: index == 0 ? null : 'synthetic-0',
            name: 'Group $index',
            path: 'Group $index',
            depth: index == 0 ? 0 : 1,
            hasChildren: index == 0,
            entries: BigInt.zero,
            tags: const [],
            recycleBin: false,
            recycled: false,
          ),
      ],
    );
  }
}

Widget productionWorkspace(RustVaultWorkspaceAccess access) => ProviderScope(
  overrides: [
    windowSessionProvider.overrideWith((_) {
      final controller = WindowSessionController();
      controller.selectSource(access.session.selection, filename: 'Synthetic.kdbx');
      controller.publish(access.session, operation: controller.value.operation);
      return controller;
    }),
  ],
  child: buildUnlockedVaultWorkspace(access, 'Synthetic', ActionRegistry({})),
);

void main() {
  testWidgets('selected entry retains its summary and rejects an older icon for the same ID', (tester) async {
    final selection = WorkspaceEntrySelection();
    final bytes = Uint8List.fromList([1, 2]);
    selection.choose({'id': 'entry', 'title': 'Original', 'iconIndex': 0});
    final firstStamp = selection.stamp;
    selection.updateIcon(firstStamp, bytes);
    selection.refresh([{'id': 'other'}]);
    expect(selection.summary?['title'], 'Original');
    expect(selection.summary?['iconIndex'], 0);
    expect(selection.icon, same(bytes));

    selection.refresh([{'id': 'entry', 'title': 'Renamed', 'iconIndex': 0}]);
    expect(selection.summary?['title'], 'Renamed');
    expect(selection.stamp, firstStamp);

    selection.choose({'id': 'entry', 'title': 'Reopened'});
    selection.updateIcon(firstStamp, bytes);
    expect(selection.icon, isNull);
  });

  test('a superseded inspector read cannot publish fields over the new selection', () async {
    final inspector = WorkspaceEntryDetailState();
    final access = _DelayedDetailAccess();
    final published = <String>[];
    Future<void> load(String id) => inspector.load(
      access: access,
      id: id,
      isCurrent: () => true,
      update: (change) => change(),
      onLoaded: (result) => published.add(result.detail.id),
    );

    final old = load('old');
    await load('new');
    access.oldSelection.complete();
    await old;

    expect(inspector.snapshot?.detail.id, 'new');
    expect(inspector.loading, isFalse);
    expect(access.reads, ['UserName']);
    expect(published, ['new']);
  });

  for (final disableAfterDialog in [false, true]) {
    testWidgets('the recycle shortcut never offers permanent delete: disable late=$disableAfterDialog', (tester) async {
      tester.view.physicalSize = const Size(1200, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final access = _ShortcutEntryAccess(writable: true)
        ..recycleBinEnabled = disableAfterDialog;
      await tester.pumpWidget(ProviderScope(
        child: MaterialApp(
          theme: const KDesign(profile: KProfile.desktop, brightness: Brightness.light).theme(),
          home: VaultWorkspacePage(
            access: access,
            name: 'Synthetic',
            windowCommands: ActionRegistry({}),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('entry-0')));
      await tester.pumpAndSettle();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();

      if (disableAfterDialog) {
        access.recycleBinEnabled = false;
        await tester.tap(find.byKey(const Key('confirm-recycle')));
        await tester.pumpAndSettle();
      } else {
        expect(find.byKey(const Key('confirm-recycle')), findsNothing);
      }
      expect(find.textContaining('回收站已关闭，无法移入回收站'), findsOneWidget);
      expect(find.textContaining('永久删除'), findsNothing);
      expect(access.recycleMutations, 0);
      expect(access.saves, 0);
    });
  }

  testWidgets('changing entry sort retires the previous inspector selection', (tester) async {
    tester.view.physicalSize = const Size(1200, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        theme: const KDesign(profile: KProfile.desktop, brightness: Brightness.light).theme(),
        home: productionWorkspace(_ShortcutEntryAccess(writable: false)),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('entry-0')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('entry-more-actions')), findsOneWidget);

    await tester.tap(find.byTooltip('排序：标题'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('修改日期'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('排序：修改日期'), findsOneWidget);
    expect(find.byKey(const Key('entry-more-actions')), findsNothing);
    expect(find.text('选择条目查看详情'), findsOneWidget);
  });

  testWidgets('workspace errors remain visible when narrow navigation hides the list', (tester) async {
    tester.view.physicalSize = const Size(700, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final access = _FailedGroupReadAccess();
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        theme: const KDesign(profile: KProfile.desktop, brightness: Brightness.light).theme(),
        home: productionWorkspace(access),
      ),
    ));
    await tester.pumpAndSettle();
    final notice = find.byKey(const Key('error'));
    expect(notice, findsOneWidget);
    await tester.tap(find.byKey(const Key('entry-0')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('entry-0')), findsNothing);
    expect(notice, findsOneWidget);
    await tester.tap(find.descendant(of: notice, matching: find.text('重试')));
    await tester.pumpAndSettle();
    expect(notice, findsNothing);
    expect(access.groupReads, 2);
  });

  testWidgets('right click routes a document row through the shared entry commands', (tester) async {
    tester.view.physicalSize = const Size(1200, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        theme: const KDesign(profile: KProfile.desktop, brightness: Brightness.light).theme(),
        home: VaultWorkspacePage(
          access: _ShortcutEntryAccess(writable: true),
          name: 'Synthetic',
          windowCommands: ActionRegistry({}),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('entry-0')), buttons: kSecondaryMouseButton);
    await tester.pumpAndSettle();
    expect(find.text('移动到…'), findsOneWidget);
    await tester.tap(find.text('编辑条目…'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('workspace-Title')), findsOneWidget);
  });

  for (final (width, writable) in [(1200.0, true), (700.0, true), (1200.0, false)]) {
    testWidgets('selected document entry shortcuts respect width and write access: $width/$writable', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(ProviderScope(
        child: MaterialApp(
          theme: const KDesign(profile: KProfile.desktop, brightness: Brightness.light).theme(),
          home: VaultWorkspacePage(
            access: _ShortcutEntryAccess(writable: writable),
            name: 'Synthetic',
            windowCommands: ActionRegistry({}),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      final row = find.byKey(const Key('entry-0'));
      await tester.tap(row);
      await tester.pumpAndSettle();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('confirm-recycle')), writable ? findsOneWidget : findsNothing);
      if (writable) {
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        if (width >= 820) {
          await tester.tap(row);
        } else {
          await tester.tapAt(Offset(width - 50, 600));
        }
        await tester.pumpAndSettle();
      }

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byType(DocumentEntryEditor), writable ? findsOneWidget : findsNothing);
      if (writable && width < 820) {
        final title = find.byKey(const Key('workspace-Title'));
        await tester.enterText(title, 'Changed title');
        final back = find.byTooltip('返回');
        await tester.tap(back);
        await tester.pumpAndSettle();
        expect(find.text('放弃未保存的草稿？'), findsOneWidget);
        await tester.tap(find.text('继续编辑'));
        await tester.pumpAndSettle();
        expect(find.text('Changed title'), findsOneWidget);
        await tester.tap(back);
        await tester.pumpAndSettle();
        await tester.tap(find.text('放弃草稿'));
        await tester.pumpAndSettle();
        expect(find.byType(DocumentEntryEditor), findsNothing);
      }
    });
  }

  for (final writable in [false, true]) {
    testWidgets('workspace requests further groups only on demand: writable=$writable', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final access = _PagedGroupAccess(writable: writable);
      await tester.pumpWidget(ProviderScope(
        child: MaterialApp(
          theme: const KDesign(
            profile: KProfile.desktop,
            brightness: Brightness.light,
          ).theme(),
          home: productionWorkspace(access),
        ),
      ));
      await tester.pumpAndSettle();
      expect(access.offsets, [0]);
      expect(find.text('Group 100'), findsNothing);
      final more = find.text('更多分组');
      await tester.scrollUntilVisible(
        more,
        450,
        scrollable: find.descendant(
          of: find.byType(VaultSidebarPane),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(more);
      await tester.pumpAndSettle();
      expect(access.offsets, [0, 100]);
      expect(find.text('Group 100'), findsOneWidget);
      expect(more, findsNothing);
    });
  }

  testWidgets('document credentials clear inputs and retry only the accepted save', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final access = _VaultSettingsAccess();
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        theme: const KDesign(profile: KProfile.desktop, brightness: Brightness.light).theme(),
        home: VaultWorkspacePage(
          access: access, name: 'Synthetic', windowCommands: ActionRegistry({}),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('workspace-vault-actions')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('当前密码库设置…'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('修改主密码…'));
    await tester.pumpAndSettle();
    final dialog = tester.widget<CredentialsDialog>(find.byType(CredentialsDialog));
    dialog.password.text = 'synthetic-password';
    dialog.confirmation.text = 'synthetic-password';
    final save = find.byKey(const Key('apply-credentials'));
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(dialog.password.text, isEmpty);
    expect(dialog.confirmation.text, isEmpty);
    expect(find.text('重试保存'), findsOneWidget);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.byType(CredentialsDialog), findsNothing);
    expect(access.credentialMutations, 1);
    expect(access.saves, 2);
  });

  testWidgets('document vault settings retry the accepted metadata revision only', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final access = _VaultSettingsAccess();
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        theme: const KDesign(profile: KProfile.desktop, brightness: Brightness.light).theme(),
        home: VaultWorkspacePage(
          access: access, name: 'Synthetic', windowCommands: ActionRegistry({}),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('workspace-vault-actions')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('当前密码库设置…'));
    await tester.pumpAndSettle();
    expect(find.text('修改主密码…'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('vault-settings-name')), 'Renamed vault');
    await tester.pump();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('重试保存'), findsOneWidget);
    await tester.tap(find.text('重试保存'));
    await tester.pumpAndSettle();
    expect(access.metadataMutations, 1);
    expect(access.saves, 2);
    expect(access.savedTitle, 'Renamed vault');
  });

  testWidgets('closing a document draft confirms edits without writing', (tester) async {
    final access = _EditableAccess();
    final detail = await access.detail('synthetic-entry');
    final closures = <bool>[];
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        home: Scaffold(
          body: DocumentEntryEditor(
            access: access,
            detail: detail,
            groups: const [],
            groupLocationNode: (_) => null,
            isSelected: () => true,
            onClose: closures.add,
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    final title = find.byKey(const Key('workspace-Title'));
    await tester.enterText(title, 'Unsaved synthetic title');
    await tester.tap(find.byKey(const Key('workspace-cancel')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('继续编辑'));
    await tester.pumpAndSettle();
    expect(closures, isEmpty);
    expect(tester.widget<TextField>(title).controller!.text, 'Unsaved synthetic title');

    await tester.tap(find.byKey(const Key('workspace-cancel')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('放弃草稿'));
    await tester.pumpAndSettle();
    expect(closures, [false]);
    expect(access.commits, 0);
    expect(access.saves, 0);
  });

  testWidgets('the shared editor discards pending Mac attachment tokens on retirement', (tester) async {
    tester.view.physicalSize = const Size(1100, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const channel = MethodChannel('synthetic/mac-attachment');
    final calls = <MethodCall>[];
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'stageAttachment') {
        return {'name': 'fixture.bin', 'bytes': 1, 'token': 'pending'};
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final access = _EditableAccess(access: const MacosSafeWriteAccess(channel));
    final detail = await access.detail('synthetic-entry');
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        home: Scaffold(
          body: DocumentEntryEditor(
            access: access,
            detail: detail,
            groups: const [],
            groupLocationNode: (_) => null,
            isSelected: () => true,
            onClose: (_) {},
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    final extras = find.text('补充信息');
    await tester.ensureVisible(extras);
    await tester.tap(extras);
    await tester.pumpAndSettle();
    final add = find.byKey(const Key('workspace-add-attachment'));
    await tester.ensureVisible(add);
    await tester.tap(add);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('workspace-added-fixture.bin')), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    expect(calls.map((call) => call.method), ['stageAttachment', 'discardStagedAttachment']);
    expect(calls.last.arguments, {'token': 'pending'});
  });

  testWidgets('document attachment addition retries without selecting another file', (
    tester,
  ) async {
    final access = _AttachmentAccess(adding: true);
    await tester.pumpWidget(MaterialApp(
      theme: const KDesign(profile: KProfile.desktop, brightness: Brightness.light).theme(),
      home: Scaffold(
        body: VaultEntryDetailPane(
          access: access, id: 'synthetic-entry', title: 'Synthetic entry',
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('entry-more-actions')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('附件…'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('add-attachment')));
    await tester.pumpAndSettle();
    expect(access.additions, 1);
    expect(find.text('重试保存'), findsOneWidget);
    await tester.tap(find.text('重试保存'));
    await tester.pumpAndSettle();
    expect(access.additions, 1);
    expect(access.saves, 2);
    expect(find.text('fixture.bin'), findsOneWidget);
  });

  testWidgets('document attachment removal retries the accepted save only', (
    tester,
  ) async {
    final access = _AttachmentAccess();
    await tester.pumpWidget(MaterialApp(
      theme: const KDesign(profile: KProfile.desktop, brightness: Brightness.light).theme(),
      home: Scaffold(
        body: VaultEntryDetailPane(
          access: access, id: 'synthetic-entry', title: 'Synthetic entry',
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('entry-more-actions')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('附件…'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('删除附件'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认删除'));
    await tester.pumpAndSettle();
    expect(access.removals, 1);
    expect(find.text('重试保存'), findsOneWidget);
    await tester.tap(find.text('重试保存'));
    await tester.pumpAndSettle();
    expect(access.removals, 1);
    expect(access.saves, 2);
    expect(find.text('fixture.bin'), findsNothing);
  });

  testWidgets('document history restore retries its accepted revision without repeating the mutation', (
    tester,
  ) async {
    final access = _HistoryAccess();
    var saved = false;
    await tester.pumpWidget(MaterialApp(
      theme: const KDesign(profile: KProfile.desktop, brightness: Brightness.light).theme(),
      home: Scaffold(
        body: VaultEntryDetailPane(
          access: access, id: 'synthetic-entry', title: 'Synthetic entry',
          onSaved: () => saved = true,
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('entry-more-actions')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('历史记录…'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('history-0')));
    await tester.pumpAndSettle();
    final restore = find.byKey(const Key('restore-history'));
    await tester.tap(restore);
    await tester.pumpAndSettle();
    expect(access.historyMutations, 0);
    await tester.tap(restore);
    await tester.pumpAndSettle();
    expect(saved, isFalse);
    expect(find.text('重试保存'), findsOneWidget);
    await tester.tap(restore);
    await tester.pumpAndSettle();
    expect(saved, isTrue);
    expect(access.historyMutations, 1);
    expect(access.saves, 2);
  });

  testWidgets('document group rename shares name validation and tag normalization', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final access = _GroupMoveAccess(rename: true)..saves = 1;
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        theme: const KDesign(profile: KProfile.desktop, brightness: Brightness.light).theme(),
        home: VaultWorkspacePage(
          access: access,
          name: 'Synthetic',
          windowCommands: ActionRegistry({}),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('moving'));
    await tester.pumpAndSettle();
    final name = find.byKey(const Key('new-name'));
    final save = find.byKey(const Key('apply-create'));
    await tester.enterText(name, ' ');
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.text('请输入分组名称'), findsOneWidget);
    expect(access.groupMoves, 0);

    await tester.enterText(name, 'Renamed');
    await tester.enterText(find.byKey(const Key('group-tags')), 'alpha， beta, alpha');
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(access.groupMoves, 1);
    expect(access.saves, 2);
  });

  testWidgets('workspace undo retries the accepted revision without repeating the inverse', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final access = _StructuralHistoryAccess();
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        theme: const KDesign(profile: KProfile.desktop, brightness: Brightness.light).theme(),
        home: VaultWorkspacePage(
          access: access,
          name: 'Synthetic',
          windowCommands: ActionRegistry({}),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('workspace-vault-actions')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('撤销'));
    await tester.pumpAndSettle();
    expect(find.text('撤销尚未保存'), findsOneWidget);
    expect(access.inverses, 1);
    await tester.tap(find.text('重试保存'));
    await tester.pumpAndSettle();
    expect(access.inverses, 1);
    expect(access.saveRevisions, [2, 2]);
    expect(find.text('撤销尚未保存'), findsNothing);
  });

  testWidgets('document sidebar empties the recycle bin through its dedicated command', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final access = _GroupMoveAccess(emptyBin: true)..saves = 1;
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        theme: const KDesign(profile: KProfile.desktop, brightness: Brightness.light).theme(),
        home: VaultWorkspacePage(
          access: access,
          name: 'Synthetic',
          windowCommands: ActionRegistry({}),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(
      of: find.byKey(const Key('group-bin')),
      matching: find.byTooltip('分组操作'),
    ));
    await tester.pumpAndSettle();
    expect(find.text('永久删除…'), findsNothing);
    await tester.tap(find.text('清空回收站…'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirm-recycle')));
    await tester.pumpAndSettle();
    expect(access.groupMoves, 1);
    expect(access.saves, 2);
    expect(find.byKey(const Key('group-bin')), findsOneWidget);
  });

  for (final drag in [false, true]) {
    testWidgets('document sidebar retries the same accepted group move: drag=$drag', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final access = _GroupMoveAccess();
      await tester.pumpWidget(ProviderScope(
        child: MaterialApp(
          theme: const KDesign(profile: KProfile.desktop, brightness: Brightness.light).theme(),
          home: VaultWorkspacePage(
            access: access,
            name: 'Synthetic',
            windowCommands: ActionRegistry({}),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      if (drag) {
        final from = tester.getCenter(find.byKey(const Key('group-moving')));
        final to = tester.getCenter(find.byKey(const Key('group-target')));
        await tester.dragFrom(from, to - from, kind: PointerDeviceKind.mouse);
        await tester.pumpAndSettle();
      } else {
        await tester.tap(find.descendant(
          of: find.byKey(const Key('group-moving')),
          matching: find.byTooltip('分组操作'),
        ));
        await tester.pumpAndSettle();
        await tester.tap(find.text('移动到…'));
        await tester.pumpAndSettle();
        for (final id in ['root', 'moving', 'child']) {
          expect(find.byKey(ValueKey('move-target-$id')), findsNothing);
        }
        await tester.tap(find.byKey(const Key('move-target-target')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('apply-move')));
        await tester.pumpAndSettle();
      }
      expect(find.text('重试保存'), findsOneWidget);
      await tester.tap(find.byKey(const Key('apply-move')));
      await tester.pumpAndSettle();
      expect(find.text('重试保存'), findsNothing);
      expect(access.groupMoves, 1);
      expect(access.saves, 2);
    });
  }

  testWidgets('document move excludes current and recycled group targets', (
    tester,
  ) async {
    final access = _EditableAccess()..saves = 1;
    var moved = false;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: VaultEntryDetailPane(
          access: access,
          id: 'synthetic-entry',
          title: 'Synthetic entry',
          draftGroups: () => const [
            {'id': 'source', 'name': 'Source'},
            {'id': 'target', 'name': 'Target'},
            {'id': 'trash', 'name': 'Trash', 'recycle_bin': true},
            {'id': 'trashed-group', 'name': 'Trashed', 'recycled': true},
          ],
          onStructureChanged: () => moved = true,
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('entry-more-actions')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('移动到…'));
    await tester.pumpAndSettle();
    for (final id in ['source', 'trash', 'trashed-group']) {
      expect(find.byKey(ValueKey('move-target-$id')), findsNothing);
    }
    await tester.tap(find.byKey(const Key('move-target-target')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('apply-move')));
    await tester.pumpAndSettle();
    expect(moved, isTrue);
    expect(access.recycleMutations, 1);
  });

  testWidgets('document recycle restore retries only the accepted save', (
    tester,
  ) async {
    final access = _EditableAccess(recycled: true);
    var restored = false;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: VaultEntryDetailPane(
          access: access,
          id: 'synthetic-entry',
          title: 'Synthetic entry',
          onStructureChanged: () => restored = true,
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('entry-more-actions')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('恢复条目'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirm-recycle')));
    await tester.pumpAndSettle();
    expect(restored, isFalse);
    expect(find.text('重试保存'), findsOneWidget);
    expect(access.recycleMutations, 1);

    await tester.tap(find.byKey(const Key('confirm-recycle')));
    await tester.pumpAndSettle();
    expect(restored, isTrue);
    expect(access.recycleMutations, 1);
    expect(access.saves, 2);
  });

  testWidgets('unavailable detail exposes the shared retry before field actions', (
    tester,
  ) async {
    final access = _UsernameOnlyAccess()..failDetail = true;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: VaultEntryDetailPane(
          access: access, id: 'synthetic-entry', title: 'Synthetic entry',
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('重试加载'), findsOneWidget);
    expect(access.reads, isEmpty);

    access.failDetail = false;
    await tester.tap(find.text('重试加载'));
    await tester.pumpAndSettle();
    expect(find.text('重试加载'), findsNothing);
    expect(find.text('synthetic-user'), findsOneWidget);
  });

  testWidgets('retiring a draft removes its TOTP route beneath another dialog', (
    tester,
  ) async {
    final access = _EditableAccess();
    final editing = ValueNotifier(true);
    addTearDown(editing.dispose);
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        home: Scaffold(
          body: ValueListenableBuilder(
            valueListenable: editing,
            builder: (_, visible, _) => visible
                ? DocumentEntryEditor(
                    access: access,
                    groups: const [],
                    groupLocationNode: (_) => null,
                    isSelected: () => editing.value,
                    onClose: (_) {},
                  )
                : const SizedBox(),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    final editor = tester.widget<EntryWorkspace>(find.byType(EntryWorkspace));
    editor.onAddTotp();
    await tester.pumpAndSettle();
    expect(find.byType(TotpSetupDialog), findsOneWidget);
    expect(editor.fields.where((field) => field.name == 'otp'), isEmpty);

    final setupContext = tester.element(find.byType(TotpSetupDialog));
    final navigator = Navigator.of(setupContext);
    final overlay = showDialog<void>(
      context: setupContext,
      builder: (_) => const AlertDialog(title: Text('Separate dialog')),
    );
    await tester.pumpAndSettle();

    editing.value = false;
    await tester.pumpAndSettle();
    expect(find.byType(TotpSetupDialog, skipOffstage: false), findsNothing);
    expect(find.text('Separate dialog'), findsOneWidget);
    navigator.pop();
    await tester.pumpAndSettle();
    await overlay;
  });

  testWidgets('new document entry saves through the keyboard command and returns the created ID', (
    tester,
  ) async {
    final access = _EditableAccess()..saves = 1;
    String? created;
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        theme: const KDesign(profile: KProfile.desktop, brightness: Brightness.light).theme(),
        home: Scaffold(body: DocumentEntryEditor(
          access: access,
          initialGroupId: 'target',
          groups: const [],
          groupLocationNode: (_) => null,
          isSelected: () => true,
          onClose: (_) => fail('Expected the created ID'),
          onCreated: (id) => created = id,
        )),
      ),
    ));
    await tester.pumpAndSettle();
    expect(tester.widget<EntryWorkspace>(find.byType(EntryWorkspace)).creating, isTrue);
    await tester.enterText(find.byKey(const Key('workspace-Title')), 'New title');
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(created, 'created-entry');
    expect(access.commits, 1);
    expect(access.saves, 2);
  });

  testWidgets('document editor can load and retain later attachment pages', (tester) async {
    final access = _PagedDraftAttachmentAccess();
    final detail = await access.detail('synthetic-entry');
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        theme: const KDesign(profile: KProfile.desktop, brightness: Brightness.light).theme(),
        home: Scaffold(body: DocumentEntryEditor(
          access: access,
          detail: detail,
          groups: const [],
          groupLocationNode: (_) => null,
          isSelected: () => true,
          onClose: (_) => fail('Editor must stay open'),
        )),
      ),
    ));
    await tester.pumpAndSettle();
    final more = find.byKey(const Key('workspace-load-more-attachments'));
    await tester.ensureVisible(more);
    await tester.tap(more);
    await tester.pumpAndSettle();

    expect(access.requestedOffsets, [0, 1]);
    expect(find.byKey(const Key('workspace-attachment-synthetic-0.txt')), findsOneWidget);
    expect(find.byKey(const Key('workspace-attachment-synthetic-1.txt')), findsOneWidget);
    expect(more, findsNothing);
  });

  for (final (code, message) in [
    ('core_10', '未覆盖原文件'),
    ('core_14', '完成上次保存的恢复'),
  ]) {
    testWidgets('document draft retains accepted input when reopening is required: $code', (tester) async {
      final access = _EditableAccess()..saveErrorCode = code;
      await tester.pumpWidget(ProviderScope(
        child: MaterialApp(
          theme: const KDesign(profile: KProfile.desktop, brightness: Brightness.light).theme(),
          home: Scaffold(body: DocumentEntryEditor(
            access: access,
            initialGroupId: 'target',
            groups: const [],
            groupLocationNode: (_) => null,
            isSelected: () => true,
            onClose: (_) => fail('Conflicting draft must stay open'),
          )),
        ),
      ));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('workspace-Title')), 'New title');
      await tester.tap(find.byKey(const Key('workspace-save')));
      await tester.pumpAndSettle();

      expect(find.textContaining(message), findsOneWidget);
      expect(find.text('New title'), findsOneWidget);
      expect(tester.widget<KButton>(find.byKey(const Key('workspace-save'))).onPressed, isNull);
      expect(access.commits, 1);
      expect(access.saves, 1);
    });
  }

  testWidgets('writable document uses the shared editor and retries only the save', (
    tester,
  ) async {
    const channel = MethodChannel('dev.keeplune/linux-documents');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final attachmentCalls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      attachmentCalls.add(call.method);
      switch (call.method) {
        case 'prepareDocumentSaveScope':
          return 9;
        case 'stageDocumentAttachment':
          expect((call.arguments as Map)['registration'], 9);
          return {'name': 'fixture.bin', 'bytes': 0, 'token': 'opaque'};
        case 'closeDocumentSaveScope':
          expect((call.arguments as Map)['registration'], 9);
          return true;
        default:
          fail('Unexpected attachment call: ${call.method}');
      }
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final access = _EditableAccess();
    await tester.pumpWidget(MaterialApp(
      theme: const KDesign(profile: KProfile.desktop, brightness: Brightness.light).theme(),
      home: Scaffold(body: VaultEntryDetailPane(
        access: access,
        id: 'synthetic-entry',
        title: 'Original title',
        draftGroups: () => const [
          {'id': 'root', 'name': '密码库'},
          {'id': 'target', 'name': '工作', 'parent': 'root'},
          {'id': 'trash', 'name': '回收站', 'parent': 'root', 'recycle_bin': true},
        ],
      )),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('edit-entry-workspace')));
    await tester.pumpAndSettle();
    expect(find.byType(EntryWorkspace), findsOneWidget);
    await tester.enterText(find.byKey(const Key('workspace-Title')), 'Edited title');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('放弃未保存的草稿？'), findsOneWidget);
    await tester.tap(find.text('继续编辑'));
    await tester.pumpAndSettle();
    expect(find.byType(EntryWorkspace), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('放弃未保存的草稿？'), findsOneWidget);
    await tester.tap(find.text('继续编辑'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 400));
    final title = find.byKey(const Key('workspace-Title'));
    final undo = find.byKey(const Key('workspace-undo'));
    await tester.ensureVisible(undo);
    await tester.tap(undo);
    await tester.pumpAndSettle();
    expect(tester.widget<EditableText>(find.descendant(
      of: title, matching: find.byType(EditableText),
    )).controller.text, 'Original title');
    await tester.tap(find.byKey(const Key('workspace-redo')));
    await tester.pumpAndSettle();
    final type = find.byKey(const ValueKey('workspace-presentation-$entryTypeField'));
    await tester.ensureVisible(type);
    await tester.tap(type);
    await tester.pumpAndSettle();
    await tester.tap(find.text('登录信息').last);
    await tester.pumpAndSettle();
    expect(tester.widget<DropdownButton<String>>(type).value, 'login');
    await tester.ensureVisible(undo);
    await tester.tap(undo);
    await tester.pumpAndSettle();
    expect(tester.widget<DropdownButton<String>>(type).value, 'generic');
    await tester.tap(find.byKey(const Key('workspace-redo')));
    await tester.pumpAndSettle();
    expect(tester.widget<DropdownButton<String>>(type).value, 'login');
    final group = find.byKey(const Key('workspace-group'));
    await tester.ensureVisible(group);
    await tester.tap(group);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('workspace-group-trash')), findsNothing);
    await tester.tap(find.byKey(const Key('workspace-group-target')));
    await tester.tap(find.byKey(const Key('workspace-group-apply')));
    await tester.pumpAndSettle();
    final extras = find.text('补充信息');
    await tester.ensureVisible(extras);
    await tester.tap(extras);
    await tester.pumpAndSettle();
    final addAttachment = find.byKey(const Key('workspace-add-attachment'));
    await tester.ensureVisible(addAttachment);
    await tester.tap(addAttachment);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('workspace-added-fixture.bin')), findsOneWidget);
    final save = find.byKey(const Key('workspace-save'));
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.text('重试保存'), findsOneWidget);
    final accepted = tester.widget<InputChip>(
      find.byKey(const Key('workspace-added-fixture.bin')),
    );
    expect(accepted.onDeleted, isNull);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(access.commits, 1);
    expect(access.saves, 2);
    expect(attachmentCalls, [
      'prepareDocumentSaveScope',
      'stageDocumentAttachment',
      'closeDocumentSaveScope',
    ]);
    expect(find.byType(EntryWorkspace), findsNothing);
  });

  testWidgets('document detail exposes copy and website on the same URL row', (
    tester,
  ) async {
    final access = _UsernameOnlyAccess(website: true);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: VaultEntryDetailPane(access: access, id: 'entry', title: 'Synthetic'),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('https://example.invalid'), findsOneWidget);
    await tester.tap(find.byKey(const Key('open-entry-url')));
    await tester.pumpAndSettle();
    expect(access.launches, [('entry', 1)]);

    await tester.tap(find.bySemanticsLabel('复制网址'));
    await tester.pump();
    expect(access.copies, [('entry', 'URL', 1)]);
  });

  testWidgets('shows an unfilled password without reading or offering actions', (
    tester,
  ) async {
    final access = _UsernameOnlyAccess();
    await tester.pumpWidget(
      MaterialApp(
        theme: const KDesign(
          profile: KProfile.desktop,
          brightness: Brightness.light,
        ).theme(),
        home: Scaffold(
          body: VaultEntryDetailPane(
            access: access,
            id: 'synthetic-entry',
            title: 'Synthetic entry',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final edit = tester.widget<KButton>(find.byKey(const Key('edit-entry-workspace')));
    expect(edit.onPressed, isNull);

    expect(find.text('synthetic-user'), findsOneWidget);
    expect(find.text(entryTypeField), findsNothing);
    final passwordRow = find.ancestor(
      of: find.text('未填写'),
      matching: find.byType(KDetailField),
    );
    expect(passwordRow, findsOneWidget);
    expect(
      find.descendant(of: passwordRow, matching: find.text('密码')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: passwordRow, matching: find.byType(KIconButton)),
      findsNothing,
    );
    expect(access.reads, ['UserName']);

    await tester.tap(find.bySemanticsLabel('复制用户名'));
    await tester.pumpAndSettle();
    expect(access.copies, [('synthetic-entry', 'UserName', 1)]);
    expect(find.text('已复制，将自动清除'), findsOneWidget);
  });

  testWidgets('reading menu uses the Mac baseline actions', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: VaultEntryDetailPane(
          access: _UsernameOnlyAccess(),
          id: 'synthetic-entry',
          title: 'Synthetic entry',
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('entry-more-actions')));
    await tester.pumpAndSettle();
    expect(find.text('附件…'), findsOneWidget);
    expect(find.text('历史记录…'), findsOneWidget);
    expect(find.text('生成密码'), findsNothing);
  });

  testWidgets('shows inherited tags without loading TOTP for a recycled entry', (
    tester,
  ) async {
    final access = _UsernameOnlyAccess(recycled: true);
    await tester.pumpWidget(
      MaterialApp(
        theme: const KDesign(
          profile: KProfile.desktop,
          brightness: Brightness.light,
        ).theme(),
        home: Scaffold(
          body: VaultEntryDetailPane(
            access: access,
            id: 'recycled-entry',
            title: 'Recycled entry',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('edit-entry-workspace')), findsNothing);

    expect(find.text('工作 · 继承'), findsOneWidget);
    expect(find.text('暂时无法加载验证码。'), findsNothing);
    expect(access.reads, ['UserName']);
  });
}
