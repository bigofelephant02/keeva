part of 'app_shell.dart';

String _standardDraftFieldName(DraftStandardFieldView field) => switch (field) {
  DraftStandardFieldView.username => 'UserName',
  DraftStandardFieldView.password => 'Password',
  DraftStandardFieldView.url => 'URL',
  DraftStandardFieldView.notes => 'Notes',
};

extension on _WorkspaceDraftEditorState {
  void _pickGroup() => _openPrompt(
    origin: _groupFocus,
    (close) => _DraftGroupPicker(
      session: widget.session,
      root: widget.root,
      compact: widget.compact,
      onClose: close,
      onSelect: (group) {
        if (_apply(
          DraftChangeView(kind: DraftChangeKindView.setGroup, text: group.id),
        )) {
          _groupNames[group.id] = group.name;
          close();
        }
      },
    ),
  );

  void _pickTags() => _openPrompt(
    origin: _tagFocus,
    (close) => _DraftTagPicker(
      initial: _draft.tags,
      available: widget.tags,
      compact: widget.compact,
      onClose: close,
      onSelect: (tags) =>
          _apply(DraftChangeView(kind: DraftChangeKindView.setTags, tags: tags))
          ? _draft.tags
          : null,
    ),
  );

  Widget _addFieldButton() {
    Widget button(VoidCallback action) => KButton(
      '添加字段',
      key: const Key('workspace-draft-add-field'),
      focusNode: _addFieldFocus,
      kind: KButtonKind.tonal,
      glyph: Glyph.plus,
      onPressed: _busy || _customField ? null : action,
    );
    if (_draft.availableStandardFields.isEmpty) {
      return button(_openCustomField);
    }
    return KMenuAnchor(
      childFocusNode: _addFieldFocus,
      alignEnd: true,
      menuChildren: [
        for (final field in _draft.availableStandardFields)
          KMenuRow(
            key: Key('draft-add-${_standardDraftFieldName(field)}'),
            label: _fieldLabel(_standardDraftFieldName(field)),
            leading: const GlyphIcon(Glyph.plus),
            onPressed: () => _addStandardField(field),
          ),
        KMenuRow(
          key: const Key('draft-add-custom'),
          label: '自定义字段',
          leading: const GlyphIcon(Glyph.plus),
          onPressed: _openCustomField,
        ),
      ],
      builder: (_, menu) => button(menu.open),
    );
  }

  void _addStandardField(DraftStandardFieldView field) {
    if (_apply(
      DraftChangeView(
        kind: DraftChangeKindView.addStandardField,
        standardField: field,
      ),
    )) {
      _focusField(_standardDraftFieldName(field));
    }
  }

