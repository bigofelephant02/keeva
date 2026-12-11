import 'package:flutter/services.dart' show EventChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/host/effect_host.dart';
import 'package:keelune/pages/access_feedback.dart';
import 'package:keelune/pages/draft_save_feedback.dart';
import 'package:keelune/pages/workspace_controller.dart';
import 'package:keelune/pages/workspace_view.dart';
import 'package:keelune/platform/platform_channel.dart';
import 'package:keelune/src/rust/api/session_views.dart';
import 'package:keelune/src/rust/api/vault.dart';
import 'package:keelune/src/rust/api/workspace.dart';
import 'package:keelune/src/rust/api/workspace_draft.dart';
import 'package:keelune/src/rust/api/workspace_save.dart';
import 'package:keelune/src/rust/api/workspace_structure.dart';
import 'package:keelune/src/rust/frb_generated.dart';
import 'package:keelune/theme/theme.dart';
import 'package:keelune/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

class _ControllerMockApi implements RustLibApi {
  bool failStart = false;
  List<String> startTags = const ['initial'];
  SaveBlockKindView? saveBlock;
  bool canUndo = true;
  int startCalls = 0;
  int browseCalls = 0;
  Object? nextUndoError;
  Object? nextReloadError;
  ReplyView? nextUndoReply;
  ReplyView? nextReportEffectReply;
  Object? nextReportEffectError;

  @override
  WorkspaceStartView crateApiWorkspaceWorkspaceStart({int? navigationDepth}) {
    startCalls++;
    if (failStart) throw OpenErrorView.io;
    return WorkspaceStartView(
      session: 's1',
      groups: const GroupNodeView(
        id: 'root',
        name: 'Vault',
        children: [],
        entryCount: 1,
        removeMenu: RemoveMenuKindView.moveToRecycle,
      ),
      recycleGroups: const [],
      tags: startTags,
      scope: const BrowseScopeView(kind: ScopeKindView.all),
      totalEntries: 1,
      favoriteEntries: 0,
    );
  }

  @override
  LibrarySettingsView crateApiWorkspaceSaveWorkspaceLibrarySettings({
    required String session,
  }) => const LibrarySettingsView(
    name: 'Vault',
    historyEnabled: true,
    recycleEnabled: true,
  );

  @override
  SaveBlockKindView? crateApiWorkspaceSaveSaveBlockKind() => saveBlock;

  @override
  DraftView? crateApiWorkspaceDraftWorkspaceResumeDraft({
    required String session,
  }) => null;

  @override
  BrowsePageView crateApiWorkspaceWorkspaceBrowse({
    required String session,
    required BrowseScopeView scope,
    required String query,
    required BrowseOrderView order,
    required bool descending,
    String? selectedId,
  }) {
    browseCalls++;
    return BrowsePageView(
      groups: const [],
      entries: [
        for (var i = 0; i < 40; i++)
          BrowseEntryView(
            id: i == 0 ? 'e1' : 'e-$i',
            title: i == 0 ? 'Alpha' : 'Entry $i',
            username: 'alpha$i@example.invalid',
            groupId: scope.value ?? 'g1',
            groupName: 'Group 1',
            favorite: false,
            safeNote: false,
            recycled: false,
            titleSection: 'A',
            glyph: EntryGlyphKindView.key,
            toneSlot: 0,
            removeMenu: RemoveMenuKindView.moveToRecycle,
          ),
      ],
      total: 40,
      selectedMatches: true,
      inRecycle: false,
      totalEntries: 40,
      favoriteEntries: 0,
      showSections: false,
      removeMenu: RemoveMenuKindView.moveToRecycle,
    );
  }

  @override
  StructureUndoStateView crateApiWorkspaceStructureWorkspaceStructureUndoState({
    required String session,
  }) => StructureUndoStateView(
    reference: BigInt.from(1),
    canUndo: canUndo,
    canRedo: false,
  );

  @override
  Future<ReplyView> crateApiWorkspaceSaveWorkspaceSaveDraft({
    required String session,
    required String revision,
  }) async => const ReplyView(
    changed: false,
    effects: [],
    events: [
      EventView.save(
        event: SaveEventView.saved(
          entryId: 'e1',
          groupId: 'g-next',
          newlyCreated: false,
          groupChanged: true,
          targetScope: BrowseScopeView(
            kind: ScopeKindView.group,
            value: 'g-next',
          ),
          clearSearch: false,
          rememberScope: false,
        ),
      ),
    ],
  );

  @override
  Future<ReplyView> crateApiWorkspaceSaveWorkspaceUndoStructure({
    required String session,
    required BigInt reference,
    required StructureUndoDirectionView direction,
  }) async {
    if (nextUndoError case final error?) {
      nextUndoError = null;
      throw error;
    }
    return nextUndoReply ??
        ReplyView(
          changed: true,
          effects: const [],
          events: [
            EventView.save(
              event: SaveEventView.structureSaved(
                reference: reference,
                action: direction == StructureUndoDirectionView.undo
                    ? StructureActionView.undo
                    : StructureActionView.redo,
              ),
            ),
          ],
        );
  }

