part of 'app_shell.dart';

class _StructureRequest {
  const _StructureRequest(this.intent, {this.nameTitle, this.initialName});

  _StructureRequest.entry(StructureIntentKindView action, String entry)
    : this(
        StructureIntentView(
          kind: action,
          object: StructureObjectView(
            kind: StructureObjectKindView.entry,
            id: entry,
          ),
        ),
      );

  _StructureRequest.group(StructureIntentKindView action, String group)
    : this(
        StructureIntentView(
          kind: action,
          object: StructureObjectView(
            kind: StructureObjectKindView.group,
            id: group,
          ),
        ),
      );

  final StructureIntentView intent;
  final String? nameTitle, initialName;
}

String _structureSuccessText(StructureActionView action) => switch (action) {
  StructureActionView.createGroup => '已新建分组',
  StructureActionView.renameGroup => '已重命名分组',
  StructureActionView.move => '已移动',
  StructureActionView.trash => '已移入回收站',
  StructureActionView.deletePermanently => '已永久删除',
  StructureActionView.restore => '已恢复',
  StructureActionView.emptyRecycle => '已清空回收站',
  StructureActionView.undo => '已撤销',
  StructureActionView.redo => '已重做',
};

extension on StructureDestinationChoiceView {
  String get label => isRoot ? '密码库根目录' : name;
}

String _structureIssueText(StructureIssueView error) => switch (error.kind) {
  StructureIssueKindView.access => errorText(error.access),
  StructureIssueKindView.writeRestricted => '当前密码库无法编辑',
  StructureIssueKindView.invalidName => '请输入有效的分组名称',
  StructureIssueKindView.empty => '回收站为空',
  StructureIssueKindView.limit => '操作超出容量限制',
  StructureIssueKindView.noChanges => '没有修改',
  StructureIssueKindView.illegalDestination ||
  StructureIssueKindView.chooseDestination => '请选择可用的目标分组',
  _ => '此操作已失效',
};

class _StructureMenu extends StatelessWidget {
  const _StructureMenu({
    super.key,
    required this.label,
    required this.items,
    this.child,
    this.buttonKey,
  });

  final String label;
  final List<Widget> items;
  final Widget? child;
  final Key? buttonKey;

  @override
  Widget build(BuildContext context) => KMenuAnchor(
    menuChildren: items,
    builder: (_, menu) {
      final row = child;
      if (row == null) {
        return KIconAction(
          key: buttonKey,
          label: label,
          glyph: Glyph.more,
          onPressed: menu.open,
        );
      }
      return CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.contextMenu): menu.open,
          const SingleActivator(LogicalKeyboardKey.f10, shift: true): menu.open,
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onSecondaryTapUp: (event) => menu.open(position: event.localPosition),
          child: row,
        ),
      );
    },
  );
}

class _EntryStructureMenu extends StatelessWidget {
  const _EntryStructureMenu({
    super.key,
    required this.entry,
    required this.onOpen,
    this.child,
  });

  final BrowseEntryView entry;
  final ValueChanged<_StructureRequest> onOpen;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    void open(StructureIntentKindView action) =>
        onOpen(_StructureRequest.entry(action, entry.id));

    return _StructureMenu(
      label: '条目操作',
      buttonKey: const Key('workspace-entry-actions'),
      items: [
        if (entry.recycled && child != null)
          KMenuRow(
            label: '恢复',
            onPressed: () => open(StructureIntentKindView.restore),
          ),
        if (!entry.recycled)
          KMenuRow(
            key: const Key('workspace-entry-move'),
            label: '移动条目',
            leading: const GlyphIcon(Glyph.move),
            onPressed: () => open(StructureIntentKindView.move),
          ),
        KMenuRow(
          key: const Key('workspace-entry-remove'),
          label: entry.recycled ? '永久删除…' : '删除条目',
          leading: const GlyphIcon(Glyph.trash),
          onPressed: () => open(StructureIntentKindView.remove),
        ),
      ],
      child: child,
    );
  }
}

class _GroupStructureMenu extends StatelessWidget {
  const _GroupStructureMenu({
    super.key,
    required this.group,
    required this.name,
    required this.recycled,
    required this.onOpen,
    this.child,
    this.history = const [],
  });

  final String group, name;
  final bool recycled;
  final ValueChanged<_StructureRequest> onOpen;
  final Widget? child;
  final List<Widget> history;

