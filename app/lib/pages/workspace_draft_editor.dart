part of 'app_shell.dart';

const _draftTemplates = {
  DraftTemplateView.login: '登录账号',
  DraftTemplateView.secureNote: '安全笔记',
  DraftTemplateView.bankCard: '银行卡',
  DraftTemplateView.identity: '身份信息',
  DraftTemplateView.server: '服务器 / SSH',
};

String _draftIssueText(DraftIssueKindView issue) => switch (issue) {
  DraftIssueKindView.stale => '草稿已失效',
  DraftIssueKindView.busy => '正在保存草稿',
  DraftIssueKindView.unavailable => '当前密码库无法编辑',
  DraftIssueKindView.alreadyOpen => '已有打开的草稿',
  DraftIssueKindView.invalidField => '字段内容无效',
  DraftIssueKindView.duplicateField => '字段名称已存在',
  DraftIssueKindView.invalidGroup => '此分组不可用',
  DraftIssueKindView.invalidTag => '标签名称无效',
  DraftIssueKindView.invalidTotp => '验证码配置无效',
  DraftIssueKindView.replaceAttachment => '已存在同名附件',
  DraftIssueKindView.attachmentExpired => '附件选择已失效',
  DraftIssueKindView.titleRequired => '请输入条目标题',
  DraftIssueKindView.templateWouldRemoveFields => '更换模板会移除已填写的字段',
  DraftIssueKindView.limit => '草稿超出大小限制',
  DraftIssueKindView.protectionFailed => '无法保护本次修改',
};

class _WorkspaceDraftEditor extends StatefulWidget {
  const _WorkspaceDraftEditor({
    super.key,
    required this.session,
    required this.host,
    required this.draft,
    required this.root,
    required this.tags,
    required this.compact,
    required this.onClose,
    required this.onOpenGenerator,
    required this.onSave,
    required this.onReloadLatest,
    this.saveBlock,
    required this.onHistoryChanged,
    this.entry,
  });

  final String session;
  final EffectHost host;
  final DraftView draft;
  final GroupNodeView root;
  final List<String> tags;
  final BrowseEntryView? entry;
  final bool compact;
  final ValueChanged<DraftView> onClose;
  final ValueChanged<FocusNode> onOpenGenerator;
  final Future<void> Function(DraftView) onSave;
  final VoidCallback onReloadLatest;
  final SaveBlockKindView? saveBlock;
  final VoidCallback? onHistoryChanged;

  @override
  State<_WorkspaceDraftEditor> createState() => _WorkspaceDraftEditorState();
}

