part of 'app_shell.dart';

EditableText? get _focusedEditField => FocusManager
    .instance
    .primaryFocus
    ?.context
    ?.findAncestorWidgetOfExactType<EditableText>();

String _fieldLabel(String name) => switch (name) {
  'Title' => '标题',
  'UserName' => '用户名',
  'Password' => '密码',
  'URL' => '网址',
  'Notes' => '备注',
  _ => name,
};

int _workspaceFieldRank(String name) => switch (name) {
  'Title' => 0,
  'UserName' => 1,
  'Password' => 2,
  'URL' => 3,
  'Notes' => 5,
  _ => 4,
};

int _compareWorkspaceFields(String a, String b) {
  final rank = _workspaceFieldRank(a).compareTo(_workspaceFieldRank(b));
  return rank == 0 ? a.compareTo(b) : rank;
}

Widget _fieldBadge(KUi ui, String name) {
  final c = ui.colors;
  final (glyph, ink, fill) = switch (name) {
    'Password' => (IdentityGlyph.lock, c.onRoseC, c.roseC),
    'UserName' => (IdentityGlyph.identity, c.onBlueC, c.blueC),
    'URL' => (IdentityGlyph.globe, c.onTealC, c.tealC),
    'Notes' => (IdentityGlyph.note, c.onOrangeC, c.orangeC),
    _ => (IdentityGlyph.note, c.onNeutralC, c.neutralC),
  };
  return _workspaceFieldBadge(ui.context, IdentityGlyphIcon(glyph), fill, ink);
}

class _DraftText extends StatefulWidget {
  const _DraftText({
    super.key,
    required this.identity,
    required this.accepted,
    required this.label,
    required this.onInput,
    required this.unaccepted,
    required this.nextEditGroup,
    this.focus,
    this.sensitive = false,
    this.obscure = false,
    this.grow = false,
    this.readOnly = false,
    this.invalid = false,
    this.title = false,
    this.trailing,
  });

  final Object identity;
  final String accepted, label;
  final bool sensitive, obscure, grow, readOnly, invalid, title;
  final bool Function(String, BigInt) onInput;
  final void Function(Object, bool) unaccepted;
  final BigInt Function() nextEditGroup;
  final FocusNode? focus;
  final Widget? trailing;

  @override
  State<_DraftText> createState() => _DraftTextState();
}

class _DraftTextState extends State<_DraftText> {
  late final _controller = TextEditingController(text: widget.accepted);
  late final _focus = widget.focus ?? FocusNode();
  late String _accepted = widget.accepted;
  late String _submitted = widget.accepted;
  BigInt? _group;
  bool _updating = false;
  bool _rejected = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_changed);
    _focus.addListener(_focusChanged);
  }

  void _focusChanged() {
    if (!_focus.hasFocus) _group = null;
  }

  void focusInput() {
    _focus.requestFocus();
    Scrollable.ensureVisible(
      context,
      alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
    );
  }

  @override
  void didUpdateWidget(_DraftText old) {
    super.didUpdateWidget(old);
    if (_accepted == widget.accepted) return;
    _submitted = _accepted = widget.accepted;
    _rejected = false;
    if (_controller.text != _accepted) {
      _updating = true;
      _controller.value = TextEditingValue(
        text: _accepted,
        selection: TextSelection.collapsed(offset: _accepted.length),
      );
      _updating = false;
    }
  }

  void _changed() {
    if (_updating) return;
    final value = _controller.value;
    if (!value.composing.isCollapsed) {
      widget.unaccepted(widget.identity, true);
      return;
    }
    if (_submitted != value.text) {
      _submitted = value.text;
      _rejected =
          value.text != _accepted &&
          !widget.onInput(value.text, _group ??= widget.nextEditGroup());
      if (!_rejected) _accepted = value.text;
      setState(() {});
    }
    widget.unaccepted(widget.identity, _rejected);
  }

  @override
  void dispose() {
    _focus.removeListener(_focusChanged);
    if (widget.focus == null) _focus.dispose();
    _controller.removeListener(_changed);
    _controller.dispose();
    super.dispose();
  }

  Widget _contextMenu(BuildContext context, EditableTextState field) {
    final items = field.contextMenuButtonItems;
    final history = field.widget.undoController;
    return AdaptiveTextSelectionToolbar.buttonItems(
      anchors: field.contextMenuAnchors,
      buttonItems: [
        if (history?.value.canUndo == true)
          ContextMenuButtonItem(
            label: '撤销',
            onPressed: () {
              ContextMenuController.removeAny();
              history!.undo();
            },
          ),
        if (history?.value.canRedo == true)
          ContextMenuButtonItem(
            label: '重做',
            onPressed: () {
              ContextMenuController.removeAny();
              history!.redo();
            },
          ),
        ...items,
      ],
    );
  }

  @override
  Widget build(BuildContext context) => KInputSurface(
    controller: _controller,
    focusNode: _focus,
    sensitive: widget.sensitive,
    obscure: widget.obscure,
    readOnly: widget.readOnly,
    grow: widget.grow,
    inlineTextRole: widget.title ? _workspaceTitleRole(KUi.of(context)) : null,
    semanticLabel: widget.label,
    hint: widget.label,
    error: _rejected || widget.invalid,
    trailing: widget.trailing,
    contextMenuBuilder: _contextMenu,
  );
}

