part of 'app_shell.dart';

class Workspace extends StatefulWidget {
  const Workspace({
    super.key,
    required this.host,
    required this.onLock,
    this.target,
    this.onSettings,
    this.menuSelections,
    this.onEditMenuChanged,
  });

  final EffectHost host;
  final VoidCallback onLock;
  final VaultSummary? target;
  final VoidCallback? onSettings;
  final Stream<String>? menuSelections;
  final VoidCallback? onEditMenuChanged;

  @override
  State<Workspace> createState() => _WorkspaceState();
}

typedef _ListLocation = ({BrowseScopeView scope, int page, double offset});

class _WorkspaceState extends State<Workspace> {
  final _scaffold = GlobalKey<ScaffoldState>();
  final _workspaceInfo = OverlayPortalController();
  final _workspaceInfoFocus = FocusNode();
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  final _drawerFocus = FocusNode();
  final _generatorFocus = FocusNode();
  final _listScroll = ScrollController();
  final _history = <_ListLocation>[];
  WorkspaceStartView? _start;
  BrowsePageView? _results;
  BrowseEntryView? _selected;
  OpenErrorView? _error;
  BrowseScopeView _scope = const BrowseScopeView(kind: ScopeKindView.all);
  BrowseOrderView _order = BrowseOrderView.title;
  bool _descending = false;
  bool _showDetail = false;
  bool _selectionFavorite = false;
  bool get _inRecycle =>
      _results?.inRecycle ?? _scope.kind == ScopeKindView.recycle;
  bool? _railOverride;
  bool _tagSheet = false;
  bool _generatorOpen = false;
  final _historyPanelKey = GlobalKey<_WorkspaceHistoryPanelState>();
  _ReaderMediaRequest? _readerMedia;
  bool get _hasPanel =>
      _tagSheet ||
      _generatorOpen ||
      _readerMedia != null ||
      _structureRequest != null ||
      _librarySettings != null;
  final _structureKey = GlobalKey<_WorkspaceStructureTaskState>();
  _StructureRequest? _structureRequest;
  FocusNode? _structureOrigin;
  final _librarySettingsKey = GlobalKey<_LibrarySettingsPanelState>();
  LibrarySettingsView? _librarySettings;
  FocusNode? _librarySettingsOrigin;
  BigInt? _librarySettingsReadback;
  BigInt? _credentialReadback;
  StreamSubscription<String>? _menus;
  late final StreamSubscription<void> _saveBlockUpdates;
  SaveBlockKindView? _saveBlock;
  bool _undoBusy = false;
  Object _readerRefresh = Object();
  final _editorKey = GlobalKey<_WorkspaceDraftEditorState>();
  final _newEntryFocus = FocusNode();
  final _editEntryFocus = FocusNode();
  final _savedEntryKey = GlobalKey();
  String? _savedEntryId;
  FocusNode? _draftGeneratorOrigin;
  DraftView? _draft;
  bool get _canWrite => _start != null && _start!.writeRestriction == null;
  Timer? _debounce;
  int _page = 0;
  double _offset = 0;

  @override
  void initState() {
    super.initState();
    _initialize();
    _saveBlock = saveBlockKind();
    _saveBlockUpdates = widget.host.changes.listen((_) {
      if (!mounted) return;
      final block = saveBlockKind();
      if (block != _saveBlock) setState(() => _saveBlock = block);
    });
    _menus = widget.menuSelections?.listen((item) {
      if (mounted && item == 'librarySettings') _openLibrarySettings();
    });
  }