  @override
  Widget build(BuildContext context) {
    void open(StructureIntentKindView action) =>
        onOpen(_StructureRequest.group(action, group));

    return _StructureMenu(
      label: '分组操作',
      buttonKey: const Key('workspace-group-actions'),
      items: [
        if (recycled)
          KMenuRow(
            label: '恢复',
            onPressed: () => open(StructureIntentKindView.restore),
          )
        else ...[
          KMenuRow(
            label: '新建子分组',
            leading: const GlyphIcon(Glyph.folderAdd),
            onPressed: () => onOpen(
              _StructureRequest(
                StructureIntentView(
                  kind: StructureIntentKindView.createGroup,
                  group: group,
                ),
                nameTitle: '新建子分组',
              ),
            ),
          ),
          KMenuRow(
            label: '重命名分组',
            onPressed: () => onOpen(
              _StructureRequest(
                StructureIntentView(
                  kind: StructureIntentKindView.renameGroup,
                  group: group,
                ),
                nameTitle: '重命名分组',
                initialName: name,
              ),
            ),
          ),
          KMenuRow(
            label: '移动分组',
            leading: const GlyphIcon(Glyph.move),
            onPressed: () => open(StructureIntentKindView.move),
          ),
        ],
        KMenuRow(
          label: recycled ? '永久删除…' : '删除分组',
          leading: const GlyphIcon(Glyph.trash),
          onPressed: () => open(StructureIntentKindView.remove),
        ),
        if (history.isNotEmpty) ...[
          const Divider(height: KStroke.border),
          ...history,
        ],
      ],
      child: child,
    );
  }
}

class _WorkspaceStructureTask extends StatefulWidget {
  const _WorkspaceStructureTask({
    super.key,
    required this.request,
    required this.session,
    required this.compact,
    required this.host,
    required this.onClose,
    required this.onSaved,
  });
  final _StructureRequest request;
  final String session;
  final bool compact;
  final EffectHost host;
  final VoidCallback onClose;
  final void Function(StructureActionView action, String? restoredTo) onSaved;

  @override
  State<_WorkspaceStructureTask> createState() =>
      _WorkspaceStructureTaskState();
}

