part of 'app_shell.dart';

extension on _WorkspaceState {
  String get _scopeTitle => switch (_scope.kind) {
    ScopeKindView.all => '全部',
    ScopeKindView.favorites => '收藏',
    ScopeKindView.tag => _scope.value ?? '标签',
    ScopeKindView.recycle => '回收站',
    ScopeKindView.group => _results?.scopeName ?? '分组',
  };

  String _section(BrowseEntryView entry) {
    if (_order == BrowseOrderView.title) return entry.titleSection;
    final time = _order == BrowseOrderView.created
        ? entry.createdAt
        : entry.modifiedAt;
    if (time == null) return '日期未知';
    final date = DateTime.fromMillisecondsSinceEpoch(time.toInt() * 1000);
    return '${date.year} 年 ${date.month} 月';
  }

  Widget _list(
    BuildContext context, {
    required bool compact,
    required bool rail,
  }) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final page = _results;
    final history = _structureHistoryActions();
    final recycledGroup = _inRecycle && _scope.kind == ScopeKindView.group;
    final showSections = _scope.kind != ScopeKindView.group && !_inRecycle;
    final query = _search.text.trim();
    final message = _error != null
        ? '条目列表读取失败'
        : query.isNotEmpty
        ? '没有匹配的条目'
        : switch (_scope.kind) {
            ScopeKindView.favorites => '暂无收藏',
            ScopeKindView.recycle => '回收站为空',
            ScopeKindView.group => '分组为空',
            _ => '暂无条目',
          };
    final empty = page == null || (page.groups.isEmpty && page.entries.isEmpty);
    final single = MediaQuery.sizeOf(context).width < KBreakpoint.expanded;
    final chrome = KWindowChrome.directionalPaddingOf(context);
    final hasFooter = page != null && _error == null && !compact;
    const horizontal = KSpace.lg;
    return Stack(
      fit: StackFit.expand,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (chrome.top > 0)
              SizedBox(height: chrome.top, child: const KWindowDragArea()),
            Expanded(
              child: KScrollUnderBar(
                headerPadding: EdgeInsetsDirectional.fromSTEB(
                  horizontal + (compact ? chrome.start : 0),
                  KWindowChrome.topBarSpacing(context) - chrome.top,
                  horizontal + (single ? chrome.end : 0),
                  KSpace.sm,
                ),
                header: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ConstrainedBox(
                      key: const Key('workspace-list-heading'),
                      constraints: BoxConstraints(minHeight: ui.actionExtent),
                      child: Row(
                        spacing: KSpace.sm,
                        children: [
                          if (compact && _canAscend)
                            KIconAction(
                              key: const Key('workspace-back'),
                              style: KIconActionStyle.liquidToolbar,
                              glyph: Glyph.back,
                              label: '返回',
                              onPressed: _back,
                            )
                          else
                            KIconAction(
                              key: const Key('workspace-drawer'),
                              style: compact
                                  ? KIconActionStyle.liquidToolbar
                                  : KIconActionStyle.standard,
                              focusNode: _drawerFocus,
                              glyph: compact ? Glyph.menu : Glyph.sidebar,
                              label: compact
                                  ? '打开菜单'
                                  : rail
                                  ? '展开侧栏'
                                  : '收起侧栏',
                              onPressed: compact
                                  ? () => _scaffold.currentState?.openDrawer()
                                  : () => _toggleRail(rail),
                            ),
                          Expanded(
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.baseline,
                              textBaseline: TextBaseline.alphabetic,
                              spacing: KSpace.related,
                              children: [
                                if (recycledGroup)
                                  Text(
                                    '回收站 ›',
                                    semanticsLabel: '回收站',
                                    style: ui
                                        .style(
                                          ui.type.caption,
                                          color: c.onSurfaceVariant,
                                        )
                                        .copyWith(
                                          fontWeight: KTypeTokens.medium,
                                        ),
                                  ),
                                Flexible(
                                  child: Text(
                                    _scopeTitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: recycledGroup
                                        ? ui.style(KTypeTokens.dialogTitle)
                                        : ui
                                              .style(ui.type.title)
                                              .copyWith(
                                                fontWeight:
                                                    KTypeTokens.semibold,
                                              ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (!compact && _canAscend)
                            KIconAction(
                              key: const Key('workspace-back'),
                              glyph: Glyph.back,
                              label: '返回上一级',
                              onPressed: _ascend,
                            ),
                          if (compact && _canAscend)
                            KIconAction(
                              key: const Key('workspace-drawer'),
                              style: KIconActionStyle.liquidToolbar,
                              focusNode: _drawerFocus,
                              glyph: Glyph.menu,
                              label: '打开菜单',
                              onPressed: () =>
                                  _scaffold.currentState?.openDrawer(),
                            ),
                          if (_canWrite && _scope.kind == ScopeKindView.group)
                            _GroupStructureMenu(
                              recycleEnabled:
                                  _publishedSettings?.recycleEnabled,
                              key: ValueKey((_scope, query, _readerRefresh)),
                              group: _scope.value!,
                              name: _scopeTitle,
                              recycled: _inRecycle,
                              onOpen: _openStructure,
                              history: history,
                            )
                          else if (history.isNotEmpty)
                            _StructureMenu(
                              key: ValueKey(_readerRefresh),
                              label: '整理操作',
                              buttonKey: const Key(
                                'workspace-structure-history',
                              ),
                              items: history,
                            ),
                          if (_canWrite && !_inRecycle && !compact)
                            KButton(
                              '新建',
                              key: const Key('workspace-new-entry'),
                              focusNode: _newEntryFocus,
                              glyph: Glyph.plus,
                              kind: KButtonKind.tonal,
                              invertOnHover: true,
                              layout: KButtonLayout.compact,
                              onPressed: () => _beginDraft(),
                            )
                          else if (_canWrite &&
                              !empty &&
                              _scope.kind == ScopeKindView.recycle)
                            KButton(
                              '清空回收站…',
                              key: const Key('workspace-empty-recycle'),
                              kind: KButtonKind.quiet,
                              onPressed: () => _openStructure(
                                const _StructureRequest(
                                  StructureIntentView(
                                    kind: StructureIntentKindView.emptyRecycle,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: KSpace.lg),
                    Row(
                      children: [
                        if (!_inRecycle)
                          Expanded(
                            child: KInputSurface(
                              key: const Key('workspace-search'),
                              pill: true,
                              controller: _search,
                              focusNode: _searchFocus,
                              leading: GlyphIcon(
                                Glyph.search,
                                size: ui.metrics.buttonIcon,
                                color: c.onSurfaceVariant,
                              ),
                              hint: '搜索条目',
                              semanticLabel: '搜索条目',
                              onChanged: _queryChanged,
                              onSubmitted: (_) => _searchFocus.unfocus(),
                              trailing: _search.text.isEmpty
                                  ? null
                                  : KIconAction(
                                      key: const Key('workspace-search-clear'),
                                      label: '清除搜索',
                                      glyph: Glyph.close,
                                      onPressed: () {
                                        void clear() {
                                          _search.clear();
                                          _queryChanged('');
                                          _searchFocus.requestFocus();
                                        }

                                        if (_draft == null) {
                                          clear();
                                          return;
                                        }
                                        unawaited(() async {
                                          if (await _leaveDraft() && mounted) {
                                            clear();
                                          }
                                        }());
                                      },
                                    ),
                            ),
                          ),
                        if (_inRecycle)
                          const Spacer()
                        else
                          const SizedBox(width: KSpace.sm),
                        KOptionMenu<BrowseOrderView>(
                          alignEnd: true,
                          outerWidth: KPopover.sortWidth,
                          sheetTitle: '排序方式',
                          value: _order,
                          options: {
                            for (final order in BrowseOrderView.values)
                              order: _orderLabel(order),
                          },
                          onChanged: _sort,
                          leadingCheck: true,
                          selectedStatus: Semantics(
                            label: _descending ? '降序' : '升序',
                            child: RotatedBox(
                              quarterTurns: _descending ? 0 : 2,
                              child: GlyphIcon(
                                Glyph.chevron,
                                size: KIconSize.sm,
                                color: ui.colors.onPrimaryContainer,
                              ),
                            ),
                          ),
                          builder: (_, menu, focus) => SizedBox.square(
                            dimension: ui.fieldExtent,
                            child: KIconAction(
                              key: const Key('workspace-sort'),
                              focusNode: focus,
                              style: KIconActionStyle.liquidToolbar,
                              glyph: Glyph.sort,
                              label:
                                  '排序：${_orderLabel(_order)}，${_descending ? '降序' : '升序'}',
                              onPressed: () =>
                                  menu.isOpen ? menu.close() : menu.open(),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                body: Padding(
                  padding: EdgeInsetsDirectional.fromSTEB(
                    horizontal + (compact ? chrome.start : 0),
                    0,
                    horizontal + (single ? chrome.end : 0),
                    hasFooter ? KSpace.md + chrome.bottom : 0,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: empty
                            ? _WorkspaceMessage(
                                message,
                                retry: _error != null ? _retry : null,
                              )
                            : ListView.separated(
                                key: PageStorageKey(_scope),
                                controller: _listScroll,
                                padding: EdgeInsets.only(
                                  bottom: hasFooter
                                      ? KSpace.sm
                                      : (compact && _canWrite && !_inRecycle
                                                ? KSpace.fabClearance
                                                : KSpace.sm) +
                                            chrome.bottom,
                                ),
                                keyboardDismissBehavior:
                                    ScrollViewKeyboardDismissBehavior.onDrag,
                                itemCount:
                                    page.groups.length + page.entries.length,
                                separatorBuilder: (context, index) {
                                  final offset = index - page.groups.length;
                                  final before = offset < 0
                                      ? null
                                      : page.entries[offset];
                                  final after = offset + 1 < 0
                                      ? null
                                      : page.entries[offset + 1];
                                  if (showSections &&
                                      after != null &&
                                      (before == null ||
                                          _section(before) !=
                                              _section(after))) {
                                    return const SizedBox(height: KSpace.sm);
                                  }
                                  final selected = _selected?.id;
                                  if (selected != null &&
                                      (before?.id == selected ||
                                          after?.id == selected)) {
                                    return const SizedBox(
                                      height: KStroke.border,
                                    );
                                  }
                                  return Divider(
                                    height: KStroke.border,
                                    thickness: KStroke.border,
                                    indent:
                                        KSpace.sm +
                                        KIconSize.listBadge +
                                        KSpace.rowGap,
                                    endIndent: KSpace.sm,
                                    color: c.outline,
                                  );
                                },
                                itemBuilder: (context, index) {
                                  if (index < page.groups.length) {
                                    final g = page.groups[index];
                                    final row = _WorkspaceItem(
                                      key: Key('workspace-child-${g.id}'),
                                      compactGroup: compact,
                                      title: g.name,
                                      leading: _WorkspaceBadge(
                                        icon: const IdentityGlyphIcon(
                                          IdentityGlyph.folder,
                                        ),
                                        fill: c.tealC,
                                        ink: c.onTealC,
                                      ),
                                      trailing: RotatedBox(
                                        quarterTurns: 3,
                                        child: GlyphIcon(
                                          Glyph.chevron,
                                          size: KIconSize.sm,
                                          color: c.onSurfaceVariant,
                                        ),
                                      ),
                                      onTap: () => _navigate(
                                        BrowseScopeView(
                                          kind: ScopeKindView.group,
                                          value: g.id,
                                        ),
                                        drill: true,
                                      ),
                                    );
                                    return _canWrite && !ui.touch
                                        ? _GroupStructureMenu(
                                            recycleEnabled: _publishedSettings
                                                ?.recycleEnabled,
                                            key: ValueKey((
                                              g.id,
                                              _scope,
                                              query,
                                              _readerRefresh,
                                            )),
                                            group: g.id,
                                            name: g.name,
                                            recycled: _inRecycle,
                                            onOpen: _openStructure,
                                            child: row,
                                          )
                                        : row;
                                  }
                                  final offset = index - page.groups.length;
                                  final entry = page.entries[offset];
                                  final title = entry.title ?? '（无标题）';
                                  final section = showSections
                                      ? _section(entry)
                                      : null;
                                  final selected = _selected?.id == entry.id;
                                  final row = _WorkspaceItem(
                                    key: Key('entry-${entry.id}'),
                                    title: title,
                                    subtitle: entry.safeNote
                                        ? null
                                        : entry.username,
                                    group: query.isEmpty || entry.safeNote
                                        ? null
                                        : entry.groupName,
                                    selected: selected,
                                    leading: _EntryBadge(
                                      entry: entry,
                                      visibleTitle: entry.title,
                                      session: _start!.session,
                                      compact: compact,
                                      selected: selected,
                                    ),
                                    favorite: entry.favorite,
                                    onTap: () => _select(entry),
                                  );
                                  return Column(
                                    key: entry.id == _savedEntryId
                                        ? _savedEntryKey
                                        : null,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      if (section != null &&
                                          (offset == 0 ||
                                              _section(
                                                    page.entries[offset - 1],
                                                  ) !=
                                                  section))
                                        Padding(
                                          padding: const EdgeInsets.fromLTRB(
                                            KSpace.sm,
                                            KSpace.md,
                                            0,
                                            KSpace.xs,
                                          ),
                                          child: Text(
                                            section,
                                            key: ValueKey(
                                              'workspace-section-$section',
                                            ),
                                            style: ui.style(
                                              KTypeTokens.workspaceListSection,
                                              color: c.onSurfaceVariant,
                                            ),
                                          ),
                                        ),
                                      if (_canWrite && !ui.touch)
                                        _EntryStructureMenu(
                                          recycleEnabled: _publishedSettings
                                              ?.recycleEnabled,
                                          key: ValueKey((
                                            entry.id,
                                            _scope,
                                            query,
                                            _readerRefresh,
                                          )),
                                          entry: entry,
                                          onOpen: _openStructure,
                                          child: row,
                                        )
                                      else
                                        row,
                                    ],
                                  );
                                },
                              ),
                      ),
                      if (hasFooter) ...[
                        Padding(
                          padding: const EdgeInsets.only(top: KSpace.sm),
                          child: Row(
                            children: [
                              Expanded(
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: KSpace.sm,
                                  ),
                                  child: Text(
                                    [
                                      if (page.groups.isNotEmpty)
                                        '${page.groups.length} 个分组',
                                      '${page.total} 个条目',
                                    ].join(' · '),
                                    style: ui
                                        .style(
                                          ui.type.caption,
                                          color: c.onSurfaceVariant,
                                        )
                                        .copyWith(
                                          fontFeatures: const [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
        if (compact && _canWrite && !_inRecycle)
          PositionedDirectional(
            end: KSpace.fabEdgeMargin + chrome.end,
            bottom: KSpace.fabEdgeMargin + chrome.bottom,
            child: KButton(
              '新建',
              key: const Key('workspace-new-entry'),
              focusNode: _newEntryFocus,
              glyph: Glyph.plus,
              kind: KButtonKind.primary,
              capsule: true,
              layout: KButtonLayout.fab,
              onPressed: () => _beginDraft(),
            ),
          ),
      ],
    );
  }
}

String _orderLabel(BrowseOrderView order) => switch (order) {
  BrowseOrderView.title => '标题',
  BrowseOrderView.created => '创建时间',
  BrowseOrderView.modified => '修改时间',
};

class _WorkspaceItem extends StatelessWidget {
  const _WorkspaceItem({
    super.key,
    required this.title,
    required this.leading,
    required this.onTap,
    this.subtitle,
    this.group,
    this.trailing,
    this.favorite = false,
    this.selected = false,
    this.compactGroup = false,
  });
  final bool compactGroup;
  final String title;
  final String? subtitle, group;
  final Widget leading;
  final Widget? trailing;
  final bool favorite;
  final bool selected;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final trailing = favorite
        ? IdentityGlyphIcon(
            IdentityGlyph.star,
            size: KIconSize.md,
            color: ui.colors.favorite,
          )
        : this.trailing;
    return KListAction(
      label: [
        title,
        if (subtitle?.isNotEmpty ?? false) subtitle!,
        if (group?.isNotEmpty ?? false) group!,
        if (favorite) '已收藏',
      ].join('，'),
      selected: selected,
      liquidSelection: true,
      cornerRadius: ui.liquid ? KRadius.liquidRow : KRadius.row,
      onPressed: onTap,
      minHeight: compactGroup
          ? KControlShared.compactSingleRow
          : ui.metrics.row,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: KSpace.sm,
          vertical: compactGroup ? KSpace.xs : KSpace.sm,
        ),
        child: Row(
          children: [
            leading,
            const SizedBox(width: KSpace.rowGap),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                    style: ui.style(
                      ui.type.rowTitle,
                      color: selected
                          ? ui.colors.onPrimaryContainer
                          : ui.colors.onSurface,
                    ),
                  ),
                  if ((subtitle?.isNotEmpty ?? false) ||
                      (group?.isNotEmpty ?? false))
                    _SummaryLine(
                      username: subtitle ?? '',
                      group: group ?? '',
                      selected: selected,
                    ),
                ],
              ),
            ),
            if (trailing != null) ...[
              const SizedBox(width: KSpace.xs),
              trailing,
            ],
          ],
        ),
      ),
    );
  }
}

class _SummaryLine extends StatelessWidget {
  const _SummaryLine({
    required this.username,
    required this.group,
    required this.selected,
  });
  final bool selected;
  final String username, group;
  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final style = DefaultTextStyle.of(context).style.merge(
      ui.style(
        ui.type.rowSubtitle,
        color: selected
            ? ui.colors.onPrimaryContainer
            : ui.colors.onSurfaceVariant,
      ),
    );
    final direction = Directionality.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final locale = Localizations.maybeLocaleOf(context);
    Widget line(String value) => RichText(
      text: TextSpan(text: value, style: style),
      textDirection: direction,
      textScaler: scaler,
      locale: locale,
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.ellipsis,
    );
    Widget usernameLine() => LayoutBuilder(
      builder: (context, box) {
        final at = username.lastIndexOf('@');
        if (at <= 0 || at == username.length - 1) return line(username);
        final measure = TextPainter(
          textDirection: direction,
          textScaler: scaler,
          locale: locale,
          maxLines: 1,
        );
        double width(String value) {
          measure.text = TextSpan(text: value, style: style);
          measure.layout();
          return measure.width.ceilToDouble();
        }

        String fit(
          String value,
          double available, {
          bool keepEnd = false,
          String tail = '',
        }) {
          if (width('$value$tail') <= available) return value;
          if (width('…$tail') > available) return '';
          final chars = value.characters.toList();
          String cut(int count) => keepEnd
              ? '…${chars.skip(chars.length - count).join()}'
              : '${chars.take(count).join()}…';
          var low = 0, high = chars.length;
          while (low < high) {
            final middle = (low + high + 1) ~/ 2;
            if (width('${cut(middle)}$tail') <= available) {
              low = middle;
            } else {
              high = middle - 1;
            }
          }
          return cut(low);
        }

        try {
          if (width(username) <= box.maxWidth) return line(username);
          final local = username.substring(0, at);
          final domain = username.substring(at + 1);
          final minimumPrefix = '${local.characters.first}…@';
          final retainedDomain = fit(
            domain,
            box.maxWidth - width(minimumPrefix),
            keepEnd: true,
          );
          if (retainedDomain.isEmpty) return line(username);
          final tail = '@$retainedDomain';
          return line('${fit(local, box.maxWidth, tail: tail)}$tail');
        } finally {
          measure.dispose();
        }
      },
    );
    if (username.isEmpty) return line(group);
    if (group.isEmpty) return usernameLine();
    return LayoutBuilder(
      builder: (context, box) => Row(
        children: [
          Flexible(child: usernameLine()),
          const SizedBox(width: KSpace.xs),
          ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: box.maxWidth * KLayout.entrySubtitleGroupFraction,
            ),
            child: line('· $group'),
          ),
        ],
      ),
    );
  }
}

class _WorkspaceBadge extends StatelessWidget {
  const _WorkspaceBadge({
    required this.icon,
    required this.fill,
    required this.ink,
  });
  final Widget icon;
  final Color fill, ink;
  @override
  Widget build(BuildContext context) => Container(
    width: KIconSize.listBadge,
    height: KIconSize.listBadge,
    decoration: BoxDecoration(
      color: fill,
      borderRadius: BorderRadius.circular(KRadius.control),
    ),
    alignment: Alignment.center,
    child: IconTheme.merge(
      data: IconThemeData(size: KIconSize.md, color: ink),
      child: icon,
    ),
  );
}

class _EntryBadge extends StatefulWidget {
  _EntryBadge({
    required BrowseEntryView? entry,
    required this.visibleTitle,
    required this.session,
    DraftView? draft,
    this.large = false,
    this.compact = false,
    this.selected = false,
  }) : assert(entry != null || draft != null),
       identity = entry?.id ?? draft?.entryId ?? draft!.draftId,
       glyph = _entryGlyph(entry, draft?.template),
       customIconId = entry?.customIconId,
       // A resumed draft need not be in the current browse scope.
       imageEntry = entry == null
           ? draft?.entryId
           : entry.customIconId == null
           ? null
           : entry.id;

  final String identity, session;
  final String? visibleTitle, imageEntry, customIconId;
  final IdentityGlyph glyph;
  final bool large, compact, selected;

  @override
  State<_EntryBadge> createState() => _EntryBadgeState();
}

class _EntryBadgeState extends State<_EntryBadge> {
  MemoryImage? _image;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(_EntryBadge old) {
    super.didUpdateWidget(old);
    if (old.imageEntry != widget.imageEntry ||
        old.customIconId != widget.customIconId ||
        old.session != widget.session) {
      _release();
      _load();
    }
  }

  void _load() {
    final id = widget.imageEntry;
    if (id == null) return;
    try {
      final bytes = workspaceIcon(session: widget.session, id: id);
      if (bytes != null && bytes.isNotEmpty) _image = MemoryImage(bytes);
    } on OpenErrorView {
      // The row may disappear or the session may lock before the icon is read.
      _image = null;
    }
  }

  void _release() {
    _image?.evict();
    _image = null;
  }

  @override
  void dispose() {
    _release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final glyph = widget.glyph;
    final c = ui.colors;
    final (ink, fill, solid) = switch (glyph) {
      IdentityGlyph.terminal ||
      IdentityGlyph.card => (c.onRoseC, c.roseC, c.rose),
      IdentityGlyph.identity => (c.onBlueC, c.blueC, c.blue),
      IdentityGlyph.note => (c.onOrangeC, c.orangeC, c.orange),
      IdentityGlyph.wifi => (c.onTealC, c.tealC, c.teal),
      _ => _entryTone(c, widget.identity),
    };
    final (slot, radius) = switch ((widget.large, widget.compact)) {
      (false, _) => (KIconSize.listBadge, KRadius.control),
      (true, true) => (KIconSize.entrySlotDetailCompact, KRadius.row),
      (true, false) => (KIconSize.entrySlotDetail, KRadius.entryDetail),
    };
    final mark = widget.large ? KIconSize.entryArtDetail : KIconSize.md;
    final inverted = widget.selected && _image == null;
    Widget fallback() {
      final initial = glyph == IdentityGlyph.key
          ? entryMonogram(widget.visibleTitle ?? '')
          : '';
      if (initial.isEmpty) {
        return IdentityGlyphIcon(
          glyph,
          size: mark,
          color: inverted ? solid : ink,
        );
      }
      return ExcludeSemantics(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            initial,
            maxLines: 1,
            style: ui.style(
              widget.large
                  ? KTypeTokens.workspaceEntryHeading
                  : KTypeTokens.workspaceHeading,
              color: inverted ? solid : ink,
            ),
          ),
        ),
      );
    }

    return Container(
      key: const Key('entry-identity'),
      width: slot,
      height: slot,
      alignment: Alignment.center,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: inverted
            ? c.surface
            : _image == null
            ? fill
            : c.neutralC,
        border: inverted
            ? Border.all(
                color: solid.withValues(alpha: KStateOpacity.selectionRim),
                width: KStroke.border,
              )
            : null,
        borderRadius: BorderRadius.circular(radius),
      ),
      child: _image == null
          ? fallback()
          : Image(
              image: _image!,
              width: slot,
              height: slot,
              fit: BoxFit.contain,
              excludeFromSemantics: true,
              errorBuilder: (_, _, _) => fallback(),
            ),
    );
  }
}

// KeePass standard icon indexes describe artwork only, not reading or editing behavior.
IdentityGlyph _entryGlyph(
  BrowseEntryView? entry,
  DraftTemplateView? draftTemplate,
) {
  final template = entry?.template ?? draftTemplate;
  if (template != null) {
    return switch (template) {
      DraftTemplateView.secureNote => IdentityGlyph.note,
      DraftTemplateView.bankCard => IdentityGlyph.card,
      DraftTemplateView.identity => IdentityGlyph.identity,
      DraftTemplateView.server => IdentityGlyph.terminal,
      DraftTemplateView.login => IdentityGlyph.key,
    };
  }
  if (entry?.safeNote == true) return IdentityGlyph.note;
  return switch (entry?.iconId) {
    3 || 18 || 23 || 29 || 30 => IdentityGlyph.terminal,
    5 || 9 || 58 => IdentityGlyph.identity,
    7 || 10 || 22 || 41 || 44 || 56 => IdentityGlyph.note,
    37 || 66 => IdentityGlyph.card,
    8 || 12 || 35 => IdentityGlyph.wifi,
    _ => IdentityGlyph.key,
  };
}

/// 按条目身份稳定分配三组配色（珊瑚粉、湖水青、杏橙），与 ui.md 一致。
(Color, Color, Color) _entryTone(KColors c, String entryId) {
  var hash = 0;
  // Browse IDs include a transient session prefix. Hash only the entry UUID;
  // new drafts already use their future entry UUID. Commands keep the full ID.
  final uuid = entryId.substring(entryId.lastIndexOf('/') + 1);
  for (final unit in uuid.codeUnits) {
    hash = (hash * 31 + unit) & 0x7fffffff;
  }
  return switch (hash % 3) {
    0 => (c.onRoseC, c.roseC, c.rose),
    1 => (c.onTealC, c.tealC, c.teal),
    _ => (c.onOrangeC, c.orangeC, c.orange),
  };
}
