import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kSecondaryMouseButton;
import 'package:flutter/services.dart' show EventChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/host/effect_host.dart';
import 'package:keeva/pages/shared/workspace_menu_port.dart';
import 'package:keeva/pages/workspace_controller.dart';
import 'package:keeva/pages/workspace_list.dart';
import 'package:keeva/pages/workspace_models.dart';
import 'package:keeva/pages/workspace_navigation.dart';
import 'package:keeva/pages/workspace_reader.dart';
import 'package:keeva/pages/workspace_reader_fields.dart';
import 'package:keeva/pages/workspace_reader_media.dart';
import 'package:keeva/pages/workspace_structure.dart';
import 'package:keeva/pages/workspace_totp.dart';
import 'package:keeva/pages/workspace_view.dart';
import 'package:keeva/platform/platform_channel.dart';
import 'package:keeva/src/rust/api/session_views.dart';
import 'package:keeva/src/rust/api/ui.dart';
import 'package:keeva/src/rust/api/totp.dart';
import 'package:keeva/src/rust/api/vault.dart';
import 'package:keeva/src/rust/api/workspace.dart';
import 'package:keeva/src/rust/api/workspace_draft.dart';
import 'package:keeva/src/rust/api/workspace_media.dart';
import 'package:keeva/src/rust/api/workspace_save.dart';
import 'package:keeva/src/rust/api/workspace_structure.dart';
import 'package:keeva/src/rust/frb_generated.dart';
import 'package:keeva/theme/theme.dart';
import 'package:keeva/ui/glyphs.dart';
import 'package:keeva/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

class _Phase1MockApi implements RustLibApi {
  static final emptyReply = CommandResultView(
    stateSeq: BigInt.zero,
    changed: false,
    events: [],
  );

  WorkspaceStartView? startReply;
  BrowsePageView Function(
    BrowseScopeView scope,
    String query,
    BrowseOrderView order,
    bool descending,
    String? selectedId,
  )?
  onBrowse;
  Future<void> Function(String session, BrowseScopeView scope)? onRemember;
  Future<void> Function(String session, String id, bool favorite)? onFavorite;
  Future<WorkspaceAttachmentPreviewView?> Function(
    String session,
    String entryId,
    String attachmentId,
  )?
  onAttachmentPreview;
  List<WorkspaceHistoryVersionView> historyList = const [];
  EntryDetailView? detailReply;
  TotpCodeView? totpReply;
  String savedEntryIdReply = 'e-new';
  final cancelledPreviews = <BigInt>[];
  final rememberCalls = <(String, BrowseScopeView)>[];
  final favoriteCalls = <(String, String, bool)>[];
  final revealedFields = <(String, String)>[];

  void reset() {
    startReply = null;
    onBrowse = null;
    onRemember = null;
    onFavorite = null;
    onAttachmentPreview = null;
    historyList = const [];
    detailReply = null;
    totpReply = null;
    savedEntryIdReply = 'e-new';
    cancelledPreviews.clear();
    rememberCalls.clear();
    favoriteCalls.clear();
    revealedFields.clear();
  }

  @override
  WorkspaceStartView crateApiWorkspaceWorkspaceStart({int? navigationDepth}) =>
      startReply ??
      const WorkspaceStartView(
        totpEntries: 0,
        session: 's1',
        groups: GroupNodeView(
          id: 'root',
          name: 'Synth',
          children: [],
          entryCount: 0,
          removeMenu: RemoveMenuKindView.moveToRecycle,
        ),
        recycleGroups: [],
        tags: [],
        scope: BrowseScopeView(kind: ScopeKindView.all),
        totalEntries: 0,
        favoriteEntries: 0,
      );

  @override
  LibrarySettingsView crateApiWorkspaceSaveWorkspaceLibrarySettings({
    required String session,
  }) => const LibrarySettingsView(
    name: 'Synth',
    historyEnabled: true,
    recycleEnabled: true,
  );

