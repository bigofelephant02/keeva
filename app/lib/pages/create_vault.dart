part of 'unlock_page.dart';

// Flutter 只管理未提交输入；创建与保存结果由 Rust 负责.

class CreateVaultForm extends StatefulWidget {
  const CreateVaultForm({
    super.key,
    required this.onSubmit,
    required this.onCancel,
    this.busy = false,
    this.error,
  });

  final Future<void> Function(String name, String master, bool generateKeyFile)
  onSubmit;
  final VoidCallback onCancel;
  final bool busy;
  final String? error;

  @override
  State<CreateVaultForm> createState() => _CreateVaultFormState();
}

class _CreateVaultFormState extends State<CreateVaultForm> {
  final _name = TextEditingController();
  final _master = TextEditingController();
  final _confirm = TextEditingController();
  final _nameFocus = FocusNode();
  final _masterFocus = FocusNode();
  final _confirmFocus = FocusNode();
  int _score = 0;
  bool _revealMaster = false;
  bool _revealConfirm = false;
  bool _submitted = false;
  bool _generateKeyFile = false;

  String? get _nameError => _name.text.trim().isEmpty ? '请输入库名。' : null;
  String? get _masterError => _master.text.isEmpty ? '请输入主密码。' : null;
  String? get _confirmError {
    if (_confirm.text.isEmpty) return '请确认主密码。';
    return _confirm.text != _master.text ? '两次输入的主密码不同。' : null;
  }

  void _updateStrength(String value) {
    setState(
      () =>
          _score = value.isEmpty ? 0 : passwordStrength(password: value).score,
    );
  }

  Future<void> _submit() async {
    if (widget.busy) return;
    setState(() {
      _revealMaster = false;
      _revealConfirm = false;
      _submitted = true;
    });
    for (final (issue, focus) in [
      (_nameError, _nameFocus),
      (_masterError, _masterFocus),
      (_confirmError, _confirmFocus),
    ]) {
      if (issue != null) {
        focus.requestFocus();
        return;
      }
    }
    await widget.onSubmit(_name.text.trim(), _master.text, _generateKeyFile);
  }

  void _clearPasswords() {
    _master.clear();
    _confirm.clear();
  }

