part of 'app_shell.dart';

sealed class _ReaderMediaRequest {
  const _ReaderMediaRequest(this.entryId, this.origin);

  final String entryId;
  final FocusNode origin;
}

class _ReadHistoryRequest extends _ReaderMediaRequest {
  const _ReadHistoryRequest(
    super.entryId,
    super.origin,
    this.title,
    this.versions,
  );

  final String? title;
  final List<WorkspaceHistoryVersionView> versions;
}

class _ReadAttachmentRequest extends _ReaderMediaRequest {
  const _ReadAttachmentRequest(super.entryId, super.origin, this.attachment);

  final WorkspaceAttachmentView attachment;
}

/// Current attachments and a count of the versions in the opened snapshot.
class _WorkspaceReaderMedia extends StatefulWidget {
  const _WorkspaceReaderMedia({
    required this.session,
    required this.entry,
    required this.host,
    required this.onOpen,
  });

  final String session;
  final BrowseEntryView entry;
  final EffectHost host;
  final ValueChanged<_ReaderMediaRequest> onOpen;

  @override
  State<_WorkspaceReaderMedia> createState() => _WorkspaceReaderMediaState();
}

class _WorkspaceReaderMediaState extends State<_WorkspaceReaderMedia> {
  final _historyFocus = FocusNode();
  List<WorkspaceAttachmentView> _attachments = const [];
  List<WorkspaceHistoryVersionView> _versions = const [];
  OpenErrorView? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    try {
      final id = widget.entry.id;
      _attachments = workspaceAttachments(session: widget.session, entryId: id);
      _versions = workspaceHistory(session: widget.session, entryId: id);
      _error = null;
    } on OpenErrorView catch (error) {
      _error = error;
    }
  }

  @override
  void dispose() {
    _historyFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final count = '${_versions.length} 个版本';
    final historyRow = ConstrainedBox(
      constraints: BoxConstraints(
        minHeight: math.max(ui.metrics.target, KLayout.historyRowHeight),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: KSpace.sm),
        child: Row(
          spacing: KSpace.sm,
          children: [
            GlyphIcon(
              Glyph.versions,
              size: KIconSize.md,
              color: c.onSurfaceVariant,
            ),
            Expanded(
              child: Text(
                '条目历史',
                style: ui.style(
                  ui.type.body,
                  color: _versions.isEmpty ? c.onSurfaceVariant : c.onSurface,
                ),
              ),
            ),
            Text(
              count,
              style: ui.style(ui.type.caption, color: c.onSurfaceVariant),
            ),
            if (_versions.isNotEmpty)
              RotatedBox(
                quarterTurns: 2,
                child: GlyphIcon(
                  Glyph.back,
                  size: KIconSize.md,
                  color: c.onSurfaceVariant,
                ),
              ),
          ],
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(top: KSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _WorkspaceRelatedFields(
            key: ValueKey(widget.entry.id),
            session: widget.session,
            entryId: widget.entry.id,
            host: widget.host,
            attachments: [
              if (_error == null)
                for (final attachment in _attachments)
                  _AttachmentRow(
                    key: ValueKey(attachment.id),
                    attachment: attachment,
                    onExport: () => _exportAttachment(
                      context,
                      host: widget.host,
                      session: widget.session,
                      entryId: widget.entry.id,
                      attachmentId: attachment.id,
                    ),
                    onPreview: attachment.previewable
                        ? (origin) => widget.onOpen(
                            _ReadAttachmentRequest(
                              widget.entry.id,
                              origin,
                              attachment,
                            ),
                          )
                        : null,
                  ),
            ],
          ),
          if (_error case final error?) ...[
            Text(
              errorText(error),
              style: ui.style(ui.type.caption, color: c.error),
            ),
            KButton('重试读取附件和历史', onPressed: () => setState(_load)),
          ] else if (_versions.isEmpty)
            Semantics(
              key: const Key('workspace-history'),
              label: '条目历史，$count',
              child: ExcludeSemantics(child: historyRow),
            )
          else
            KListAction(
              key: const Key('workspace-history'),
              label: '条目历史，$count',
              focusNode: _historyFocus,
              onPressed: () => widget.onOpen(
                _ReadHistoryRequest(
                  widget.entry.id,
                  _historyFocus,
                  widget.entry.title,
                  _versions,
                ),
              ),
              child: historyRow,
            ),
        ],
      ),
    );
  }
}

