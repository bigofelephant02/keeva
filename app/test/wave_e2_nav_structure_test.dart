import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kSecondaryMouseButton;
import 'package:flutter/services.dart' show EventChannel, MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/host/effect_host.dart';
import 'package:keeva/pages/shared/core_labels.dart';
import 'package:keeva/pages/workspace_controller_operations.dart';
import 'package:keeva/pages/workspace_navigation_items.dart';
import 'package:keeva/pages/workspace_navigation_rows.dart';
import 'package:keeva/pages/workspace_structure.dart';
import 'package:keeva/platform/platform_channel.dart';
import 'package:keeva/src/rust/api/session_views.dart';
import 'package:keeva/src/rust/api/ui.dart';
import 'package:keeva/src/rust/api/vault.dart';
import 'package:keeva/src/rust/api/workspace.dart';
import 'package:keeva/src/rust/api/workspace_save.dart';
import 'package:keeva/src/rust/api/workspace_structure.dart';
import 'package:keeva/src/rust/frb_generated.dart';
import 'package:keeva/theme/theme.dart';
import 'package:keeva/ui/glyphs.dart';
import 'package:keeva/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

const _opsLeaf = GroupNodeView(
  id: 'ops',
  name: 'Ops',
  entryCount: 0,
  removeMenu: RemoveMenuKindView.moveToRecycle,
  children: [],
);
const _constTreeA = GroupNodeView(
  id: 'root',
  name: 'Root',
  entryCount: 0,
  removeMenu: RemoveMenuKindView.moveToRecycle,
  children: [
    GroupNodeView(
      id: 'work',
      name: 'Work',
      entryCount: 0,
      removeMenu: RemoveMenuKindView.moveToRecycle,
      children: [_opsLeaf],
    ),
  ],
);

GroupNodeView _g(String id, String name, [List<GroupNodeView> c = const []]) =>
    GroupNodeView(
      id: id,
      name: name,
      children: c,
      entryCount: 0,
      removeMenu: RemoveMenuKindView.moveToRecycle,
    );

Widget _wrapTheme(Widget child) => MaterialApp(
  theme: keevaTheme(brightness: Brightness.light)
      .copyWith(platform: TargetPlatform.macOS),
  home: Scaffold(body: KAmbientCanvas.workspace(child: child)),
);

BrowseEntryView _entry(String id, bool recycled, RemoveMenuKindView menu) =>
    BrowseEntryView(
      id: id,
      title: 'Entry $id',
      groupId: 'g-1',
      groupName: 'Group 1',
      favorite: false,
      safeNote: false,
      recycled: recycled,
      titleSection: 'E',
      glyph: EntryGlyphKindView.key,
      toneSlot: 0,
      removeMenu: menu,
    );

void main() {
  group('flattenNavigationGroups & WorkspaceNavigationCache', () {
    test(
      'flattens the full tree without a depth cap, honoring expanded ids, with sibling color slots',
      _testFlattenDepthAndColors,
    );
    test(
      'flattenRecycleGroups and findGroupAncestorIds walk deleted and deep groups',
      _testRecycleFlattenAndAncestors,
    );
    test(
      'caches by identical/equal tree + expanded state and invalidates on change',
      _testCacheHitsAndInvalidation,
    );
    test(
      'buildNavigationItems composes sidebar, pointer rail, and drawer items using cached groups',
      _testBuildNavigationItems,
    );
  });
  group('scheduleSafeModalRouteRemoval & fallbackVaultName', () {
    testWidgets(
      'removes an active DialogRoute post-frame on dispose and ignores unmounted navigators',
      _testSafeModalRouteRemoval,
    );
    test(
      'fallbackVaultName prefers trimmed displayName, else trimmed fileName, else default',
      _testFallbackVaultName,
    );
  });
  group('workspace_structure_menus & WorkspaceTagSheet', () {
    test(
      'StructureRequest factories and structureSuccessText map Core views',
      _testStructureRequestsAndText,
    );
    testWidgets(
      'EntryStructureMenu honors recycled and RemoveMenuKindView via icon and context triggers',
      _testEntryStructureMenu,
    );
    testWidgets(
      'GroupStructureMenu emits create, rename, move, and remove without structure history items',
      _testGroupStructureMenu,
    );
    testWidgets(
      'WorkspaceTagSheet picks tags and exposes clear-filter when tag active',
      _testWorkspaceTagSheet,
    );
  });
  group('WorkspaceStructureTask submit error handling', () {
    testWidgets(
      'confirmation submit handles OpenErrorView and Object without blind retry and cleans up saving state',
      _testStructureStatusDialogSubmitErrors,
    );
    testWidgets(
      'destination picker submit blocks blind retry on unknown outcome, OpenErrorView, and Object while allowing retryable save failures',
      _testStructureDestinationPickerSubmitErrors,
    );
  });
}