class _DraftFieldRow extends StatelessWidget {
  const _DraftFieldRow({
    super.key,
    required this.field,
    required this.identity,
    required this.onApply,
    required this.onLocalInput,
    required this.nextEditGroup,
    required this.onShow,
    required this.onRemove,
    this.onGenerate,
    this.generatorFocus,
    required this.revealed,
    required this.readOnly,
  });

  final DraftFieldView field;
  final GlobalKey identity;
  final bool Function(DraftChangeView) onApply;
  final void Function(Object, bool) onLocalInput;
  final BigInt Function() nextEditGroup;
  final VoidCallback onShow, onRemove;
  final VoidCallback? onGenerate;
  final FocusNode? generatorFocus;
  final bool revealed, readOnly;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final name = field.name;
    final label = _fieldLabel(name);
    final secret = field.isProtected || name == 'Password';
    final compact = MediaQuery.sizeOf(context).width < KBreakpoint.medium;
    final badgeSize = compact
        ? KIconSize.fieldMarkCompact
        : KIconSize.fieldMark;
    final inputInset = field.fixedName
        ? ui.metrics.fieldPadH + KStroke.border
        : 0.0;
    final fieldName = field.fixedName
        ? Text(
            label,
            style: ui
                .style(ui.type.fieldLabel, color: ui.colors.onSurfaceVariant)
                .copyWith(fontWeight: KTypeTokens.medium),
          )
        : _DraftText(
            identity: (identity, true),
            label: '字段名称',
            accepted: name,
            readOnly: readOnly,
            unaccepted: onLocalInput,
            nextEditGroup: nextEditGroup,
            onInput: (value, group) => onApply(
              DraftChangeView(
                kind: DraftChangeKindView.renameField,
                field: name,
                text: value,
                editGroup: group,
              ),
            ),
          );
    final compactCustom = compact && !field.fixedName;
    final header = Row(
      crossAxisAlignment: compact
          ? CrossAxisAlignment.center
          : CrossAxisAlignment.end,
      children: [
        Expanded(
          child: Row(
            spacing: KSpace.sm,
            children: [
              _fieldBadge(ui, name),
              Expanded(
                child: compactCustom
                    ? Text(
                        '自定义字段',
                        style: ui
                            .style(
                              ui.type.fieldLabel,
                              color: ui.colors.onSurfaceVariant,
                            )
                            .copyWith(fontWeight: KTypeTokens.medium),
                      )
                    : fieldName,
              ),
            ],
          ),
        ),
        if (!field.fixedName && !compact) const SizedBox(width: KSpace.sm),
        KCompactSwitch(
          key: Key('draft-protect-$name'),
          value: field.isProtected,
          label: '保护',
          semanticLabel: '保护$label',
          onChanged: readOnly
              ? null
              : (value) => onApply(
                  DraftChangeView(
                    kind: DraftChangeKindView.setProtection,
                    field: name,
                    flag: value,
                  ),
                ),
        ),
        KIconAction(
          key: Key('draft-remove-$name'),
          label: '移除$label',
          glyph: Glyph.removeItem,
          style: KIconActionStyle.round,
          onPressed: readOnly ? null : onRemove,
        ),
      ],
    );
    final input = _DraftText(
      key: GlobalObjectKey<_DraftTextState>(identity),
      identity: (identity, false),
      label: label,
      accepted: field.value,
      readOnly: readOnly,
      sensitive: secret,
      obscure: secret && !revealed,
      grow: name == 'Notes',
      unaccepted: onLocalInput,
      nextEditGroup: nextEditGroup,
      onInput: (value, group) => onApply(
        DraftChangeView(
          kind: DraftChangeKindView.setValue,
          field: name,
          text: value,
          editGroup: group,
        ),
      ),
      trailing: secret || onGenerate != null
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (secret)
                  KIconAction(
                    key: Key('draft-reveal-$name'),
                    label: '${revealed ? '隐藏' : '显示'}$label',
                    style: KIconActionStyle.round,
                    glyph: revealed ? Glyph.eyeOff : Glyph.eye,
                    onPressed: onShow,
                  ),
                if (onGenerate != null)
                  KIconAction(
                    key: const Key('draft-generate-password'),
                    label: '生成密码',
                    glyph: Glyph.generateAction,
                    style: KIconActionStyle.round,
                    focusNode: generatorFocus,
                    onPressed: onGenerate,
                  ),
              ],
            )
          : null,
    );
    return Padding(
      // A custom name can change while its input has focus.
      key: field.fixedName ? null : identity,
      padding: EdgeInsets.symmetric(vertical: _workspaceFieldRowInset(context)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: KSpace.xs,
        children: [
          header,
          if (compactCustom) fieldName,
          Padding(
            padding: EdgeInsetsDirectional.only(
              start: compactCustom ? 0 : badgeSize + KSpace.sm - inputInset,
            ),
            child: input,
          ),
        ],
      ),
    );
  }
}