  void _removeField(String name) {
    if (_apply(
      DraftChangeView(kind: DraftChangeKindView.removeField, field: name),
    )) {
      _lastRemovedField = name;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _restoreFocus.context != null) {
          _restoreFocus.requestFocus();
        }
      });
    }
  }

  void _restoreField(String name) {
    if (_apply(
      DraftChangeView(kind: DraftChangeKindView.restoreField, field: name),
    )) {
      _focusField(name);
    }
  }

  void _focusField(String name) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final identity = _identities[name];
      if (identity == null) return;
      final field = GlobalObjectKey<_DraftTextState>(identity).currentState;
      if (field != null) field.focusInput();
    });
  }

  Widget _removedField(DraftRemovedFieldView field) {
    final ui = KUi.of(context);
    return Padding(
      key: Key('draft-removed-${field.name}'),
      padding: const EdgeInsets.symmetric(vertical: KSpace.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: KSpace.sm,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: KSpace.xs),
            child: _fieldBadge(ui, field.name),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: KSpace.xs,
              children: [
                Text(
                  _fieldLabel(field.name),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: ui.style(ui.type.fieldLabel),
                ),
                Text(
                  '已移除',
                  style: ui.style(
                    ui.type.caption,
                    color: ui.colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          KButton(
            '撤销',
            key: Key('draft-restore-${field.name}'),
            kind: KButtonKind.quiet,
            focusNode: _lastRemovedField == field.name ? _restoreFocus : null,
            onPressed: _busy ? null : () => _restoreField(field.name),
          ),
        ],
      ),
    );
  }

  void _setTotp() => _openPrompt(
    (close) => _DraftTextPrompt(
      title: '一次性验证码',
      field: '密钥或配置链接',
      action: '完成',
      obscure: true,
      compact: widget.compact,
      onClose: close,
      onSubmit: (value) => _apply(
        DraftChangeView(kind: DraftChangeKindView.setTotp, text: value),
      ),
    ),
  );

  Widget _details(KUi ui) {
    final c = ui.colors;
    final template = _draft.template ?? DraftTemplateView.login;
    return Column(
      spacing: KSpace.sm,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: KButton(
            _draft.tags.isEmpty ? '标签' : '标签 · ${_draft.tags.join('、')}',
            key: const Key('workspace-draft-tags'),
            focusNode: _tagFocus,
            kind: KButtonKind.tonal,
            glyph: Glyph.tag,
            onPressed: _pickTags,
          ),
        ),
        if (template == DraftTemplateView.login || _draft.hasTotp)
          _DraftRelatedRow(
            title: '一次性验证码',
            icon: const GlyphIcon(Glyph.timer),
            fill: c.tealC,
            ink: c.onTealC,
            trailing: [
              KButton(
                _draft.hasTotp ? '更换' : '设置',
                key: const Key('workspace-draft-totp'),
                kind: KButtonKind.tealTonal,
                onPressed: _setTotp,
              ),
              if (_draft.hasTotp)
                KIconAction(
                  glyph: Glyph.removeCircle,
                  label: '移除一次性验证码',
                  onPressed: () => _apply(
                    const DraftChangeView(kind: DraftChangeKindView.removeTotp),
                  ),
                ),
            ],
          ),
        _DraftRelatedRow(
          title: '附件',
          icon: const IdentityGlyphIcon(IdentityGlyph.paperclip),
          fill: c.orangeC,
          ink: c.onOrangeC,
          detail: _draft.attachments.isEmpty
              ? null
              : '${_draft.attachments.length} 个附件',
          trailing: [
            KButton(
              '添加附件',
              key: const Key('workspace-draft-add-attachment'),
              focusNode: _attachmentFocus,
              kind: KButtonKind.orangeTonal,
              glyph: Glyph.plus,
              busy: _addingAttachment && _attachmentDecision == null,
              onPressed: _busy ? null : _pickAttachment,
            ),
          ],
        ),
        for (final file in _draft.attachments)
          _DraftRelatedRow(
            title: file.name,
            attachmentName: true,
            icon: const IdentityGlyphIcon(IdentityGlyph.paperclip),
            fill: c.orangeC,
            ink: c.onOrangeC,
            detail: file.state == DraftAttachmentStateView.replacement
                ? '${_formatAttachmentSize(file.size)} · 待替换'
                : _formatAttachmentSize(file.size),
            trailing: [
              KIconAction(
                glyph: Glyph.removeCircle,
                label: '移除${file.name}',
                onPressed: () => _apply(
                  DraftChangeView(
                    kind: DraftChangeKindView.removeAttachment,
                    text: file.name,
                  ),
                ),
              ),
            ],
          ),
      ],
    );
  }
}

class _DraftCustomField extends StatefulWidget {
  const _DraftCustomField({
    super.key,
    required this.onCancel,
    required this.onSubmit,
  });

  final VoidCallback onCancel;
  final String? Function(String, bool) onSubmit;

  @override
  State<_DraftCustomField> createState() => _DraftCustomFieldState();
}

