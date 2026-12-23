import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../host/effect_host.dart';
import '../src/rust/api/access.dart';
import '../src/rust/api/workspace.dart';
import '../theme/theme.dart';
import '../ui/ui.dart';
import 'workspace_controller.dart';
import 'workspace_draft_editor.dart';
import 'workspace_list.dart';
import 'workspace_models.dart';
import 'workspace_navigation.dart';
import 'workspace_reader.dart';

Widget buildWorkspaceNavigationPane({
  required WorkspaceController controller,
  required GlobalKey<ScaffoldState> scaffoldKey,
  required VaultSummary? target,
  required VoidCallback onLock,
  required VoidCallback? onSettings,
  required bool rail,
  required bool drawer,
}) {
  final start = controller.start;
  final results = controller.results;
  return WorkspaceNavigationPane(
    model: WorkspaceNavigationModel(
      scope: controller.scope,
      rail: rail,
      drawer: drawer,
      canWrite: controller.canWrite,
      hasVault: start != null,
      target: target,
      rootGroup: start?.groups,
      recycleGroups: start?.recycleGroups ?? const [],
      tags: start?.tags ?? const [],
      writeRestriction: start?.writeRestriction,
      totalEntries: results?.totalEntries ?? start?.totalEntries,
      totpEntries: results?.totpEntries ?? start?.totpEntries,
    ),
    controls: WorkspaceNavigationControls(
      generatorFocus: controller.generatorFocus,
    ),
    actions: WorkspaceNavigationActions(
      onNavigateScope: (scope) => unawaited(controller.navigate(scope)),
      onOpenTagSheet: () => unawaited(controller.openTagSheet()),
      onOpenGenerator: () => unawaited(controller.openGenerator()),
      onOpenStructure: (request) =>
          unawaited(controller.openStructure(request)),
      onLock: onLock,
      onVaultInfoVisibilityChanged: controller.vaultInfoVisibilityChanged,
      onOpenSettings: onSettings == null
          ? null
          : () {
              if (drawer) scaffoldKey.currentState?.closeDrawer();
              onSettings();
            },
    ),
  );
}

Widget buildWorkspaceListPane({
  required WorkspaceController controller,
  required GlobalKey<ScaffoldState> scaffoldKey,
  required bool compact,
  required bool single,
  required bool rail,
}) => WorkspaceEntryList(
  model: WorkspaceListModel(
    session: controller.activeSession,
    scope: controller.scope,
    order: controller.order,
    descending: controller.descending,
    canWrite: controller.canWrite,
    canAscend: controller.canAscend,
    inRecycle: controller.inRecycle,
    compact: compact,
    single: single,
    rail: rail,
    page: controller.results,
    error: controller.error,
    selectedEntryId: controller.selected?.id,
    savedEntryId: controller.savedEntryId,
    query: controller.searchController.text,
    undoState: controller.currentUndoState(),
    refreshToken: controller.readerRefresh,
    offlineCache:
        controller.start?.writeRestriction == WriteRestrictionView.offlineCache,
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
    onOpenDrawer: () => scaffoldKey.currentState?.openDrawer(),
    onToggleRail: () => controller.toggleRail(rail),
    onBack: () => controller.back(
      isDrawerOpen: scaffoldKey.currentState?.isDrawerOpen ?? false,
    ),
    onQueryChanged: controller.queryChanged,
    onClearQuery: () => unawaited(controller.clearQuery()),
    onSortChanged: (order) => unawaited(controller.sort(order)),
    onSelectEntry: (entry) => unawaited(controller.select(entry)),
    onNavigateScope: (scope, {drill = false}) =>
        unawaited(controller.navigate(scope, drill: drill)),
    onBeginNewEntry: () => unawaited(controller.beginDraft()),
    onBeginNewTotp: () => unawaited(controller.beginTotpAdd()),
    onCopyTotp: controller.copyTotp,
    onOpenStructure: (request) => unawaited(controller.openStructure(request)),
    onSubmitUndo: (reference, direction) =>
        unawaited(controller.submitUndo(reference, direction)),
    onRetry: controller.retry,
    onReloadLatest: () => unawaited(controller.reloadLatest()),
  ),
);

