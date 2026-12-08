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
    required this.single,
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
  final bool compact, single;
  final void Function(DraftView, {bool restoreFocus}) onClose;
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
  final _groupFocus = FocusNode();
  final _tagFocus = FocusNode();
  final _totpFocus = FocusNode();
  final _templateFocus = FocusNode();
  final _identities = <String, GlobalKey>{};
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
    _groupFocus.dispose();
    _tagFocus.dispose();
    _totpFocus.dispose();
    _templateFocus.dispose();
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
    FocusNode? templateOrigin,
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
      if (templateOrigin != null &&
          error.kind == DraftIssueKindView.templateWouldRemoveFields) {
        _confirmTemplate(change.template!, error.fields, templateOrigin);
      } else if (onIssue != null) {
        onIssue(_draftIssueText(error.kind));
      } else {
        setState(() => _issue = _draftIssueText(error.kind));
      }
      return false;
    }
  }

  void _acceptDraft(DraftView reply) => setState(() => _accept(reply));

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
    if (error != null) showToast(context, error, tone: KToastTone.error);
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
      showToast(context, _draftIssueText(error.kind), tone: KToastTone.error);
      return false;
    }
  }

  void _openPrompt(Widget Function(VoidCallback) builder, {FocusNode? origin}) {
    if (_prompt != null || (_busy && _attachmentDecision == null)) return;
    _promptOrigin = origin ?? FocusManager.instance.primaryFocus;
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
        detail: '未保存的修改将丢失。',
        cancel: '继续编辑',
        action: '放弃修改',
        danger: true,
        onCancel: close,
        onAction: _discard,
      ),
    );
  }

  Future<bool> confirmLeave() async {
    if (_saving ||
        _addingAttachment ||
        _attachmentDecision != null ||
        _prompt != null) {
      return false;
    }
    if (_customField) _closeCustomField();
    if (!_draft.dirty && _unaccepted.isEmpty) {
      return _discard(restoreFocus: false);
    }
    final previousFocus = FocusManager.instance.primaryFocus;
    final confirmed =
        await Navigator.of(context).push(
          confirmationRoute<bool>(
            context,
            cancelled: false,
            builder: (close) => KConfirmation(
              title: '放弃修改？',
              detail: '未保存的修改将丢失。',
              cancel: '继续编辑',
              action: '放弃修改',
              danger: true,
              onCancel: () => close(false),
              onAction: () => close(true),
            ),
          ),
        ) ??
        false;
    if (!mounted) return false;
    if (confirmed) return _discard(restoreFocus: false);
    if (previousFocus?.context != null) previousFocus!.requestFocus();
    return false;
  }

  bool _discard({bool restoreFocus = true}) {
    try {
      workspaceDiscardDraft(session: widget.session, revision: _draft.revision);
      widget.onClose(_draft, restoreFocus: restoreFocus);
      return true;
    } on DraftIssueView catch (error) {
      if (_prompt != null) _closePrompt();
      setState(() => _issue = _draftIssueText(error.kind));
      return false;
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

  void _confirmTemplate(
    DraftTemplateView choice,
    List<String> names,
    FocusNode origin,
  ) {
    _openPrompt(
      origin: origin,
      (close) => KConfirmation(
        title: '更换模板？',
        detail:
            '更换为${_draftTemplates[choice]}会移除已填字段：'
            '${names.map(_fieldLabel).join('、')}。',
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

  Widget _saveButton() => KButton(
    _retrySave ? '重试保存' : '保存',
    key: const Key('workspace-draft-save'),
    kind: KButtonKind.primary,
    capsule: true,
    layout: widget.compact
        ? KButtonLayout.standard
        : KButtonLayout.editorFooter,
    reserveLabel: widget.compact ? null : '重试保存',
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
  );

  Widget _identity(KUi ui) {
    final title = _draft.fields.firstWhere((field) => field.name == 'Title');
    final entry = widget.entry;
    return _WorkspaceEntryIdentity(
      badge: _EntryBadge(
        entry: entry,
        draft: _draft,
        visibleTitle: title.isProtected ? null : title.value,
        session: widget.session,
        large: true,
        compact: MediaQuery.sizeOf(context).width < KBreakpoint.medium,
      ),
      title: _DraftText(
        key: const Key('workspace-draft-title'),
        identity: _titleFocus,
        accepted: title.value,
        readOnly: _busy,
        label: '条目标题',
        focus: _titleFocus,
        sensitive: title.isProtected,
        obscure: title.isProtected,
        grow: !title.isProtected,
        invalid: _titleIssue != null,
        title: true,
        unaccepted: _localInput,
        nextEditGroup: _nextEditGroup,
        onInput: (value, group) => _apply(
          DraftChangeView(
            kind: DraftChangeKindView.setValue,
            field: title.name,
            text: value,
            editGroup: group,
          ),
        ),
      ),
      issue: switch (_titleIssue) {
        final issue? => Semantics(
          liveRegion: true,
          child: Text(
            issue,
            style: ui.style(ui.type.caption, color: ui.colors.error),
          ),
        ),
        _ => null,
      },
      metadata: _metadata(),
    );
  }

  String get _currentGroupName =>
      _groupNames[_draft.groupId] ??
      _groupName(widget.root, _draft.groupId) ??
      (widget.entry?.groupId == _draft.groupId
          ? widget.entry?.groupName
          : null) ??
      '所属分组';

  Widget _metadata() {
    final ui = KUi.of(context);
    final ink = ui.colors.onSurfaceVariant;
    return Wrap(
      spacing: KSpace.sm,
      runSpacing: KSpace.xs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        KListAction(
          key: const Key('workspace-draft-group'),
          label: '所属分组，$_currentGroupName',
          focusNode: _groupFocus,
          onPressed: _pickGroup,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: KSpace.iconLabel,
            children: [
              GlyphIcon(Glyph.folder, color: ink, size: KIconSize.sm),
              Flexible(
                child: Text(
                  _currentGroupName,
                  style: ui.style(ui.type.caption, color: ink),
                ),
              ),
              GlyphIcon(Glyph.chevron, color: ink, size: KIconSize.sm),
            ],
          ),
        ),
        if (_draft.template case final template? when _draft.entryId == null)
          KOptionMenu<DraftTemplateView>(
            focusNode: _templateFocus,
            value: template,
            options: _draftTemplates,
            openOnArrow: true,
            onChanged: (choice) => _apply(
              DraftChangeView(
                kind: DraftChangeKindView.setTemplate,
                template: choice,
              ),
              templateOrigin: _templateFocus,
            ),
            builder: (_, menu, focus) => KButton(
              _draftTemplates[template]!,
              key: const Key('workspace-draft-template'),
              focusNode: focus,
              textRole: ui.type.caption,
              kind: KButtonKind.quiet,
              trailingGlyph: Glyph.chevron,
              onPressed: () => menu.isOpen ? menu.close() : menu.open(),
            ),
          ),
      ],
    );
  }

  Widget _fields() {
    final fields = <(String, Widget)>[
      for (final field in _draft.fields)
        if (field.name != 'Title') (field.name, _buildField(field)),
      for (final field in _draft.removedFields)
        (field.name, _removedField(field)),
    ]..sort((a, b) => _compareWorkspaceFields(a.$1, b.$1));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: KSpace.sm,
      children: [
        _WorkspaceFieldsHeading(trailing: _addFieldButton()),
        if (fields.isNotEmpty)
          _WorkspaceFieldCard(rows: [for (final (_, child) in fields) child]),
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
    final identity = _identities.putIfAbsent(field.name, GlobalKey.new);
    return _DraftFieldRow(
      key: Key('draft-field-${field.name}'),
      field: field,
      identity: identity,
      onApply: _apply,
      nextEditGroup: _nextEditGroup,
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

  Widget _issueMessage(KUi ui) => Padding(
    padding: EdgeInsets.symmetric(
      horizontal: ui.metrics.pageInset,
      vertical: KSpace.xs,
    ),
    child: Semantics(
      liveRegion: true,
      child: Text(
        _issue!,
        style: ui.style(ui.type.caption, color: ui.colors.error),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    widget.onHistoryChanged?.call();
    final ui = KUi.of(context);
    final c = ui.colors;
    final prompt = _prompt;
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
                if (defaultTargetPlatform != TargetPlatform.macOS)
                  const SingleActivator(LogicalKeyboardKey.keyS, meta: true):
                      _save,
                const SingleActivator(LogicalKeyboardKey.keyS, control: true):
                    _save,
              },
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (widget.single && widget.compact)
                    _WorkspaceEntryToolbar(
                      children: [
                        KIconAction(
                          key: const Key('workspace-draft-cancel'),
                          label: '取消',
                          glyph: Glyph.back,
                          style: KIconActionStyle.liquidToolbar,
                          onPressed: _busy ? null : cancel,
                        ),
                        Expanded(
                          child: Align(
                            alignment: AlignmentDirectional.centerEnd,
                            child: _saveButton(),
                          ),
                        ),
                      ],
                    ),
                  if (widget.compact && _issue != null) _issueMessage(ui),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (!(widget.single && widget.compact) &&
                            KWindowChrome.paddingOf(context).top > 0)
                          SizedBox(
                            height: KWindowChrome.paddingOf(context).top,
                            child: const KWindowDragArea(),
                          ),
                        Expanded(
                          child: Padding(
                            padding: EdgeInsets.only(
                              bottom: widget.compact
                                  ? KWindowChrome.paddingOf(context).bottom
                                  : 0,
                            ),
                            child: FocusScope(
                              node: _formFocus,
                              child: Align(
                                alignment: Alignment.topCenter,
                                child: ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxWidth: KLayout.editorMax,
                                  ),
                                  child: ListView(
                                    key: PageStorageKey(
                                      'draft-${_draft.draftId}',
                                    ),
                                    padding: _workspaceEntryPadding(
                                      context,
                                      ui,
                                      hasToolbar:
                                          widget.single && widget.compact,
                                      hasBottomBar: true,
                                    ),
                                    keyboardDismissBehavior:
                                        ScrollViewKeyboardDismissBehavior
                                            .onDrag,
                                    children: [
                                      if (widget.saveBlock
                                          case final kind?) ...[
                                        _SaveBlockBanner(
                                          kind: kind,
                                          onReload: widget.onReloadLatest,
                                          onDiscard: _discard,
                                          busy: _busy,
                                        ),
                                        const SizedBox(height: KSpace.lg),
                                      ],
                                      _identity(ui),
                                      const SizedBox(height: KSpace.fieldGap),
                                      _fields(),
                                      const SizedBox(height: KSpace.lg),
                                      _details(ui),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (!widget.compact) ...[
                    if (_issue != null) _issueMessage(ui),
                    Container(
                      decoration: BoxDecoration(
                        color: ui.liquid
                            ? c.surface.withValues(
                                alpha: ui.liquidTone.workspaceCard,
                              )
                            : c.surface,
                        border: Border(
                          top: BorderSide(
                            color: ui.liquid ? ui.workspaceRim : c.outline,
                          ),
                        ),
                      ),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(
                            maxWidth: KLayout.editorMax,
                          ),
                          child: Padding(
                            padding: EdgeInsetsDirectional.fromSTEB(
                              _workspaceEntryInset(context),
                              KSpace.entryRowCompact,
                              _workspaceEntryInset(context) +
                                  KWindowChrome.directionalPaddingOf(context)
                                      .end,
                              KSpace.entryRowCompact +
                                  KWindowChrome.paddingOf(context).bottom,
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.end,
                              spacing: KSpace.sm,
                              children: [
                                KButton(
                                  '取消',
                                  key: const Key('workspace-draft-cancel'),
                                  capsule: true,
                                  layout: KButtonLayout.editorFooter,
                                  kind: KButtonKind.secondary,
                                  onPressed: _busy ? null : cancel,
                                ),
                                _saveButton(),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
        if (prompt != null) ...[
          const KModalScrim(dismissible: false),
          CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.escape): cancel,
            },
            child: FocusScope(child: prompt(_closePrompt)),
          ),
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