class _DraftCustomFieldState extends State<_DraftCustomField> {
  final _name = TextEditingController();
  final _focus = FocusNode();
  bool _protected = true;
  String? _issue;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _focus.requestFocus();
      Scrollable.ensureVisible(context, alignment: .5);
    });
  }

  void _submit() {
    if (_name.text.trim().isEmpty) return;
    final issue = widget.onSubmit(_name.text, _protected);
    if (issue != null) setState(() => _issue = issue);
  }

  @override
  void dispose() {
    _name.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    return Container(
      decoration: BoxDecoration(
        color: ui.colors.surface,
        border: Border.all(color: ui.colors.outline),
        borderRadius: BorderRadius.circular(KRadius.control),
      ),
      padding: const EdgeInsets.all(KSpace.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: KSpace.sm,
        children: [
          Text('自定义字段', style: ui.style(ui.type.rowTitle)),
          KField(
            label: '字段名称',
            fieldKey: const Key('draft-custom-name'),
            controller: _name,
            focusNode: _focus,
            error: _issue,
            onChanged: (_) => setState(() => _issue = null),
            onSubmitted: (_) => _submit(),
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: KCheckChoice(
              label: '保护此字段',
              value: _protected,
              onChanged: (value) => setState(() => _protected = value),
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            spacing: KSpace.sm,
            children: [
              KButton('取消', onPressed: widget.onCancel),
              KButton(
                '添加',
                key: const Key('draft-custom-apply'),
                kind: KButtonKind.tonal,
                onPressed: _name.text.trim().isEmpty ? null : _submit,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DraftRelatedRow extends StatelessWidget {
  const _DraftRelatedRow({
    required this.title,
    required this.icon,
    required this.fill,
    required this.ink,
    required this.trailing,
    this.detail,
    this.attachmentName = false,
  });

  final String title;
  final bool attachmentName;
  final String? detail;
  final Widget icon;
  final Color fill, ink;
  final List<Widget> trailing;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    return _WorkspaceRelatedCard(
      child: Row(
        spacing: KSpace.sm,
        children: [
          _WorkspaceBadge(icon: icon, fill: fill, ink: ink),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (attachmentName)
                  _AttachmentName(name: title)
                else
                  Text(title, style: ui.style(ui.type.rowTitle)),
                if (detail case final text?)
                  Text(
                    text,
                    style: ui.style(
                      ui.type.caption,
                      color: ui.colors.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
          ...trailing,
        ],
      ),
    );
  }
}

class _DraftTaskPanel extends StatelessWidget {
  const _DraftTaskPanel({
    required this.title,
    required this.compact,
    required this.onClose,
    required this.child,
    this.actions = const [],
    this.maxWidth = KLayout.dialogMax,
    this.focusClose = false,
  });

  final String title;
  final bool compact;
  final VoidCallback? onClose;
  final Widget child;
  final List<Widget> actions;
  final double maxWidth;
  final bool focusClose;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final inset = MediaQuery.viewInsetsOf(context).bottom;
    final edge = compact ? 0.0 : KSpace.md;
    return Align(
      alignment: compact ? Alignment.bottomCenter : Alignment.center,
      child: Padding(
        padding: EdgeInsets.fromLTRB(edge, edge, edge, edge + inset),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: maxWidth,
            maxHeight: KReadMedia.historyHeight,
          ),
          child: Material(
            color: ui.colors.surface,
            shape: RoundedRectangleBorder(
              borderRadius: compact
                  ? const BorderRadius.vertical(
                      top: Radius.circular(KRadius.dialog),
                    )
                  : BorderRadius.circular(KRadius.dialog),
              side: BorderSide(color: ui.colors.outline),
            ),
            clipBehavior: Clip.antiAlias,
            child: SafeArea(
              top: false,
              child: Semantics(
                namesRoute: true,
                scopesRoute: true,
                explicitChildNodes: true,
                label: title,
                child: Padding(
                  padding: EdgeInsets.all(ui.metrics.pageInset),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: KSpace.sm,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              title,
                              style: ui.style(KTypeTokens.dialogTitle),
                            ),
                          ),
                          KIconAction(
                            label: '关闭',
                            glyph: Glyph.close,
                            autofocus: focusClose,
                            onPressed: onClose,
                          ),
                        ],
                      ),
                      Flexible(
                        child: SingleChildScrollView(
                          primary: false,
                          child: child,
                        ),
                      ),
                      if (actions.isNotEmpty)
                        Wrap(
                          alignment: WrapAlignment.end,
                          spacing: KSpace.sm,
                          runSpacing: KSpace.sm,
                          children: actions,
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DraftTextPrompt extends StatefulWidget {
  const _DraftTextPrompt({
    required this.title,
    required this.field,
    required this.action,
    required this.compact,
    required this.onClose,
    required this.onSubmit,
    this.obscure = false,
  });

  final String title, field, action;
  final bool compact, obscure;
  final VoidCallback onClose;
  final bool Function(String) onSubmit;

  @override
  State<_DraftTextPrompt> createState() => _DraftTextPromptState();
}

class _DraftTextPromptState extends State<_DraftTextPrompt> {
  final _input = TextEditingController();
  bool _error = false;

  void _submit() {
    if (_input.text.trim().isEmpty) return;
    if (widget.onSubmit(_input.text)) {
      widget.onClose();
    } else {
      setState(() => _error = true);
    }
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _DraftTaskPanel(
    title: widget.title,
    compact: widget.compact,
    onClose: widget.onClose,
    actions: [
      KButton('取消', onPressed: widget.onClose),
      KButton(
        widget.action,
        kind: KButtonKind.primary,
        onPressed: _input.text.trim().isEmpty ? null : _submit,
      ),
    ],
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: KSpace.sm,
      children: [
        KField(
          label: widget.field,
          fieldKey: const Key('workspace-draft-prompt-input'),
          controller: _input,
          autofocus: true,
          obscure: widget.obscure,
          error: _error ? '请检查${widget.field}' : null,
          onChanged: (_) => setState(() => _error = false),
          onSubmitted: (_) => _submit(),
        ),
      ],
    ),
  );
}

class _DraftTagPicker extends StatefulWidget {
  const _DraftTagPicker({
    required this.initial,
    required this.available,
    required this.compact,
    required this.onClose,
    required this.onSelect,
  });

  final List<String> initial, available;
  final bool compact;
  final VoidCallback onClose;
  final List<String>? Function(List<String>) onSelect;

  @override
  State<_DraftTagPicker> createState() => _DraftTagPickerState();
}

class _DraftTagPickerState extends State<_DraftTagPicker> {
  late var _selected = widget.initial;
  final _tag = TextEditingController();
  final _createFocus = FocusNode();
  final _inputFocus = FocusNode();
  bool _creating = false;
  bool _error = false;

  void _select(List<String> tags) {
    final accepted = widget.onSelect(tags);
    setState(() {
      _error = accepted == null;
      if (accepted != null) _selected = accepted;
    });
  }

  void _add() {
    if (_tag.text.trim().isEmpty) return;
    _select([..._selected, _tag.text]);
    if (!_error) {
      _tag.clear();
      setState(() => _creating = false);
      _createFocus.requestFocus();
    }
  }

  @override
  void dispose() {
    _createFocus.dispose();
    _inputFocus.dispose();
    _tag.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final options = {...widget.available, ..._selected};
    return _DraftTaskPanel(
      title: '标签',
      focusClose: true,
      compact: widget.compact,
      onClose: widget.onClose,
      actions: [
        KButton('完成', kind: KButtonKind.primary, onPressed: widget.onClose),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_creating)
            KField(
              label: '新建标签',
              controller: _tag,
              focusNode: _inputFocus,
              error: _error ? '标签名称无效' : null,
              onSubmitted: (_) => _add(),
              trailing: KIconAction(
                glyph: Glyph.plus,
                label: '添加标签',
                onPressed: _add,
              ),
            )
          else
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: KButton(
                '新建标签',
                glyph: Glyph.plus,
                kind: KButtonKind.quiet,
                focusNode: _createFocus,
                onPressed: () {
                  setState(() => _creating = true);
                  _inputFocus.requestFocus();
                },
              ),
            ),
          for (final tag in options)
            KCheckChoice(
              label: tag,
              key: Key('draft-tag-$tag'),
              trailing: true,
              value: _selected.contains(tag),
              onChanged: (selected) => _select(
                selected
                    ? [..._selected, tag]
                    : _selected.where((other) => other != tag).toList(),
              ),
            ),
        ],
      ),
    );
  }
}

class _DraftGroupPicker extends StatefulWidget {
  const _DraftGroupPicker({
    required this.session,
    required this.root,
    required this.compact,
    required this.onClose,
    required this.onSelect,
  });

  final String session;
  final GroupNodeView root;
  final bool compact;
  final VoidCallback onClose;
  final ValueChanged<GroupNodeView> onSelect;

  @override
  State<_DraftGroupPicker> createState() => _DraftGroupPickerState();
}

class _DraftGroupPickerState extends State<_DraftGroupPicker> {
  late final _ancestors = [widget.root];
  List<GroupNodeView>? _children;
  bool _failed = false;

  GroupNodeView get _current => _ancestors.last;

  void _read() {
    if (_current.id == widget.root.id) {
      _children = widget.root.children;
      _failed = false;
      return;
    }
    try {
      _children = workspaceBrowse(
        session: widget.session,
        scope: BrowseScopeView(kind: ScopeKindView.group, value: _current.id),
        query: '',
        order: BrowseOrderView.title,
        descending: false,
        page: 0,
      ).groups;
      _failed = false;
    } on OpenErrorView {
      _children = null;
      _failed = true;
    }
  }

  @override
  void initState() {
    super.initState();
    _read();
  }

  @override
  Widget build(BuildContext context) => _DraftTaskPanel(
    title: '所属分组',
    focusClose: true,
    compact: widget.compact,
    onClose: widget.onClose,
    actions: [
      KButton('取消', onPressed: widget.onClose),
      KButton(
        '选定此分组',
        kind: KButtonKind.primary,
        onPressed: _failed ? null : () => widget.onSelect(_current),
      ),
    ],
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: KSpace.xs,
      children: [
        if (_ancestors.length > 1)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: KButton(
              '返回',
              glyph: Glyph.back,
              onPressed: () => setState(() {
                _ancestors.removeLast();
                _read();
              }),
            ),
          ),
        Text(
          _current.name,
          style: KUi.of(context).style(KTypeTokens.workspaceHeading),
        ),
        if (_failed) KButton('重试', onPressed: () => setState(_read)),
        for (final child in _children ?? const <GroupNodeView>[])
          _WorkspaceItem(
            title: child.name,
            leading: const IdentityGlyphIcon(IdentityGlyph.folder),
            trailing: const RotatedBox(
              quarterTurns: 3,
              child: GlyphIcon(Glyph.chevron),
            ),
            onTap: () => setState(() {
              _ancestors.add(child);
              _read();
            }),
          ),
      ],
    ),
  );
}
