part of 'app_shell.dart';

class _WorkspaceReader extends StatefulWidget {
  const _WorkspaceReader({
    super.key,
    required this.session,
    required this.entry,
    required this.host,
    required this.onFavorite,
    required this.favorite,
    this.onBack,
  });

  final String session;
  final BrowseEntryView entry;
  final EffectHost host;
  final VoidCallback onFavorite;
  final bool favorite;
  final VoidCallback? onBack;

  @override
  State<_WorkspaceReader> createState() => _WorkspaceReaderState();
}

class _WorkspaceReaderState extends State<_WorkspaceReader>
    with WidgetsBindingObserver {
  EntryDetailView? _detail;
  OpenErrorView? _error;
  final _reveals = <String, ({String value, int deadline, Timer timer})>{};
  bool _expandedNotes = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _read();
  }

  void _read() {
    try {
      _detail = workspaceEntry(session: widget.session, id: widget.entry.id);
      _error = null;
    } on OpenErrorView catch (error) {
      _detail = null;
      _error = error;
    }
  }

  void _hide(String key) => _reveals.remove(key)?.timer.cancel();

  void _toggle(String key) {
    if (_reveals.containsKey(key)) {
      setState(() => _hide(key));
      return;
    }
    try {
      final grant = workspaceReveal(
        session: widget.session,
        id: widget.entry.id,
        key: key,
      );
      final deadline = grant.deadlineMs.toInt();
      final remaining = deadline - DateTime.now().millisecondsSinceEpoch;
      if (remaining <= 0) return;
      final timer = Timer(Duration(milliseconds: remaining), () {
        if (mounted) setState(() => _hide(key));
      });
      setState(
        () => _reveals[key] = (
          value: grant.value,
          deadline: deadline,
          timer: timer,
        ),
      );
    } on OpenErrorView catch (error) {
      showToast(context, errorText(error));
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      final now = DateTime.now().millisecondsSinceEpoch;
      final expired = _reveals.keys
          .where((key) => _reveals[key]!.deadline <= now)
          .toList();
      if (expired.isNotEmpty) setState(() => expired.forEach(_hide));
    }
  }

  Future<void> _openWebsite() async {
    try {
      await widget.host.run(
        workspaceOpenWebsite(session: widget.session, id: widget.entry.id),
      );
    } on OpenErrorView catch (error) {
      if (mounted) showToast(context, errorText(error));
    }
  }

  Future<void> _copy(String key) async {
    try {
      await widget.host.run(
        workspaceCopy(session: widget.session, id: widget.entry.id, key: key),
      );
    } on OpenErrorView catch (error) {
      if (mounted) showToast(context, errorText(error));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    for (final grant in _reveals.values) {
      grant.timer.cancel();
    }
    _reveals.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final d = _detail;
    final entry = widget.entry;
    final allFields =
        d?.fields
            .where(
              (f) =>
                  (f.key != 'Title' || f.protected) &&
                  (f.protected || (f.value?.isNotEmpty ?? false)),
            )
            .toList() ??
        [];
    const order = ['Title', 'UserName', 'Password', 'URL', 'Notes'];
    int rank(String key) {
      final i = order.indexOf(key);
      return i < 0 ? order.length : i;
    }

    allFields.sort((a, b) {
      final position = rank(a.key).compareTo(rank(b.key));
      return position == 0 ? a.key.compareTo(b.key) : position;
    });
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.onBack != null)
          Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsetsDirectional.only(start: KSpace.sm),
              child: KIconAction(
                key: const Key('workspace-back'),
                label: '返回',
                glyph: Glyph.back,
                onPressed: widget.onBack,
              ),
            ),
          ),
        if (d == null)
          Expanded(
            child: _WorkspaceMessage(
              errorText(_error),
              retry: () => setState(_read),
            ),
          )
        else
          Expanded(
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: KLayout.editorMax),
                child: ListView(
                  key: PageStorageKey('reader-${entry.id}'),
                  padding: EdgeInsets.all(ui.metrics.pageInset),
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _EntryBadge(
                          entry: entry,
                          session: widget.session,
                          large: true,
                        ),
                        const SizedBox(width: KSpace.md),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                entry.title ?? '（无标题）',
                                style: ui.style(ui.type.title),
                              ),
                              const SizedBox(height: KSpace.xs),
                              Wrap(
                                spacing: KSpace.sm,
                                runSpacing: KSpace.xs,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  if (entry.groupName.isNotEmpty)
                                    Text.rich(
                                      TextSpan(
                                        children: [
                                          WidgetSpan(
                                            alignment:
                                                PlaceholderAlignment.middle,
                                            child: GlyphIcon(
                                              Glyph.folder,
                                              size: KIconSize.sm,
                                              color: c.onSurfaceVariant,
                                            ),
                                          ),
                                          TextSpan(
                                            text: '  ${entry.groupName}',
                                          ),
                                        ],
                                      ),
                                      style: ui.style(
                                        ui.type.caption,
                                        color: c.onSurfaceVariant,
                                      ),
                                    ),
                                  for (final tag in d.tags)
                                    Container(
                                      decoration: BoxDecoration(
                                        color: c.tealC,
                                        borderRadius: BorderRadius.circular(
                                          KRadius.chip,
                                        ),
                                      ),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: KControlShared.chipPadH,
                                        vertical: KControlShared.chipPadV,
                                      ),
                                      child: Text(
                                        tag,
                                        style: ui.style(
                                          ui.type.caption,
                                          color: c.onTealC,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        if (!entry.recycled)
                          KIconAction(
                            key: const Key('workspace-favorite'),
                            label: widget.favorite ? '取消收藏' : '收藏条目',
                            glyph: Glyph.star,
                            selected: widget.favorite,
                            onPressed: widget.onFavorite,
                          ),
                      ],
                    ),
                    if (allFields.isNotEmpty) ...[
                      const SizedBox(height: KSpace.xl),
                      DecoratedBox(
                        decoration: BoxDecoration(
                          color: c.surface,
                          border: Border.all(color: c.outline),
                          borderRadius: BorderRadius.circular(KRadius.row),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: KSpace.md,
                          ),
                          child: Column(
                            children: [
                              for (final (index, f) in allFields.indexed) ...[
                                if (index > 0)
                                  Divider(
                                    height: KStroke.border,
                                    color: c.outline,
                                  ),
                                _field(context, f),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ],
                    _WorkspaceTotp(
                      key: ValueKey(widget.entry.id),
                      session: widget.session,
                      entryId: widget.entry.id,
                      host: widget.host,
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _field(BuildContext context, FieldViewDto f) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final (label, icon, ink, fill) = switch (f.key) {
      'Password' => ('密码', Glyph.lock, c.onRoseC, c.roseC),
      'UserName' => ('用户名', Glyph.identity, c.onBlueC, c.blueC),
      'URL' => ('网址', Glyph.globe, c.onTealC, c.tealC),
      'Notes' => ('备注', Glyph.note, c.onOrangeC, c.orangeC),
      'Title' => ('标题', Glyph.note, c.onNeutralC, c.neutralC),
      _ => (f.key, Glyph.note, c.onNeutralC, c.neutralC),
    };
    final grant = _reveals[f.key];
    final visible =
        grant != null && DateTime.now().millisecondsSinceEpoch < grant.deadline;
    final value = f.protected
        ? (visible ? grant.value : '••••••••')
        : (f.value ?? '');
    return Padding(
      key: Key('field-${f.key}'),
      padding: const EdgeInsets.symmetric(vertical: KSpace.md),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _WorkspaceBadge(glyph: icon, fill: fill, ink: ink),
          const SizedBox(width: KSpace.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: ui.style(
                    ui.type.fieldLabel,
                    color: c.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: KSpace.xs),
                if (f.key == 'Notes' && !widget.entry.safeNote && !f.protected)
                  _ReaderNotes(
                    text: value,
                    expanded: _expandedNotes,
                    onToggle: () =>
                        setState(() => _expandedNotes = !_expandedNotes),
                  )
                else if (f.protected)
                  Text(value, style: ui.style(ui.type.body))
                else
                  SelectionArea(
                    child: Text(
                      value,
                      style: ui.style(
                        ui.type.body,
                        color: f.key == 'URL' ? c.primary : null,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (f.protected)
            KIconAction(
              key: Key('reveal-${f.key}'),
              glyph: visible ? Glyph.eyeOff : Glyph.eye,
              label: '${visible ? '隐藏' : '显示'}$label',
              onPressed: () => _toggle(f.key),
            ),
          if (f.key == 'URL' && !widget.entry.recycled)
            KIconAction(
              key: const Key('workspace-open-website'),
              label: '打开网址',
              glyph: Glyph.openWebsite,
              preventRepeat: true,
              onPressed: f.protected && !visible ? null : _openWebsite,
            ),
          KIconAction(
            key: Key('copy-${f.key}'),
            label: '复制$label',
            glyph: Glyph.copy,
            preventRepeat: true,
            onPressed: () => _copy(f.key),
          ),
        ],
      ),
    );
  }
}

class _ReaderNotes extends StatelessWidget {
  const _ReaderNotes({
    required this.text,
    required this.expanded,
    required this.onToggle,
  });
  final String text;
  final bool expanded;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final ui = KUi.of(context);
      final style = ui.style(ui.type.body);
      final metrics = TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 3,
      )..layout(maxWidth: box.maxWidth);
      final long = metrics.didExceedMaxLines;
      metrics.dispose();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (long && !expanded)
            Text(
              text,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: style,
            )
          else
            SelectionArea(child: Text(text, style: style)),
          if (long)
            KButton(
              expanded ? '收起备注' : '展开备注',
              kind: KButtonKind.quiet,
              onPressed: onToggle,
            ),
        ],
      );
    },
  );
}
