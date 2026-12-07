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
    this.recycleEnabled,
    this.editFocus,
  });

  final String session;
  final BrowseEntryView entry;
  final EffectHost host;
  final VoidCallback onFavorite;
  final bool favorite, hideRevealed;
  final bool? recycleEnabled;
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
      if (mounted) showToast(context, errorText(error), tone: KToastTone.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final titleStyle = ui.style(_workspaceTitleRole(ui));
    final d = _detail;
    final entry = widget.entry;
    final modified = entry.modifiedAt;
    final modifiedDate = modified == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(
            modified.toInt() * Duration.millisecondsPerSecond,
          );
    final single = widget.onBack != null;
    final actions = <Widget>[
      if (widget.onEdit != null)
        KButton(
          '编辑',
          key: const Key('workspace-edit-entry'),
          focusNode: widget.editFocus,
          kind: KButtonKind.tonal,
          onPressed: widget.onEdit,
        ),
      if (widget.onStructure case final submit? when entry.recycled)
        KButton(
          '恢复',
          key: const Key('workspace-entry-restore'),
          kind: KButtonKind.tonal,
          onPressed: () => submit(
            _StructureRequest.entry(StructureIntentKindView.restore, entry.id),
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
      if (widget.onStructure case final submit?)
        _EntryStructureMenu(
          entry: entry,
          recycleEnabled: widget.recycleEnabled,
          onOpen: submit,
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.onBack case final back?)
          _WorkspaceEntryToolbar(
            children: [
              KIconAction(
                key: const Key('workspace-back'),
                style: KIconActionStyle.liquidToolbar,
                label: '返回',
                glyph: Glyph.back,
                onPressed: back,
              ),
              const Spacer(),
              if (d != null) ...actions,
            ],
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
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!single && KWindowChrome.paddingOf(context).top > 0)
                  SizedBox(
                    height: KWindowChrome.paddingOf(context).top,
                    child: const KWindowDragArea(),
                  ),
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(
                      bottom: single
                          ? KWindowChrome.paddingOf(context).bottom
                          : 0,
                    ),
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(
                          maxWidth: KLayout.editorMax,
                        ),
                        child: ListView(
                          key: PageStorageKey('reader-${entry.id}'),
                          padding: _workspaceEntryPadding(
                            context,
                            ui,
                            hasToolbar: single,
                            hasBottomBar: single,
                          ),
                          children: [
                            _WorkspaceEntryIdentity(
                              badge: _EntryBadge(
                                entry: entry,
                                visibleTitle: entry.title,
                                session: widget.session,
                                large: true,
                                compact:
                                    MediaQuery.sizeOf(context).width <
                                    KBreakpoint.medium,
                              ),
                              title: Text(
                                entry.title ?? '（无标题）',
                                key: const Key('workspace-reader-title'),
                                style: titleStyle,
                                strutStyle: StrutStyle.fromTextStyle(
                                  titleStyle,
                                  forceStrutHeight: true,
                                ),
                              ),
                              metadata: _WorkspaceReadingLocation(
                                entry.groupName,
                              ),
                              actions: single
                                  ? null
                                  : Row(
                                      mainAxisAlignment: MainAxisAlignment.end,
                                      spacing: KSpace.xs,
                                      children: actions,
                                    ),
                            ),
                            const SizedBox(height: KSpace.fieldGap),
                            _ReaderFields(
                              heading: const _WorkspaceFieldsHeading(),
                              fields: d.fields,
                              safeNote: entry.safeNote,
                              hideRevealed: widget.hideRevealed,
                              onReveal: (key) => workspaceReveal(
                                session: widget.session,
                                id: entry.id,
                                key: key,
                              ),
                              onCopy: (key) => widget.host.run(
                                workspaceCopy(
                                  session: widget.session,
                                  id: entry.id,
                                  key: key,
                                ),
                              ),
                              onWebsite: entry.recycled ? null : _openWebsite,
                            ),
                            if (d.tags.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: KSpace.lg),
                                child: Wrap(
                                  spacing: KSpace.sm,
                                  runSpacing: KSpace.sm,
                                  children: [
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
                ),
              ],
            ),
          ),
      ],
    );
  }
}

KTypeRole _workspaceTitleRole(KUi ui) => KTypeRole(
  ui.type.title.size,
  ui.type.title.line,
  KTypeTokens.workspaceHeading.weight,
);

double _workspaceEntryInset(BuildContext context) =>
    MediaQuery.sizeOf(context).width < KBreakpoint.medium
    ? KSpace.lg
    : KSpace.entryInsetDesktop;