class _WorkspaceStructureTaskState extends State<_WorkspaceStructureTask> {
  late final _name = TextEditingController(text: widget.request.initialName);
  StructurePreviewView? _preview;
  StructureDestinationPageView? _targets;
  String? _issue;
  String? _submittedDestination;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      FocusScope.of(context).requestFocus();
      if (widget.request.nameTitle == null) _prepare();
    });
  }

  void _prepare() {
    final request = widget.request;
    final intent = request.intent;
    try {
      final preview = workspacePreviewStructure(
        session: widget.session,
        intent: request.nameTitle == null
            ? intent
            : StructureIntentView(
                kind: intent.kind,
                group: intent.group,
                name: _name.text,
              ),
      );
      setState(() {
        _preview = preview;
        _issue = null;
      });
      if (preview.destination == StructureDestinationKindView.choose) {
        _loadTargets();
      } else if (!preview.needsConfirmation) {
        unawaited(_submit());
      }
    } on StructureIssueView catch (error) {
      setState(() => _issue = _structureIssueText(error));
    }
  }

  void _loadTargets([String? parent]) {
    try {
      final result = workspaceStructureDestinations(
        session: widget.session,
        reference: _preview!.reference,
        parent: parent,
      );
      setState(() => _targets = result);
    } on StructureIssueView catch (error) {
      setState(() => _issue = _structureIssueText(error));
    }
  }

  Future<void> _submit({String? destination}) async {
    final preview = _preview;
    if (_saving || preview == null) return;
    final selected = _targets?.current;
    final target =
        preview.fixedDestination ??
        (selected?.id == destination ? selected : null);
    setState(() {
      _saving = true;
      _issue = null;
      _submittedDestination = destination;
    });
    try {
      final result = await widget.host.runSave(
        workspaceCommitStructure(
          session: widget.session,
          reference: preview.reference,
          decision: StructureDecisionView(
            confirmed: preview.needsConfirmation,
            destination: destination,
          ),
        ),
      );
      if (!mounted) return;
      if (_saveResult(result) is! SaveEventView_StructureSaved) {
        throw _saveIssue(result);
      }
      _preview = null;
      widget.onSaved(
        preview.action,
        preview.action == StructureActionView.restore ? target?.label : null,
      );
    } on DraftSaveIssueView catch (issue) {
      if (mounted) setState(() => _issue = draftSaveIssueText(issue));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void cancel() {
    if (_saving) return;
    if (_preview case final preview?) {
      try {
        workspaceCancelStructurePreview(
          session: widget.session,
          reference: preview.reference,
        );
      } on StructureIssueView {
        // The Core already invalidated this reference.
      }
    }
    widget.onClose();
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Widget _cancelButton() => KButton(
    '取消',
    key: const Key('workspace-structure-cancel'),
    onPressed: _saving ? null : cancel,
  );

  Widget _targetPicker(StructurePreviewView preview) {
    final targets = _targets!;
    final restore = preview.action == StructureActionView.restore;
    final title = restore
        ? '选择恢复位置'
        : widget.request.intent.object?.kind == StructureObjectKindView.group
        ? '移动分组'
        : '移动条目';
    final current = targets.current;
    return _DraftTaskPanel(
      title: title,
      compact: widget.compact,
      onClose: cancel,
      actions: [
        _cancelButton(),
        KButton(
          restore ? '恢复到这里' : '移到这里',
          key: const Key('workspace-structure-select'),
          kind: KButtonKind.primary,
          busy: _saving,
          onPressed: current.canSelect
              ? () => _submit(destination: current.id)
              : null,
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: KSpace.sm,
        children: [
          if (!current.isRoot)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: KButton(
                '上一级',
                key: const Key('workspace-structure-parent'),
                glyph: Glyph.back,
                kind: KButtonKind.quiet,
                onPressed: _saving ? null : () => _loadTargets(targets.parent),
              ),
            ),
          Text(
            current.label,
            style: KUi.of(context).style(KUi.of(context).type.section),
          ),
          for (final group in targets.children)
            KMenuRow(
              key: Key('workspace-structure-target-${group.id}'),
              label: group.name,
              leading: const IdentityGlyphIcon(IdentityGlyph.folder),
              status: group.hasChildren
                  ? const RotatedBox(
                      quarterTurns: 3,
                      child: GlyphIcon(Glyph.chevron),
                    )
                  : null,
              onPressed: _saving ? null : () => _loadTargets(group.id),
            ),
          if (_issue case final message?) Text(message),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final preview = _preview;
    if (widget.request.nameTitle case final title? when preview == null) {
      final create =
          widget.request.intent.kind == StructureIntentKindView.createGroup;
      return _DraftTaskPanel(
        title: title,
        compact: false,
        maxWidth: KLayout.groupDialogMax,
        onClose: cancel,
        actions: [
          _cancelButton(),
          KButton(
            create ? '创建' : '保存',
            kind: KButtonKind.primary,
            onPressed: _name.text.trim().isEmpty ? null : _prepare,
          ),
        ],
        child: KField(
          label: '分组名称',
          fieldKey: const Key('workspace-structure-name'),
          controller: _name,
          autofocus: true,
          error: _issue,
          onChanged: (_) => setState(() => _issue = null),
          onSubmitted: (_) {
            if (_name.text.trim().isNotEmpty) _prepare();
          },
        ),
      );
    }
    if (preview != null && _targets != null) return _targetPicker(preview);
    if (preview != null &&
        preview.needsConfirmation &&
        !_saving &&
        _issue == null) {
      final permanent = preview.action != StructureActionView.trash;
      final empty = preview.action == StructureActionView.emptyRecycle;
      final subject = preview.name;
      final detail = [
        if (preview.impact case final impact?)
          '${impact.groups} 个分组，${impact.entries} 个条目。',
        if (permanent) '删除后无法恢复。',
      ].join();
      return KConfirmation(
        title: empty
            ? '清空回收站？'
            : permanent
            ? (subject == null ? '永久删除？' : '永久删除「$subject」？')
            : (subject == null ? '移入回收站？' : '将「$subject」移入回收站？'),
        detail: detail,
        cancel: '取消',
        action: empty
            ? '清空回收站'
            : permanent
            ? '永久删除'
            : '移入回收站',
        danger: permanent,
        onCancel: cancel,
        onAction: () => _submit(),
      );
    }
    return _DraftTaskPanel(
      title: _saving ? '正在保存…' : '分组与条目',
      compact: widget.compact,
      onClose: cancel,
      actions: [
        _cancelButton(),
        if (_issue != null && preview != null)
          KButton(
            '重试',
            kind: KButtonKind.primary,
            onPressed: () => _submit(destination: _submittedDestination),
          ),
      ],
      child: Text(_issue ?? '请稍候'),
    );
  }
}