void _testFlattenDepthAndColors() {
  final tree = _g('root', 'Root', [
    _g('g0', 'Work', [
      _g('g0-0', 'Ops', [
        _g('g0-0-0', 'Prod', [_g('g0-0-0-0', 'Deep')]),
      ]),
      _g('g0-1', 'Dev'),
    ]),
    _g('g1', 'Personal'),
    _g('g2', 'Finance'),
    _g('g3', 'Travel'),
    _g('g4', 'Extra'),
  ]);
  final open = {'g0', 'g0-0', 'g0-0-0'};
  final expanded = flattenNavigationGroups(
    tree,
    expanded: true,
    expandedGroupIds: open,
  );
  expect(expanded.map((i) => (i.group.id, i.depth, i.colorSlot)), [
    ('g0', 0, 0),
    ('g0-0', 1, 1),
    ('g0-0-0', 2, 2),
    ('g0-0-0-0', 3, 3),
    ('g0-1', 1, 2),
    ('g1', 0, 1),
    ('g2', 0, 2),
    ('g3', 0, 3),
    ('g4', 0, 0),
  ]);
  expect(expanded.last.fullPath, 'Extra');
  expect(expanded[3].fullPath, 'Work / Ops / Prod / Deep');
  expect(expanded.first.hasChildren, isTrue);
  expect(expanded.first.isExpanded, isTrue);
  expect(expanded[3].hasChildren, isFalse);

  final closed = flattenNavigationGroups(tree, expanded: true);
  expect(closed.map((i) => i.group.id), ['g0', 'g1', 'g2', 'g3', 'g4']);
  expect(closed.first.isExpanded, isFalse);

  final collapsed = flattenNavigationGroups(
    tree,
    expanded: false,
    expandedGroupIds: open,
  );
  expect(collapsed.map((i) => (i.group.id, i.depth, i.colorSlot)), [
    ('g0', 0, 0),
    ('g1', 0, 1),
    ('g2', 0, 2),
    ('g3', 0, 3),
    ('g4', 0, 0),
  ]);
}

void _testRecycleFlattenAndAncestors() {
  final deleted = [
    _g('r1', 'Old', [
      _g('r1a', 'Nested', [_g('r1a1', 'Leaf')]),
    ]),
    _g('r2', 'Gone'),
  ];
  expect(flattenRecycleGroups(deleted, recycleExpanded: false), isEmpty);
  expect(flattenRecycleGroups(const [], recycleExpanded: true), isEmpty);
  final top = flattenRecycleGroups(deleted, recycleExpanded: true);
  expect(top.map((i) => (i.group.id, i.depth, i.recycled)), [
    ('r1', 1, true),
    ('r2', 1, true),
  ]);
  final deep = flattenRecycleGroups(
    deleted,
    recycleExpanded: true,
    expandedGroupIds: {'r1', 'r1a'},
  );
  expect(deep.map((i) => i.group.id), ['r1', 'r1a', 'r1a1', 'r2']);
  expect(deep[2].fullPath, '回收站 / Old / Nested / Leaf');

  final root = _g('root', 'Root', [
    _g('a', 'A', [
      _g('b', 'B', [_g('c', 'C')]),
    ]),
  ]);
  final active = findGroupAncestorIds(root, deleted, 'c')!;
  expect(active.inRecycle, isFalse);
  expect(active.ancestorIds, ['a', 'b']);
  final recycled = findGroupAncestorIds(root, deleted, 'r1a1')!;
  expect(recycled.inRecycle, isTrue);
  expect(recycled.ancestorIds, ['r1', 'r1a']);
  expect(findGroupAncestorIds(root, deleted, 'a')!.ancestorIds, isEmpty);
  expect(findGroupAncestorIds(root, deleted, 'missing'), isNull);
  expect(findGroupAncestorIds(null, const [], 'a'), isNull);
}

