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
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? KSpace.lg : KSpace.md,
        vertical: KSpace.sm,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (compact && _canAscend)
                KIconAction(
                  key: const Key('workspace-back'),
                  glyph: Glyph.back,
                  label: '返回',
                  onPressed: _back,
                )
              else
                KIconAction(
                  key: const Key('workspace-drawer'),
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
              const SizedBox(width: KSpace.xs),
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
                        style: ui.style(
                          ui.type.caption,
                          color: c.onSurfaceVariant,
                        ),
                      ),
                    Flexible(
                      child: Text(
                        _scopeTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: ui.style(
                          recycledGroup
                              ? KTypeTokens.workspaceListHeading
                              : ui.type.title,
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
                  focusNode: _drawerFocus,
                  glyph: Glyph.menu,
                  label: '打开菜单',
                  onPressed: () => _scaffold.currentState?.openDrawer(),
                ),
              if (_canWrite && _scope.kind == ScopeKindView.group)
                _GroupStructureMenu(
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
                  buttonKey: const Key('workspace-structure-history'),
                  items: history,
                ),
              if (_canWrite && !_inRecycle)
                KButton(
                  '新建',
                  key: const Key('workspace-new-entry'),
                  focusNode: _newEntryFocus,
                  glyph: Glyph.plus,
                  kind: KButtonKind.tonal,
                  onPressed: () => _beginDraft(),
                ),
            ],
          ),
          const SizedBox(height: KSpace.sm),
          Row(
            children: [
              if (!_inRecycle)
                Expanded(
                  child: KInputSurface(
                    key: const Key('workspace-search'),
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
                              _search.clear();
                              _queryChanged('');
                              _searchFocus.requestFocus();
                            },
                          ),
                  ),
                ),
              if (_inRecycle) ...[
                if (_canWrite && !empty && _scope.kind == ScopeKindView.recycle)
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
                const Spacer(),
              ] else
                const SizedBox(width: KSpace.xs),
              KMenuAnchor(
                alignEnd: true,
                menuChildren: [
                  for (final order in BrowseOrderView.values)
                    KMenuRow(
                      label: _orderLabel(order),
                      selected: _order == order,
                      status: _order == order
                          ? Text(_descending ? '降序' : '升序')
                          : null,
                      onPressed: () => _sort(order),
                    ),
                ],
                builder: (_, menu) => KIconAction(
                  key: const Key('workspace-sort'),
                  glyph: Glyph.sort,
                  label:
                      '排序：${_orderLabel(_order)}，${_descending ? '降序' : '升序'}',
                  onPressed: menu.open,
                ),
              ),
            ],
          ),
          const SizedBox(height: KSpace.sm),
          Expanded(
            child: empty
                ? _WorkspaceMessage(
                    message,
                    retry: _error != null ? _retry : null,
                  )
                : ListView.builder(
                    key: PageStorageKey(_scope),
                    controller: _listScroll,
                    padding: const EdgeInsets.only(bottom: KSpace.sm),
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    itemCount: page.groups.length + page.entries.length,
                    itemBuilder: (context, index) {
                      if (index < page.groups.length) {
                        final g = page.groups[index];
                        final row = _WorkspaceItem(
                          key: Key('workspace-child-${g.id}'),
                          title: g.name,
                          leading: _WorkspaceBadge(
                            glyph: Glyph.folder,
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
                      final section =
                          _scope.kind != ScopeKindView.group && !_inRecycle
                          ? _section(entry)
                          : null;
                      final row = ConstrainedBox(
                        constraints: BoxConstraints(minHeight: ui.metrics.row),
                        child: _WorkspaceItem(
                          key: Key('entry-${entry.id}'),
                          title: title,
                          subtitle: entry.safeNote ? null : entry.username,
                          group: query.isEmpty || entry.safeNote
                              ? null
                              : entry.groupName,
                          selected: _selected?.id == entry.id,
                          leading: _EntryBadge(
                            entry: entry,
                            session: _start!.session,
                          ),
                          trailing: entry.favorite
                              ? GlyphIcon(
                                  Glyph.star,
                                  filled: true,
                                  size: KIconSize.sm,
                                  color: c.favorite,
                                )
                              : null,
                          onTap: () => _select(entry),
                        ),
                      );
                      return Column(
                        key: entry.id == _savedEntryId ? _savedEntryKey : null,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (section != null &&
                              (offset == 0 ||
                                  _section(page.entries[offset - 1]) !=
                                      section))
                            Padding(
                              padding: const EdgeInsets.fromLTRB(
                                KSpace.sm,
                                KSpace.sm,
                                0,
                                KSpace.xs,
                              ),
                              child: Text(
                                section,
                                style: ui.style(
                                  ui.type.caption,
                                  color: c.onSurfaceVariant,
                                ),
                              ),
                            ),
                          if (_canWrite && !ui.touch)
                            _EntryStructureMenu(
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
          if (page != null && _error == null) ...[
            Divider(height: KStroke.border, color: c.outline),
            Padding(
              padding: const EdgeInsets.only(top: KSpace.xs),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: ui.metrics.target),
                child: Row(
                  children: [
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: KSpace.xs,
                        ),
                        child: Text(
                          [
                            if (page.groups.isNotEmpty)
                              '${page.groups.length} 个分组',
                            '${page.total} 个条目',
                          ].join(' · '),
                          style: ui.style(
                            ui.type.caption,
                            color: c.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                    if (page.pages > 1) ...[
                      KIconAction(
                        label: '上一页',
                        glyph: Glyph.back,
                        onPressed: _page > 0
                            ? () => _turnPage(_page - 1)
                            : null,
                      ),
                      Text(
                        '${_page + 1} / ${page.pages}',
                        style: ui.style(ui.type.caption),
                      ),
                      RotatedBox(
                        quarterTurns: 2,
                        child: KIconAction(
                          label: '下一页',
                          glyph: Glyph.back,
                          onPressed: _page + 1 < page.pages
                              ? () => _turnPage(_page + 1)
                              : null,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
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
    this.selected = false,
  });
  final String title;
  final String? subtitle, group;
  final Widget leading;
  final Widget? trailing;
  final bool selected;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    return KListAction(
      label: [
        title,
        if (subtitle?.isNotEmpty ?? false) subtitle!,
        if (group?.isNotEmpty ?? false) group!,
      ].join('，'),
      selected: selected,
      onPressed: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: KSpace.sm,
          vertical: KSpace.sm,
        ),
        child: Row(
          children: [
            leading,
            const SizedBox(width: KSpace.md),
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
                    _SummaryLine(username: subtitle ?? '', group: group ?? ''),
                ],
              ),
            ),
            if (trailing != null) ...[
              const SizedBox(width: KSpace.xs),
              trailing!,
            ],
          ],
        ),
      ),
    );
  }
}

class _SummaryLine extends StatelessWidget {
  const _SummaryLine({required this.username, required this.group});
  final String username, group;
  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final style = DefaultTextStyle.of(context).style.merge(
      ui.style(ui.type.rowSubtitle, color: ui.colors.onSurfaceVariant),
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
            constraints: BoxConstraints(maxWidth: box.maxWidth * .4),
            child: line('· $group'),
          ),
        ],
      ),
    );
  }
}

class _WorkspaceBadge extends StatelessWidget {
  const _WorkspaceBadge({
    required this.glyph,
    required this.fill,
    required this.ink,
  });
  final Glyph glyph;
  final Color fill, ink;
  @override
  Widget build(BuildContext context) => Container(
    width: KIconSize.entrySlot,
    height: KIconSize.entrySlot,
    decoration: BoxDecoration(
      color: fill,
      borderRadius: BorderRadius.circular(KRadius.chip),
    ),
    alignment: Alignment.center,
    child: GlyphIcon(glyph, size: KIconSize.md, color: ink),
  );
}

class _EntryBadge extends StatefulWidget {
  const _EntryBadge({
    required this.entry,
    required this.session,
    this.large = false,
  });
  final BrowseEntryView entry;
  final String session;
  final bool large;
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
    if (old.entry.id != widget.entry.id ||
        old.entry.customIconId != widget.entry.customIconId ||
        old.session != widget.session) {
      _release();
      _load();
    }
  }

  void _load() {
    if (widget.entry.customIconId == null) return;
    try {
      final bytes = workspaceIcon(session: widget.session, id: widget.entry.id);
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
    final c = KUi.of(context).colors;
    // KeePass PwIcon values describe artwork only. Reading behavior follows the Rust projection.
    final id = widget.entry.iconId;
    final (art, ink, fill) = widget.entry.safeNote
        ? (EntryArt.note, c.onOrangeC, c.orangeC)
        : switch (id) {
            3 ||
            18 ||
            23 ||
            29 ||
            30 => (EntryArt.terminal, c.onRoseC, c.roseC),
            5 || 9 || 58 => (EntryArt.identity, c.onBlueC, c.blueC),
            7 ||
            10 ||
            22 ||
            41 ||
            44 ||
            56 => (EntryArt.note, c.onOrangeC, c.orangeC),
            37 || 66 => (EntryArt.card, c.onRoseC, c.roseC),
            8 || 12 || 35 => (EntryArt.wifi, c.onTealC, c.tealC),
            19 || 25 || 40 => (EntryArt.key, c.onOrangeC, c.orangeC),
            _ => switch (_entryTone(c, widget.entry.id)) {
              (final ink, final fill) => (EntryArt.key, ink, fill),
            },
          };
    final slot = widget.large ? KIconSize.entrySlotDetail : KIconSize.entrySlot;
    final mark = widget.large ? KIconSize.entryArtDetail : KIconSize.md;
    final radius = widget.large ? KRadius.entryDetail : KRadius.control;
    final fallback =
        !widget.entry.safeNote && (id == 19 || id == 25 || id == 40)
        ? Icon(Icons.email_outlined, size: mark, color: ink)
        : EntryArtIcon(art, size: mark, color: ink, cutout: fill);
    return Container(
      width: slot,
      height: slot,
      alignment: Alignment.center,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(radius),
      ),
      child: _image == null
          ? fallback
          : Image(
              image: _image!,
              width: slot,
              height: slot,
              fit: BoxFit.contain,
              excludeFromSemantics: true,
              errorBuilder: (_, _, _) => fallback,
            ),
    );
  }
}

/// 按条目身份稳定分配三组配色（珊瑚粉、湖水青、杏橙），与 ui.md 一致。
(Color, Color) _entryTone(KColors c, String entryId) {
  var hash = 0;
  for (final unit in entryId.codeUnits) {
    hash = (hash * 31 + unit) & 0x7fffffff;
  }
  return switch (hash % 3) {
    0 => (c.onRoseC, c.roseC),
    1 => (c.onTealC, c.tealC),
    _ => (c.onOrangeC, c.orangeC),
  };
}
