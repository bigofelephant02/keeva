part of 'app_shell.dart';

class Workspace extends StatefulWidget {
  const Workspace({
    super.key,
    required this.host,
    required this.onLock,
    this.target,
    this.onSettings,
  });

  final EffectHost host;
  final VoidCallback onLock;
  final VaultSummary? target;
  final VoidCallback? onSettings;

  @override
  State<Workspace> createState() => _WorkspaceState();
}

typedef _ListLocation = ({BrowseScopeView scope, int page, double offset});

class _WorkspaceState extends State<Workspace> {
  final _scaffold = GlobalKey<ScaffoldState>();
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
  bool get _hasPanel => _tagSheet || _generatorOpen || _readerMedia != null;
  Timer? _debounce;
  int _page = 0;
  double _offset = 0;

  @override
  void initState() {
    super.initState();
    _initialize();
  }

  void _initialize() {
    try {
      final start = workspaceStart(navigationDepth: 3);
      _start = start;
      _scope = start.scope;
      _read();
    } on OpenErrorView catch (error) {
      _error = error;
    }
  }

  void _read() {
    final start = _start;
    if (start == null) return;
    try {
      final result = workspaceBrowse(
        session: start.session,
        scope: _scope,
        query: _search.text,
        order: _order,
        descending: _descending,
        page: _page,
        selectedId: _selected?.id,
      );
      _results = result;
      _page = result.page;
      _error = null;
      if (!result.selectedMatches) {
        _selected = null;
        _showDetail = false;
      } else {
        final selected = result.entries
            .where((e) => e.id == _selected?.id)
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
    setState(() => _generatorOpen = false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) (compact ? _drawerFocus : _generatorFocus).requestFocus();
    });
  }

  void _openReaderMedia(_ReaderMediaRequest request) {
    _searchFocus.unfocus();
    setState(() => _readerMedia = request);
  }

  void _closeReaderMedia() {
    final origin = _readerMedia?.origin;
    setState(() => _readerMedia = null);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && origin?.context != null) origin!.requestFocus();
    });
  }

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
    if (_inRecycle || _hasPanel) return;
    _scaffold.currentState?.closeDrawer();
    setState(() => _showDetail = false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _searchFocus.requestFocus();
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchFocus.dispose();
    _drawerFocus.dispose();
    _generatorFocus.dispose();
    _search.dispose();
    _listScroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final width = constraints.maxWidth;
      final compact = width < KBreakpoint.medium;
      final single = width < KBreakpoint.expanded;
      final rail = _railOverride ?? width < KBreakpoint.large;
      final ui = KUi.of(context);
      final reader = _selected == null || _error != null
          ? const _WorkspaceMessage('选择条目')
          : _WorkspaceReader(
              key: ValueKey(_selected!.id),
              session: _start!.session,
              entry: _selected!,
              host: widget.host,
              favorite: _selectionFavorite,
              hideRevealed: _hasPanel,
              onMedia: _openReaderMedia,
              onFavorite: () => _favorite(_selected!),
              onBack: single ? _back : null,
            );
      final showList = !single || !_showDetail;
      final readerMedia = _readerMedia;
      return CallbackShortcuts(
        bindings: {
          if (_hasPanel)
            const SingleActivator(LogicalKeyboardKey.escape): _generatorOpen
                ? () => _closeGenerator(compact: compact)
                : readerMedia != null
                ? _closeReaderMedia
                : _closeTagSheet,
          const SingleActivator(LogicalKeyboardKey.keyF, meta: true): _find,
          const SingleActivator(LogicalKeyboardKey.keyF, control: true): _find,
        },
        child: Focus(
          autofocus: true,
          child: PopScope<Object?>(
            canPop: !_hasPanel && (!single || (!_showDetail && !_canAscend)),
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
              } else if (single && (_showDetail || _canAscend)) {
                _back();
              }
            },
            child: Stack(
              fit: StackFit.expand,
              children: [
                ExcludeFocus(
                  excluding: _hasPanel,
                  child: ExcludeSemantics(
                    excluding: _hasPanel,
                    child: Scaffold(
                      key: _scaffold,
                      backgroundColor: ui.colors.surface,
                      drawer: compact
                          ? Drawer(
                              width: (width - ui.metrics.target).clamp(
                                0,
                                KLayout.entryList,
                              ),
                              backgroundColor: ui.colors.container,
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
                              width: rail ? KLayout.rail : KLayout.sidebar,
                              child: _navigation(
                                context,
                                rail: rail,
                                drawer: false,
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
                                child: _list(
                                  context,
                                  compact: compact,
                                  rail: rail,
                                ),
                              )
                            else ...[
                              SizedBox(
                                width: KLayout.entryList,
                                child: _list(
                                  context,
                                  compact: compact,
                                  rail: rail,
                                ),
                              ),
                              VerticalDivider(
                                width: KStroke.border,
                                color: ui.colors.outline,
                              ),
                            ],
                          if (!single || !showList) Expanded(child: reader),
                        ],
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
                if (_generatorOpen) ...[
                  ModalBarrier(
                    dismissible: true,
                    semanticsLabel: '关闭密码生成器',
                    color: ui.colors.scrim,
                    onDismiss: () => _closeGenerator(compact: compact),
                  ),
                  PasswordGeneratorPanel(
                    session: _start!.session,
                    host: widget.host,
                    compact: compact,
                    onClose: () => _closeGenerator(compact: compact),
                  ),
                ],
                if (_tagSheet) ...[
                  ModalBarrier(
                    dismissible: true,
                    semanticsLabel: '关闭标签筛选',
                    color: ui.colors.scrim,
                    onDismiss: _closeTagSheet,
                  ),
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: _TagSheet(
                      tags: _start?.tags ?? [],
                      scope: _scope,
                      onClose: _closeTagSheet,
                      onPick: _tag,
                    ),
                  ),
                ],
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