Widget _buildStageContent({
  required WorkspaceController controller,
  required GlobalKey<ScaffoldState> scaffoldKey,
  required GlobalKey<WorkspaceDraftEditorState> editorKey,
  required EffectHost host,
  required VoidCallback? onEditMenuChanged,
  required bool compact,
  required bool single,
}) {
  final draft = controller.draft;
  final selected = controller.selected;
  if (draft != null) {
    return WorkspaceDraftEditor(
      key: editorKey,
      session: controller.activeSession!,
      host: host,
      draft: draft,
      tags: controller.tags,
      entry: selected?.id == draft.entryId ? selected : null,
      compact: compact,
      single: single,
      onClose: controller.closeDraft,
      onSave: (d) => controller.saveDraft(d, single: single),
      saveBlock: controller.saveBlock,
      onReloadLatest: () => unawaited(controller.reloadLatest()),
      onOpenGenerator: controller.openDraftGenerator,
      onHistoryChanged: onEditMenuChanged,
      autofocusTitleWhenEmpty: controller.autofocusDraftTitle,
    );
  }
  if (selected == null || controller.error != null) {
    return const WorkspaceEmptyReader();
  }
  return WorkspaceReader(
    key: ValueKey((selected.id, controller.readerRefresh)),
    session: controller.activeSession!,
    entry: selected,
    host: host,
    favorite: controller.selectionFavorite,
    hideRevealed: controller.hasPanel,
    onMedia: controller.openReaderMedia,
    onFavorite:
        controller.scope.kind == ScopeKindView.totp && !controller.canWrite
        ? null
        : () => unawaited(controller.favorite(selected)),
    onBack: single
        ? () => controller.back(
            isDrawerOpen: scaffoldKey.currentState?.isDrawerOpen ?? false,
          )
        : null,
    onEdit: controller.canWrite && !selected.recycled
        ? () => unawaited(controller.beginDraft(entryId: selected.id))
        : null,
    onStructure: controller.canWrite
        ? (request) => unawaited(controller.openStructure(request))
        : null,
    editFocus: controller.editEntryFocus,
  );
}

Widget _buildListContainer({
  required KUi ui,
  required WorkspaceController controller,
  required GlobalKey<ScaffoldState> scaffoldKey,
  required double width,
  required bool compact,
  required bool single,
}) => RepaintBoundary(
  child: KGlassSurface.workspaceList(
    ui,
    child: ListenableBuilder(
      listenable: controller.listListenable,
      builder: (context, _) => buildWorkspaceListPane(
        controller: controller,
        scaffoldKey: scaffoldKey,
        compact: compact,
        single: single,
        rail: controller.isRailForWidth(width),
      ),
    ),
  ),
);

Widget _buildStageContainer({
  required KUi ui,
  required TextDirection direction,
  required WorkspaceController controller,
  required GlobalKey<ScaffoldState> scaffoldKey,
  required GlobalKey<WorkspaceDraftEditorState> editorKey,
  required EffectHost host,
  required VoidCallback? onEditMenuChanged,
  required bool compact,
  required bool single,
}) => RepaintBoundary(
  child: KGlassSurface.workspaceStage(
    ui,
    child: KWindowChrome.consume(
      left: !compact && direction == TextDirection.ltr,
      right: !compact && direction == TextDirection.rtl,
      child: ListenableBuilder(
        listenable: controller.stageListenable,
        builder: (context, _) => _buildStageContent(
          controller: controller,
          scaffoldKey: scaffoldKey,
          editorKey: editorKey,
          host: host,
          onEditMenuChanged: onEditMenuChanged,
          compact: compact,
          single: single,
        ),
      ),
    ),
  ),
);

Widget _buildCompactDrawer({
  required WorkspaceController controller,
  required GlobalKey<ScaffoldState> scaffoldKey,
  required VaultSummary? target,
  required VoidCallback onLock,
  required VoidCallback? onSettings,
  required KUi ui,
  required double width,
}) => Drawer(
  width: (width - ui.metrics.target).clamp(0, KLayout.entryList),
  backgroundColor: ui.liquid ? Colors.transparent : ui.colors.container,
  elevation: 0,
  shadowColor: Colors.transparent,
  surfaceTintColor: Colors.transparent,
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadiusDirectional.horizontal(
      end: Radius.circular(KRadius.dialog),
    ),
  ),
  clipBehavior: Clip.antiAlias,
  semanticLabel: '导航菜单',
  child: ListenableBuilder(
    listenable: controller.navigationListenable,
    builder: (context, _) => buildWorkspaceNavigationPane(
      controller: controller,
      scaffoldKey: scaffoldKey,
      target: target,
      onLock: onLock,
      onSettings: onSettings,
      rail: false,
      drawer: true,
    ),
  ),
);

Widget _buildDesktopNavigation({
  required GlobalKey<ScaffoldState> scaffoldKey,
  required WorkspaceController controller,
  required VaultSummary? target,
  required VoidCallback onLock,
  required VoidCallback? onSettings,
  required double width,
}) => ListenableBuilder(
  listenable: controller.navigationListenable,
  builder: (context, _) {
    final rail = controller.isRailForWidth(width);
    return RepaintBoundary(
      child: SizedBox(
        width: rail ? KLayout.rail : KLayout.sidebar,
        child: buildWorkspaceNavigationPane(
          controller: controller,
          scaffoldKey: scaffoldKey,
          target: target,
          onLock: onLock,
          onSettings: onSettings,
          rail: rail,
          drawer: false,
        ),
      ),
    );
  },
);