void _testCacheHitsAndInvalidation() {
  var dfsCalls = 0;
  final cache = WorkspaceNavigationCache(
    flatten: (root, {required expanded, expandedGroupIds = const {}}) {
      dfsCalls++;
      return flattenNavigationGroups(
        root,
        expanded: expanded,
        expandedGroupIds: expandedGroupIds,
      );
    },
  );
  final open = {'work'};
  final treeAEqual = _g('root', 'Root', _constTreeA.children);
  final treeB = _g('root', 'Root', [_g('home', 'Home')]);

  List<NavGroupItem> groups(GroupNodeView? tree, {bool expanded = true}) =>
      cache.groupsFor(
        tree,
        expanded: expanded,
        expandedGroupIds: open,
        expandVersion: open.length,
      );

  final first = groups(_constTreeA);
  expect(dfsCalls, 1);
  expect(first.map((i) => i.group.id), ['work', 'ops']);
  expect(identical(groups(_constTreeA), first), isTrue);
  expect(identical(groups(treeAEqual), first), isTrue);
  expect(dfsCalls, 1);

  final collapsed = groups(_constTreeA, expanded: false);
  expect(dfsCalls, 2);
  expect(collapsed.map((i) => i.group.id), ['work']);
  expect(identical(groups(_constTreeA, expanded: false), collapsed), isTrue);
  expect(dfsCalls, 2);

  expect(groups(_constTreeA).map((i) => i.group.id), ['work', 'ops']);
  expect(dfsCalls, 3);
  expect(groups(treeB).map((i) => i.group.id), ['home']);
  expect(dfsCalls, 4);

  expect(groups(null), isEmpty);
  expect(dfsCalls, 4);
  expect(groups(_constTreeA).map((i) => i.group.id), ['work', 'ops']);
  expect(dfsCalls, 5);

  // A new expandVersion invalidates the cache for the same tree.
  open.clear();
  expect(
    cache
        .groupsFor(
          _constTreeA,
          expanded: true,
          expandedGroupIds: open,
          expandVersion: 0,
        )
        .map((i) => i.group.id),
    ['work'],
  );
  expect(dfsCalls, 6);
}

void _testBuildNavigationItems() {
  var dfsCalls = 0;
  final cache = WorkspaceNavigationCache(
    flatten: (root, {required expanded, expandedGroupIds = const {}}) {
      dfsCalls++;
      return flattenNavigationGroups(
        root,
        expanded: expanded,
        expandedGroupIds: expandedGroupIds,
      );
    },
  );
  final root = _g('root', 'Root', [
    _g('work', 'Work', [_g('ops', 'Ops')]),
  ]);
  final deleted = [
    _g('old', 'Old', [_g('older', 'Older')]),
  ];
  List<NavItem> build({
    bool rail = false,
    bool drawer = false,
    bool pointerRail = false,
    bool canWrite = true,
    bool recycleExpanded = false,
  }) => buildNavigationItems(
    rail: rail,
    drawer: drawer,
    pointerRail: pointerRail,
    hasVault: true,
    canWrite: canWrite,
    totalEntries: 7,
    rootGroup: root,
    groupCache: cache,
    recycleGroups: deleted,
    expandedGroupIds: const {'work', 'old'},
    recycleExpanded: recycleExpanded,
  );

  final sidebar = build();
  expect(dfsCalls, 1);
  expect(sidebar.whereType<NavAllItem>().single.count, 7);
  expect(sidebar.whereType<NavGroupsHeadingItem>(), hasLength(1));
  expect(sidebar.whereType<NavGroupItem>().map((g) => g.group.id), [
    'work',
    'ops',
  ]);
  expect(sidebar.whereType<NavNewGroupRowItem>().single.rootGroupId, 'root');
  final recycle = sidebar.whereType<NavRecycleItem>().single;
  expect(recycle.hasChildren, isTrue);
  expect(recycle.isExpanded, isFalse);

  final withRecycle = build(recycleExpanded: true);
  expect(withRecycle.whereType<NavRecycleItem>().single.isExpanded, isTrue);
  expect(
    withRecycle
        .whereType<NavGroupItem>()
        .where((g) => g.recycled)
        .map((g) => g.group.id),
    ['old', 'older'],
  );
  expect(withRecycle.last, isA<NavGroupItem>());

  build(canWrite: false);
  expect(dfsCalls, 1);

  final pointerRail = build(rail: true, pointerRail: true);
  expect(dfsCalls, 2);
  expect(
    pointerRail.whereType<NavPointerRailAddGroupItem>().single.rootGroupId,
    'root',
  );
  expect(
    pointerRail.whereType<NavPointerRailRecycleDividerItem>(),
    hasLength(1),
  );
  expect(pointerRail.whereType<NavGroupItem>().map((g) => g.group.id), [
    'work',
  ]);
  expect(pointerRail.whereType<NavRecycleItem>().single.hasChildren, isFalse);

  final drawer = build(drawer: true, canWrite: false, recycleExpanded: true);
  expect(dfsCalls, 2);
  expect(drawer.whereType<NavGroupItem>().map((g) => g.group.id), ['work']);
  expect(drawer.whereType<NavRecycleItem>().single.hasChildren, isFalse);
  expect(
    drawer.whereType<NavDividerItem>().where(
      (d) => d.dividerKey == const Key('workspace-drawer-generator-rule'),
    ),
    hasLength(1),
  );
}