  @override
  SaveBlockKindView? crateApiWorkspaceSaveSaveBlockKind() => null;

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
  }) =>
      onBrowse?.call(scope, query, order, descending, selectedId) ??
      const BrowsePageView(
        totpEntries: 0,
        groups: [],
        entries: [],
        total: 0,
        selectedMatches: false,
        inRecycle: false,
        totalEntries: 0,
        favoriteEntries: 0,
        showSections: true,
        removeMenu: RemoveMenuKindView.moveToRecycle,
      );

  @override
  Future<void> crateApiWorkspaceWorkspaceRemember({
    required String session,
    required BrowseScopeView scope,
  }) {
    rememberCalls.add((session, scope));
    return onRemember?.call(session, scope) ?? Future.value();
  }

  @override
  Future<void> crateApiWorkspaceWorkspaceFavorite({
    required String session,
    required String id,
    required bool favorite,
  }) {
    favoriteCalls.add((session, id, favorite));
    return onFavorite?.call(session, id, favorite) ?? Future.value();
  }

  @override
  Uint8List? crateApiWorkspaceWorkspaceIcon({
    required String session,
    required String id,
  }) => null;

  @override
  EntryDetailView crateApiWorkspaceWorkspaceEntry({
    required String session,
    required String id,
  }) =>
      detailReply ??
      EntryDetailView(
        totpOnly: false,
        id: id,
        fields: const [],
        tags: const [],
      );

  @override
  RevealedFieldView crateApiWorkspaceWorkspaceReveal({
    required String session,
    required String id,
    required String key,
  }) {
    revealedFields.add((id, key));
    return RevealedFieldView(
      value: 'revealed-synth',
      deadlineMs: DateTime.now().millisecondsSinceEpoch + 30000,
    );
  }

  @override
  CommandResultView crateApiWorkspaceWorkspaceCopy({
    required String session,
    required String id,
    required String key,
  }) => emptyReply;

  @override
  List<WorkspaceAttachmentView> crateApiWorkspaceMediaWorkspaceAttachments({
    required String session,
    required String entryId,
    String? versionId,
  }) => const [];

  @override
  List<WorkspaceHistoryVersionView> crateApiWorkspaceMediaWorkspaceHistory({
    required String session,
    required String entryId,
  }) => historyList;

  @override
  EntryDetailView crateApiWorkspaceMediaWorkspaceHistoryEntry({
    required String session,
    required String entryId,
    required String versionId,
  }) =>
      detailReply ??
      EntryDetailView(
        totpOnly: false,
        id: versionId,
        fields: const [],
        tags: const [],
      );

  @override
  Future<WorkspaceAttachmentPreviewView?>
  crateApiWorkspaceMediaWorkspaceAttachmentPreview({
    required String session,
    required String entryId,
    required String attachmentId,
  }) =>
      onAttachmentPreview?.call(session, entryId, attachmentId) ??
      Future.value(null);

  @override
  TotpCodeView? crateApiTotpWorkspaceReadTotp({
    required String session,
    required String id,
  }) => totpReply;

  @override
  CommandResultView crateApiTotpWorkspaceCopyTotp({
    required String session,
    required String id,
  }) => emptyReply;

  @override
  StructureUndoStateView crateApiWorkspaceStructureWorkspaceStructureUndoState({
    required String session,
  }) => StructureUndoStateView(
    reference: BigInt.zero,
    canUndo: false,
    canRedo: false,
  );

  @override
  StructurePreviewView crateApiWorkspaceStructureWorkspacePreviewStructure({
    required String session,
    required StructureIntentView intent,
  }) => StructurePreviewView(
    reference: BigInt.from(11),
    action: StructureActionView.move,
    needsConfirmation: false,
    destination: StructureDestinationKindView.choose,
  );

  @override
  StructureDestinationPageView
  crateApiWorkspaceStructureWorkspaceStructureDestinations({
    required String session,
    required BigInt reference,
    String? parent,
  }) => const StructureDestinationPageView(
    current: StructureDestinationChoiceView(
      id: 'root',
      name: 'Root',
      isRoot: true,
      canSelect: true,
      hasChildren: false,
    ),
    children: [],
  );

  @override
  void crateApiWorkspaceStructureWorkspaceCancelStructurePreview({
    required String session,
    required BigInt reference,
  }) => cancelledPreviews.add(reference);

  @override
  Future<CommandResultView> crateApiWorkspaceSaveWorkspaceSaveDraft({
    required String session,
    required String revision,
  }) async => CommandResultView(
    stateSeq: BigInt.zero,
    changed: false,
    events: [
      EventView.save(
        event: SaveEventView.saved(
          entryId: savedEntryIdReply,
          groupId: 'g-target',
          newlyCreated: true,
          groupChanged: false,
          targetScope: const BrowseScopeView(
            kind: ScopeKindView.group,
            value: 'g-target',
          ),
          clearSearch: true,
          rememberScope: true,
        ),
      ),
    ],
  );

  @override
  List<DraftGroupView> crateApiWorkspaceWorkspaceDraftGroups({
    required String session,
  }) => const [
    DraftGroupView(id: 'root', name: 'Synth', depth: 0, isRoot: true),
  ];

  @override
  bool crateApiWorkspaceSaveDraftSaveIssueBlocksSave({
    required DraftSaveIssueView issue,
  }) => false;

  @override
  bool crateApiWorkspaceSaveDraftSaveIssueRetryable({
    required DraftSaveIssueView issue,
  }) => false;

  @override
  DraftView crateApiWorkspaceDraftWorkspaceBeginDraft({
    required String session,
    String? entryId,
    String? groupId,
  }) => DraftView(
    draftId: 'd-1',
    revision: 'rev-1',
    entryId: entryId,
    groupId: groupId ?? 'root',
    template: DraftTemplateView.login,
    glyph: EntryGlyphKindView.key,
    toneSlot: 0,
    fields: const [
      DraftFieldView(
        name: 'Title',
        role: FieldRoleView.title,
        value: 'New Draft',
        isProtected: false,
        isSecret: false,
        fixedName: true,
      ),
    ],
    orderedFields: const [
      DraftOrderedFieldView(
        name: 'Title',
        role: FieldRoleView.title,
        isRemoved: false,
        value: 'New Draft',
        isProtected: false,
        isSecret: false,
        fixedName: true,
      ),
    ],
    tags: const [],
    hasTotp: false,
    supportsTotp: true,
    attachments: const [],
    dirty: true,
    canUndo: false,
    canRedo: false,
    availableStandardFields: const [],
    removedFields: const [],
  );

  @override
  void crateApiWorkspaceDraftWorkspaceDiscardDraft({
    required String session,
    required String revision,
  }) {}

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

BrowseEntryView _entry({
  required String id,
  String? title = 'Entry',
  String? username = 'user@example.invalid',
  String groupId = 'g1',
  String groupName = 'Group 1',
  bool favorite = false,
  bool safeNote = false,
  bool recycled = false,
  int? createdAt,
  int? modifiedAt,
  String titleSection = 'E',
  EntryGlyphKindView glyph = EntryGlyphKindView.key,
  int toneSlot = 0,
  RemoveMenuKindView removeMenu = RemoveMenuKindView.moveToRecycle,
}) => BrowseEntryView(
  id: id,
  title: title,
  username: username,
  groupId: groupId,
  groupName: groupName,
  favorite: favorite,
  safeNote: safeNote,
  recycled: recycled,
  createdAt: createdAt,
  modifiedAt: modifiedAt,
  titleSection: titleSection,
  glyph: glyph,
  toneSlot: toneSlot,
  removeMenu: removeMenu,
);

