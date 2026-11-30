part of 'app_shell.dart';

String _draftFieldLabel(String name) => switch (name) {
  'Title' => '标题',
  'UserName' => '用户名',
  'Password' => '密码',
  'URL' => '网址',
  'Notes' => '备注',
  _ => name,
};

class _DraftText extends StatefulWidget {
  const _DraftText({
    super.key,
    required this.identity,
    required this.accepted,
    required this.label,
    required this.onInput,
    required this.unaccepted,
    this.focus,
    this.obscure = false,
    this.multiline = false,
    this.readOnly = false,
    this.invalid = false,
    this.trailing,
  });

  final Object identity;
  final String accepted, label;
  final bool obscure, multiline, readOnly, invalid;
  final bool Function(String) onInput;
  final void Function(Object, bool) unaccepted;
  final FocusNode? focus;
  final Widget? trailing;

  @override
  State<_DraftText> createState() => _DraftTextState();
}

class _DraftTextState extends State<_DraftText> {
  late final _controller = TextEditingController(text: widget.accepted);
  late String _submitted = widget.accepted;
  bool _updating = false;
  bool _rejected = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_changed);
  }

  @override
  void didUpdateWidget(_DraftText old) {
    super.didUpdateWidget(old);
    if (old.accepted == widget.accepted) return;
    _submitted = widget.accepted;
    _rejected = false;
    if (_controller.text != widget.accepted) {
      _updating = true;
      _controller.value = TextEditingValue(
        text: widget.accepted,
        selection: TextSelection.collapsed(offset: widget.accepted.length),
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
      _rejected = value.text != widget.accepted && !widget.onInput(value.text);
      setState(() {});
    }
    widget.unaccepted(widget.identity, _rejected);
  }

  @override
  void dispose() {
    _controller.removeListener(_changed);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => KInputSurface(
    controller: _controller,
    focusNode: widget.focus,
    obscure: widget.obscure,
    readOnly: widget.readOnly,
    lines: widget.multiline && !widget.obscure ? 3 : 1,
    semanticLabel: widget.label,
    hint: widget.label,
    error: _rejected || widget.invalid,
    trailing: widget.trailing,
  );
}

class _DraftFieldRow extends StatelessWidget {
  const _DraftFieldRow({
    super.key,
    required this.field,
    required this.identity,
    required this.onApply,
    required this.onLocalInput,
    required this.onShow,
    this.onGenerate,
    this.generatorFocus,
    required this.revealed,
    required this.readOnly,
  });

  final DraftFieldView field;
  final Object identity;
  final bool Function(DraftChangeView) onApply;
  final void Function(Object, bool) onLocalInput;
  final VoidCallback onShow;
  final VoidCallback? onGenerate;
  final FocusNode? generatorFocus;
  final bool revealed, readOnly;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final name = field.name;
    final label = _draftFieldLabel(name);
    final (glyph, ink, fill) = switch (name) {
      'Password' => (Glyph.lock, c.onRoseC, c.roseC),
      'UserName' => (Glyph.identity, c.onBlueC, c.blueC),
      'URL' => (Glyph.globe, c.onTealC, c.tealC),
      'Notes' => (Glyph.note, c.onOrangeC, c.orangeC),
      _ => (Glyph.note, c.onNeutralC, c.neutralC),
    };
    final secret = field.isProtected || name == 'Password';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: KSpace.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: KSpace.sm,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: KSpace.xs),
            child: _WorkspaceBadge(glyph: glyph, fill: fill, ink: ink),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: KSpace.xs,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: field.fixedName
                          ? Text(label, style: ui.style(ui.type.fieldLabel))
                          : _DraftText(
                              identity: (identity, true),
                              label: '字段名称',
                              accepted: name,
                              readOnly: readOnly,
                              unaccepted: onLocalInput,
                              onInput: (value) => onApply(
                                DraftChangeView(
                                  kind: DraftChangeKindView.renameField,
                                  field: name,
                                  text: value,
                                ),
                              ),
                            ),
                    ),
                    KCheckChoice(
                      key: Key('draft-protect-$name'),
                      value: field.isProtected,
                      label: '保护',
                      semanticLabel: '保护$label',
                      onChanged: (value) => onApply(
                        DraftChangeView(
                          kind: DraftChangeKindView.setProtection,
                          field: name,
                          flag: value,
                        ),
                      ),
                    ),
                  ],
                ),
                _DraftText(
                  identity: (identity, false),
                  label: label,
                  accepted: field.value,
                  readOnly: readOnly,
                  obscure: secret && !revealed,
                  multiline: name == 'Notes',
                  unaccepted: onLocalInput,
                  onInput: (value) => onApply(
                    DraftChangeView(
                      kind: DraftChangeKindView.setValue,
                      field: name,
                      text: value,
                    ),
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (secret)
                        KIconAction(
                          key: Key('draft-reveal-$name'),
                          label: '${revealed ? '隐藏' : '显示'}$label',
                          glyph: revealed ? Glyph.eyeOff : Glyph.eye,
                          onPressed: onShow,
                        ),
                      if (onGenerate != null)
                        KIconAction(
                          key: const Key('draft-generate-password'),
                          label: '生成密码',
                          glyph: Glyph.passwordGenerate,
                          focusNode: generatorFocus,
                          onPressed: onGenerate,
                        ),
                      KIconAction(
                        key: Key('draft-remove-$name'),
                        label: '移除$label',
                        glyph: Glyph.removeCircle,
                        onPressed: () => onApply(
                          DraftChangeView(
                            kind: DraftChangeKindView.removeField,
                            field: name,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