  void _cancel() {
    if (widget.busy) return;
    _clearPasswords();
    setState(() => _generateKeyFile = false);
    widget.onCancel();
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final compact = MediaQuery.sizeOf(context).width < KBreakpoint.medium;
    final keyboardOpen = View.of(context).viewInsets.bottom > 0;
    return KWindowChrome.systemOverlay(
      brightness: Theme.of(context).brightness,
      child: PopScope<Object?>(
        canPop: false,
        onPopInvokedWithResult: (popped, _) {
          if (!popped) _cancel();
        },
        child: CallbackShortcuts(
          bindings: {const SingleActivator(LogicalKeyboardKey.escape): _cancel},
          child: Stack(
            fit: StackFit.expand,
            children: [
              KWindowChrome.titlebarDragBand(context),
              KAccessStage(
                centerVertically: !compact,
                topBar: compact
                    ? KPageHeader(
                        compact: true,
                        title: '新建密码库',
                        leading: KIconAction(
                          key: const Key('create-cancel'),
                          label: '返回',
                          glyph: Glyph.back,
                          style: KIconActionStyle.liquidToolbar,
                          onPressed: widget.busy ? null : _cancel,
                        ),
                      )
                    : null,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!compact) ...[
                      _AccessHeading(
                        title: '新建密码库',
                        compactKeyboard: compact && keyboardOpen,
                      ),
                      const SizedBox(height: KSpace.xl),
                    ],
                    KField(
                      label: '库名',
                      fieldKey: const Key('create-name'),
                      controller: _name,
                      focusNode: _nameFocus,
                      error: _submitted ? _nameError : null,
                      onChanged: (_) {
                        if (_submitted) setState(() {});
                      },
                      onSubmitted: (_) => _masterFocus.requestFocus(),
                      autofocus: true,
                      enabled: !widget.busy,
                    ),
                    const SizedBox(height: KSpace.sm),
                    KField(
                      label: '主密码',
                      fieldKey: const Key('create-password'),
                      controller: _master,
                      focusNode: _masterFocus,
                      error: _submitted ? _masterError : null,
                      onChanged: _updateStrength,
                      onSubmitted: (_) => _confirmFocus.requestFocus(),
                      sensitive: true,
                      obscure: !_revealMaster || widget.busy,
                      enabled: !widget.busy,
                      trailing: KIconAction(
                        key: const Key('toggle-create-password-visibility'),
                        glyph: _revealMaster && !widget.busy
                            ? Glyph.eyeOff
                            : Glyph.eye,
                        label: _revealMaster && !widget.busy
                            ? '隐藏主密码'
                            : '显示主密码',
                        onPressed: widget.busy
                            ? null
                            : () => setState(
                                () => _revealMaster = !_revealMaster,
                              ),
                      ),
                    ),
                    SizedBox(
                      height: _master.text.isEmpty
                          ? KSpace.sm
                          : KSpace.labelField,
                    ),
                    KStrengthMeter(empty: _master.text.isEmpty, score: _score),
                    if (_master.text.isNotEmpty)
                      const SizedBox(height: KSpace.fieldGap),
                    KField(
                      label: '确认主密码',
                      fieldKey: const Key('create-confirm'),
                      controller: _confirm,
                      focusNode: _confirmFocus,
                      error: _submitted ? _confirmError : null,
                      onChanged: (_) {
                        if (_submitted) setState(() {});
                      },
                      sensitive: true,
                      obscure: !_revealConfirm || widget.busy,
                      enabled: !widget.busy,
                      trailing: KIconAction(
                        key: const Key('toggle-create-confirm-visibility'),
                        glyph: _revealConfirm && !widget.busy
                            ? Glyph.eyeOff
                            : Glyph.eye,
                        label: _revealConfirm && !widget.busy
                            ? '隐藏确认主密码'
                            : '显示确认主密码',
                        onPressed: widget.busy
                            ? null
                            : () => setState(
                                () => _revealConfirm = !_revealConfirm,
                              ),
                      ),
                      onSubmitted: (_) => _submit(),
                    ),
                    const SizedBox(height: KSpace.sm),
                    KSwitchRow(
                      key: const Key('create-key-file'),
                      compact: true,
                      padding: const EdgeInsets.symmetric(
                        horizontal: KSpace.sm,
                      ),
                      title: '生成密钥文件',
                      value: _generateKeyFile,
                      onChanged: widget.busy
                          ? null
                          : (value) => setState(() => _generateKeyFile = value),
                    ),
                    const SizedBox(height: KSpace.md),
                    Text(
                      _generateKeyFile
                          ? '主密码无法找回，请将密钥文件分开保管。'
                          : '主密码无法找回，请妥善保管。',
                      key: const Key('create-notice'),
                      textAlign: TextAlign.center,
                      style: ui.style(
                        ui.type.caption,
                        color: ui.colors.onSurfaceVariant,
                      ),
                    ),
                    if (widget.error case final error?) ...[
                      const SizedBox(height: KSpace.sm),
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          error,
                          style: ui.style(
                            ui.type.caption,
                            color: ui.colors.error,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: KSpace.md),
                    KButton(
                      widget.busy ? '正在创建…' : '选择位置并创建',
                      key: const Key('create-submit'),
                      kind: KButtonKind.primary,
                      layout: KButtonLayout.form,
                      busy: widget.busy,
                      onPressed: widget.busy ? null : _submit,
                    ),
                    if (!compact) ...[
                      const SizedBox(height: KSpace.sm),
                      KButton(
                        '取消',
                        key: const Key('create-cancel'),
                        kind: KButtonKind.neutral,
                        layout: KButtonLayout.form,
                        onPressed: widget.busy ? null : _cancel,
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _clearPasswords();
    _nameFocus.dispose();
    _masterFocus.dispose();
    _confirmFocus.dispose();
    _name.dispose();
    _master.dispose();
    _confirm.dispose();
    super.dispose();
  }
}