Future<void> _testSafeModalRouteRemoval(WidgetTester t) async {
  DialogRoute<void>? activeRoute;
  var disposed = false;
  Widget host() => _DisposableRouteHost(
    onPush: (r) => activeRoute = r,
    onDisposeRoute: (r) {
      disposed = true;
      scheduleSafeRouteRemoval(r);
    },
  );

  await t.pumpWidget(MaterialApp(home: host()));
  await t.tap(find.text('Open'));
  await t.pumpAndSettle();
  expect(activeRoute!.isActive, isTrue);

  await t.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
  await t.pump();
  expect(disposed, isTrue);
  expect(t.takeException(), isNull);

  activeRoute = null;
  disposed = false;
  var mountHost = true;
  late StateSetter setHostState;
  await t.pumpWidget(
    MaterialApp(
      home: StatefulBuilder(
        builder: (_, s) {
          setHostState = s;
          return mountHost ? host() : const SizedBox.shrink();
        },
      ),
    ),
  );
  await t.tap(find.text('Open'));
  await t.pumpAndSettle();
  expect(find.text('Modal Content'), findsOneWidget);

  setHostState(() => mountHost = false);
  await t.pump();
  await t.pump();
  expect(disposed, isTrue);
  expect(activeRoute!.isActive, isFalse);
  expect(find.text('Modal Content'), findsNothing);
  expect(t.takeException(), isNull);
}

void _testFallbackVaultName() {
  expect(fallbackVaultName('  Personal  ', 'work.kdbx'), 'Personal');
  expect(fallbackVaultName(null, '  work.kdbx  '), 'work.kdbx');
  expect(fallbackVaultName('   ', 'archive.kdbx'), 'archive.kdbx');
  expect(fallbackVaultName(null, null), '未命名密码库');
  expect(fallbackVaultName(' ', '  '), '未命名密码库');
}

void _testStructureRequestsAndText() {
  final entryReq = StructureRequest.entry(StructureIntentKindView.move, 'e-42');
  expect(entryReq.intent.kind, StructureIntentKindView.move);
  expect(entryReq.intent.object?.kind, StructureObjectKindView.entry);
  expect(entryReq.intent.object?.id, 'e-42');

  final groupReq = StructureRequest.group(
    StructureIntentKindView.remove,
    'g-7',
  );
  expect(groupReq.intent.kind, StructureIntentKindView.remove);
  expect(groupReq.intent.object?.kind, StructureObjectKindView.group);
  expect(groupReq.intent.object?.id, 'g-7');

  for (final action in StructureActionView.values) {
    expect(structureSuccessText(action), isNotEmpty);
  }
}