/// Current and historical attachments share the same identity row.
class _AttachmentRow extends StatefulWidget {
  const _AttachmentRow({
    super.key,
    required this.attachment,
    this.onPreview,
    this.onExport,
  });

  final WorkspaceAttachmentView attachment;
  final ValueChanged<FocusNode>? onPreview;
  final Future<void> Function()? onExport;

  @override
  State<_AttachmentRow> createState() => _AttachmentRowState();
}

class _AttachmentRowState extends State<_AttachmentRow> {
  final _previewFocus = FocusNode();
  bool _exporting = false;

  Future<void> _export() async {
    setState(() => _exporting = true);
    try {
      await widget.onExport!();
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  void dispose() {
    _previewFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final file = widget.attachment;
    return Padding(
      padding: EdgeInsets.symmetric(vertical: _workspaceFieldRowInset(context)),
      child: Row(
        spacing: KSpace.sm,
        children: [
          _workspaceFieldBadge(
            context,
            const IdentityGlyphIcon(IdentityGlyph.paperclip),
            c.orangeC,
            c.onOrangeC,
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _AttachmentName(name: file.name),
                Text(
                  _formatAttachmentSize(file.size),
                  style: ui.style(ui.type.caption, color: c.onSurfaceVariant),
                ),
              ],
            ),
          ),
          if (widget.onPreview case final preview?)
            KIconAction(
              key: const Key('workspace-attachment-preview'),
              style: KIconActionStyle.round,
              label: '预览 ${file.name}',
              glyph: Glyph.eye,
              focusNode: _previewFocus,
              onPressed: () => preview(_previewFocus),
            ),
          if (widget.onExport != null)
            KIconAction(
              key: const Key('workspace-attachment-export'),
              style: KIconActionStyle.round,
              label: '保存到本机 ${file.name}',
              glyph: Glyph.download,
              preventRepeat: true,
              onPressed: _exporting ? null : _export,
            ),
        ],
      ),
    );
  }
}

String _formatAttachmentSize(BigInt size) {
  const kilobyte = 1024;
  const megabyte = kilobyte * kilobyte;
  if (size < BigInt.from(kilobyte)) return '$size B';
  if (size < BigInt.from(megabyte)) {
    return '${(size.toDouble() / kilobyte).toStringAsFixed(1)} KiB';
  }
  final amount = '${(size.toDouble() / megabyte).toStringAsFixed(1)} MiB';
  return size >= BigInt.from(10 * megabyte) ? '$amount · 较大附件，保存可能较慢' : amount;
}

class _AttachmentName extends StatelessWidget {
  const _AttachmentName({required this.name});