  @override
  ReplyView crateApiWorkspaceSaveWorkspaceReloadAfterSaveBlock({
    required String session,
  }) {
    if (nextReloadError case final error?) {
      nextReloadError = null;
      throw error;
    }
    return const ReplyView(changed: false, effects: [], events: []);
  }

  @override
  bool crateApiWorkspaceSaveDraftSaveIssueBlocksSave({
    required DraftSaveIssueView issue,
  }) =>
      issue == DraftSaveIssueView.externalModification ||
      issue == DraftSaveIssueView.conflict ||
      issue == DraftSaveIssueView.outcomeUncertain;

  @override
  Future<ReplyView> crateApiSessionReportEffect({
    required OutcomeInput outcome,
    required BigInt nowMs,
  }) async {
    if (nextReportEffectError case final error?) {
      nextReportEffectError = null;
      throw error;
    }
    return nextReportEffectReply ??
        const ReplyView(changed: false, effects: [], events: []);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const eventChannel = EventChannel('keelune/platform/events');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  EffectHost makeHost() {
    messenger.setMockStreamHandler(
      eventChannel,
      MockStreamHandler.inline(onListen: (_, _) {}),
    );
    return EffectHost(const PlatformChannel(), observeSystemEvents: false);
  }

  tearDown(() => messenger.setMockStreamHandler(eventChannel, null));

  test('QA #1 & minor: host saveBlock/undoState notifies list; retry stores publishedSettings', () async {
    final api = _ControllerMockApi()..failStart = true;
    RustLib.initMock(api: api);
    addTearDown(RustLib.dispose);

    final host = makeHost();
    addTearDown(host.dispose);
    var historySettingsReloads = 0;
    final controller = WorkspaceController(
      host: host,
      onHistorySettingsChanged: () => historySettingsReloads++,
    );
    addTearDown(controller.dispose);
    controller.initialize();
    expect(controller.start, isNull);

    api.failStart = false;
    controller.retry();
    expect(controller.start, isNotNull);

    final browseBefore = api.browseCalls;
    await host.notifyChanged();
    expect(api.browseCalls, browseBefore);
    expect(historySettingsReloads, 0);

    var listNotifications = 0;
    controller.listListenable.addListener(() => listNotifications++);
    api.saveBlock = SaveBlockKindView.externalModification;
    api.canUndo = false;
    await host.notifyChanged();
    expect(listNotifications, 1);
  });

  test('QA #5 & #2: saveDraft refreshes start.tags and dispose clears textLayoutCache', () async {
    final api = _ControllerMockApi();
    RustLib.initMock(api: api);
    addTearDown(RustLib.dispose);

    final host = makeHost();
    addTearDown(host.dispose);
    final controller = WorkspaceController(host: host)..initialize();

    controller.textLayoutCache.exceedsMaxLines(
      text: 'sensitive note content',
      maxLines: 2,
      maxWidth: 100,
      style: const TextStyle(fontSize: 12),
      textDirection: TextDirection.ltr,
    );
    expect(controller.textLayoutCache.length, 1);

    api.startTags = const ['initial', 'added-in-draft'];
    const draft = DraftView(
      draftId: 'd1',
      revision: 'rev-1',
      entryId: 'e1',
      groupId: 'g-next',
      glyph: EntryGlyphKindView.key,
      toneSlot: 0,
      fields: [],
      orderedFields: [],
      tags: ['added-in-draft'],
      hasTotp: false,
      supportsTotp: true,
      attachments: [],
      dirty: true,
      canUndo: false,
      canRedo: false,
      availableStandardFields: [],
      removedFields: [],
    );
    await controller.saveDraft(draft, single: true);
    expect(controller.tags, const ['initial', 'added-in-draft']);
    expect(
      controller.scope,
      const BrowseScopeView(kind: ScopeKindView.group, value: 'g-next'),
    );

    controller.dispose();
    expect(controller.textLayoutCache.length, 0);
  });

  testWidgets(
    'QA #5b: single-pane scope change during saveDraft resets browse offset even when list unmounted',
    (t) async {
      final api = _ControllerMockApi();
      RustLib.initMock(api: api);
      addTearDown(RustLib.dispose);
      final host = makeHost();
      addTearDown(host.dispose);
      final controller = WorkspaceController(host: host)..initialize();
      addTearDown(controller.dispose);

      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              height: 300,
              child: ListenableBuilder(
                listenable: controller.singleStageActiveListenable,
                builder: (context, _) => controller.showDetail
                    ? const SizedBox.shrink()
                    : ListView.builder(
                        controller: controller.listScrollController,
                        itemCount: 40,
                        itemBuilder: (_, i) =>
                            SizedBox(height: 50, child: Text('Item $i')),
                      ),
              ),
            ),
          ),
        ),
      );

      controller.listScrollController.jumpTo(350);
      await controller.select(controller.results!.entries.first);
      await t.pumpAndSettle();
      expect(controller.listScrollController.hasClients, isFalse);

      const draft = DraftView(
        draftId: 'd1',
        revision: 'rev-1',
        entryId: 'e1',
        groupId: 'g-next',
        glyph: EntryGlyphKindView.key,
        toneSlot: 0,
        fields: [],
        orderedFields: [],
        tags: [],
        hasTotp: false,
        supportsTotp: true,
        attachments: [],
        dirty: true,
        canUndo: false,
        canRedo: false,
        availableStandardFields: [],
        removedFields: [],
      );
      await controller.saveDraft(draft, single: true);
      await t.pumpAndSettle();
      controller.back(isDrawerOpen: false);
      await t.pumpAndSettle();
      expect(controller.listScrollController.offset, 0);
    },
  );

  testWidgets(
    'Workspace mounts with WorkspaceTextLayoutScope and disposes cleanly on lock',
    (t) async {
      final api = _ControllerMockApi();
      RustLib.initMock(api: api);
      addTearDown(RustLib.dispose);
      final host = makeHost();
      addTearDown(host.dispose);

      await t.pumpWidget(
        MaterialApp(
          theme: keeluneTheme(brightness: Brightness.light),
          home: KAmbientCanvas.workspace(
            child: Workspace(host: host, onLock: () {}),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.byKey(const Key('entry-e1')), findsOneWidget);

      await t.pumpWidget(const SizedBox.shrink());
      expect(t.takeException(), isNull);
    },
  );

  test('WorkspaceController.submitUndo surfaces OpenErrorView and Object errors and cleans up undoBusy without blind retry', () async {
    final api = _ControllerMockApi();
    RustLib.initMock(api: api);
    addTearDown(RustLib.dispose);

    final host = makeHost();
    addTearDown(host.dispose);
    final toasts = <(String, bool)>[];
    final controller = WorkspaceController(
      host: host,
      onToast: (message, {bool isError = false}) =>
          toasts.add((message, isError)),
    )..initialize();
    addTearDown(controller.dispose);

    api.nextUndoError = OpenErrorView.staleSession;
    await controller.submitUndo(BigInt.one, StructureUndoDirectionView.undo);
    expect(toasts, [(errorText(OpenErrorView.staleSession), true)]);
    expect(controller.undoBusy, isFalse);
    expect(controller.undoDirection, isNull);

    toasts.clear();
    api.nextUndoError = StateError('unexpected failure');
    await controller.submitUndo(BigInt.one, StructureUndoDirectionView.redo);
    expect(toasts, [('操作失败，请稍后重试。', true)]);
    expect(controller.undoBusy, isFalse);
    expect(controller.undoDirection, isNull);

    toasts.clear();
    api.nextUndoError = DraftSaveIssueView.outcomeUncertain;
    await controller.submitUndo(BigInt.one, StructureUndoDirectionView.undo);
    expect(toasts, isEmpty);
    expect(controller.undoBusy, isFalse);

    api.nextUndoError = DraftSaveIssueView.writeFailed;
    await controller.submitUndo(BigInt.one, StructureUndoDirectionView.undo);
    expect(toasts, [
      (draftSaveIssueText(DraftSaveIssueView.writeFailed), true),
    ]);
    expect(controller.undoBusy, isFalse);
  });

  test('WorkspaceController.reloadLatest surfaces OpenErrorView and Object errors and cleans up reloading', () async {
    final api = _ControllerMockApi();
    RustLib.initMock(api: api);
    addTearDown(RustLib.dispose);

    final host = makeHost();
    addTearDown(host.dispose);
    final toasts = <(String, bool)>[];
    final controller = WorkspaceController(
      host: host,
      onToast: (message, {bool isError = false}) =>
          toasts.add((message, isError)),
    )..initialize();
    addTearDown(controller.dispose);

    api.nextReloadError = OpenErrorView.permissionDenied;
    await controller.reloadLatest();
    expect(toasts, [(errorText(OpenErrorView.permissionDenied), true)]);
    expect(controller.reloading, isFalse);

    toasts.clear();
    api.nextReloadError = StateError('unexpected reload failure');
    await controller.reloadLatest();
    expect(toasts, [('操作失败，请稍后重试。', true)]);
    expect(controller.reloading, isFalse);

    toasts.clear();
    api.nextReloadError = DraftSaveIssueView.busy;
    await controller.reloadLatest();
    expect(toasts, [(draftSaveIssueText(DraftSaveIssueView.busy), true)]);
    expect(controller.reloading, isFalse);
  });
}