Future<void> _testEntryStructureMenu(WidgetTester t) async {
  final requests = <StructureRequest>[];
  await t.pumpWidget(
    _wrapTheme(
      Center(
        child: EntryStructureMenu(
          entry: _entry('e-active', false, RemoveMenuKindView.moveToRecycle),
          onOpen: requests.add,
        ),
      ),
    ),
  );
  await t.tap(find.byKey(const Key('workspace-entry-actions')));
  await t.pumpAndSettle();
  final moveRow = t.widget<KMenuRow>(
    find.byKey(const Key('workspace-entry-move')),
  );
  expect(moveRow.label, '移动…');
  expect(find.text('移入回收站…'), findsOneWidget);

  await t.tap(find.byKey(const Key('workspace-entry-remove')));
  await t.pumpAndSettle();
  expect(requests.single.intent.kind, StructureIntentKindView.remove);
  expect(requests.single.intent.object?.id, 'e-active');

  requests.clear();
  await t.pumpWidget(
    _wrapTheme(
      Center(
        child: EntryStructureMenu(
          entry: _entry('e-trash', true, RemoveMenuKindView.deletePermanently),
          onOpen: requests.add,
          child: const Text('Recycled Row'),
        ),
      ),
    ),
  );
  await t.tap(
    find.text('Recycled Row'),
    kind: PointerDeviceKind.mouse,
    buttons: kSecondaryMouseButton,
  );
  await t.pumpAndSettle();
  expect(find.byKey(const Key('workspace-entry-move')), findsNothing);
  expect(find.text('永久删除…'), findsOneWidget);
  final restoreRow = t.widget<KMenuRow>(find.widgetWithText(KMenuRow, '恢复'));
  expect(restoreRow.leading, isA<GlyphIcon>());
  expect((restoreRow.leading! as GlyphIcon).glyph, Glyph.undo);
  await t.tap(find.text('恢复'));
  await t.pumpAndSettle();
  expect(requests.single.intent.kind, StructureIntentKindView.restore);
}

Future<void> _testGroupStructureMenu(WidgetTester t) async {
  final requests = <StructureRequest>[];
  await t.pumpWidget(
    _wrapTheme(
      Center(
        child: GroupStructureMenu(
          group: 'g-work',
          name: 'Work',
          recycled: false,
          removeMenu: RemoveMenuKindView.moveToRecycle,
          onOpen: requests.add,
        ),
      ),
    ),
  );
  await t.tap(find.byKey(const Key('workspace-group-actions')));
  await t.pumpAndSettle();
  for (final label in const ['新建子分组…', '重命名…', '移动…', '移入回收站…']) {
    expect(find.text(label), findsOneWidget);
  }
  expect(find.byKey(const Key('workspace-structure-undo')), findsNothing);
  expect(find.byKey(const Key('workspace-structure-redo')), findsNothing);
  expect(find.byType(Divider), findsNothing);

  final renameRow = t.widget<KMenuRow>(find.widgetWithText(KMenuRow, '重命名…'));
  expect(renameRow.reserveLeading, isTrue);
  expect(
    t.getTopLeft(find.text('重命名…')).dx,
    t.getTopLeft(find.text('新建子分组…')).dx,
  );

  await t.tap(find.text('重命名…'));
  await t.pumpAndSettle();
  expect(requests.single.intent.kind, StructureIntentKindView.renameGroup);
  expect(requests.single.intent.group, 'g-work');
  expect(requests.single.nameTitle, '重命名分组');
  expect(requests.single.initialName, 'Work');

  requests.clear();
  await t.pumpWidget(
    _wrapTheme(
      Center(
        child: GroupStructureMenu(
          group: 'g-trash',
          name: 'Old',
          recycled: true,
          removeMenu: RemoveMenuKindView.deletePermanently,
          onOpen: requests.add,
        ),
      ),
    ),
  );
  await t.tap(find.byKey(const Key('workspace-group-actions')));
  await t.pumpAndSettle();
  final groupRestore = t.widget<KMenuRow>(find.widgetWithText(KMenuRow, '恢复'));
  expect(groupRestore.leading, isA<GlyphIcon>());
  expect((groupRestore.leading! as GlyphIcon).glyph, Glyph.undo);
  expect(find.text('永久删除…'), findsOneWidget);
  await t.tap(find.text('恢复'));
  await t.pumpAndSettle();
  expect(requests.single.intent.kind, StructureIntentKindView.restore);
}

Future<void> _testWorkspaceTagSheet(WidgetTester t) async {
  final picked = <BrowseScopeView>[];
  await t.pumpWidget(
    _wrapTheme(
      WorkspaceTagSheet(
        tags: const ['Work', 'Bank'],
        scope: const BrowseScopeView(kind: ScopeKindView.tag, value: 'Work'),
        onClose: () {},
        onPick: picked.add,
      ),
    ),
  );
  await t.pumpAndSettle();
  expect(find.byKey(const Key('workspace-tag-Work')), findsOneWidget);
  await t.tap(find.byKey(const Key('workspace-tag-Bank')));
  expect(
    picked.single,
    const BrowseScopeView(kind: ScopeKindView.tag, value: 'Bank'),
  );
  await t.tap(find.text('清除标签筛选'));
  expect(picked.last, const BrowseScopeView(kind: ScopeKindView.all));
}