  final String name;
  static final _suffix = RegExp(
    r'(?:[._ -](?:v(?:ersion)?[._ -]?)?\d+(?:[._-]\d+)*)?\.[^./]{1,12}$',
    caseSensitive: false,
  );

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final style = ui.style(ui.type.rowTitle);
    final suffix = _suffix.firstMatch(name);
    final stem = name
        .substring(0, suffix?.start ?? name.length)
        .characters
        .toList();
    final split = stem.length > 8 ? stem.length - 3 : stem.length;
    final tail = stem.skip(split).join() + (suffix?.group(0) ?? '');
    return Semantics(
      label: name,
      child: ExcludeSemantics(
        child: LayoutBuilder(
          builder: (context, box) => Row(
            children: [
              Flexible(
                child: Text(
                  stem.take(split).join(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: style,
                ),
              ),
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: box.maxWidth / 2),
                child: Text(
                  tail,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: style,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WorkspaceHistoryPanel extends StatefulWidget {
  const _WorkspaceHistoryPanel({
    super.key,
    required this.request,
    required this.session,
    required this.host,
    required this.compact,
    required this.onClose,
    required this.canDelete,
    required this.onDeleted,
  });

  final _ReadHistoryRequest request;
  final String session;
  final EffectHost host;
  final bool compact;
  final VoidCallback onClose;
  final bool canDelete;
  final VoidCallback onDeleted;

  @override
  State<_WorkspaceHistoryPanel> createState() => _WorkspaceHistoryPanelState();
}

class _WorkspaceHistoryPanelState extends State<_WorkspaceHistoryPanel> {
  final _state = PageStorageBucket();
  final _versionFocus = FocusNode();
  int _selected = 0;
  bool _showVersion = false;
  late List<WorkspaceHistoryVersionView> _versions = widget.request.versions;
  WorkspaceHistoryVersionView? _confirmDelete;
  bool _deleting = false;
  OpenErrorView? _reloadIssue;

  bool dismissDelete() {
    if (_confirmDelete == null) return false;
    if (!_deleting) setState(() => _confirmDelete = null);
    return true;
  }

  bool backToVersions() {
    if (dismissDelete()) return true;
    if (!widget.compact || !_showVersion) return false;
    setState(() => _showVersion = false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _versionFocus.requestFocus();
    });
    return true;
  }

  void _select(int index) {
    setState(() {
      _selected = index;
      _showVersion = true;
    });
  }

  void reloadAfterSettingsChange() {
    if (_deleting) return;
    setState(() {
      _confirmDelete = null;
      _reloadVersions();
    });
  }

  void _reloadVersions() {
    try {
      _versions = workspaceHistory(
        session: widget.session,
        entryId: widget.request.entryId,
      );
      _reloadIssue = null;
    } on OpenErrorView catch (error) {
      _versions = const [];
      _reloadIssue = error;
    }
    _selected = 0;
    _showVersion = false;
  }

  Future<void> _delete() async {
    final version = _confirmDelete;
    if (version == null || _deleting) return;
    setState(() => _deleting = true);
    try {
      final outcome = await widget.host.runSave(
        workspaceDeleteHistory(
          session: widget.session,
          entryId: widget.request.entryId,
          versionId: version.id,
          confirmed: true,
        ),
      );
      if (!mounted) return;
      if (saveResult(outcome) is! SaveEventView_HistoryDeleted) {
        throw saveIssue(outcome);
      }
      setState(() {
        _confirmDelete = null;
        _reloadVersions();
      });
      widget.onDeleted();
      showToast(context, '已删除历史版本', tone: KToastTone.success);
      if (_versions.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _versionFocus.requestFocus();
        });
      }
    } on DraftSaveIssueView catch (error) {
      if (mounted) {
        setState(() => _confirmDelete = null);
        if (!_isSaveBlock(error)) {
          showToast(context, draftSaveIssueText(error));
        }
      }
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  @override
  void dispose() {
    _versionFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final versions = _versions;
    final compact = widget.compact;
    final list = versions.isEmpty
        ? null
        : ColoredBox(
            color: ui.liquid && !compact
                ? ui.colors.container.withValues(
                    alpha: KStateOpacity.historyListFill,
                  )
                : ui.colors.container,
            child: ListView.builder(
              key: const PageStorageKey('workspace-history-version-list'),
              primary: false,
              padding: const EdgeInsets.all(KSpace.sm),
              itemCount: versions.length,
              itemBuilder: (context, index) {
                final version = versions[index];
                final selected = index == _selected;
                final title = _historyDate(version);
                final count = version.attachmentCount;
                final subtitle = '$count 个附件';
                return KListAction(
                  key: Key('history-version-$index'),
                  focusNode: selected ? _versionFocus : null,
                  selected: selected,
                  label: count > BigInt.zero ? '$title，$subtitle' : title,
                  onPressed: () => _select(index),
                  child: Padding(
                    padding: const EdgeInsets.all(KSpace.sm),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          title,
                          style: ui
                              .style(
                                ui.type.rowTitle,
                                color: selected
                                    ? ui.colors.onPrimaryContainer
                                    : ui.colors.onSurface,
                              )
                              .copyWith(
                                fontWeight: selected
                                    ? KTypeTokens.medium
                                    : null,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                        ),
                        if (count > BigInt.zero)
                          Text(
                            subtitle,
                            style: ui.style(
                              ui.type.caption,
                              color: selected
                                  ? ui.colors.onPrimaryContainer
                                  : ui.colors.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
          );
    final detail = versions.isEmpty
        ? null
        : _WorkspaceHistoryDetail(
            key: ValueKey(versions[_selected].id),
            session: widget.session,
            entryId: widget.request.entryId,
            version: versions[_selected],
            host: widget.host,
            onBack: compact ? backToVersions : null,
            hideRevealed: _confirmDelete != null,
            onDelete: widget.canDelete
                ? () => setState(() => _confirmDelete = versions[_selected])
                : null,
          );
    final panel = KDialogShell(
      key: ValueKey(versions.isEmpty),
      title: '条目历史',
      leading: _workspaceFieldBadge(
        context,
        const GlyphIcon(Glyph.versions),
        ui.colors.blueC,
        ui.colors.onBlueC,
      ),
      subtitle: switch (widget.request.title) {
        final title? => _HistoryEntryTitle(title: title),
        null => null,
      },
      maxWidth: KReadMedia.historyWidth,
      maxHeight: KReadMedia.historyHeight,
      scrollable: false,
      expandBody: versions.isNotEmpty,
      bodyPadding: EdgeInsets.zero,
      onClose: widget.onClose,
      closeKey: const Key('workspace-media-close'),
      focusClose: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: KSpace.md),
          Divider(
            height: KStroke.border,
            thickness: KStroke.border,
            color: ui.liquid ? ui.workspaceRim : ui.colors.outline,
          ),
          Flexible(
            child: PageStorage(
              bucket: _state,
              child: switch ((list, detail)) {
                (null, _) when _reloadIssue != null => _WorkspaceMessage(
                  errorText(_reloadIssue),
                  retry: () => setState(_reloadVersions),
                ),
                (null, _) => SingleChildScrollView(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      minHeight: KLayout.historyEmptyHeight,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(KSpace.xl),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.center,
                        spacing: KSpace.sm,
                        children: [
                          Container(
                            width: KIconSize.entrySlotDetailCompact,
                            height: KIconSize.entrySlotDetailCompact,
                            decoration: BoxDecoration(
                              color: ui.colors.container,
                              borderRadius: BorderRadius.circular(KRadius.row),
                            ),
                            alignment: Alignment.center,
                            child: GlyphIcon(
                              Glyph.versions,
                              size: KIconSize.emptyMarkArt,
                              color: ui.colors.onSurfaceVariant,
                            ),
                          ),
                          Text(
                            '暂无历史版本',
                            style: ui.style(
                              ui.type.body,
                              color: ui.colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                (final list?, final _) when compact && !_showVersion => list,
                (_, final detail?) when compact => detail,
                (final list?, final detail?) => Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(width: KReadMedia.versionListWidth, child: list),
                    VerticalDivider(
                      color: ui.liquid ? ui.workspaceRim : ui.colors.outline,
                      width: KStroke.border,
                      thickness: KStroke.border,
                    ),
                    Expanded(child: detail),
                  ],
                ),
                _ => const SizedBox.shrink(),
              },
            ),
          ),
        ],
      ),
    );
    final confirmation = _confirmDelete;
    if (confirmation == null) return panel;
    return Stack(
      fit: StackFit.expand,
      children: [
        ExcludeSemantics(child: ExcludeFocus(child: panel)),
        const KModalScrim(dismissible: false),
        FocusScope(
          child: KConfirmation(
            title: '永久删除此历史版本？',
            subject: _historyDate(confirmation),
            detail: '删除后无法恢复。',
            cancel: '取消',
            action: _deleting ? '正在删除…' : '永久删除',
            danger: true,
            onCancel: dismissDelete,
            onAction: () => unawaited(_delete()),
          ),
        ),
      ],
    );
  }
}

class _HistoryEntryTitle extends StatefulWidget {
  const _HistoryEntryTitle({required this.title});

  final String title;

  @override
  State<_HistoryEntryTitle> createState() => _HistoryEntryTitleState();
}

class _HistoryEntryTitleState extends State<_HistoryEntryTitle> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final ui = KUi.of(context);
      final style = ui.style(
        ui.type.caption,
        color: ui.colors.onSurfaceVariant,
      );
      const previewLines = 2;
      final metrics = TextPainter(
        text: TextSpan(text: widget.title, style: style),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: previewLines,
      )..layout(maxWidth: box.maxWidth);
      final truncated = metrics.didExceedMaxLines;
      metrics.dispose();
      if (!truncated) return Text(widget.title, style: style);
      final action = _expanded ? '收起标题' : '查看完整标题';
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_expanded)
            ConstrainedBox(
              constraints: const BoxConstraints(
                maxHeight: KReadMedia.historyTitleExpandedHeight,
              ),
              child: SingleChildScrollView(
                primary: false,
                child: Text(widget.title, style: style),
              ),
            )
          else
            Text(
              widget.title,
              style: style,
              maxLines: previewLines,
              overflow: TextOverflow.ellipsis,
            ),
          KListAction(
            label: action,
            onPressed: () => setState(() => _expanded = !_expanded),
            child: Text(
              action,
              style: ui.style(ui.type.control, color: ui.colors.primary),
            ),
          ),
        ],
      );
    },
  );
}

String _historyDate(WorkspaceHistoryVersionView version) {
  final stamp = version.modifiedAt;
  if (stamp == null) return '时间未知';
  final date = DateTime.fromMillisecondsSinceEpoch(
    stamp.toInt() * Duration.millisecondsPerSecond,
  );
  String twoDigits(int value) => value.toString().padLeft(2, '0');
  return '${date.year}-${twoDigits(date.month)}-${twoDigits(date.day)} '
      '${twoDigits(date.hour)}:${twoDigits(date.minute)}';
}

class _WorkspaceHistoryDetail extends StatefulWidget {
  const _WorkspaceHistoryDetail({
    super.key,
    required this.session,
    required this.entryId,
    required this.version,
    required this.host,
    this.hideRevealed = false,
    this.onBack,
    this.onDelete,
  });

  final String session, entryId;
  final WorkspaceHistoryVersionView version;
  final EffectHost host;
  final VoidCallback? onBack;
  final VoidCallback? onDelete;
  final bool hideRevealed;

  @override
  State<_WorkspaceHistoryDetail> createState() =>
      _WorkspaceHistoryDetailState();
}

class _WorkspaceHistoryDetailState extends State<_WorkspaceHistoryDetail> {
  EntryDetailView? _detail;
  OpenErrorView? _error;
  List<WorkspaceAttachmentView> _attachments = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    try {
      _detail = workspaceHistoryEntry(
        session: widget.session,
        entryId: widget.entryId,
        versionId: widget.version.id,
      );
      _attachments = workspaceAttachments(
        session: widget.session,
        entryId: widget.entryId,
        versionId: widget.version.id,
      );
      _error = null;
    } on OpenErrorView catch (error) {
      _detail = null;
      _attachments = const [];
      _error = error;
    }
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final detail = _detail;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: KSpace.lg,
            vertical: KSpace.xs,
          ),
          child: Row(
            spacing: KSpace.sm,
            children: [
              if (widget.onBack case final back?)
                KIconAction(
                  key: const Key('workspace-history-back'),
                  label: '返回版本列表',
                  glyph: Glyph.back,
                  onPressed: back,
                  autofocus: true,
                ),
              Expanded(
                child: Text(
                  _historyDate(widget.version),
                  style: ui
                      .style(KTypeTokens.workspaceHeading)
                      .copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                ),
              ),
              if (widget.onDelete case final delete?)
                KMenuAnchor(
                  adaptiveSheet: true,
                  sheetTitle: '版本操作',
                  menuChildren: [
                    KMenuRow(
                      key: const Key('workspace-history-delete'),
                      label: '永久删除此版本…',
                      destructive: true,
                      leading: const GlyphIcon(Glyph.trash),
                      onPressed: delete,
                    ),
                  ],
                  builder: (_, menu) => KIconAction(
                    key: const Key('workspace-history-actions'),
                    label: '历史版本操作',
                    glyph: Glyph.more,
                    onPressed: menu.open,
                  ),
                ),
            ],
          ),
        ),
        if (detail == null)
          Expanded(
            child: _WorkspaceMessage(
              errorText(_error),
              retry: () => setState(_load),
            ),
          )
        else
          Expanded(
            child: ListView(
              key: const Key('workspace-history-detail'),
              primary: false,
              padding: const EdgeInsets.symmetric(
                horizontal: KSpace.lg,
                vertical: KSpace.sm,
              ),
              children: [
                _ReaderFields(
                  fields: detail.fields,
                  includeTitle: true,
                  hideRevealed: widget.hideRevealed,
                  onReveal: (key) => workspaceHistoryReveal(
                    session: widget.session,
                    entryId: widget.entryId,
                    versionId: widget.version.id,
                    key: key,
                  ),
                  onCopy: (key) => widget.host.run(
                    workspaceHistoryCopy(
                      session: widget.session,
                      entryId: widget.entryId,
                      versionId: widget.version.id,
                      key: key,
                    ),
                  ),
                ),
                if (_attachments.isNotEmpty) ...[
                  const SizedBox(height: KSpace.md),
                  Text(
                    '附件',
                    style: ui
                        .style(ui.type.control)
                        .copyWith(fontWeight: KTypeTokens.medium),
                  ),
                  const SizedBox(height: KSpace.xs),
                  _workspaceGlassRows(ui, [
                    for (final file in _attachments)
                      _AttachmentRow(
                        key: ValueKey(file.id),
                        attachment: file,
                        onExport: () => _exportAttachment(
                          context,
                          host: widget.host,
                          session: widget.session,
                          entryId: widget.entryId,
                          versionId: widget.version.id,
                          attachmentId: file.id,
                        ),
                      ),
                  ]),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

Future<void> _exportAttachment(
  BuildContext context, {
  required EffectHost host,
  required String session,
  required String entryId,
  required String attachmentId,
  String? versionId,
}) async {
  try {
    await host.run(
      workspaceExportAttachment(
        session: session,
        entryId: entryId,
        versionId: versionId,
        attachmentId: attachmentId,
      ),
    );
  } on OpenErrorView catch (error) {
    if (context.mounted) {
      showToast(context, errorText(error), tone: KToastTone.error);
    }
  }
}

class _WorkspaceAttachmentPreview extends StatefulWidget {
  const _WorkspaceAttachmentPreview({
    required this.request,
    required this.session,
    required this.onClose,
  });

  final _ReadAttachmentRequest request;
  final String session;
  final VoidCallback onClose;

  @override
  State<_WorkspaceAttachmentPreview> createState() =>
      _WorkspaceAttachmentPreviewState();
}

class _WorkspaceAttachmentPreviewState
    extends State<_WorkspaceAttachmentPreview> {
  String? _text;
  engine.Image? _image;
  OpenErrorView? _error;
  bool _decoding = false;
  bool _decodeFailed = false;
  Object? _loadMarker;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(_WorkspaceAttachmentPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.request != widget.request ||
        oldWidget.session != widget.session) {
      _load();
    }
  }

  void _load() {
    final marker = _loadMarker = Object();
    _image?.dispose();
    _image = null;
    _text = null;
    _error = null;
    _decoding = false;
    _decodeFailed = false;
    try {
      switch (workspaceAttachmentPreview(
        session: widget.session,
        entryId: widget.request.entryId,
        attachmentId: widget.request.attachment.id,
      )) {
        case WorkspaceAttachmentPreviewView_Text(:final content):
          _text = content;
        case WorkspaceAttachmentPreviewView_Image(:final bytes):
          _decoding = true;
          unawaited(_decode(bytes, marker));
        case null:
          break;
      }
    } on OpenErrorView catch (error) {
      _error = error;
    }
  }

  Future<void> _decode(Uint8List bytes, Object marker) async {
    engine.Codec? codec;
    engine.Image? image;
    try {
      codec = await engine.instantiateImageCodec(bytes);
      if (mounted && identical(_loadMarker, marker)) {
        image = (await codec.getNextFrame()).image;
      }
    } on Exception {
      // A recognized image format can still contain damaged encoded data.
    } finally {
      codec?.dispose();
      wipeBytes(bytes);
    }
    if (!mounted || !identical(_loadMarker, marker)) {
      image?.dispose();
      return;
    }
    setState(() {
      _decoding = false;
      _decodeFailed = image == null;
      _image = image;
    });
  }

  @override
  void dispose() {
    _loadMarker = null;
    _image?.dispose();
    super.dispose();
  }

  Widget _content(KUi ui) {
    if (_image case final image?) {
      return Semantics(
        image: true,
        label: widget.request.attachment.name,
        child: Padding(
          padding: const EdgeInsets.all(KSpace.md),
          child: RawImage(
            key: const Key('workspace-attachment-image'),
            image: image,
            fit: BoxFit.contain,
          ),
        ),
      );
    }
    if (_text case final text?) {
      return SingleChildScrollView(
        key: const Key('workspace-attachment-content'),
        primary: false,
        padding: const EdgeInsets.all(KSpace.lg),
        child: SelectionArea(
          child: Text(text, style: ui.monospace(ui.type.body)),
        ),
      );
    }
    if (_decoding) return const _WorkspaceMessage('正在加载图片');
    if (_decodeFailed) {
      return const KeyedSubtree(
        key: Key('workspace-attachment-decode-error'),
        child: _WorkspaceMessage('无法显示此图片'),
      );
    }
    final error = _error;
    return _WorkspaceMessage(
      error == null ? '此附件无法预览' : errorText(error),
      retry: error == null ? null : () => setState(_load),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    return KDialogShell(
      title: widget.request.attachment.name,
      maxWidth: KReadMedia.historyWidth,
      maxHeight: KReadMedia.historyHeight,
      scrollable: false,
      expandBody: true,
      showClose: false,
      footer: Align(
        alignment: AlignmentDirectional.centerEnd,
        child: KButton(
          '关闭',
          key: const Key('workspace-media-close'),
          kind: KButtonKind.neutral,
          capsule: true,
          autofocus: true,
          onPressed: widget.onClose,
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(KRadius.row),
        child: ColoredBox(color: ui.colors.container, child: _content(ui)),
      ),
    );
  }
}