class _WorkspaceDraftEditorState extends State<_WorkspaceDraftEditor>
    with WidgetsBindingObserver {
  late DraftView _draft = widget.draft;
  final _titleFocus = FocusNode();
  final _formFocus = FocusScopeNode();
  final _generatorFocus = FocusNode();
  final _attachmentFocus = FocusNode();
  final _addFieldFocus = FocusNode();
  final _restoreFocus = FocusNode();
  final _identities = <String, Object>{};
  final _unaccepted = <Object>{};
  final _groupNames = <String, String>{};
  BigInt _operation = BigInt.zero;
  BigInt _editGroup = BigInt.zero;
  String? _visibleField, _lastRemovedField;
  Widget Function(VoidCallback)? _prompt;
  FocusNode? _promptOrigin;
  String? _issue, _titleIssue;
  bool _saving = false;
  bool _addingAttachment = false;
  DraftAttachmentStatusView_ConfirmReplacement? _attachmentDecision;
  bool get _busy => _saving || _addingAttachment;
  bool _retrySave = false;
  bool _saveBlocked = false;
  bool _customField = false;

  bool get _historyReady =>
      !_busy && _prompt == null && !_customField && _unaccepted.isEmpty;

  ({VoidCallback? undo, VoidCallback? redo}) get _history {
    return (
      undo: _historyReady && _draft.canUndo
          ? () => _stepHistory(redo: false)
          : null,
      redo: _historyReady && _draft.canRedo
          ? () => _stepHistory(redo: true)
          : null,
    );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && _visibleField != null) {
      setState(() => _visibleField = null);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _titleFocus.dispose();
    _formFocus.dispose();
    _generatorFocus.dispose();
    _attachmentFocus.dispose();
    _addFieldFocus.dispose();
    _restoreFocus.dispose();
    super.dispose();
  }

  BigInt _nextOperation() => _operation += BigInt.one;
  BigInt _nextEditGroup() => _editGroup += BigInt.one;

  void _stepHistory({required bool redo}) {
    if (!_historyReady || !(redo ? _draft.canRedo : _draft.canUndo)) return;
    if (_apply(
      DraftChangeView(
        kind: redo ? DraftChangeKindView.redo : DraftChangeKindView.undo,
      ),
    )) {
      setState(() {
        _visibleField = null;
        _titleIssue = null;
      });
    }
  }

  void _localInput(Object identity, bool blocked) {
    final changed = blocked
        ? _unaccepted.add(identity)
        : _unaccepted.remove(identity);
    if (changed) setState(() {});
  }

  bool _apply(
    DraftChangeView change, {
    bool showTemplateConflict = false,
    ValueChanged<String>? onIssue,
  }) {
    if (_busy) return false;
    try {
      final reply = workspaceUpdateDraft(
        session: widget.session,
        revision: _draft.revision,
        operation: _nextOperation(),
        change: change,
      );
      setState(() {
        if (change.kind == DraftChangeKindView.renameField) {
          final identity = _identities.remove(change.field);
          if (identity != null) _identities[change.text!] = identity;
        }
        if (change.kind == DraftChangeKindView.setValue &&
            change.field == 'Title') {
          _titleIssue = null;
        }
        _accept(reply);
      });
      return true;
    } on DraftIssueView catch (error) {
      if (showTemplateConflict &&
          error.kind == DraftIssueKindView.templateWouldRemoveFields) {
        _confirmTemplate(change.template!, error.fields);
      } else if (onIssue != null) {
        onIssue(_draftIssueText(error.kind));
      } else {
        setState(() => _issue = _draftIssueText(error.kind));
      }
      return false;
    }
  }

  void _accept(DraftView reply) {
    _draft = reply;
    final names = reply.fields.map((field) => field.name).toSet();
    if (!names.contains(_visibleField)) _visibleField = null;
    _identities.removeWhere((name, identity) {
      if (names.contains(name)) return false;
      _unaccepted.remove((identity, true));
      _unaccepted.remove((identity, false));
      return true;
    });
    _issue = null;
  }

  void _openCustomField() => setState(() => _customField = true);

  void _closeCustomField() {
    setState(() => _customField = false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _addFieldFocus.requestFocus();
        if (_addFieldFocus.context case final context?) {
          Scrollable.ensureVisible(
            context,
            alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
          );
        }
      }
    });
  }

  String? _submitCustomField(String name, bool protect) {
    final existing = _draft.fields.map((field) => field.name).toSet();
    String? issue;
    if (!_apply(
      DraftChangeView(
        kind: DraftChangeKindView.addField,
        field: name,
        flag: protect,
      ),
      onIssue: (message) => issue = message,
    )) {
      return issue ?? '无法添加字段';
    }
    setState(() => _customField = false);
    for (final field in _draft.fields) {
      if (!existing.contains(field.name)) {
        _focusField(field.name);
        break;
      }
    }
    return null;
  }

  Future<void> _pickAttachment() async {
    if (_busy) return;
    setState(() => _addingAttachment = true);
    await _runAttachment(
      () => workspacePickDraftAttachment(
        session: widget.session,
        revision: _draft.revision,
        operation: _nextOperation(),
      ),
    );
  }

  Future<void> _decideAttachment(
    DraftAttachmentStatusView_ConfirmReplacement decision, {
    required bool replace,
  }) async {
    setState(() => _attachmentDecision = null);
    _closePrompt();
    await _runAttachment(
      () => workspaceDecideDraftAttachment(
        token: decision.token,
        replace: replace,
      ),
    );
  }

  Future<void> _runAttachment(ReplyView Function() request) async {
    try {
      final events = await widget.host.run(request());
      if (!mounted) return;
      final status = events
          .whereType<EventView_AttachmentPicker>()
          .lastOrNull
          ?.status;
      if (status
          case final DraftAttachmentStatusView_ConfirmReplacement decision) {
        setState(() => _attachmentDecision = decision);
        _openPrompt(
          (_) => KConfirmation(
            title: '替换同名附件？',
            detail: '${decision.name}\n保存条目后替换原附件。',
            cancel: '取消',
            action: '替换',
            onCancel: () => _decideAttachment(decision, replace: false),
            onAction: () => _decideAttachment(decision, replace: true),
          ),
        );
        return;
      }
      final error = switch (status) {
        DraftAttachmentStatusView_Rejected(:final issue) => _draftIssueText(
          issue.kind,
        ),
        DraftAttachmentStatusView_ReadFailed(:final error) => switch (error) {
          FileErrorView.notFound => '选中的文件已不存在',
          FileErrorView.permissionDenied => '没有读取附件的权限',
          FileErrorView.tooLarge => '附件超出大小限制',
          _ => '无法读取附件，请重新选择',
        },
        _ => null,
      };
      _finishAttachment(
        draft: switch (status) {
          DraftAttachmentStatusView_Accepted(:final draft) => draft,
          _ => null,
        },
        error: error,
      );
    } on DraftIssueView catch (error) {
      if (mounted) _finishAttachment(error: _draftIssueText(error.kind));
    } on Exception {
      if (mounted) _finishAttachment(error: '无法读取附件，请重新选择');
    }
  }

  void _finishAttachment({DraftView? draft, String? error}) {
    setState(() {
      if (draft != null) _accept(draft);
      _addingAttachment = false;
    });
    if (error != null) showToast(context, error);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _attachmentFocus.context != null) {
        _attachmentFocus.requestFocus();
      }
    });
  }

  bool fillPassword(BigInt candidate) {
    if (_busy) return false;
    try {
      final reply = workspaceFillDraftPassword(
        session: widget.session,
        revision: _draft.revision,
        operation: _nextOperation(),
        candidateId: candidate,
      );
      setState(() {
        _accept(reply);
        final identity = _identities['Password'];
        _unaccepted.remove((identity, false));
        _visibleField = null;
      });
      return true;
    } on DraftIssueView catch (error) {
      showToast(context, _draftIssueText(error.kind));
      return false;
    }
  }

  void _openPrompt(Widget Function(VoidCallback) builder) {
    if (_prompt != null || (_busy && _attachmentDecision == null)) return;
    _promptOrigin = FocusManager.instance.primaryFocus;
    setState(() {
      _visibleField = null;
      _prompt = builder;
    });
  }

  void _closePrompt() {
    final origin = _promptOrigin;
    _promptOrigin = null;
    setState(() => _prompt = null);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && origin?.context != null) origin?.requestFocus();
    });
  }

  Future<void> cancel() async {
    if (_saving) return;
    if (_attachmentDecision case final decision?) {
      await _decideAttachment(decision, replace: false);
      return;
    }
    if (_addingAttachment) return;
    if (_prompt != null) {
      _closePrompt();
      return;
    }
    if (_customField) {
      _closeCustomField();
      return;
    }
    if (!_draft.dirty && _unaccepted.isEmpty) {
      _discard();
      return;
    }
    _openPrompt(
      (close) => KConfirmation(
        title: '放弃修改？',
        cancel: '继续编辑',
        action: '放弃修改',
        danger: true,
        onCancel: close,
        onAction: _discard,
      ),
    );
  }

  void _discard() {
    try {
      workspaceDiscardDraft(session: widget.session, revision: _draft.revision);
      widget.onClose(_draft);
    } on DraftIssueView catch (error) {
      if (_prompt != null) _closePrompt();
      setState(() => _issue = _draftIssueText(error.kind));
    }
  }

  Future<void> _save() async {
    if (_busy ||
        _saveBlocked ||
        widget.saveBlock != null ||
        !_draft.dirty ||
        _customField ||
        _unaccepted.isNotEmpty) {
      return;
    }
    final origin = _formFocus.focusedChild;
    setState(() {
      _saving = true;
      _visibleField = null;
      _issue = null;
      _titleIssue = null;
    });
    try {
      await widget.onSave(_draft);
    } on DraftSaveIssueView catch (error) {
      if (mounted) {
        final external = _isSaveBlock(error);
        final titleRequired = error == DraftSaveIssueView.titleRequired;
        setState(() {
          if (titleRequired) _titleIssue = draftSaveIssueText(error);
          _saveBlocked = draftSaveIssueBlocksSave(issue: error);
          _retrySave = draftSaveIssueRetryable(issue: error);
        });
        if (titleRequired) {
          _titleFocus.requestFocus();
        } else {
          if (!external) showToast(context, draftSaveIssueText(error));
          if (origin?.context != null) origin?.requestFocus();
        }
      }
    } on DraftIssueView catch (error) {
      if (mounted) {
        final message = _draftIssueText(error.kind);
        if (error.kind == DraftIssueKindView.titleRequired) {
          setState(() => _titleIssue = message);
          _titleFocus.requestFocus();
        } else {
          setState(() => _issue = message);
        }
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _confirmTemplate(DraftTemplateView choice, List<String> names) {
    _openPrompt(
      (close) => KConfirmation(
        title: '更换模板？',
        detail: names.map(_draftFieldLabel).join('、'),
        cancel: '取消',
        action: '更换',
        onCancel: close,
        onAction: () {
          final ok = _apply(
            DraftChangeView(
              kind: DraftChangeKindView.setTemplate,
              template: choice,
              flag: true,
            ),
          );
          if (ok) close();
        },
      ),
    );
  }

  Widget _actions() => Row(
    mainAxisAlignment: widget.compact
        ? MainAxisAlignment.spaceBetween
        : MainAxisAlignment.end,
    spacing: KSpace.sm,
    children: [
      KButton(
        '取消',
        key: const Key('workspace-draft-cancel'),
        kind: KButtonKind.tonal,
        onPressed: _busy ? null : cancel,
      ),
      KButton(
        _retrySave ? '重试保存' : '保存',
        key: const Key('workspace-draft-save'),
        kind: KButtonKind.primary,
        reserveLabel: '重试保存',
        busy: _saving,
        onPressed:
            !_busy &&
                !_saveBlocked &&
                widget.saveBlock == null &&
                _draft.dirty &&
                !_customField &&
                _unaccepted.isEmpty
            ? _save
            : null,
      ),
    ],
  );

  Widget _identity(KUi ui) {
    final title = _draft.fields.firstWhere((field) => field.name == 'Title');
    final entry = widget.entry;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: KSpace.md,
      children: [
        if (entry != null)
          _EntryBadge(entry: entry, session: widget.session, large: true)
        else
          _templateBadge(ui),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: KSpace.sm,
            children: [
              _DraftText(
                key: const Key('workspace-draft-title'),
                identity: _titleFocus,
                accepted: title.value,
                readOnly: _busy,
                label: '条目标题',
                focus: _titleFocus,
                obscure: title.isProtected,
                invalid: _titleIssue != null,
                unaccepted: _localInput,
                nextEditGroup: _nextEditGroup,
                history: _history,
                onInput: (value, group) => _apply(
                  DraftChangeView(
                    kind: DraftChangeKindView.setValue,
                    field: title.name,
                    text: value,
                    editGroup: group,
                  ),
                ),
              ),
              if (_titleIssue case final issue?)
                Semantics(
                  liveRegion: true,
                  child: Text(
                    issue,
                    style: ui.style(ui.type.caption, color: ui.colors.error),
                  ),
                ),
              _metadata(),
            ],
          ),
        ),
        if (!widget.compact) _historyTools(ui),
      ],
    );
  }

  Widget _historyTools(KUi ui) {
    final history = _history;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: ui.colors.containerHigh,
        borderRadius: BorderRadius.circular(KRadius.control),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          KIconAction(
            key: const Key('workspace-draft-undo'),
            glyph: Glyph.undo,
            label: '撤销',
            onPressed: history.undo,
          ),
          KIconAction(
            key: const Key('workspace-draft-redo'),
            glyph: Glyph.redo,
            label: '重做',
            onPressed: history.redo,
          ),
        ],
      ),
    );
  }

  Widget _templateBadge(KUi ui) {
    final c = ui.colors;
    final (art, ink, fill) = switch (_draft.template ??
        DraftTemplateView.login) {
      DraftTemplateView.login => (EntryArt.key, c.onRoseC, c.roseC),
      DraftTemplateView.secureNote => (EntryArt.note, c.onOrangeC, c.orangeC),
      DraftTemplateView.bankCard => (EntryArt.card, c.onTealC, c.tealC),
      DraftTemplateView.identity => (EntryArt.identity, c.onTealC, c.tealC),
      DraftTemplateView.server => (EntryArt.terminal, c.onRoseC, c.roseC),
    };
    return Container(
      height: KIconSize.entrySlotDetail,
      width: KIconSize.entrySlotDetail,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(KRadius.entryDetail),
      ),
      child: EntryArtIcon(
        art,
        size: KIconSize.entryArtDetail,
        color: ink,
        cutout: fill,
      ),
    );
  }

  Widget _metadata() => Wrap(
    spacing: KSpace.sm,
    runSpacing: KSpace.xs,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      KButton(
        _groupNames[_draft.groupId] ??
            _groupName(widget.root, _draft.groupId) ??
            (widget.entry?.groupId == _draft.groupId
                ? widget.entry?.groupName
                : null) ??
            '所属分组',
        key: const Key('workspace-draft-group'),
        kind: KButtonKind.quiet,
        glyph: Glyph.folder,
        onPressed: _pickGroup,
      ),
      if (_draft.template case final template? when _draft.entryId == null)
        KMenuAnchor(
          menuChildren: [
            for (final option in _draftTemplates.entries)
              KMenuRow(
                label: option.value,
                selected: option.key == template,
                onPressed: () => _apply(
                  DraftChangeView(
                    kind: DraftChangeKindView.setTemplate,
                    template: option.key,
                  ),
                  showTemplateConflict: true,
                ),
              ),
          ],
          builder: (_, menu) => KButton(
            _draftTemplates[template]!,
            kind: KButtonKind.quiet,
            glyph: Glyph.chevron,
            onPressed: menu.open,
          ),
        ),
    ],
  );

  Widget _fields(KUi ui) {
    final c = ui.colors;
    final rows = <(String, Widget?)>[
      for (final field in _draft.fields)
        (field.name, field.name == 'Title' ? null : _buildField(field)),
    ];
    for (final removed in _draft.removedFields) {
      rows.insert(removed.index, (removed.name, _removedField(removed)));
    }
    final fields =
        [
          for (final (index, (name, child)) in rows.indexed)
            if (child != null)
              (index: index, rank: _draftFieldRank(name), child: child),
        ]..sort((a, b) {
          final order = a.rank.compareTo(b.rank);
          return order == 0 ? a.index.compareTo(b.index) : order;
        });
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: KSpace.sm,
      children: [
        Row(
          spacing: KSpace.sm,
          children: [
            Expanded(child: Text('字段', style: ui.style(ui.type.rowTitle))),
            _addFieldButton(),
          ],
        ),
        if (fields.isNotEmpty)
          Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(KRadius.control),
              border: Border.all(color: c.outline),
              color: c.surface,
            ),
            padding: const EdgeInsets.symmetric(horizontal: KSpace.sm),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (index, row) in fields.indexed) ...[
                  if (index > 0)
                    Divider(color: c.outline, height: KStroke.border),
                  row.child,
                ],
              ],
            ),
          ),
        if (_customField)
          _DraftCustomField(
            key: const Key('workspace-draft-custom-field'),
            onCancel: _closeCustomField,
            onSubmit: _submitCustomField,
          ),
      ],
    );
  }

  Widget _buildField(DraftFieldView field) {
    final identity = _identities.putIfAbsent(field.name, Object.new);
    return _DraftFieldRow(
      key: ObjectKey(identity),
      field: field,
      identity: identity,
      onApply: _apply,
      nextEditGroup: _nextEditGroup,
      history: _history,
      onLocalInput: _localInput,
      onShow: () => setState(() {
        _visibleField = _visibleField == field.name ? null : field.name;
      }),
      onGenerate: field.name != 'Password'
          ? null
          : () {
              setState(() => _visibleField = null);
              widget.onOpenGenerator(_generatorFocus);
            },
      generatorFocus: field.name == 'Password' ? _generatorFocus : null,
      onRemove: () => _removeField(field.name),
      revealed: _visibleField == field.name,
      readOnly: _busy,
    );
  }

  @override
  Widget build(BuildContext context) {
    widget.onHistoryChanged?.call();
    final ui = KUi.of(context);
    final c = ui.colors;
    final prompt = _prompt;
    final actions = Padding(
      padding: EdgeInsets.symmetric(
        horizontal: ui.metrics.pageInset,
        vertical: KSpace.sm,
      ),
      child: _actions(),
    );
    return Stack(
      fit: StackFit.expand,
      key: const Key('workspace-draft-editor'),
      children: [
        ExcludeFocus(
          excluding: prompt != null,
          child: ExcludeSemantics(
            excluding: prompt != null,
            child: CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.keyS, meta: true):
                    _save,
                const SingleActivator(LogicalKeyboardKey.keyS, control: true):
                    _save,
              },
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (widget.compact) SafeArea(bottom: false, child: actions),
                  Expanded(
                    child: FocusScope(
                      node: _formFocus,
                      child: Align(
                        alignment: Alignment.topCenter,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(
                            maxWidth: KLayout.editorMax,
                          ),
                          child: ListView(
                            key: PageStorageKey('draft-${_draft.draftId}'),
                            padding: EdgeInsets.all(ui.metrics.pageInset),
                            keyboardDismissBehavior:
                                ScrollViewKeyboardDismissBehavior.onDrag,
                            children: [
                              if (widget.compact)
                                Align(
                                  alignment: AlignmentDirectional.centerEnd,
                                  child: Padding(
                                    padding: const EdgeInsets.only(
                                      bottom: KSpace.sm,
                                    ),
                                    child: _historyTools(ui),
                                  ),
                                ),
                              if (widget.saveBlock case final kind?) ...[
                                _SaveBlockBanner(
                                  kind: kind,
                                  onReload: widget.onReloadLatest,
                                  onDiscard: _discard,
                                  busy: _busy,
                                ),
                                const SizedBox(height: KSpace.lg),
                              ],
                              _identity(ui),
                              const SizedBox(height: KSpace.lg),
                              _fields(ui),
                              const SizedBox(height: KSpace.lg),
                              _details(ui),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (_issue case final issue?)
                    Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: ui.metrics.pageInset,
                      ),
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          issue,
                          style: ui.style(ui.type.caption, color: c.error),
                        ),
                      ),
                    ),
                  if (!widget.compact) ...[
                    Divider(color: c.outline, height: KStroke.border),
                    actions,
                  ],
                ],
              ),
            ),
          ),
        ),
        if (prompt != null) ...[
          ModalBarrier(color: c.scrim, dismissible: false),
          FocusScope(child: prompt(_closePrompt)),
        ],
      ],
    );
  }
}

String? _groupName(GroupNodeView group, String id) {
  if (group.id == id) return group.name;
  for (final child in group.children) {
    final result = _groupName(child, id);
    if (result != null) return result;
  }
  return null;
}
