import 'package:material_ui/material_ui.dart';

import '../host/effect_host.dart';
import '../src/rust/api/session_views.dart';
import '../src/rust/api/workspace.dart';
import '../src/rust/api/workspace_draft.dart';
import '../src/rust/api/workspace_save.dart';
import '../src/rust/api/workspace_structure.dart';
import '../theme/theme.dart';
import 'workspace_controller_panes.dart';
import 'workspace_text_layout.dart';

class WorkspaceControllerStore {
  WorkspaceControllerStore({
    required this.host,
    required this.onNotify,
    this.onToast,
    this.onActionToast,
    this.onEditMenuChanged,
    this.onCloseDrawer,
    this.onOpenDrawer,
    this.onHistorySettingsChanged,
    this.onConfirmLeaveDraft,
    this.isDraftDirty,
  });

  final EffectHost host;
  final VoidCallback onNotify;
  final void Function(String message, {bool isError})? onToast;
  final void Function(
    String message, {
    bool isError,
    String? actionLabel,
    VoidCallback? onAction,
  })?
  onActionToast;
  final VoidCallback? onEditMenuChanged;
  final VoidCallback? onCloseDrawer;
  final VoidCallback? onOpenDrawer;
  final VoidCallback? onHistorySettingsChanged;
  final Future<bool> Function()? onConfirmLeaveDraft;
  final bool Function()? isDraftDirty;

  final TextEditingController searchController = TextEditingController();
  final FocusNode searchFocus = FocusNode();
  final FocusNode drawerFocus = FocusNode();
  final FocusNode generatorFocus = FocusNode();
  final FocusNode newEntryFocus = FocusNode();
  final FocusNode editEntryFocus = FocusNode();
  final ScrollController listScrollController = ScrollController();
  final GlobalKey savedEntryKey = GlobalKey();
  final WorkspaceTextLayoutCache textLayoutCache = WorkspaceTextLayoutCache();

  WorkspaceStartView? start;
  BrowsePageView? results;
  BrowseEntryView? selected;
  OpenErrorView? error;
  BrowseScopeView scope = const BrowseScopeView(kind: ScopeKindView.all);
  BrowseOrderView order = BrowseOrderView.title;
  bool descending = false;
  bool showDetail = false;
  bool selectionFavorite = false;
  bool? railOverride;
  SaveBlockKindView? saveBlock;
  bool undoBusy = false;
  bool reloading = false;
  StructureUndoDirectionView? undoDirection;
  Object readerRefresh = Object();
  String? savedEntryId;
  DraftView? draft;
  bool autofocusDraftTitle = false;
  bool disposed = false;

  String? get activeSession => start?.session;
  String? get activeGroupId =>
      scope.kind == ScopeKindView.group ? scope.value : null;
  List<String> get tags => start?.tags ?? const [];
  bool get canWrite => start != null && start!.writeRestriction == null;
  bool get inRecycle =>
      results?.inRecycle ?? scope.kind == ScopeKindView.recycle;
  bool isRailForWidth(double width) =>
      railOverride ?? width < KBreakpoint.large;

  WorkspacePaneSnapshot toPaneSnapshot({
    required bool tagSheet,
    required bool generatorOpen,
    required bool totpSetupOpen,
    required Object? readerMedia,
    required Object? structureRequest,
    required StructureUndoStateView? undoState,
    required bool canAscend,
  }) => WorkspacePaneSnapshot(
    start: start,
    results: results,
    selected: selected,
    error: error,
    scope: scope,
    order: order,
    descending: descending,
    showDetail: showDetail,
    selectionFavorite: selectionFavorite,
    railOverride: railOverride,
    tagSheet: tagSheet,
    generatorOpen: generatorOpen,
    totpSetupOpen: totpSetupOpen,
    readerMedia: readerMedia,
    structureRequest: structureRequest,
    saveBlock: saveBlock,
    undoState: undoState,
    undoBusy: undoBusy,
    undoDirection: undoDirection,
    readerRefresh: readerRefresh,
    savedEntryId: savedEntryId,
    draft: draft,
    canAscend: canAscend,
    inRecycle: inRecycle,
    reloading: reloading,
  );

  void dispose() {
    disposed = true;
    textLayoutCache.clear();
    searchFocus.dispose();
    drawerFocus.dispose();
    generatorFocus.dispose();
    newEntryFocus.dispose();
    editEntryFocus.dispose();
    searchController.dispose();
    listScrollController.dispose();
  }
}