Widget _buildSingleStageSwitcher({
  required TextDirection direction,
  required GlobalKey<ScaffoldState> scaffoldKey,
  required GlobalKey<WorkspaceDraftEditorState> editorKey,
  required WorkspaceController controller,
  required EffectHost host,
  required VoidCallback? onEditMenuChanged,
  required KUi ui,
  required double width,
  required bool compact,
}) => ListenableBuilder(
  listenable: controller.singleStageActiveListenable,
  builder: (context, _) {
    final stageActive = controller.draft != null || controller.showDetail;
    return stageActive
        ? _buildStageContainer(
            ui: ui,
            direction: direction,
            controller: controller,
            scaffoldKey: scaffoldKey,
            editorKey: editorKey,
            host: host,
            onEditMenuChanged: onEditMenuChanged,
            compact: compact,
            single: true,
          )
        : _buildListContainer(
            ui: ui,
            controller: controller,
            scaffoldKey: scaffoldKey,
            width: width,
            compact: compact,
            single: true,
          );
  },
);

Widget _buildScaffoldBody({
  required TextDirection direction,
  required GlobalKey<ScaffoldState> scaffoldKey,
  required GlobalKey<WorkspaceDraftEditorState> editorKey,
  required WorkspaceController controller,
  required EffectHost host,
  required VaultSummary? target,
  required VoidCallback onLock,
  required VoidCallback? onSettings,
  required VoidCallback? onEditMenuChanged,
  required KUi ui,
  required Widget paneDivider,
  required double width,
  required bool compact,
  required bool single,
}) => Row(
  crossAxisAlignment: CrossAxisAlignment.stretch,
  children: [
    if (!compact) ...[
      _buildDesktopNavigation(
        scaffoldKey: scaffoldKey,
        controller: controller,
        target: target,
        onLock: onLock,
        onSettings: onSettings,
        width: width,
      ),
      paneDivider,
    ],
    if (single)
      Expanded(
        child: _buildSingleStageSwitcher(
          direction: direction,
          scaffoldKey: scaffoldKey,
          editorKey: editorKey,
          controller: controller,
          host: host,
          onEditMenuChanged: onEditMenuChanged,
          ui: ui,
          width: width,
          compact: compact,
        ),
      )
    else ...[
      SizedBox(
        width: KLayout.entryList,
        child: _buildListContainer(
          ui: ui,
          controller: controller,
          scaffoldKey: scaffoldKey,
          width: width,
          compact: compact,
          single: false,
        ),
      ),
      paneDivider,
      Expanded(
        child: _buildStageContainer(
          ui: ui,
          direction: direction,
          controller: controller,
          scaffoldKey: scaffoldKey,
          editorKey: editorKey,
          host: host,
          onEditMenuChanged: onEditMenuChanged,
          compact: compact,
          single: false,
        ),
      ),
    ],
  ],
);

Widget buildWorkspaceScaffold({
  required BuildContext context,
  required GlobalKey<ScaffoldState> scaffoldKey,
  required GlobalKey<WorkspaceDraftEditorState> editorKey,
  required WorkspaceController controller,
  required EffectHost host,
  required VaultSummary? target,
  required VoidCallback onLock,
  required VoidCallback? onSettings,
  required VoidCallback? onEditMenuChanged,
  required KUi ui,
  required double width,
  required bool compact,
  required bool single,
}) {
  final direction = Directionality.of(context);
  final paneDivider = VerticalDivider(
    width: KStroke.border,
    thickness: KStroke.border,
    color: ui.liquid ? ui.workspaceRim : ui.colors.outline,
  );
  return Scaffold(
    key: scaffoldKey,
    backgroundColor: ui.liquid ? Colors.transparent : ui.colors.surface,
    drawerScrimColor: ui.colors.scrim,
    onDrawerChanged: (opened) {
      if (!opened) controller.dismissVaultInfo();
    },
    drawer: compact
        ? _buildCompactDrawer(
            controller: controller,
            scaffoldKey: scaffoldKey,
            target: target,
            onLock: onLock,
            onSettings: onSettings,
            ui: ui,
            width: width,
          )
        : null,
    body: _buildScaffoldBody(
      direction: direction,
      scaffoldKey: scaffoldKey,
      editorKey: editorKey,
      controller: controller,
      host: host,
      target: target,
      onLock: onLock,
      onSettings: onSettings,
      onEditMenuChanged: onEditMenuChanged,
      ui: ui,
      paneDivider: paneDivider,
      width: width,
      compact: compact,
      single: single,
    ),
  );
}