Widget _appShellHarness(
  Widget child, {
  TargetPlatform platform = TargetPlatform.macOS,
}) => MaterialApp(
  theme: keevaTheme(brightness: Brightness.light).copyWith(platform: platform),
  home: Scaffold(body: KAmbientCanvas.workspace(child: child)),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const eventChannel = EventChannel('keeva/ui/events');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final api = _Phase1MockApi();
  RustLib.initMock(api: api);

  setUp(api.reset);

  tearDown(() {
    messenger.setMockStreamHandler(eventChannel, null);
  });

  group('WorkspaceController Phase 1 seams', () {
    EffectHost makeHost() {
      messenger.setMockStreamHandler(
        eventChannel,
        MockStreamHandler.inline(onListen: (_, _) {}),
      );
      return EffectHost(const PlatformChannel(), observeSystemEvents: false);
    }

    test('awaits workspaceRemember, ignores staleSession and superseded failures, reports active failure', () async {
      final host = makeHost();
      addTearDown(host.dispose);
      final toasts = <String>[];
      final controller = WorkspaceController(
        host: host,
        onToast: (msg, {bool isError = false}) => toasts.add(msg),
      );
      addTearDown(controller.dispose);
      controller.initialize();

      final firstRemember = Completer<void>();
      final secondRemember = Completer<void>();
      var callIndex = 0;
      api.onRemember = (_, _) {
        callIndex++;
        if (callIndex == 1) return firstRemember.future;
        if (callIndex == 2) return secondRemember.future;
        return Future<void>.error(OpenErrorView.staleSession);
      };

      controller.navigate(const BrowseScopeView(kind: ScopeKindView.favorites));
      controller.navigate(const BrowseScopeView(kind: ScopeKindView.recycle));

      // First remember fails after second started -> superseded, must NOT toast.
      firstRemember.completeError(OpenErrorView.io);
      await Future<void>.delayed(Duration.zero);
      expect(toasts, isEmpty);

      // Active remember fails with io -> must toast.
      secondRemember.completeError(OpenErrorView.io);
      await Future<void>.delayed(Duration.zero);
      expect(toasts, ['保存浏览位置失败，不影响查看条目']);

      // Active remember fails with staleSession -> Core locked, must NOT toast.
      controller.navigate(const BrowseScopeView(kind: ScopeKindView.all));
      await Future<void>.delayed(Duration.zero);
      expect(toasts, ['保存浏览位置失败，不影响查看条目']);
    });

    test('awaits workspaceFavorite before updating state and prevents stale selection clobber', () async {
      final host = makeHost();
      addTearDown(host.dispose);
      final e1 = _entry(id: 'e1', favorite: false);
      final e2 = _entry(id: 'e2', favorite: true);
      var e1Fav = false;
      api.onBrowse = (_, _, _, _, selectedId) => BrowsePageView(
        totpEntries: 0,
        groups: const [],
        entries: [
          _entry(id: 'e1', favorite: e1Fav),
          e2,
        ],
        total: 2,
        selectedMatches: selectedId != null,
        inRecycle: false,
        totalEntries: 2,
        favoriteEntries: e1Fav ? 2 : 1,
        showSections: true,
        removeMenu: RemoveMenuKindView.moveToRecycle,
      );

      final toasts = <String>[];
      final controller = WorkspaceController(
        host: host,
        onToast: (msg, {bool isError = false}) => toasts.add(msg),
      );
      addTearDown(controller.dispose);
      controller.initialize();

      controller.select(e1);
      expect(controller.selectionFavorite, isFalse);

      final favGate = Completer<void>();
      api.onFavorite = (_, _, favorite) async {
        await favGate.future;
        e1Fav = favorite;
      };

      final future = controller.favorite(e1);
      // Must NOT flip optimistically while Future is still pending.
      expect(controller.selectionFavorite, isFalse);

      // User switches selection to e2 while e1 favorite is still in flight.
      controller.select(e2);
      expect(controller.selectionFavorite, isTrue);

      favGate.complete();
      await future;
      // Must keep e2's selectionFavorite, not clobber it with e1's target value.
      expect(controller.selected?.id, 'e2');
      expect(controller.selectionFavorite, isTrue);
      expect(toasts, isEmpty);
    });

    test(
      'computes saved entry list index and single-jump scroll offset cleanly',
      () {
        final page = BrowsePageView(
          totpEntries: 0,
          groups: const [
            GroupNodeView(
              id: 'g-sub',
              name: 'Sub',
              children: [],
              entryCount: 0,
              removeMenu: RemoveMenuKindView.moveToRecycle,
            ),
          ],
          entries: [
            _entry(id: 'e0'),
            _entry(id: 'e1'),
            _entry(id: 'e2'),
          ],
          total: 3,
          selectedMatches: true,
          inRecycle: false,
          totalEntries: 3,
          favoriteEntries: 0,
          showSections: false,
          removeMenu: RemoveMenuKindView.moveToRecycle,
        );

        expect(savedEntryListIndex(page, 'e2'), 3); // 1 group + index 2
        expect(savedEntryListIndex(page, 'missing'), isNull);
        expect(
          savedEntryScrollOffset(
            itemIndex: 50,
            itemCount: 100,
            viewportDimension: 600,
            maxScrollExtent: 5400,
          ),
          closeTo(2730, 0.01),
        );
        expect(
          savedEntryScrollOffset(
            itemIndex: 99,
            itemCount: 100,
            viewportDimension: 600,
            maxScrollExtent: 5400,
          ),
          5400,
        );
      },
    );
  });

  group('WorkspaceNavigationPane Phase 1 seams', () {
    testWidgets(
      'virtualizes flat visible groups with ListView.builder and expands deeper levels on demand',
      (t) async {
        final manyGroups = [
          for (var i = 0; i < 400; i++)
            GroupNodeView(
              id: 'g-$i',
              name: 'Group $i',
              entryCount: 1,
              removeMenu: RemoveMenuKindView.moveToRecycle,
              children: i == 0
                  ? const [
                      GroupNodeView(
                        id: 'd1',
                        name: 'Depth 1',
                        entryCount: 0,
                        removeMenu: RemoveMenuKindView.moveToRecycle,
                        children: [
                          GroupNodeView(
                            id: 'd2',
                            name: 'Depth 2',
                            entryCount: 0,
                            removeMenu: RemoveMenuKindView.moveToRecycle,
                            children: [
                              GroupNodeView(
                                id: 'd3',
                                name: 'Depth 3 hidden',
                                entryCount: 0,
                                removeMenu: RemoveMenuKindView.moveToRecycle,
                                children: [],
                              ),
                            ],
                          ),
                        ],
                      ),
                    ]
                  : const [],
            ),
        ];
        final focus = FocusNode();
        addTearDown(focus.dispose);

        await t.pumpWidget(
          _appShellHarness(
            SizedBox(
              width: KLayout.sidebar,
              height: 600,
              child: WorkspaceNavigationPane(
                model: WorkspaceNavigationModel(
                  scope: const BrowseScopeView(kind: ScopeKindView.all),
                  rail: false,
                  drawer: false,
                  canWrite: true,
                  hasVault: true,
                  totalEntries: 10,
                  rootGroup: GroupNodeView(
                    id: 'root',
                    name: 'Root',
                    children: manyGroups,
                    entryCount: 0,
                    removeMenu: RemoveMenuKindView.moveToRecycle,
                  ),
                ),
                controls: WorkspaceNavigationControls(generatorFocus: focus),
                actions: WorkspaceNavigationActions(
                  onNavigateScope: (_) {},
                  onOpenTagSheet: () {},
                  onOpenGenerator: () {},
                  onOpenStructure: (_) {},
                  onLock: () {},
                  onVaultInfoVisibilityChanged: (_, _) {},
                ),
              ),
            ),
          ),
        );

        expect(find.byKey(const Key('group-g-0')), findsOneWidget);
        expect(find.byKey(const Key('group-d1')), findsOneWidget);
        // Only level 1 starts expanded; deeper levels open on demand.
        expect(find.byKey(const Key('group-d2')), findsNothing);
        await t.tap(find.byKey(const Key('group-toggle-d1')));
        await t.pumpAndSettle();
        expect(find.byKey(const Key('group-d2')), findsOneWidget);
        expect(find.byKey(const Key('group-d3')), findsNothing);
        await t.tap(find.byKey(const Key('group-toggle-d2')));
        await t.pumpAndSettle();
        expect(find.byKey(const Key('group-d3')), findsOneWidget);
        // Virtualized: item 350 far below viewport is not eagerly constructed.
        expect(find.byKey(const Key('group-g-350')), findsNothing);
      },
    );

    testWidgets(
      'rail and drawer modes preserve depth 0 only and expected chrome',
      (t) async {
        final focus = FocusNode();
        addTearDown(focus.dispose);
        const root = GroupNodeView(
          id: 'root',
          name: 'Root',
          entryCount: 0,
          removeMenu: RemoveMenuKindView.moveToRecycle,
          children: [
            GroupNodeView(
              id: 'work',
              name: 'Work',
              entryCount: 1,
              removeMenu: RemoveMenuKindView.moveToRecycle,
              children: [
                GroupNodeView(
                  id: 'ops',
                  name: 'Ops',
                  entryCount: 0,
                  removeMenu: RemoveMenuKindView.moveToRecycle,
                  children: [],
                ),
              ],
            ),
          ],
        );

        await t.pumpWidget(
          _appShellHarness(
            SizedBox(
              width: KLayout.rail,
              height: 600,
              child: WorkspaceNavigationPane(
                model: const WorkspaceNavigationModel(
                  scope: BrowseScopeView(kind: ScopeKindView.all),
                  rail: true,
                  drawer: false,
                  canWrite: true,
                  hasVault: true,
                  totalEntries: 3,
                  rootGroup: root,
                ),
                controls: WorkspaceNavigationControls(generatorFocus: focus),
                actions: WorkspaceNavigationActions(
                  onNavigateScope: (_) {},
                  onOpenTagSheet: () {},
                  onOpenGenerator: () {},
                  onOpenStructure: (_) {},
                  onLock: () {},
                  onVaultInfoVisibilityChanged: (_, _) {},
                ),
              ),
            ),
          ),
        );

        expect(find.byKey(const Key('group-work')), findsOneWidget);
        expect(find.text('W'), findsOneWidget);
        expect(find.byKey(const Key('group-ops')), findsNothing);

        await t.pumpWidget(
          _appShellHarness(
            SizedBox(
              width: KLayout.entryList,
              height: 600,
              child: WorkspaceNavigationPane(
                model: const WorkspaceNavigationModel(
                  scope: BrowseScopeView(kind: ScopeKindView.all),
                  rail: false,
                  drawer: true,
                  canWrite: true,
                  hasVault: true,
                  totalEntries: 3,
                  rootGroup: root,
                ),
                controls: WorkspaceNavigationControls(generatorFocus: focus),
                actions: WorkspaceNavigationActions(
                  onNavigateScope: (_) {},
                  onOpenTagSheet: () {},
                  onOpenGenerator: () {},
                  onOpenStructure: (_) {},
                  onLock: () {},
                  onVaultInfoVisibilityChanged: (_, _) {},
                ),
              ),
            ),
          ),
        );

        expect(find.byKey(const Key('group-work')), findsOneWidget);
        expect(find.byKey(const Key('group-ops')), findsNothing);
        expect(
          find.byKey(const Key('workspace-drawer-generator-rule')),
          findsOneWidget,
        );
      },
    );
  });

  group('WorkspaceEntryList & Structure Phase 1 seams', () {
    testWidgets(
      'uses Core showSections, glyph/toneSlot, removeMenu, and local month headers',
      (t) async {
        final searchCtrl = TextEditingController();
        final searchFocus = FocusNode();
        final drawerFocus = FocusNode();
        final newEntryFocus = FocusNode();
        final scrollCtrl = ScrollController();
        final savedKey = GlobalKey();
        addTearDown(() {
          searchCtrl.dispose();
          searchFocus.dispose();
          drawerFocus.dispose();
          newEntryFocus.dispose();
          scrollCtrl.dispose();
        });

        final localEpoch =
            DateTime(2026, 7, 15, 10, 0).millisecondsSinceEpoch ~/ 1000;
        final openedRequests = <StructureRequest>[];
        final page = BrowsePageView(
          totpEntries: 0,
          groups: const [],
          entries: [
            _entry(
              id: 'e-term',
              title: 'Prod Box',
              createdAt: localEpoch,
              glyph: EntryGlyphKindView.terminal,
              toneSlot: 2,
              removeMenu: RemoveMenuKindView.deletePermanently,
            ),
          ],
          total: 1,
          selectedMatches: false,
          inRecycle: false,
          totalEntries: 1,
          favoriteEntries: 0,
          // Even though scope is group, Core says showSections: true -> must render section!
          showSections: true,
          removeMenu: RemoveMenuKindView.deletePermanently,
        );

        await t.pumpWidget(
          _appShellHarness(
            WorkspaceEntryList(
              model: WorkspaceListModel(
                session: 's1',
                scope: const BrowseScopeView(
                  kind: ScopeKindView.group,
                  value: 'g1',
                ),
                order: BrowseOrderView.created,
                descending: false,
                canWrite: true,
                canAscend: true,
                inRecycle: false,
                compact: false,
                single: false,
                rail: false,
                page: page,
              ),
              controls: WorkspaceListControls(
                searchController: searchCtrl,
                searchFocus: searchFocus,
                drawerFocus: drawerFocus,
                newEntryFocus: newEntryFocus,
                scrollController: scrollCtrl,
                savedEntryKey: savedKey,
              ),
              actions: WorkspaceListActions(
                onOpenDrawer: () {},
                onToggleRail: () {},
                onBack: () {},
                onQueryChanged: (_) {},
                onClearQuery: () {},
                onSortChanged: (_) {},
                onSelectEntry: (_) {},
                onNavigateScope: (_, {drill = false}) {},
                onBeginNewEntry: () {},
                onOpenStructure: openedRequests.add,
                onSubmitUndo: (_, _) {},
                onRetry: () {},
              ),
            ),
          ),
        );

        expect(
          find.byKey(const ValueKey('workspace-section-2026 年 7 月')),
          findsOneWidget,
        );
        // Glyph comes from Core EntryGlyphKindView.terminal.
        expect(
          find.byWidgetPredicate(
            (w) => w is IdentityGlyphIcon && w.glyph == IdentityGlyph.terminal,
          ),
          findsOneWidget,
        );
        // Right-click row -> Core removeMenu == deletePermanently shows '永久删除'.
        await t.tap(
          find.byKey(const Key('entry-e-term')),
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
        await t.pumpAndSettle();
        expect(find.text('永久删除…'), findsOneWidget);
        await t.tap(find.text('永久删除…'));
        await t.pumpAndSettle();
        expect(
          openedRequests.single.intent.kind,
          StructureIntentKindView.remove,
        );
      },
    );

    testWidgets(
      'WorkspaceStructureTaskState.cancel cancels preview reference',
      (t) async {
        messenger.setMockStreamHandler(
          eventChannel,
          MockStreamHandler.inline(onListen: (_, _) {}),
        );
        final host = EffectHost(
          const PlatformChannel(),
          observeSystemEvents: false,
        );
        addTearDown(host.dispose);
        final key = GlobalKey<WorkspaceStructureTaskState>();
        var closed = false;

        await t.pumpWidget(
          _appShellHarness(
            WorkspaceStructureTask(
              key: key,
              request: StructureRequest.entry(
                StructureIntentKindView.move,
                'e-1',
              ),
              session: 's1',
              compact: false,
              host: host,
              onClose: () => closed = true,
              onSaved: (_, _) {},
            ),
          ),
        );
        await t.pumpAndSettle();

        key.currentState!.cancel();
        expect(api.cancelledPreviews, [BigInt.from(11)]);
        expect(closed, isTrue);
      },
    );
  });

  group('Reader, ReaderFieldList, ReaderMedia, HistoryPanel, TotpRow Phase 1 seams', () {
    testWidgets(
      'ReaderFieldList trusts Core field order and FieldRoleView without UI sorting',
      (t) async {
        await t.pumpWidget(
          _appShellHarness(
            ReaderFieldList(
              fields: const [
                // Deliberately non-alphabetic custom order from Core.
                FieldViewDto(
                  key: 'Title',
                  role: FieldRoleView.title,
                  protected: false,
                  value: 'Hidden Title',
                ),
                FieldViewDto(
                  key: 'ZetaCustom',
                  role: FieldRoleView.custom,
                  protected: false,
                  value: 'z',
                ),
                FieldViewDto(
                  key: 'AlphaCustom',
                  role: FieldRoleView.custom,
                  protected: false,
                  value: 'a',
                ),
                FieldViewDto(
                  key: 'PassField',
                  role: FieldRoleView.password,
                  protected: true,
                ),
              ],
              onReveal: (_) => RevealedFieldView(
                value: 'secret-val',
                deadlineMs: DateTime.now().millisecondsSinceEpoch + 1000,
              ),
              onCopy: (_) async => const [],
            ),
          ),
        );

        expect(find.byKey(const Key('field-Title')), findsNothing);
        final zetaTop = t
            .getTopLeft(find.byKey(const Key('field-ZetaCustom')))
            .dy;
        final alphaTop = t
            .getTopLeft(find.byKey(const Key('field-AlphaCustom')))
            .dy;
        expect(zetaTop, lessThan(alphaTop));

        await t.tap(find.byKey(const Key('reveal-PassField')));
        await t.pump();
        expect(find.text('secret-val'), findsOneWidget);
        await t.pump(const Duration(milliseconds: 1100));
        expect(find.text('secret-val'), findsNothing);
      },
    );

    testWidgets(
      'WorkspaceAttachmentPreview shows loading view during Future and wipes bytes if unmounted mid-flight',
      (t) async {
        final gate = Completer<WorkspaceAttachmentPreviewView?>();
        final bytes = Uint8List.fromList([1, 2, 3, 4]);
        api.onAttachmentPreview = (_, _, _) => gate.future;
        final origin = FocusNode();
        addTearDown(origin.dispose);

        await t.pumpWidget(
          _appShellHarness(
            WorkspaceAttachmentPreview(
              request: ReadAttachmentRequest(
                'e1',
                origin,
                WorkspaceAttachmentView(
                  id: 'a1',
                  name: 'pic.png',
                  size: BigInt.from(4),
                  previewable: true,
                  slowSaveWarning: false,
                ),
              ),
              session: 's1',
              onClose: () {},
            ),
          ),
        );

        expect(
          find.byKey(const Key('workspace-attachment-loading')),
          findsOneWidget,
        );
        expect(find.text('此附件无法预览'), findsNothing);

        // Unmount (simulating lock/close) before Future settles.
        await t.pumpWidget(const SizedBox.shrink());
        gate.complete(WorkspaceAttachmentPreviewView.image(bytes: bytes));
        await t.pump();

        // Secret/image bytes wiped on discarded result.
        expect(bytes, everyElement(0));
        expect(t.takeException(), isNull);
      },
    );

    testWidgets(
      'WorkspaceAttachmentPreview renders text after Future resolves and supports retry on error',
      (t) async {
        final gate = Completer<WorkspaceAttachmentPreviewView?>();
        var attempts = 0;
        api.onAttachmentPreview = (_, _, _) {
          attempts++;
          if (attempts == 1) return gate.future;
          return Future.value(
            const WorkspaceAttachmentPreviewView.text(content: 'hello-preview'),
          );
        };
        final origin = FocusNode();
        addTearDown(origin.dispose);

        await t.pumpWidget(
          _appShellHarness(
            WorkspaceAttachmentPreview(
              request: ReadAttachmentRequest(
                'e1',
                origin,
                WorkspaceAttachmentView(
                  id: 'a1',
                  name: 'notes.txt',
                  size: BigInt.from(13),
                  previewable: true,
                  slowSaveWarning: false,
                ),
              ),
              session: 's1',
              onClose: () {},
            ),
          ),
        );

        expect(
          find.byKey(const Key('workspace-attachment-loading')),
          findsOneWidget,
        );
        gate.completeError(OpenErrorView.io);
        await t.pumpAndSettle();
        expect(find.text('重试'), findsOneWidget);

        await t.tap(find.text('重试'));
        await t.pumpAndSettle();
        expect(find.text('hello-preview'), findsOneWidget);
      },
    );

    testWidgets(
      'TotpRow standalone renders code, countdown, copy and refresh on expiry',
      (t) async {
        var refreshes = 0;
        var copied = 0;
        var now = 1000000;
        await t.pumpWidget(
          _appShellHarness(
            TotpRow(
              code: TotpCodeView(
                digits: 6,
                nextCode: '654321',
                period: 30,
                code: '123456',
                validUntilMs: now + 2500,
              ),
              nowMs: () => now,
              onCopy: () async {
                copied++;
                return [
                  EventView.clipboardCopied(
                    source: ClipboardSourceView.entry,
                    field: const ClipboardFieldView.totp(),
                    clearAfterMs: BigInt.zero,
                  ),
                ];
              },
              onRefresh: () => refreshes++,
            ),
          ),
        );

        expect(find.text('123 456'), findsOneWidget);
        await t.tap(find.byKey(const Key('workspace-copy-totp')));
        await t.pump();
        expect(copied, 1);

        now += 2600;
        await t.pump(const Duration(milliseconds: 500));
        expect(refreshes, greaterThanOrEqualTo(1));
        expect(find.text('123 456'), findsNothing);
        expect(find.text('—'), findsOneWidget);
      },
    );

    testWidgets('WorkspaceReader & WorkspaceHistoryPanel standalone seams', (
      t,
    ) async {
      messenger.setMockStreamHandler(
        eventChannel,
        MockStreamHandler.inline(onListen: (_, _) {}),
      );
      final host = EffectHost(
        const PlatformChannel(),
        observeSystemEvents: false,
      );
      addTearDown(host.dispose);

      api.detailReply = const EntryDetailView(
        totpOnly: false,
        id: 'e1',
        fields: [
          FieldViewDto(
            key: 'UserName',
            role: FieldRoleView.username,
            protected: false,
            value: 'alice@example.invalid',
          ),
        ],
        tags: ['Dev'],
      );
      api.historyList = [
        WorkspaceHistoryVersionView(
          id: 'v1',
          modifiedAt: 1700000000,
          attachmentCount: BigInt.zero,
        ),
      ];

      ReaderMediaRequest? openedMedia;
      StructureRequest? openedStructure;
      await t.pumpWidget(
        _appShellHarness(
          WorkspaceReader(
            session: 's1',
            entry: _entry(
              id: 'e1',
              title: 'Mail',
              removeMenu: RemoveMenuKindView.moveToRecycle,
            ),
            host: host,
            favorite: false,
            hideRevealed: false,
            onFavorite: () {},
            onMedia: (req) => openedMedia = req,
            onStructure: (req) => openedStructure = req,
          ),
        ),
      );

      expect(find.byKey(const Key('workspace-reader-title')), findsOneWidget);
      expect(find.text('alice@example.invalid'), findsOneWidget);
      await t.tap(find.byKey(const Key('workspace-history')));
      await t.pumpAndSettle();
      expect(openedMedia, isA<ReadHistoryRequest>());

      await t.tap(find.byKey(const Key('workspace-entry-actions')));
      await t.pumpAndSettle();
      expect(find.text('移入回收站…'), findsOneWidget);
      await t.tap(find.text('移入回收站…'));
      await t.pumpAndSettle();
      expect(openedStructure?.intent.kind, StructureIntentKindView.remove);

      final historyKey = GlobalKey<WorkspaceHistoryPanelState>();
      final origin = FocusNode();
      addTearDown(origin.dispose);
      await t.pumpWidget(
        _appShellHarness(
          WorkspaceHistoryPanel(
            key: historyKey,
            request: ReadHistoryRequest('e1', origin, 'Mail', api.historyList),
            session: 's1',
            host: host,
            compact: false,
            onClose: () {},
            canDelete: true,
            onDeleted: () {},
          ),
        ),
      );
      expect(find.byKey(const Key('history-version-0')), findsOneWidget);
      expect(historyKey.currentState?.dismissDelete(), isFalse);
      await t.tap(find.byKey(const Key('workspace-history-actions')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('workspace-history-delete')));
      await t.pumpAndSettle();
      expect(historyKey.currentState?.dismissDelete(), isTrue);
    });

    testWidgets(
      'WorkspaceController.saveDraft single-jumps straight to saved entry without stepping loop',
      (t) async {
        messenger.setMockStreamHandler(
          eventChannel,
          MockStreamHandler.inline(onListen: (_, _) {}),
        );
        final host = EffectHost(
          const PlatformChannel(),
          observeSystemEvents: false,
        );
        addTearDown(host.dispose);

        final entries = [
          for (var i = 0; i < 160; i++)
            _entry(
              id: 'e-$i',
              title: 'Entry $i',
              groupId: 'g-target',
              groupName: 'Target',
              safeNote: true,
            ),
        ];
        api.onBrowse = (scope, query, order, descending, selectedId) {
          if (scope.kind == ScopeKindView.group && scope.value == 'g-target') {
            return BrowsePageView(
              totpEntries: 0,
              groups: const [],
              entries: entries,
              total: entries.length,
              selectedMatches:
                  selectedId != null && entries.any((e) => e.id == selectedId),
              scopeName: 'Target',
              inRecycle: false,
              totalEntries: entries.length,
              favoriteEntries: 0,
              showSections: false,
              removeMenu: RemoveMenuKindView.moveToRecycle,
            );
          }
          return const BrowsePageView(
            totpEntries: 0,
            groups: [],
            entries: [],
            total: 0,
            selectedMatches: false,
            inRecycle: false,
            totalEntries: 0,
            favoriteEntries: 0,
            showSections: true,
            removeMenu: RemoveMenuKindView.moveToRecycle,
          );
        };

        final controller = WorkspaceController(host: host);
        addTearDown(controller.dispose);
        controller.initialize();

        final jumpOffsets = <double>[];
        controller.listScrollController.addListener(() {
          jumpOffsets.add(controller.listScrollController.offset);
        });

        await t.pumpWidget(
          _appShellHarness(
            SizedBox(
              width: 360,
              height: 600,
              child: ListenableBuilder(
                listenable: controller,
                builder: (context, _) => WorkspaceEntryList(
                  model: WorkspaceListModel(
                    session: controller.activeSession,
                    scope: controller.scope,
                    order: controller.order,
                    descending: controller.descending,
                    canWrite: controller.canWrite,
                    canAscend: controller.canAscend,
                    inRecycle: controller.inRecycle,
                    compact: true,
                    single: true,
                    rail: false,
                    page: controller.results,
                    error: controller.error,
                    selectedEntryId: controller.selected?.id,
                    savedEntryId: controller.savedEntryId,
                    query: controller.searchController.text,
                    refreshToken: controller.readerRefresh,
                  ),
                  controls: WorkspaceListControls(
                    searchController: controller.searchController,
                    searchFocus: controller.searchFocus,
                    drawerFocus: controller.drawerFocus,
                    newEntryFocus: controller.newEntryFocus,
                    scrollController: controller.listScrollController,
                    savedEntryKey: controller.savedEntryKey,
                  ),
                  actions: WorkspaceListActions(
                    onOpenDrawer: () {},
                    onToggleRail: () {},
                    onBack: () {},
                    onQueryChanged: (_) {},
                    onClearQuery: () {},
                    onSortChanged: (_) {},
                    onSelectEntry: (_) {},
                    onNavigateScope: (_, {drill = false}) {},
                    onBeginNewEntry: () {},
                    onOpenStructure: (_) {},
                    onSubmitUndo: (_, _) {},
                    onRetry: () {},
                  ),
                ),
              ),
            ),
          ),
        );

        jumpOffsets.clear();
        const targetDraft = DraftView(
          draftId: 'd-new',
          revision: 'rev-1',
          groupId: 'g-target',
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
        // Mock saveDraft returns entryId: 'e-new', adjust to 'e-159' via custom save:
        await controller.saveDraft(targetDraft, single: true);
        await t.pumpAndSettle();
        // Even when target entry isn't in list, single fallback scroll happens without loop.
        expect(controller.scope.value, 'g-target');
        expect(jumpOffsets.length, lessThanOrEqualTo(2));

        // Reveal middle entry (e-80) with single jump without stepping loop.
        api.savedEntryIdReply = 'e-80';
        jumpOffsets.clear();
        await controller.saveDraft(targetDraft, single: true);
        await t.pumpAndSettle();
        expect(
          find.byKey(const Key('entry-e-80')).hitTestable(),
          findsOneWidget,
        );
        expect(jumpOffsets.length, lessThanOrEqualTo(2));

        // Now test revealing entry at end of 161-item list.
        api.savedEntryIdReply = 'e-new';
        entries.add(
          _entry(
            id: 'e-new',
            title: 'Saved Entry',
            groupId: 'g-target',
            groupName: 'Target',
            safeNote: true,
          ),
        );
        jumpOffsets.clear();
        await controller.saveDraft(targetDraft, single: true);
        await t.pumpAndSettle();
        expect(
          find.byKey(const Key('entry-e-new')).hitTestable(),
          findsOneWidget,
        );
        // Single jump + at most one ensureVisible adjustment (never multi-viewport stepping).
        expect(jumpOffsets.length, lessThanOrEqualTo(2));
      },
    );

    testWidgets(
      'WorkspaceState implements WorkspaceMenuPort and delegates commands cleanly',
      (t) async {
        messenger.setMockStreamHandler(
          eventChannel,
          MockStreamHandler.inline(onListen: (_, _) {}),
        );
        final host = EffectHost(
          const PlatformChannel(),
          observeSystemEvents: false,
        );
        addTearDown(host.dispose);

        api.onBrowse = (scope, query, order, descending, selectedId) =>
            BrowsePageView(
              totpEntries: 0,
              groups: const [],
              entries: [_entry(id: 'e1', title: 'Alpha')],
              total: 1,
              selectedMatches: selectedId == 'e1',
              inRecycle: false,
              totalEntries: 1,
              favoriteEntries: 0,
              showSections: true,
              removeMenu: RemoveMenuKindView.moveToRecycle,
            );

        final workspaceKey = GlobalKey<WorkspaceState>();
        await t.pumpWidget(
          _appShellHarness(
            SizedBox(
              width: 1280,
              height: 800,
              child: Workspace(key: workspaceKey, host: host, onLock: () {}),
            ),
          ),
        );
        await t.pumpAndSettle();

        final WorkspaceMenuPort port = workspaceKey.currentState!;
        expect(port.activeSession, 's1');
        expect(port.isInRecycle, isFalse);
        expect(port.isMenuBusy, isFalse);
        expect(port.isMenuModal, isFalse);
        expect(port.suppressesCopyToast, isFalse);
        expect(port.hasUnsubmittedInput, isFalse);

        await t.tap(find.byKey(const Key('entry-e1')));
        await t.pumpAndSettle();
        expect(port.selectedEntryId, 'e1');

        port.toggleSidebar();
        await t.pumpAndSettle();
        expect(find.byKey(const Key('workspace-new-group')), findsOneWidget);

        port.findInEntries();
        await t.pumpAndSettle();

        port.beginNewEntry();
        await t.pumpAndSettle();
        expect(find.byKey(const Key('workspace-draft-editor')), findsOneWidget);
      },
    );

    testWidgets(
      'WorkspaceRelatedCard hides empty card and displays live TOTP when present',
      (t) async {
        messenger.setMockStreamHandler(
          eventChannel,
          MockStreamHandler.inline(onListen: (_, _) {}),
        );
        final host = EffectHost(
          const PlatformChannel(),
          observeSystemEvents: false,
        );
        addTearDown(host.dispose);

        api.totpReply = null;
        await t.pumpWidget(
          _appShellHarness(
            WorkspaceRelatedCard(
              session: 's1',
              entryId: 'e1',
              host: host,
              attachments: const [],
            ),
          ),
        );
        expect(find.byKey(const Key('workspace-related-card')), findsNothing);

        api.totpReply = TotpCodeView(
          digits: 6,
          nextCode: '654321',
          period: 30,
          code: '654321',
          validUntilMs: DateTime.now().millisecondsSinceEpoch + 30000,
        );
        await t.pumpWidget(
          _appShellHarness(
            WorkspaceRelatedCard(
              session: 's1',
              entryId: 'e2',
              host: host,
              attachments: const [],
            ),
          ),
        );
        expect(find.byKey(const Key('workspace-related-card')), findsOneWidget);
        expect(find.text('654 321'), findsOneWidget);
      },
    );
  });
}