  void _initialize() {
    try {
      final start = workspaceStart(navigationDepth: 3);
      _start = start;
      _scope = start.scope;
      _read();
      if (_canWrite) {
        try {
          _draft = workspaceResumeDraft(session: start.session);
          final entryId = _draft?.entryId;
          if (entryId != null) {
            _selected = _results?.entries
                .where((row) => row.id == entryId)
                .firstOrNull;
            _selectionFavorite = _selected?.favorite ?? false;
            _showDetail = _selected != null;
          }
        } on DraftIssueView {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) showToast(context, '无法恢复草稿');
          });
        }
      }
    } on OpenErrorView catch (error) {
      _error = error;
    }
  }

  void _read({String? focusedEntry}) {
    final start = _start;
    if (start == null) return;
    try {
      final selectedId = focusedEntry ?? _selected?.id;
      BrowsePageView browse(int page) => workspaceBrowse(
        session: start.session,
        scope: _scope,
        query: _search.text,
        order: _order,
        descending: _descending,
        page: page,
        selectedId: selectedId,
      );
      var result = browse(_page);
      final selectedPage = result.selectedPage;
      if (focusedEntry != null &&
          selectedPage != null &&
          selectedPage != result.page) {
        result = browse(selectedPage);
      }
      _results = result;
      _page = result.page;
      _error = null;
      if (!result.selectedMatches) {
        _selected = null;
        _showDetail = false;
      } else {
        final selected = result.entries
            .where((e) => e.id == selectedId)
            .firstOrNull;
        if (selected != null) {
          _selected = selected;
          _selectionFavorite = selected.favorite;
        }
      }
    } on OpenErrorView catch (error) {
      _error = error;
      _results = null;
      if (error == OpenErrorView.staleSession) _selected = null;
      _showDetail = false;
    }
  }

  void _retry() => setState(_start == null ? _initialize : _read);

  void _scrollTo(double offset) {
    _offset = offset;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _listScroll.hasClients) {
        final position = _listScroll.position;
        position.jumpTo(_offset.clamp(0, position.maxScrollExtent));
      }
    });
  }

  void _revealSavedEntry(String entry) {
    void reveal(Duration _) {
      if (!mounted ||
          _savedEntryId != entry ||
          _selected?.id != entry ||
          !_listScroll.hasClients) {
        return;
      }
      final target = _savedEntryKey.currentContext;
      if (target != null) {
        unawaited(Scrollable.ensureVisible(target, alignment: .5));
        return;
      }
      final position = _listScroll.position;
      final offset = (position.pixels + position.viewportDimension / 2).clamp(
        0.0,
        position.maxScrollExtent,
      );
      if (offset <= position.pixels) return;
      position.jumpTo(offset);
      WidgetsBinding.instance.addPostFrameCallback(reveal);
    }

    WidgetsBinding.instance.addPostFrameCallback(reveal);
  }

  void _navigate(
    BrowseScopeView scope, {
    bool drill = false,
    _ListLocation? restoring,
  }) {
    _scaffold.currentState?.closeDrawer();
    _searchFocus.unfocus();
    _debounce?.cancel();
    if (scope == _scope && restoring == null) {
      setState(_read);
      return;
    }
    if (scope.kind == ScopeKindView.recycle || _inRecycle) _search.clear();
    if (restoring == null) {
      if (drill) {
        _history.add((
          scope: _scope,
          page: _page,
          offset: _listScroll.hasClients ? _listScroll.offset : _offset,
        ));
      } else {
        _history.clear();
      }
    }
    setState(() {
      _scope = scope;
      _page = restoring?.page ?? 0;
      _showDetail = false;
      _read();
    });
    if (_error == null) {
      try {
        workspaceRemember(session: _start!.session, scope: scope);
      } on OpenErrorView {
        showToast(context, '浏览位置未能保存');
      }
    }
    _scrollTo(restoring?.offset ?? 0);
  }

  bool get _canAscend =>
      _history.isNotEmpty || _scope.kind == ScopeKindView.group;

  void _back() {
    if (_scaffold.currentState?.isDrawerOpen ?? false) {
      _scaffold.currentState?.closeDrawer();
      return;
    }
    if (_showDetail) {
      setState(() {
        _showDetail = false;
        _selected = null;
      });
      _scrollTo(_offset);
      return;
    }
    _ascend();
  }

  void _ascend() {
    if (_history.isNotEmpty) {
      final last = _history.removeLast();
      _navigate(last.scope, restoring: last);
      return;
    }
    final parent =
        _results?.parentScope ?? const BrowseScopeView(kind: ScopeKindView.all);
    _navigate(parent);
  }

  void _queryChanged(String query) {
    _debounce?.cancel();
    setState(() {});
    void update() {
      if (!mounted) return;
      setState(() {
        _page = 0;
        _read();
      });
      _scrollTo(0);
    }

    if (query.isEmpty) {
      update();
    } else {
      _debounce = Timer(KDurations.searchDebounce, update);
    }
  }

  void _select(BrowseEntryView entry) {
    _searchFocus.unfocus();
    if (_listScroll.hasClients) _offset = _listScroll.offset;
    setState(() {
      _selected = entry;
      _selectionFavorite = entry.favorite;
      _showDetail = true;
    });
  }

  void _favorite(BrowseEntryView entry) {
    try {
      workspaceFavorite(
        session: _start!.session,
        id: entry.id,
        favorite: !_selectionFavorite,
      );
      setState(() {
        _selectionFavorite = !_selectionFavorite;
        _read();
      });
    } on OpenErrorView catch (error) {
      showToast(context, errorText(error));
    }
  }

  void _openTagSheet() {
    _scaffold.currentState?.closeDrawer();
    setState(() => _tagSheet = true);
  }

  void _toggleVaultInfo() {
    if (_workspaceInfo.isShowing) {
      _closeVaultInfo(restoreFocus: true);
    } else {
      setState(_workspaceInfo.show);
    }
  }

  void _closeVaultInfo({bool restoreFocus = false}) {
    if (!_workspaceInfo.isShowing) return;
    setState(_workspaceInfo.hide);
    if (restoreFocus) _workspaceInfoFocus.requestFocus();
  }

  void _closeTagSheet() {
    setState(() => _tagSheet = false);
    if (MediaQuery.sizeOf(context).width < KBreakpoint.medium) {
      _scaffold.currentState?.openDrawer();
    }
  }

  void _tag(BrowseScopeView scope) {
    setState(() => _tagSheet = false);
    _navigate(scope);
  }

  void _openGenerator() {
    _scaffold.currentState?.closeDrawer();
    _searchFocus.unfocus();
    setState(() => _generatorOpen = true);
  }

  void _closeGenerator({required bool compact}) {
    final origin = _draftGeneratorOrigin;
    _draftGeneratorOrigin = null;
    setState(() => _generatorOpen = false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        (origin ?? (compact ? _drawerFocus : _generatorFocus)).requestFocus();
      }
    });
  }

  void _openDraftGenerator(FocusNode origin) {
    _draftGeneratorOrigin = origin;
    setState(() => _generatorOpen = true);
  }

  void _openReaderMedia(_ReaderMediaRequest request) {
    _searchFocus.unfocus();
    setState(() => _readerMedia = request);
  }

  void _closeReaderMedia() {
    if (_historyPanelKey.currentState?.dismissDelete() == true) return;
    final origin = _readerMedia?.origin;
    setState(() => _readerMedia = null);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && origin?.context != null) origin!.requestFocus();
    });
  }

  void _beginDraft({String? entryId}) {
    final start = _start;
    if (start == null || !_canWrite || _draft != null || _inRecycle) return;
    _debounce?.cancel();
    _searchFocus.unfocus();
    try {
      final draft = workspaceBeginDraft(
        session: start.session,
        entryId: entryId,
        groupId:
            entryId == null &&
                _scope.kind == ScopeKindView.group &&
                _search.text.trim().isEmpty
            ? _scope.value
            : null,
      );
      setState(() => _draft = draft);
    } on DraftIssueView catch (error) {
      showToast(context, _draftIssueText(error.kind));
    }
  }

  void _closeDraft(DraftView draft) {
    setState(() => _draft = null);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final origin = draft.entryId == null ? _newEntryFocus : _editEntryFocus;
      if (mounted && origin.context != null) origin.requestFocus();
    });
  }

  void _openStructure(_StructureRequest request) {
    if (!_canWrite || _hasPanel || _draft != null) return;
    _structureOrigin = FocusManager.instance.primaryFocus;
    _debounce?.cancel();
    _searchFocus.unfocus();
    _scaffold.currentState?.closeDrawer();
    setState(() => _structureRequest = request);
  }

  void _openLibrarySettings() {
    if (_hasPanel || _draft != null) return;
    if (!_canWrite) {
      showToast(context, '当前密码库无法编辑');
      return;
    }
    try {
      final settings = workspaceLibrarySettings(session: _start!.session);
      _librarySettingsOrigin = _scaffold.currentState?.isDrawerOpen == true
          ? _drawerFocus
          : FocusManager.instance.primaryFocus;
      _debounce?.cancel();
      _searchFocus.unfocus();
      _closeVaultInfo();
      _scaffold.currentState?.closeDrawer();
      setState(() => _librarySettings = settings);
    } on DraftSaveIssueView catch (issue) {
      showToast(context, draftSaveIssueText(issue));
    }
  }

  void _closeLibrarySettings() {
    final origin = _librarySettingsOrigin;
    _librarySettingsOrigin = null;
    setState(() => _librarySettings = null);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _hasPanel) return;
      for (final node in [origin, _workspaceInfoFocus, _drawerFocus]) {
        if (node?.context != null && node!.canRequestFocus) {
          node.requestFocus();
          break;
        }
      }
    });
  }

  void _librarySettingsSaved() {
    _closeLibrarySettings();
    _refreshSnapshot();
    showToast(context, '已保存库设置');
  }

  void _closeStructure() {
    final origin = _structureOrigin;
    _structureOrigin = null;
    setState(() => _structureRequest = null);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && origin?.context != null) origin?.requestFocus();
    });
  }

  void _structureSaved(StructureActionView action, String? restoredTo) {
    _closeStructure();
    _refreshSnapshot();
    final undo = action == StructureActionView.trash
        ? _currentUndoState()
        : null;
    KStatusToast.show(
      context,
      restoredTo == null ? _structureSuccessText(action) : '已恢复到「$restoredTo」',
      action: undo != null && undo.canUndo
          ? (
              label: '撤销',
              onPressed: () => unawaited(
                _submitUndo(undo.reference, StructureUndoDirectionView.undo),
              ),
            )
          : null,
    );
  }

  StructureUndoStateView? _currentUndoState() {
    if (!_canWrite) return null;
    try {
      return workspaceStructureUndoState(session: _start!.session);
    } on DraftSaveIssueView {
      return null;
    }
  }

  List<Widget> _structureHistoryActions() {
    final state = _currentUndoState();
    if (state == null) return const [];
    return [
      if (state.canUndo)
        KMenuRow(
          key: const Key('workspace-structure-undo'),
          label: '撤销',
          leading: const GlyphIcon(Glyph.undo),
          onPressed: () =>
              _submitUndo(state.reference, StructureUndoDirectionView.undo),
        ),
      if (state.canRedo)
        KMenuRow(
          key: const Key('workspace-structure-redo'),
          label: '重做',
          leading: const GlyphIcon(Glyph.redo),
          onPressed: () =>
              _submitUndo(state.reference, StructureUndoDirectionView.redo),
        ),
    ];
  }

  KeyEventResult _historyShortcut(FocusNode node, KeyEvent event) {
    final keyboard = HardwareKeyboard.instance;
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.keyZ ||
        keyboard.isAltPressed ||
        (!keyboard.isMetaPressed && !keyboard.isControlPressed) ||
        (_focusedEditField != null && !_focusedDraftText)) {
      return KeyEventResult.ignored;
    }
    return _runEditHistory(redo: keyboard.isShiftPressed)
        ? KeyEventResult.handled
        : KeyEventResult.ignored;
  }

  ({VoidCallback? undo, VoidCallback? redo})? get _activeDraftHistory =>
      _hasPanel ? null : _editorKey.currentState?._history;

  (bool, bool) _activeEditHistory() {
    if (_draft != null) {
      final draftHistory = _activeDraftHistory;
      return (draftHistory?.undo != null, draftHistory?.redo != null);
    }
    final history = _activeStructureHistory();
    return (history?.canUndo ?? false, history?.canRedo ?? false);
  }

  bool _runEditHistory({required bool redo}) {
    if (_draft != null) {
      final history = _activeDraftHistory;
      (redo ? history?.redo : history?.undo)?.call();
      return true;
    }
    return _runStructureHistory(redo: redo);
  }

  StructureUndoStateView? _activeStructureHistory() =>
      _draft == null && !_hasPanel && !_undoBusy ? _currentUndoState() : null;

  bool _runStructureHistory({required bool redo}) {
    final state = _activeStructureHistory();
    if (state == null || !(redo ? state.canRedo : state.canUndo)) {
      return false;
    }
    unawaited(
      _submitUndo(
        state.reference,
        redo
            ? StructureUndoDirectionView.redo
            : StructureUndoDirectionView.undo,
      ),
    );
    return true;
  }

  Future<void> _submitUndo(
    BigInt reference,
    StructureUndoDirectionView direction,
  ) async {
    if (!mounted || !_canWrite || _draft != null || _hasPanel || _undoBusy) {
      return;
    }
    _undoBusy = true;
    widget.onEditMenuChanged?.call();
    try {
      final response = await widget.host.runSave(
        workspaceUndoStructure(
          session: _start!.session,
          reference: reference,
          direction: direction,
        ),
      );
      if (!mounted) return;
      final result = _saveResult(response);
      if (result is! SaveEventView_StructureSaved) throw _saveIssue(response);
      final action = result.action;
      _refreshSnapshot();
      showToast(context, _structureSuccessText(action));
    } on DraftSaveIssueView catch (issue) {
      if (mounted && !_isSaveBlock(issue)) {
        showToast(context, draftSaveIssueText(issue));
      }
    } finally {
      _undoBusy = false;
      if (mounted) widget.onEditMenuChanged?.call();
    }
  }

  Future<void> _reloadLatest() async {
    final start = _start;
    if (start == null) return;
    try {
      await widget.host.run(
        workspaceReloadAfterSaveBlock(session: start.session),
      );
    } on DraftSaveIssueView catch (issue) {
      if (mounted) showToast(context, draftSaveIssueText(issue));
    }
  }

  void _refreshSnapshot() {
    try {
      final start = workspaceStart(navigationDepth: 3);
      setState(() {
        _start = start;
        _readerRefresh = Object();
        if (_scope != start.scope) {
          _scope = start.scope;
          _history.clear();
          _page = 0;
        }
        _read();
      });
    } on OpenErrorView catch (error) {
      setState(() => _error = error);
    }
  }

  Future<void> _saveDraft(DraftView draft) async {
    final start = _start!;
    final result = await widget.host.runSave(
      workspaceSaveDraft(session: start.session, revision: draft.revision),
    );
    if (!mounted) return;
    final saved = _saveResult(result);
    if (saved is! SaveEventView_Saved) throw _saveIssue(result);
    final entry = saved.entryId;
    final group = saved.groupId;
    final newlyCreated = draft.entryId == null;
    final changedGroup = _selected != null && _selected!.groupId != group;
    final openDestination = newlyCreated || changedGroup;
    final prior = _scope;
    final single = MediaQuery.sizeOf(context).width < KBreakpoint.expanded;
    void openGroup() {
      _search.clear();
      _scope = BrowseScopeView(kind: ScopeKindView.group, value: group);
      _history.clear();
      _page = 0;
    }

    setState(() {
      _draft = null;
      _savedEntryId = entry;
      if (openDestination) openGroup();
      _read(focusedEntry: entry);
      if (_selected?.id != entry && !openDestination && _error == null) {
        openGroup();
        _read(focusedEntry: entry);
      }
      _showDetail = _selected != null && !(newlyCreated && single);
    });
    _scrollTo(0);
    _revealSavedEntry(entry);
    if (prior != _scope) {
      try {
        workspaceRemember(session: start.session, scope: _scope);
      } on OpenErrorView {
        showToast(context, '浏览位置未能保存');
      }
    }
  }

  void _cancelDraft() => unawaited(_editorKey.currentState?.cancel());

  Widget _pauseBrowse(Widget child) => ExcludeFocus(
    excluding: _draft != null,
    child: ExcludeSemantics(
      excluding: _draft != null,
      child: IgnorePointer(ignoring: _draft != null, child: child),
    ),
  );

  void _toggleRail(bool rail) => setState(() => _railOverride = !rail);

  void _sort(BrowseOrderView order) {
    setState(() {
      _descending = _order == order && !_descending;
      _order = order;
      _page = 0;
      _read();
    });
    _scrollTo(0);
  }

  void _turnPage(int page) {
    setState(() {
      _page = page;
      _read();
    });
    _scrollTo(0);
  }

  void _find() {
    if (_inRecycle || _hasPanel || _draft != null) return;
    _scaffold.currentState?.closeDrawer();
    setState(() => _showDetail = false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _searchFocus.requestFocus();
    });
  }

  @override
  void dispose() {
    _menus?.cancel();
    _saveBlockUpdates.cancel();
    _debounce?.cancel();
    _searchFocus.dispose();
    _drawerFocus.dispose();
    _workspaceInfoFocus.dispose();
    _generatorFocus.dispose();
    _newEntryFocus.dispose();
    _editEntryFocus.dispose();
    _search.dispose();
    _listScroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      widget.onEditMenuChanged?.call();
      final width = constraints.maxWidth;
      final compact = width < KBreakpoint.medium;
      final single = width < KBreakpoint.expanded;
      final rail = _railOverride ?? width < KBreakpoint.large;
      final ui = KUi.of(context);
      final reader = _selected == null || _error != null
          ? const _WorkspaceMessage('选择条目')
          : _WorkspaceReader(
              key: ValueKey((_selected!.id, _readerRefresh)),
              session: _start!.session,
              entry: _selected!,
              host: widget.host,
              favorite: _selectionFavorite,
              hideRevealed: _hasPanel,
              onMedia: _openReaderMedia,
              onFavorite: () => _favorite(_selected!),
              onBack: single ? _back : null,
              onEdit: _canWrite && !_selected!.recycled
                  ? () => _beginDraft(entryId: _selected!.id)
                  : null,
              onStructure: _canWrite
                  ? (request) => _openStructure(request)
                  : null,
              editFocus: _editEntryFocus,
            );
      final draft = _draft;
      final showList = !single || (!_showDetail && draft == null);
      final readerMedia = _readerMedia;
      final structure = _structureRequest;
      final librarySettings = _librarySettings;
      final keyboardPadding = EdgeInsets.only(
        bottom: MediaQuery.viewInsetsOf(context).bottom,
      );
      return CallbackShortcuts(
        bindings: {
          if (_hasPanel || draft != null)
            const SingleActivator(LogicalKeyboardKey.escape): _generatorOpen
                ? () => _closeGenerator(compact: compact)
                : readerMedia != null
                ? _closeReaderMedia
                : _tagSheet
                ? _closeTagSheet
                : structure != null
                ? () => _structureKey.currentState?.cancel()
                : librarySettings != null
                ? () => _librarySettingsKey.currentState?.back()
                : _cancelDraft,
          const SingleActivator(LogicalKeyboardKey.keyF, meta: true): _find,
          const SingleActivator(LogicalKeyboardKey.keyF, control: true): _find,
        },
        child: Focus(
          autofocus: true,
          onKeyEvent: _historyShortcut,
          child: PopScope<Object?>(
            canPop:
                !_hasPanel &&
                draft == null &&
                (!single || (!_showDetail && !_canAscend)),
            onPopInvokedWithResult: (popped, _) {
              if (popped) return;
              if (_generatorOpen) {
                _closeGenerator(compact: compact);
              } else if (readerMedia != null) {
                if (_historyPanelKey.currentState?.backToVersions() != true) {
                  _closeReaderMedia();
                }
              } else if (_tagSheet) {
                _closeTagSheet();
              } else if (structure != null) {
                _structureKey.currentState?.cancel();
              } else if (librarySettings != null) {
                _librarySettingsKey.currentState?.back();
              } else if (draft != null) {
                _cancelDraft();
              } else if (single && (_showDetail || _canAscend)) {
                _back();
              }
            },
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_saveBlock case final block?
                    when draft == null && librarySettings == null)
                  _SaveBlockBanner(kind: block, onReload: _reloadLatest),
                Expanded(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ExcludeFocus(
                        excluding: _hasPanel,
                        child: ExcludeSemantics(
                          excluding: _hasPanel,
                          child: IgnorePointer(
                            ignoring: librarySettings != null,
                            child: Scaffold(
                              key: _scaffold,
                              backgroundColor: ui.colors.surface,
                              drawerScrimColor: ui.colors.scrim,
                              onDrawerChanged: (opened) {
                                if (!opened) _closeVaultInfo();
                              },
                              drawer: compact
                                  ? Drawer(
                                      width: (width - ui.metrics.target).clamp(
                                        0,
                                        KLayout.entryList,
                                      ),
                                      backgroundColor: ui.colors.container,
                                      elevation: 0,
                                      shadowColor: Colors.transparent,
                                      surfaceTintColor: Colors.transparent,
                                      shape: const RoundedRectangleBorder(
                                        borderRadius:
                                            BorderRadiusDirectional.horizontal(
                                              end: Radius.circular(
                                                KRadius.dialog,
                                              ),
                                            ),
                                      ),
                                      clipBehavior: Clip.antiAlias,
                                      semanticLabel: '导航菜单',
                                      child: SafeArea(
                                        child: _navigation(
                                          context,
                                          rail: false,
                                          drawer: true,
                                        ),
                                      ),
                                    )
                                  : null,
                              body: Row(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  if (!compact) ...[
                                    SizedBox(
                                      width: rail
                                          ? KLayout.rail
                                          : KLayout.sidebar,
                                      child: _pauseBrowse(
                                        _navigation(
                                          context,
                                          rail: rail,
                                          drawer: false,
                                        ),
                                      ),
                                    ),
                                    VerticalDivider(
                                      width: KStroke.border,
                                      color: ui.colors.outline,
                                    ),
                                  ],
                                  if (showList)
                                    if (single)
                                      Expanded(
                                        child: _pauseBrowse(
                                          _list(
                                            context,
                                            compact: compact,
                                            rail: rail,
                                          ),
                                        ),
                                      )
                                    else ...[
                                      SizedBox(
                                        width: KLayout.entryList,
                                        child: _pauseBrowse(
                                          _list(
                                            context,
                                            compact: compact,
                                            rail: rail,
                                          ),
                                        ),
                                      ),
                                      VerticalDivider(
                                        width: KStroke.border,
                                        color: ui.colors.outline,
                                      ),
                                    ],
                                  if (draft != null)
                                    Expanded(
                                      child: ColoredBox(
                                        color: ui.colors.container,
                                        child: _WorkspaceDraftEditor(
                                          key: _editorKey,
                                          session: _start!.session,
                                          host: widget.host,
                                          draft: draft,
                                          root: _start!.groups,
                                          tags: _start!.tags,
                                          entry: _selected?.id == draft.entryId
                                              ? _selected
                                              : null,
                                          compact: compact,
                                          single: single,
                                          onClose: _closeDraft,
                                          onSave: _saveDraft,
                                          saveBlock: _saveBlock,
                                          onReloadLatest: _reloadLatest,
                                          onOpenGenerator: _openDraftGenerator,
                                          onHistoryChanged:
                                              widget.onEditMenuChanged,
                                        ),
                                      ),
                                    )
                                  else if (!single || !showList)
                                    Expanded(
                                      child: ColoredBox(
                                        color: ui.colors.container,
                                        child: reader,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (readerMedia != null) ...[
                        ModalBarrier(
                          dismissible: true,
                          semanticsLabel: '关闭阅读面板',
                          color: ui.colors.scrim,
                          onDismiss: _closeReaderMedia,
                        ),
                        switch (readerMedia) {
                          _ReadHistoryRequest request => _WorkspaceHistoryPanel(
                            key: _historyPanelKey,
                            request: request,
                            session: _start!.session,
                            compact: compact,
                            host: widget.host,
                            onClose: _closeReaderMedia,
                            canDelete:
                                _canWrite && _selected?.recycled == false,
                            onDeleted: _refreshSnapshot,
                          ),
                          _ReadAttachmentRequest request =>
                            _WorkspaceAttachmentPreview(
                              request: request,
                              session: _start!.session,
                              compact: compact,
                              onClose: _closeReaderMedia,
                            ),
                        },
                      ],
                      if (structure != null) ...[
                        ModalBarrier(
                          color: ui.colors.scrim,
                          dismissible: false,
                        ),
                        FocusScope(
                          child: _WorkspaceStructureTask(
                            key: _structureKey,
                            request: structure,
                            session: _start!.session,
                            compact: compact,
                            host: widget.host,
                            onClose: _closeStructure,
                            onSaved: _structureSaved,
                          ),
                        ),
                      ],
                      if (librarySettings != null)
                        FocusScope(
                          autofocus: true,
                          child: ColoredBox(
                            color: ui.colors.surface,
                            child: _LibrarySettingsPanel(
                              key: _librarySettingsKey,
                              session: _start!.session,
                              original: librarySettings,
                              vaultName: widget.target?.label ?? '',
                              fileName: widget.target?.fileName ?? '',
                              keyFileName: widget.target?.keyFileName,
                              pendingSettings: _librarySettingsReadback,
                              onSettingsReadback: (reference) =>
                                  _librarySettingsReadback = reference,
                              pendingCredential: _credentialReadback,
                              onCredentialReadback: (reference) =>
                                  _credentialReadback = reference,
                              compact: compact,
                              host: widget.host,
                              onClose: _closeLibrarySettings,
                              onSaved: _librarySettingsSaved,
                            ),
                          ),
                        ),
                      if (_generatorOpen) ...[
                        ModalBarrier(
                          dismissible: true,
                          semanticsLabel: '关闭密码生成器',
                          color: ui.colors.scrim,
                          onDismiss: () => _closeGenerator(compact: compact),
                        ),
                        Padding(
                          padding: keyboardPadding,
                          child: PasswordGeneratorPanel(
                            session: _start!.session,
                            host: widget.host,
                            compact: compact,
                            onClose: () => _closeGenerator(compact: compact),
                            onUse: draft == null
                                ? null
                                : (candidate) {
                                    if (_editorKey.currentState?.fillPassword(
                                          candidate,
                                        ) ??
                                        false) {
                                      _closeGenerator(compact: compact);
                                    }
                                  },
                          ),
                        ),
                      ],
                      if (_tagSheet) ...[
                        ModalBarrier(
                          dismissible: true,
                          semanticsLabel: '关闭标签筛选',
                          color: ui.colors.scrim,
                          onDismiss: _closeTagSheet,
                        ),
                        Padding(
                          padding: keyboardPadding,
                          child: SafeArea(
                            minimum: const EdgeInsets.all(KSpace.lg),
                            child: Center(
                              child: _TagSheet(
                                tags: _start?.tags ?? [],
                                scope: _scope,
                                onClose: _closeTagSheet,
                                onPick: _tag,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

class _WorkspaceMessage extends StatelessWidget {
  const _WorkspaceMessage(this.message, {this.retry});
  final String message;
  final VoidCallback? retry;
  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          GlyphIcon(
            Glyph.empty,
            color: ui.colors.onSurfaceVariant,
            size: KIconSize.lg,
          ),
          const SizedBox(height: KSpace.sm),
          Text(
            message,
            style: ui.style(ui.type.body, color: ui.colors.onSurfaceVariant),
          ),
          if (retry != null) ...[
            const SizedBox(height: KSpace.sm),
            KButton('重试', onPressed: retry),
          ],
        ],
      ),
    );
  }
}

SaveEventView? _saveResult(List<EventView> events) => events
    .whereType<EventView_Save>()
    .map((event) => event.event)
    .where((event) => event is! SaveEventView_RecentSaveFailed)
    .lastOrNull;

DraftSaveIssueView _saveIssue(List<EventView> events) =>
    switch (_saveResult(events)) {
      SaveEventView_Failed(:final issue) => issue,
      _ => DraftSaveIssueView.readbackUnavailable,
    };

bool _isSaveBlock(DraftSaveIssueView issue) =>
    issue == DraftSaveIssueView.externalModification ||
    issue == DraftSaveIssueView.outcomeUncertain;

class _SaveBlockBanner extends StatelessWidget {
  const _SaveBlockBanner({
    required this.kind,
    required this.onReload,
    this.onDiscard,
    this.busy = false,
  });

  final SaveBlockKindView kind;
  final VoidCallback onReload;
  final VoidCallback? onDiscard;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final message = switch ((kind, onDiscard != null)) {
      (SaveBlockKindView.externalModification, true) => '密码库已被其他应用修改。密码库未被覆盖。',
      (SaveBlockKindView.outcomeUncertain, true) => '无法确认本次保存是否写入文件。草稿已保留。',
      (SaveBlockKindView.externalModification, false) =>
        '密码库已被其他应用修改。应用已暂停保存。重新加载后可继续。',
      (SaveBlockKindView.outcomeUncertain, false) => '无法确认上次保存结果。请重新加载最新库。',
    };
    return Container(
      key: const Key('workspace-save-block'),
      padding: const EdgeInsets.all(KSpace.sm),
      decoration: BoxDecoration(
        color: ui.colors.container,
        borderRadius: BorderRadius.circular(KRadius.control),
        border: Border.all(color: ui.colors.outline, width: KStroke.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: KSpace.sm,
        children: [
          Semantics(
            liveRegion: true,
            child: Text(
              onDiscard == null ? message : '$message 可先复制当前内容。重新加载会放弃当前草稿。',
              style: ui.style(ui.type.body),
            ),
          ),
          Wrap(
            spacing: KSpace.sm,
            runSpacing: KSpace.sm,
            children: [
              KButton(
                '重新加载最新库',
                kind: KButtonKind.tonal,
                onPressed: busy ? null : onReload,
              ),
              if (onDiscard != null)
                KButton(
                  '放弃修改',
                  kind: KButtonKind.quiet,
                  onPressed: busy ? null : onDiscard,
                ),
            ],
          ),
        ],
      ),
    );
  }
}
