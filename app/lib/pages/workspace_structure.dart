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
    outerWidth: KPopover.contextWidth,
    alignEnd: true,
    adaptiveSheet: true,
    sheetTitle: '操作',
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

KMenuRow _removeMenuRow({
  Key? key,
  required bool recycled,
  required bool? recycleEnabled,
  required VoidCallback onPressed,
}) => KMenuRow(
  minHeight: KPopover.contextRow,
  key: key,
  label: switch ((recycled, recycleEnabled)) {
    (true, _) || (_, false) => '永久删除…',
    (false, true) => '移入回收站',
    (false, null) => '删除…',
  },
  destructive: recycled || recycleEnabled == false,
  leading: const GlyphIcon(Glyph.trash),
  onPressed: onPressed,
);

class _EntryStructureMenu extends StatelessWidget {
  const _EntryStructureMenu({
    super.key,
    required this.entry,
    required this.onOpen,
    this.recycleEnabled,
    this.child,
  });

  final BrowseEntryView entry;
  final bool? recycleEnabled;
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
            minHeight: KPopover.contextRow,
            label: '恢复',
            onPressed: () => open(StructureIntentKindView.restore),
          ),
        if (!entry.recycled)
          KMenuRow(
            minHeight: KPopover.contextRow,
            key: const Key('workspace-entry-move'),
            label: '移动条目',
            leading: const GlyphIcon(Glyph.move),
            onPressed: () => open(StructureIntentKindView.move),
          ),
        _removeMenuRow(
          key: const Key('workspace-entry-remove'),
          recycled: entry.recycled,
          recycleEnabled: recycleEnabled,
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
    this.recycleEnabled,
    this.child,
    this.history = const [],
  });

  final String group, name;
  final bool recycled;
  final bool? recycleEnabled;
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
            minHeight: KPopover.contextRow,
            label: '恢复',
            onPressed: () => open(StructureIntentKindView.restore),
          )
        else ...[
          KMenuRow(
            minHeight: KPopover.contextRow,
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
            minHeight: KPopover.contextRow,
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
            minHeight: KPopover.contextRow,
            label: '移动分组',
            leading: const GlyphIcon(Glyph.move),
            onPressed: () => open(StructureIntentKindView.move),
          ),
        ],
        _removeMenuRow(
          recycled: recycled,
          recycleEnabled: recycleEnabled,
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
      setState(() {
        _targets = result;
        _issue = null;
      });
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
      if (saveResult(result) is! SaveEventView_StructureSaved) {
        throw saveIssue(result);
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

  Widget _cancelButton({bool autofocus = false}) => KButton(
    '取消',
    key: const Key('workspace-structure-cancel'),
    autofocus: autofocus,
    capsule: true,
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
    final ui = KUi.of(context);
    final select = KButton(
      restore ? '恢复到这里' : '移到这里',
      key: const Key('workspace-structure-select'),
      kind: KButtonKind.primary,
      capsule: true,
      busy: _saving,
      onPressed: current.canSelect
          ? () => _submit(destination: current.id)
          : null,
    );
    return KDialogShell(
      title: title,
      compact: widget.compact,
      maxHeight: KReadMedia.historyHeight,
      maxWidth: widget.compact ? double.infinity : KLayout.dialogMax,
      showClose: false,
      trailing: widget.compact ? _cancelButton(autofocus: true) : null,
      footer: widget.compact
          ? select
          : _footerActions([_cancelButton(autofocus: true), select]),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: KSpace.xs,
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: KControlMetrics.touch.target,
            ),
            child: Row(
              spacing: KSpace.sm,
              children: [
                if (!current.isRoot)
                  KIconAction(
                    key: const Key('workspace-structure-parent'),
                    label: '上一级',
                    glyph: Glyph.back,
                    onPressed: _saving
                        ? null
                        : () => _loadTargets(targets.parent),
                  ),
                Expanded(
                  child: Text(
                    current.label,
                    style: ui.style(KTypeTokens.workspaceHeading),
                  ),
                ),
              ],
            ),
          ),
          for (final group in targets.children)
            _WorkspaceGroupPickerRow(
              key: Key('workspace-structure-target-${group.id}'),
              name: group.name,
              minHeight: KControlShared.moveGroupRow,
              showChevron: group.hasChildren,
              onPressed: _saving ? null : () => _loadTargets(group.id),
            ),
          if (_issue case final message?)
            Text(
              message,
              style: ui.style(ui.type.caption, color: ui.colors.error),
            ),
        ],
      ),
    );
  }

  Widget _footerActions(List<Widget> actions) => Wrap(
    alignment: WrapAlignment.end,
    spacing: KSpace.sm,
    runSpacing: KSpace.sm,
    children: actions,
  );

  @override
  Widget build(BuildContext context) {
    final preview = _preview;
    if (widget.request.nameTitle case final title? when preview == null) {
      final create =
          widget.request.intent.kind == StructureIntentKindView.createGroup;
      return KDialogShell(
        title: title,
        maxWidth: KLayout.groupDialogMax,
        bodyPadding: const EdgeInsets.fromLTRB(
          KSpace.lg,
          KSpace.lg,
          KSpace.lg,
          KSpace.xs,
        ),
        showClose: false,
        footer: _footerActions([
          _cancelButton(),
          KButton(
            create ? '创建' : '保存',
            capsule: true,
            kind: KButtonKind.primary,
            onPressed: _name.text.trim().isEmpty ? null : _prepare,
          ),
        ]),
        child: KField(
          label: '分组名称',
          reserveValidationSpace: false,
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
      final detail = [
        if (preview.impact case final impact?)
          '${impact.groups} 个分组，${impact.entries} 个条目。',
        if (permanent) '条目、历史版本及附件将永久删除。此操作无法撤销。' else '可以从回收站恢复。',
      ].join();
      return KConfirmation(
        title: empty
            ? '清空回收站？'
            : permanent
            ? '永久删除？'
            : '移入回收站？',
        subject: preview.name,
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
    final ui = KUi.of(context);
    final retrySave =
        preview != null &&
        preview.destination != StructureDestinationKindView.choose;
    return KDialogShell(
      title: _saving
          ? '正在保存…'
          : _issue == null
          ? '分组与条目'
          : retrySave
          ? '保存失败'
          : '操作失败',
      compact: widget.compact,
      showClose: false,
      footer: _footerActions([
        _cancelButton(),
        if (_issue != null && preview != null)
          KButton(
            retrySave ? '重试保存' : '重试读取分组',
            kind: KButtonKind.primary,
            onPressed: retrySave
                ? () => _submit(destination: _submittedDestination)
                : _loadTargets,
          ),
      ]),
      child: Text(
        _issue ?? '请稍候',
        style: ui.style(
          ui.type.caption,
          color: _issue == null ? ui.colors.onSurfaceVariant : ui.colors.error,
        ),
      ),
    );
  }
}

class _WorkspaceGroupPickerRow extends StatelessWidget {
  const _WorkspaceGroupPickerRow({
    super.key,
    required this.name,
    this.minHeight,
    required this.showChevron,
    required this.onPressed,
  });

  final String name;
  final double? minHeight;
  final bool showChevron;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => KMenuRow(
    label: name,
    settingsRow: minHeight == null,
    minHeight: minHeight,
    leading: IdentityGlyphIcon(
      IdentityGlyph.folder,
      color: KUi.of(context).colors.primary,
    ),
    status: showChevron
        ? const RotatedBox(quarterTurns: 3, child: GlyphIcon(Glyph.chevron))
        : null,
    onPressed: onPressed,
  );
}
