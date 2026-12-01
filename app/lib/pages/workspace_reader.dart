part of 'app_shell.dart';

class _WorkspaceReader extends StatefulWidget {
  const _WorkspaceReader({
    super.key,
    required this.session,
    required this.entry,
    required this.host,
    required this.onFavorite,
    required this.favorite,
    required this.onMedia,
    required this.hideRevealed,
    this.onBack,
    this.onEdit,
    this.onStructure,
    this.editFocus,
  });

  final String session;
  final BrowseEntryView entry;
  final EffectHost host;
  final VoidCallback onFavorite;
  final bool favorite, hideRevealed;
  final ValueChanged<_ReaderMediaRequest> onMedia;
  final VoidCallback? onBack;
  final VoidCallback? onEdit;
  final ValueChanged<_StructureRequest>? onStructure;
  final FocusNode? editFocus;

  @override
  State<_WorkspaceReader> createState() => _WorkspaceReaderState();
}

class _WorkspaceReaderState extends State<_WorkspaceReader> {
  EntryDetailView? _detail;
  OpenErrorView? _error;

  @override
  void initState() {
    super.initState();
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
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final d = _detail;
    final entry = widget.entry;
    final modified = entry.modifiedAt;
    final modifiedDate = modified == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(
            modified.toInt() * Duration.millisecondsPerSecond,
          );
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
                          visibleTitle: entry.title,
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
                                            child: IdentityGlyphIcon(
                                              IdentityGlyph.folder,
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
                        if (widget.onEdit != null)
                          KButton(
                            '编辑',
                            key: const Key('workspace-edit-entry'),
                            focusNode: widget.editFocus,
                            kind: KButtonKind.tonal,
                            onPressed: widget.onEdit,
                          ),
                        if (widget.onStructure case final submit?) ...[
                          if (entry.recycled)
                            KButton(
                              '恢复',
                              key: const Key('workspace-entry-restore'),
                              kind: KButtonKind.tonal,
                              onPressed: () => submit(
                                _StructureRequest.entry(
                                  StructureIntentKindView.restore,
                                  entry.id,
                                ),
                              ),
                            ),
                          _EntryStructureMenu(entry: entry, onOpen: submit),
                        ],
                      ],
                    ),
                    const SizedBox(height: KSpace.xl),
                    _ReaderFields(
                      fields: d.fields,
                      safeNote: entry.safeNote,
                      hideRevealed: widget.hideRevealed,
                      onReveal: (key) => workspaceReveal(
                        session: widget.session,
                        id: entry.id,
                        key: key,
                      ),
                      onCopy: _copy,
                      onWebsite: entry.recycled ? null : _openWebsite,
                    ),
                    _WorkspaceTotp(
                      key: ValueKey(widget.entry.id),
                      session: widget.session,
                      entryId: widget.entry.id,
                      host: widget.host,
                    ),
                    _WorkspaceReaderMedia(
                      session: widget.session,
                      entry: entry,
                      host: widget.host,
                      onOpen: widget.onMedia,
                    ),
                    if (modifiedDate != null)
                      Padding(
                        padding: const EdgeInsets.only(top: KSpace.lg),
                        child: Text(
                          '最近修改 · ${modifiedDate.toIso8601String().split('T').first}',
                          style: ui.style(
                            ui.type.caption,
                            color: c.onSurfaceVariant,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
      ],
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
