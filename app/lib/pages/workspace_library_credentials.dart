part of 'workspace_library_settings.dart';

enum _LibraryKeyFilePolicy { keep, remove, replace, generate }

typedef _LibraryKeyFile = ({BigInt reference, String name});
typedef _CredentialSaveResult = ({String? issue, bool verify});

class _LibraryCredentialsForm extends StatefulWidget {
  const _LibraryCredentialsForm({
    super.key,
    required this.compact,
    required this.enabled,
    required this.existingKeyFileName,
    required this.onStateChanged,
    required this.onPickKeyFile,
    required this.onGenerateKeyFile,
    required this.onReleaseKeyFile,
    required this.onSubmit,
    required this.onVerify,
    required this.onSaved,
    required this.verifying,
  });

  final bool compact;
  final bool enabled;
  final bool verifying;
  final String? existingKeyFileName;
  final void Function({required bool busy, required String? issue})
  onStateChanged;
  final VoidCallback onSaved;
  final Future<_LibraryKeyFile?> Function() onPickKeyFile, onGenerateKeyFile;
  final Future<void> Function(BigInt reference) onReleaseKeyFile;
  final Future<_CredentialSaveResult> Function({
    required String currentPassword,
    required String newPassword,
    required String confirmation,
    required _LibraryKeyFilePolicy keyFilePolicy,
    required BigInt? pickedReference,
  })
  onSubmit;
  final Future<_CredentialSaveResult> Function() onVerify;

  @override
  State<_LibraryCredentialsForm> createState() =>
      _LibraryCredentialsFormState();
}

class _LibraryCredentialsFormState extends State<_LibraryCredentialsForm> {
  final _current = TextEditingController();
  final _new = TextEditingController();
  final _confirmation = TextEditingController();
  final _currentFocus = FocusNode();
  final _verifyFocus = FocusNode();
  final _newFocus = FocusNode();
  final _confirmationFocus = FocusNode();
  final _keyFileFocus = FocusNode();
  var _policy = _LibraryKeyFilePolicy.keep;
  _LibraryKeyFile? _picked;
  String? _issue;
  final _visible = <TextEditingController>{};
  int _score = 0;
  final _confirmationDialog = KConfirmationController();
  bool _confirming = false;
  bool _picking = false;
  bool _saving = false;

  bool get busy => _picking || _saving || _confirming;
  bool get dirty =>
      !widget.verifying &&
      (_current.text.isNotEmpty ||
          _new.text.isNotEmpty ||
          _confirmation.text.isNotEmpty ||
          _policy != _LibraryKeyFilePolicy.keep);
  bool get _editable => widget.enabled && !busy && !widget.verifying;

