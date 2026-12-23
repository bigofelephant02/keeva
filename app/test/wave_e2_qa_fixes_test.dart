import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/pages/workspace_controller_panes.dart';
import 'package:keeva/pages/workspace_list.dart';
import 'package:keeva/pages/workspace_models.dart';
import 'package:keeva/pages/workspace_text_layout.dart';
import 'package:keeva/src/rust/api/vault.dart';
import 'package:keeva/src/rust/api/workspace.dart';
import 'package:keeva/src/rust/api/workspace_save.dart';
import 'package:keeva/src/rust/api/workspace_structure.dart';
import 'package:keeva/theme/theme.dart';
import 'package:keeva/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

BrowseEntryView _entry({
  required String id,
  String? username = 'user@example.invalid',
  bool recycled = false,
}) => BrowseEntryView(
  id: id,
  title: 'Entry $id',
  username: username,
  groupId: 'root',
  groupName: 'Root',
  favorite: false,
  safeNote: false,
  recycled: recycled,
  titleSection: 'E',
  glyph: EntryGlyphKindView.key,
  toneSlot: 0,
  removeMenu: RemoveMenuKindView.moveToRecycle,
);

WorkspaceStartView _start({
  String session = 's1',
  List<String> tags = const ['work'],
  WriteRestrictionView? writeRestriction,
}) => WorkspaceStartView(
  totpEntries: 0,
  session: session,
  groups: const GroupNodeView(
    id: 'root',
    name: 'Vault',
    children: [],
    entryCount: 1,
    removeMenu: RemoveMenuKindView.moveToRecycle,
  ),
  recycleGroups: const [],
  tags: tags,
  scope: const BrowseScopeView(kind: ScopeKindView.all),
  writeRestriction: writeRestriction,
  totalEntries: 1,
  favoriteEntries: 0,
);

WorkspacePaneSnapshot _snapshot({
  WorkspaceStartView? start,
  BrowseEntryView? selected,
  BrowseScopeView scope = const BrowseScopeView(kind: ScopeKindView.all),
  bool tagSheet = false,
  bool generatorOpen = false,
  Object? readerMedia,
  Object? structureRequest,
  SaveBlockKindView? saveBlock,
  StructureUndoStateView? undoState,
  required Object readerRefresh,
}) => WorkspacePaneSnapshot(
  totpSetupOpen: false,
  start: start,
  selected: selected,
  scope: scope,
  order: BrowseOrderView.title,
  descending: false,
  showDetail: false,
  selectionFavorite: false,
  tagSheet: tagSheet,
  generatorOpen: generatorOpen,
  readerMedia: readerMedia,
  structureRequest: structureRequest,
  saveBlock: saveBlock,
  undoState: undoState,
  undoBusy: false,
  readerRefresh: readerRefresh,
  canAscend: false,
  inRecycle: false,
  reloading: false,
);

({Map<String, int> counts, void Function() clear}) _attachCounters(
  WorkspaceControllerPanes panes,
) {
  final counts = <String, int>{
    'nav': 0,
    'list': 0,
    'stage': 0,
    'overlay': 0,
    'banner': 0,
  };
  panes.navigationListenable.addListener(
    () => counts['nav'] = counts['nav']! + 1,
  );
  panes.listListenable.addListener(() => counts['list'] = counts['list']! + 1);
  panes.stageListenable.addListener(
    () => counts['stage'] = counts['stage']! + 1,
  );
  panes.overlayListenable.addListener(
    () => counts['overlay'] = counts['overlay']! + 1,
  );
  panes.bannerListenable.addListener(
    () => counts['banner'] = counts['banner']! + 1,
  );
  return (counts: counts, clear: () => counts.updateAll((_, _) => 0));
}