class _DisposableRouteHost extends StatefulWidget {
  const _DisposableRouteHost({
    required this.onPush,
    required this.onDisposeRoute,
  });
  final ValueChanged<DialogRoute<void>> onPush;
  final ValueChanged<DialogRoute<void>?> onDisposeRoute;

  @override
  State<_DisposableRouteHost> createState() => _DisposableRouteHostState();
}

class _DisposableRouteHostState extends State<_DisposableRouteHost> {
  DialogRoute<void>? _route;

  @override
  void dispose() {
    final route = _route;
    _route = null;
    widget.onDisposeRoute(route);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: () {
      final route = DialogRoute<void>(
        context: context,
        builder: (_) => const Center(child: Text('Modal Content')),
      );
      widget.onPush(_route = route);
      Navigator.of(context).push(route);
    },
    child: const Text('Open'),
  );
}

class _StructureTaskMockApi extends Fake implements RustLibApi {
  StructurePreviewView? previewReply;
  StructureDestinationPageView? destinationReply;
  Object? nextCommitError;
  CommandResultView? nextCommitReply;
  int commitCalls = 0;
  final cancelledPreviews = <BigInt>[];

  @override
  StructurePreviewView crateApiWorkspaceStructureWorkspacePreviewStructure({
    required String session,
    required StructureIntentView intent,
  }) => previewReply!;

  @override
  StructureDestinationPageView
  crateApiWorkspaceStructureWorkspaceStructureDestinations({
    required String session,
    required BigInt reference,
    String? parent,
  }) => destinationReply!;

  @override
  void crateApiWorkspaceStructureWorkspaceCancelStructurePreview({
    required String session,
    required BigInt reference,
  }) => cancelledPreviews.add(reference);

  @override
  Future<CommandResultView> crateApiWorkspaceSaveWorkspaceCommitStructure({
    required String session,
    required BigInt reference,
    required StructureDecisionView decision,
  }) async {
    commitCalls++;
    if (nextCommitError case final error?) {
      nextCommitError = null;
      throw error;
    }
    return nextCommitReply ??
        CommandResultView(
          stateSeq: BigInt.zero,
          changed: true,
          events: [
            EventView.save(
              event: SaveEventView.structureSaved(
                reference: reference,
                action: StructureActionView.trash,
              ),
            ),
          ],
        );
  }

  @override
  bool crateApiWorkspaceSaveDraftSaveIssueRetryable({
    required DraftSaveIssueView issue,
  }) => switch (issue) {
    DraftSaveIssueView.writeFailed ||
    DraftSaveIssueView.readFailed ||
    DraftSaveIssueView.readbackUnavailable => true,
    _ => false,
  };

  @override
  bool crateApiWorkspaceSaveDraftSaveIssueBlocksSave({
    required DraftSaveIssueView issue,
  }) =>
      issue == DraftSaveIssueView.externalModification ||
      issue == DraftSaveIssueView.conflict ||
      issue == DraftSaveIssueView.outcomeUncertain;
}

EffectHost _makeStructureTestHost(WidgetTester t) {
  const eventChannel = EventChannel('keeva/ui/events');
  const methodChannel = MethodChannel('keeva/ui');
  final messenger = t.binding.defaultBinaryMessenger;
  messenger.setMockStreamHandler(
    eventChannel,
    MockStreamHandler.inline(onListen: (_, _) {}),
  );
  messenger.setMockMethodCallHandler(methodChannel, (_) async => null);
  addTearDown(() {
    messenger.setMockStreamHandler(eventChannel, null);
    messenger.setMockMethodCallHandler(methodChannel, null);
  });
  return EffectHost(const PlatformChannel(), observeSystemEvents: false);
}