  void _focusAfterLayout(FocusNode node) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          widget.enabled &&
          node.context != null &&
          node.canRequestFocus) {
        node.requestFocus();
      }
    });
  }

  void _change(VoidCallback update) {
    setState(update);
    widget.onStateChanged(busy: busy, issue: _issue);
  }

  bool get _generatingKeyFile => _policy == _LibraryKeyFilePolicy.generate;
  bool get _needsKeyFile =>
      _policy == _LibraryKeyFilePolicy.replace || _generatingKeyFile;

  bool get _canSubmit {
    if (!_editable || _current.text.isEmpty) return false;
    if (_new.text.isEmpty != _confirmation.text.isEmpty) return false;
    if (_needsKeyFile && _picked == null) return false;
    final changingKeyFile = switch (_policy) {
      _LibraryKeyFilePolicy.keep => false,
      _LibraryKeyFilePolicy.remove => widget.existingKeyFileName != null,
      _LibraryKeyFilePolicy.replace ||
      _LibraryKeyFilePolicy.generate => _picked != null,
    };
    return _new.text.isNotEmpty || changingKeyFile;
  }

  Widget _fieldLabel(KUi ui, String label) => Text(
    label,
    style: ui.style(ui.type.fieldLabel, color: ui.colors.onSurfaceVariant),
  );

  Widget _passwordField({
    required String label,
    required String key,
    required TextEditingController controller,
    FocusNode? focusNode,
    ValueChanged<String>? onSubmitted,
    Widget? supporting,
    bool supportingGap = true,
    String? hint,
  }) {
    final ui = KUi.of(context);
    final visible = _editable && _visible.contains(controller);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _fieldLabel(ui, label),
        const SizedBox(height: KSpace.settingsCredentialFieldGap),
        KInputSurface(
          key: Key(key),
          semanticLabel: label,
          hint: hint,
          controller: controller,
          focusNode: focusNode,
          enabled: _editable,
          sensitive: true,
          obscure: !visible,
          trailing: KIconAction(
            key: Key('toggle-$key-visibility'),
            glyph: visible ? Glyph.eyeOff : Glyph.eye,
            label: '${visible ? '隐藏' : '显示'}$label',
            onPressed: !_editable
                ? null
                : () => setState(() {
                    if (visible) {
                      _visible.remove(controller);
                    } else {
                      _visible.add(controller);
                    }
                  }),
          ),
          onChanged: (value) => _change(() {
            _issue = null;
            if (controller == _new) {
              _score = value.isEmpty
                  ? 0
                  : passwordStrength(password: value).score;
            }
          }),
          onSubmitted: onSubmitted,
        ),
        if (supporting != null) ...[
          if (supportingGap)
            const SizedBox(height: KSpace.settingsCredentialFieldGap),
          supporting,
        ],
      ],
    );
  }

  Widget _keyPolicyField(KUi ui) {
    final options = {
      _LibraryKeyFilePolicy.keep: '保持不变',
      _LibraryKeyFilePolicy.replace: '更换密钥文件',
      _LibraryKeyFilePolicy.generate: '生成新密钥文件',
      if (widget.existingKeyFileName != null)
        _LibraryKeyFilePolicy.remove: '移除密钥文件',
    };
    final label = options[_policy]!;
    return Column(
      key: const Key('library-credentials-key-policy'),
      crossAxisAlignment: widget.compact
          ? CrossAxisAlignment.stretch
          : CrossAxisAlignment.start,
      spacing: KSpace.settingsCredentialFieldGap,
      children: [
        _fieldLabel(ui, '密钥文件'),
        KOptionMenu<_LibraryKeyFilePolicy>(
          value: _policy,
          options: options,
          onChanged: _changePolicy,
          openOnArrow: _editable,
          sheetTitle: '密钥文件',
          builder: (context, menu, focus) => KSelectionTrigger(
            label: label,
            semanticLabel: '密钥文件，$label',
            style: KSelectionTriggerStyle.field,
            fullWidth: widget.compact,
            open: menu.isOpen,
            muted: !_editable,
            focusNode: focus,
            onPressed: _editable
                ? (menu.isOpen ? menu.close : menu.open)
                : null,
          ),
        ),
      ],
    );
  }

  void _release(_LibraryKeyFile? file) {
    if (file != null) unawaited(widget.onReleaseKeyFile(file.reference));
  }

  void _changePolicy(_LibraryKeyFilePolicy policy) {
    if (!_editable || policy == _policy) return;
    final previous = _picked;
    _change(() {
      _policy = policy;
      _picked = null;
      _issue = null;
    });
    _release(previous);
  }

  Future<void> _pickKeyFile() async {
    if (!_editable) return;
    final generate = _generatingKeyFile;
    const generationUncertain = '无法确认密钥文件是否已生成。请检查所选位置。';
    _change(() {
      _visible.clear();
      _picking = true;
      _issue = null;
    });
    final pick = generate ? widget.onGenerateKeyFile : widget.onPickKeyFile;
    final release = widget.onReleaseKeyFile;
    try {
      final file = await pick();
      if (!mounted || !widget.enabled || widget.verifying) {
        if (file != null) await release(file.reference);
        return;
      }
      if (file != null) {
        final previous = _picked;
        setState(() {
          _picked = file;
          _issue = null;
        });
        _release(previous);
      }
    } on DraftSaveIssueView catch (issue) {
      if (mounted) {
        setState(
          () => _issue = switch (issue) {
            DraftSaveIssueView.outcomeUncertain when generate =>
              generationUncertain,
            _ => draftSaveIssueText(issue),
          },
        );
      }
    } on Exception {
      if (mounted) {
        setState(() => _issue = generate ? generationUncertain : '无法读取密钥文件');
      }
    } finally {
      if (mounted) {
        _change(() => _picking = false);
      }
    }
  }

  Future<void> _requestSubmit() async {
    if (!widget.verifying) {
      if (!_canSubmit) return;
      _change(() {
        _visible.clear();
        _confirming = true;
      });
      final bool confirmed;
      try {
        confirmed = await _confirmationDialog.ask(
          context,
          title: '更新解锁凭据？',
          detail: '下次解锁须使用更新后的凭据。',
          action: '更新凭据',
        );
      } finally {
        if (mounted) _change(() => _confirming = false);
      }
      if (!mounted || widget.verifying || !_canSubmit) return;
      if (!confirmed) {
        _focusAfterLayout(_verifyFocus);
        return;
      }
    }
    await _submit();
  }

  Future<void> _submit() async {
    if (!widget.enabled || busy || (!widget.verifying && !_canSubmit)) return;
    _change(() {
      _visible.clear();
      _saving = true;
    });
    final picked = _picked;
    final release = widget.onReleaseKeyFile;
    _CredentialSaveResult result;
    try {
      result = widget.verifying
          ? await widget.onVerify()
          : await widget.onSubmit(
              currentPassword: _current.text,
              newPassword: _new.text,
              confirmation: _confirmation.text,
              keyFilePolicy: _policy,
              pickedReference: picked?.reference,
            );
    } on Exception {
      result = (issue: '暂时无法确认保存结果', verify: true);
    }
    if (!mounted) {
      if (picked != null && result.issue != null && !result.verify) {
        await release(picked.reference);
      }
      return;
    }
    if (result.verify || result.issue == null) {
      _resetDraft();
    }
    _change(() {
      _saving = false;
      _issue = result.issue;
    });
    if (result.issue == null && !result.verify) {
      widget.onSaved();
      _focusAfterLayout(_currentFocus);
    }
  }

  @override
  void didUpdateWidget(_LibraryCredentialsForm oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled) _visible.clear();
    if (_confirming && (!widget.enabled || widget.verifying)) {
      _confirmationDialog.dispose();
    }
    if (oldWidget.verifying != widget.verifying) {
      _issue = null;
      if (widget.verifying && !_saving) {
        _release(_picked);
        _resetDraft();
      }
    }
    if (widget.existingKeyFileName == null &&
        _policy == _LibraryKeyFilePolicy.remove) {
      _policy = _LibraryKeyFilePolicy.keep;
    }
  }

  void _resetDraft() {
    _clearPasswords();
    _picked = null;
    _visible.clear();
    _policy = _LibraryKeyFilePolicy.keep;
    _score = 0;
  }

  void _clearPasswords() {
    _current.clear();
    _new.clear();
    _confirmation.clear();
  }

  @override
  void dispose() {
    _confirmationDialog.dispose();
    if (!_saving) _release(_picked);
    _clearPasswords();
    _current.dispose();
    _new.dispose();
    _confirmation.dispose();
    _currentFocus.dispose();
    _verifyFocus.dispose();
    _newFocus.dispose();
    _confirmationFocus.dispose();
    _keyFileFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final existing = widget.existingKeyFileName;
    final picked = _picked;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: KSpace.settingsCredentialGap,
      children: [
        if (!widget.verifying) ...[
          _passwordField(
            label: '当前主密码',
            key: 'library-current-password',
            controller: _current,
            focusNode: _currentFocus,
            onSubmitted: (_) => _newFocus.requestFocus(),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              border: Border.symmetric(
                horizontal: BorderSide(color: ui.colors.outline),
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: KSpace.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: KSpace.settingsCredentialGap,
                children: [
                  _passwordField(
                    label: '新主密码',
                    key: 'library-new-password',
                    hint: '不修改可留空',
                    controller: _new,
                    focusNode: _newFocus,
                    onSubmitted: (_) => _confirmationFocus.requestFocus(),
                    supportingGap: _new.text.isNotEmpty,
                    supporting: KStrengthMeter(
                      empty: _new.text.isEmpty,
                      score: _score,
                    ),
                  ),
                  _passwordField(
                    label: '确认新主密码',
                    key: 'library-confirm-password',
                    controller: _confirmation,
                    focusNode: _confirmationFocus,
                    onSubmitted: (_) {
                      if (_needsKeyFile && _picked == null) {
                        _keyFileFocus.requestFocus();
                      } else {
                        unawaited(_requestSubmit());
                      }
                    },
                  ),
                ],
              ),
            ),
          ),
          _keyPolicyField(ui),
          if (_needsKeyFile) ...[
            KFileButton(
              key: _generatingKeyFile
                  ? const Key('library-credentials-generate-key-file')
                  : const Key('library-credentials-key-file'),
              label: picked?.name ?? (_generatingKeyFile ? '生成密钥文件' : '选择密钥文件'),
              actionLabel: _generatingKeyFile
                  ? (picked == null ? '生成密钥文件' : '重新生成密钥文件 · ${picked.name}')
                  : (picked == null ? '选择密钥文件' : '更换密钥文件 · ${picked.name}'),
              identityGlyph: IdentityGlyph.keyFile,
              focusNode: _keyFileFocus,
              onPressed: _editable ? _pickKeyFile : null,
            ),
            if (_generatingKeyFile)
              Container(
                key: const Key('library-credentials-generate-note'),
                padding: const EdgeInsets.symmetric(
                  horizontal: KSpace.md,
                  vertical: KSpace.sm,
                ),
                decoration: BoxDecoration(
                  color: ui.colors.tealC,
                  borderRadius: BorderRadius.circular(KRadius.notice),
                ),
                child: Text(
                  picked == null
                      ? '请分开保管密钥文件和密码库。'
                      : '放弃修改不会删除此文件。请分开保管密钥文件和密码库。',
                  style: ui.style(ui.type.caption, color: ui.colors.onTealC),
                ),
              ),
          ] else if (_policy == _LibraryKeyFilePolicy.keep && existing != null)
            KTooltip(
              message: existing,
              excludeFromSemantics: true,
              child: KFileNameText(
                existing,
                style: ui.style(
                  ui.type.caption,
                  color: ui.colors.onSurfaceVariant,
                ),
              ),
            ),
        ],
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: SizedBox(
            width: widget.compact ? double.infinity : null,
            child: KButton(
              widget.verifying ? '重新核对' : '更新凭据',
              key: const Key('library-credentials-save'),
              kind: KButtonKind.primary,
              busy: _saving,
              focusNode: _verifyFocus,
              onPressed:
                  widget.enabled && !busy && (widget.verifying || _canSubmit)
                  ? _requestSubmit
                  : null,
            ),
          ),
        ),
      ],
    );
  }
}