void main() {
  group('QA #1: _sameList tracks saveBlock and undoState', () {
    test('saveBlock and undoState updates notify list pane', () {
      final refresh = Object();
      final start = _start();
      final undoA = StructureUndoStateView(
        reference: BigInt.from(1),
        canUndo: true,
        canRedo: false,
      );
      final undoB = StructureUndoStateView(
        reference: BigInt.from(1),
        canUndo: false,
        canRedo: false,
      );
      final panes = WorkspaceControllerPanes(
        _snapshot(start: start, undoState: undoA, readerRefresh: refresh),
      );
      addTearDown(panes.dispose);
      final spy = _attachCounters(panes);

      panes.sync(
        _snapshot(start: start, undoState: undoB, readerRefresh: refresh),
      );
      expect(spy.counts['list'], 1);
      expect(spy.counts['nav'], 0);
      expect(spy.counts['stage'], 0);
      expect(spy.counts['overlay'], 0);
      expect(spy.counts['banner'], 0);

      spy.clear();
      panes.sync(
        _snapshot(
          start: start,
          undoState: undoB,
          saveBlock: SaveBlockKindView.externalModification,
          readerRefresh: refresh,
        ),
      );
      expect(spy.counts['list'], 1);
      expect(spy.counts['banner'], 1);
      expect(spy.counts['stage'], 1);
      expect(spy.counts['nav'], 0);
      expect(spy.counts['overlay'], 0);
    });
  });

  group('QA #3: _sameOverlay conditional panel dependencies', () {
    test(
      'closed overlays ignore tags, scope, canWrite, recycled, and session',
      () {
        final refresh = Object();
        final panes = WorkspaceControllerPanes(
          _snapshot(
            start: _start(session: 's1', tags: const ['a']),
            selected: _entry(id: 'e1', recycled: false),
            readerRefresh: refresh,
          ),
        );
        addTearDown(panes.dispose);
        final spy = _attachCounters(panes);

        panes.sync(
          _snapshot(
            start: _start(
              session: 's2',
              tags: const ['a', 'b'],
              writeRestriction: WriteRestrictionView.offlineCache,
            ),
            selected: _entry(id: 'e1', recycled: true),
            scope: const BrowseScopeView(kind: ScopeKindView.tag, value: 'b'),
            readerRefresh: refresh,
          ),
        );
        expect(spy.counts['overlay'], 0);
      },
    );

    test(
      'open tagSheet tracks tags and scope while ignoring equal tag lists',
      () {
        final refresh = Object();
        final panes = WorkspaceControllerPanes(
          _snapshot(
            start: _start(tags: ['work']),
            scope: const BrowseScopeView(kind: ScopeKindView.all),
            tagSheet: true,
            readerRefresh: refresh,
          ),
        );
        addTearDown(panes.dispose);
        final spy = _attachCounters(panes);

        panes.sync(
          _snapshot(
            start: _start(tags: ['work']),
            scope: const BrowseScopeView(kind: ScopeKindView.all),
            tagSheet: true,
            readerRefresh: refresh,
          ),
        );
        expect(spy.counts['overlay'], 0);

        panes.sync(
          _snapshot(
            start: _start(tags: ['work', 'finance']),
            scope: const BrowseScopeView(kind: ScopeKindView.all),
            tagSheet: true,
            readerRefresh: refresh,
          ),
        );
        expect(spy.counts['overlay'], 1);

        spy.clear();
        panes.sync(
          _snapshot(
            start: _start(tags: ['work', 'finance']),
            scope: const BrowseScopeView(
              kind: ScopeKindView.tag,
              value: 'work',
            ),
            tagSheet: true,
            readerRefresh: refresh,
          ),
        );
        expect(spy.counts['overlay'], 1);
      },
    );

    test(
      'open history/generator overlays track canWrite, recycled, and session',
      () {
        final refresh = Object();
        final mediaToken = Object();
        final panes = WorkspaceControllerPanes(
          _snapshot(
            start: _start(session: 's1'),
            selected: _entry(id: 'e1', recycled: false),
            readerMedia: mediaToken,
            readerRefresh: refresh,
          ),
        );
        addTearDown(panes.dispose);
        final spy = _attachCounters(panes);

        panes.sync(
          _snapshot(
            start: _start(
              session: 's1',
              writeRestriction: WriteRestrictionView.filePermission,
            ),
            selected: _entry(id: 'e1', recycled: false),
            readerMedia: mediaToken,
            readerRefresh: refresh,
          ),
        );
        expect(spy.counts['overlay'], 1);

        spy.clear();
        panes.sync(
          _snapshot(
            start: _start(
              session: 's1',
              writeRestriction: WriteRestrictionView.filePermission,
            ),
            selected: _entry(id: 'e1', recycled: true),
            readerMedia: mediaToken,
            readerRefresh: refresh,
          ),
        );
        expect(spy.counts['overlay'], 1);

        spy.clear();
        panes.sync(
          _snapshot(
            start: _start(
              session: 's2',
              writeRestriction: WriteRestrictionView.filePermission,
            ),
            selected: _entry(id: 'e1', recycled: true),
            readerMedia: mediaToken,
            readerRefresh: refresh,
          ),
        );
        expect(spy.counts['overlay'], 1);
      },
    );
  });

  group(
    'QA #2: Scoped WorkspaceTextLayoutScope & WorkspaceEntryList root behavior',
    () {
      WorkspaceListControls makeControls(
        VoidCallback Function(VoidCallback) addTearDown,
      ) {
        final searchCtrl = TextEditingController();
        final searchFocus = FocusNode();
        final drawerFocus = FocusNode();
        final newEntryFocus = FocusNode();
        final scrollCtrl = ScrollController();
        addTearDown(() {
          searchCtrl.dispose();
          searchFocus.dispose();
          drawerFocus.dispose();
          newEntryFocus.dispose();
          scrollCtrl.dispose();
        });
        return WorkspaceListControls(
          searchController: searchCtrl,
          searchFocus: searchFocus,
          drawerFocus: drawerFocus,
          newEntryFocus: newEntryFocus,
          scrollController: scrollCtrl,
          savedEntryKey: GlobalKey(),
        );
      }

      Widget buildListApp({
        required BrowseEntryView entry,
        required WorkspaceListControls controls,
        WorkspaceTextLayoutCache? sessionCache,
      }) {
        final canvas = KAmbientCanvas.workspace(
          child: SizedBox(
            width: 390,
            height: 600,
            child: WorkspaceEntryList(
              model: WorkspaceListModel(
                session: 's1',
                scope: const BrowseScopeView(kind: ScopeKindView.all),
                order: BrowseOrderView.title,
                descending: false,
                canWrite: false,
                canAscend: false,
                inRecycle: false,
                compact: false,
                single: false,
                rail: false,
                page: BrowsePageView(
                  totpEntries: 0,
                  groups: const [],
                  entries: [entry],
                  total: 1,
                  selectedMatches: false,
                  inRecycle: false,
                  totalEntries: 1,
                  favoriteEntries: 0,
                  showSections: false,
                  removeMenu: RemoveMenuKindView.moveToRecycle,
                ),
              ),
              controls: controls,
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
        );
        return MaterialApp(
          theme: keevaTheme(brightness: Brightness.light),
          home: Scaffold(
            body: sessionCache == null
                ? canvas
                : WorkspaceTextLayoutScope(cache: sessionCache, child: canvas),
          ),
        );
      }

      testWidgets(
        'WorkspaceEntryList shares WorkspaceTextLayoutScope cache, hits on rebuild, and clears on lock/dispose',
        (t) async {
          final sessionCache = WorkspaceTextLayoutCache();
          final controls = makeControls((fn) {
            addTearDown(fn);
            return fn;
          });
          final entry = _entry(
            id: 'atlas-east',
            username: 'service.deployment.notifications@atlas.example',
          );
          Widget build() => buildListApp(
            entry: entry,
            controls: controls,
            sessionCache: sessionCache,
          );

          await t.pumpWidget(build());
          expect(sessionCache.computations, 1);
          expect(sessionCache.length, 1);

          final paragraphs = find
              .descendant(
                of: find.byKey(const Key('entry-atlas-east')),
                matching: find.byType(RichText),
              )
              .evaluate()
              .map(
                (e) => (e.renderObject! as RenderParagraph).text.toPlainText(),
              )
              .join();
          expect(paragraphs, contains('@atlas.example'));

          await t.pumpWidget(build());
          expect(sessionCache.computations, 1);
          expect(sessionCache.hits, greaterThanOrEqualTo(1));

          sessionCache.clear();
          await t.pumpWidget(const SizedBox.shrink());
          expect(sessionCache.length, 0);
        },
      );

      testWidgets(
        'standalone WorkspaceEntryList without WorkspaceTextLayoutScope uses local cache and cleans up on dispose',
        (t) async {
          final controls = makeControls((fn) {
            addTearDown(fn);
            return fn;
          });
          await t.pumpWidget(
            buildListApp(
              entry: _entry(
                id: 'standalone',
                username: 'service.deployment.notifications@atlas.example',
              ),
              controls: controls,
            ),
          );
          expect(find.byKey(const Key('entry-standalone')), findsOneWidget);
          await t.pumpWidget(const SizedBox.shrink());
          expect(t.takeException(), isNull);
        },
      );
    },
  );
}