Future<void> _testStructureStatusDialogSubmitErrors(WidgetTester t) async {
  final api = _StructureTaskMockApi();
  RustLib.initMock(api: api);
  addTearDown(RustLib.dispose);
  final host = _makeStructureTestHost(t);
  addTearDown(host.dispose);

  Future<void> runCase(Object error, {required bool expectRetry}) async {
    api.cancelledPreviews.clear();
    api.commitCalls = 0;
    api.previewReply = StructurePreviewView(
      reference: BigInt.from(41),
      action: StructureActionView.trash,
      needsConfirmation: true,
      destination: StructureDestinationKindView.none,
      name: 'Synthetic Entry',
    );
    api.nextCommitError = error;
    var closed = false;
    var saved = false;

    await t.pumpWidget(
      _wrapTheme(
        StatefulBuilder(
          builder: (_, setState) => closed || saved
              ? const SizedBox.shrink()
              : WorkspaceStructureTask(
                  key: ValueKey(error),
                  request: StructureRequest.entry(
                    StructureIntentKindView.remove,
                    'e-1',
                  ),
                  session: 's1',
                  compact: false,
                  host: host,
                  onClose: () => setState(() => closed = true),
                  onSaved: (_, _) => setState(() => saved = true),
                ),
        ),
      ),
    );
    await t.pumpAndSettle();

    await t.tap(find.widgetWithText(KButton, '移入回收站'));
    await t.pumpAndSettle();

    expect(find.text(workspaceOperationErrorText(error)!), findsOneWidget);
    expect(
      find.byKey(const Key('workspace-structure-saving-spinner')),
      findsNothing,
    );
    expect(
      find.widgetWithText(KButton, '重试保存'),
      expectRetry ? findsOneWidget : findsNothing,
    );

    if (expectRetry) {
      api.nextCommitError = null;
      await t.tap(find.widgetWithText(KButton, '重试保存'));
      await t.pumpAndSettle();
      expect(api.commitCalls, 2);
      expect(saved, isTrue);
    } else {
      await t.tap(find.byKey(const Key('workspace-structure-cancel')));
      await t.pumpAndSettle();
      expect(closed, isTrue);
      expect(api.cancelledPreviews, [BigInt.from(41)]);
    }
  }

  await runCase(OpenErrorView.staleSession, expectRetry: false);
  await runCase(StateError('unexpected structure error'), expectRetry: false);
  await runCase(DraftSaveIssueView.outcomeUncertain, expectRetry: false);
  await runCase(DraftSaveIssueView.writeFailed, expectRetry: true);
}

Future<void> _testStructureDestinationPickerSubmitErrors(WidgetTester t) async {
  final api = _StructureTaskMockApi();
  RustLib.initMock(api: api);
  addTearDown(RustLib.dispose);
  final host = _makeStructureTestHost(t);
  addTearDown(host.dispose);

  Future<void> runPickerCase(
    Object error, {
    required bool expectSelectEnabled,
  }) async {
    api.cancelledPreviews.clear();
    api.previewReply = StructurePreviewView(
      reference: BigInt.from(52),
      action: StructureActionView.move,
      needsConfirmation: false,
      destination: StructureDestinationKindView.choose,
    );
    api.destinationReply = const StructureDestinationPageView(
      current: StructureDestinationChoiceView(
        id: 'work',
        name: '工作',
        isRoot: false,
        canSelect: true,
        hasChildren: true,
      ),
      children: [
        StructureDestinationChoiceView(
          id: 'ops',
          name: '运维',
          isRoot: false,
          canSelect: true,
          hasChildren: false,
        ),
      ],
    );
    api.nextCommitError = error;
    var closed = false;

    await t.pumpWidget(
      _wrapTheme(
        WorkspaceStructureTask(
          key: UniqueKey(),
          request: StructureRequest.entry(StructureIntentKindView.move, 'e-1'),
          session: 's1',
          compact: false,
          host: host,
          onClose: () => closed = true,
          onSaved: (_, _) {},
        ),
      ),
    );
    await t.pumpAndSettle();

    await t.tap(find.byKey(const Key('workspace-structure-select')));
    await t.pumpAndSettle();

    expect(find.text(workspaceOperationErrorText(error)!), findsOneWidget);
    final select = t.widget<KButton>(
      find.byKey(const Key('workspace-structure-select')),
    );
    expect(select.busy, isFalse);
    expect(select.onPressed, expectSelectEnabled ? isNotNull : isNull);

    await t.tap(find.byKey(const Key('workspace-structure-cancel')));
    await t.pumpAndSettle();
    expect(closed, isTrue);
  }

  await runPickerCase(OpenErrorView.io, expectSelectEnabled: false);
  await runPickerCase(
    StateError('unexpected picker save'),
    expectSelectEnabled: false,
  );
  await runPickerCase(
    DraftSaveIssueView.outcomeUncertain,
    expectSelectEnabled: false,
  );
  await runPickerCase(
    DraftSaveIssueView.writeFailed,
    expectSelectEnabled: true,
  );
}