double _workspaceFieldRowInset(BuildContext context) =>
    MediaQuery.sizeOf(context).width < KBreakpoint.medium
    ? KSpace.entryRowCompact
    : KSpace.sm;

EdgeInsetsGeometry _workspaceEntryPadding(
  BuildContext context,
  KUi ui, {
  required bool hasToolbar,
  bool hasBottomBar = false,
}) {
  final compact = MediaQuery.sizeOf(context).width < KBreakpoint.medium;
  final chrome = KWindowChrome.directionalPaddingOf(context);
  final inset = _workspaceEntryInset(context);
  return EdgeInsetsDirectional.fromSTEB(
    inset + (compact ? chrome.start : 0),
    hasToolbar ? KSpace.lg : KWindowChrome.topBarSpacing(context) - chrome.top,
    inset + chrome.end,
    ui.metrics.pageInset + (hasBottomBar ? 0 : chrome.bottom),
  );
}

class _WorkspaceEntryToolbar extends StatelessWidget {
  const _WorkspaceEntryToolbar({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final compact = MediaQuery.sizeOf(context).width < KBreakpoint.medium;
    final chrome = KWindowChrome.directionalPaddingOf(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (chrome.top > 0)
          SizedBox(height: chrome.top, child: const KWindowDragArea()),
        SafeArea(
          bottom: false,
          left: false,
          right: false,
          child: Padding(
            padding: EdgeInsetsDirectional.fromSTEB(
              ui.metrics.pageInset + (compact ? chrome.start : 0),
              KWindowChrome.topBarSpacing(context, fallback: KSpace.md) -
                  chrome.top,
              ui.metrics.pageInset + chrome.end,
              KSpace.xs,
            ),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: ui.actionExtent),
              child: Row(spacing: KSpace.xs, children: children),
            ),
          ),
        ),
      ],
    );
  }
}

class _WorkspaceEntryIdentity extends StatelessWidget {
  const _WorkspaceEntryIdentity({
    required this.badge,
    required this.title,
    required this.metadata,
    this.issue,
    this.actions,
  });

  final Widget badge, title, metadata;
  final Widget? issue, actions;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: KSpace.md,
      children: [
        badge,
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: KSpace.xs,
            children: [title, ?issue, metadata],
          ),
        ),
        if (actions case final actions?)
          SizedBox(width: _actionsWidth(ui), child: actions),
      ],
    );
  }

  // Keep the title's wrapping width when read and edit commands are exchanged.
  double _actionsWidth(KUi ui) {
    final painter = TextPainter(
      textDirection: Directionality.of(ui.context),
      textScaler: MediaQuery.textScalerOf(ui.context),
      maxLines: 1,
    );
    var buttonWidth = KControlShared.buttonMinWidth;
    for (final label in ['编辑', '恢复']) {
      painter.text = TextSpan(text: label, style: ui.style(ui.type.control));
      painter.layout();
      final width = painter.width + 2 * ui.metrics.buttonPadH;
      if (width > buttonWidth) buttonWidth = width;
    }
    painter.dispose();
    return 2 * (ui.metrics.target + KSpace.xs) + buttonWidth;
  }
}

class _WorkspaceReadingLocation extends StatelessWidget {
  const _WorkspaceReadingLocation(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final ink = ui.colors.onSurfaceVariant;
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: ui.actionExtent),
      child: label.isEmpty
          ? const SizedBox.shrink()
          : Align(
              alignment: AlignmentDirectional.centerStart,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: KSpace.iconLabel,
                children: [
                  GlyphIcon(Glyph.folder, size: KIconSize.sm, color: ink),
                  Flexible(
                    child: Text(
                      label,
                      style: ui.style(ui.type.caption, color: ink),
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}

class _WorkspaceFieldsHeading extends StatelessWidget {
  const _WorkspaceFieldsHeading({this.trailing});

  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: ui.actionExtent),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '字段',
              style: ui
                  .style(ui.type.control, color: ui.colors.onSurfaceVariant)
                  .copyWith(fontWeight: KTypeTokens.medium),
            ),
          ),
          ?trailing,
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
            KListAction(
              label: expanded ? '收起备注' : '展开备注',
              onPressed: onToggle,
              child: Align(
                widthFactor: 1,
                alignment: AlignmentDirectional.centerStart,
                child: Text(
                  expanded ? '收起备注' : '展开备注',
                  style: ui.style(ui.type.control, color: ui.colors.primary),
                ),
              ),
            ),
        ],
      );
    },
  );
}
