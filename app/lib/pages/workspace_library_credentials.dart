part of 'app_shell.dart';

enum _LibraryKeyFilePolicy { keep, remove, replace, generate }

typedef _LibraryKeyFile = ({BigInt reference, String name});
typedef _CredentialSaveResult = ({String? issue, bool verify});

class _LibraryCredentialsForm extends StatefulWidget {
  const _LibraryCredentialsForm({
    super.key,
    required this.enabled,
    required this.existingKeyFileName,
    required this.onCancel,
    required this.onStateChanged,
    required this.onPickKeyFile,
    required this.onGenerateKeyFile,
    required this.onReleaseKeyFile,
    required this.onSubmit,
    required this.onVerify,
    required this.onSaved,
    this.verifying = false,
  });

  final bool enabled;
  final bool verifying;
  final String? existingKeyFileName;
  final VoidCallback onCancel, onStateChanged, onSaved;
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
  bool _picking = false;
  bool _saving = false;
  late bool _verify = widget.verifying;

  bool get busy => _picking || _saving;
  bool get dirty =>
      !_verify &&
      (_current.text.isNotEmpty ||
          _new.text.isNotEmpty ||
          _confirmation.text.isNotEmpty ||
          _policy != _LibraryKeyFilePolicy.keep);
  bool get _editable => widget.enabled && !busy && !_verify;

  void requestInputFocus() =>
      (_verify ? _verifyFocus : _currentFocus).requestFocus();

  void _change(VoidCallback update) {
    setState(update);
    widget.onStateChanged();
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

  Widget _passwordField({
    required String label,
    required String key,
    required TextEditingController controller,
    FocusNode? focusNode,
    bool autofocus = false,
    ValueChanged<String>? onSubmitted,
    Widget? supporting,
    String? hint,
  }) {
    final ui = KUi.of(context);
    final visible = _editable && _visible.contains(controller);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: KSpace.labelField,
      children: [
        Text(label, style: ui.style(ui.type.fieldLabel)),
        KInputSurface(
          key: Key(key),
          semanticLabel: label,
          hint: hint,
          controller: controller,
          focusNode: focusNode,
          enabled: _editable,
          obscure: !visible,
          autofocus: autofocus,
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
        ?supporting,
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
      if (!mounted) {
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
        _keyFileFocus.requestFocus();
      }
    }
  }

  Future<void> _submit() async {
    if (!widget.enabled || busy || (!_verify && !_canSubmit)) return;
    _change(() {
      _visible.clear();
      _saving = true;
    });
    final picked = _picked;
    final release = widget.onReleaseKeyFile;
    _CredentialSaveResult result;
    try {
      result = _verify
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
      _clearPasswords();
      _picked = null;
    }
    _change(() {
      _saving = false;
      _verify = result.verify;
      _issue = result.issue;
    });
    if (result.issue == null && !result.verify) {
      widget.onSaved();
    }
  }

  void _clearPasswords() {
    _current.clear();
    _new.clear();
    _confirmation.clear();
  }

  @override
  void dispose() {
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
      spacing: KSpace.sm,
      children: [
        if (!_verify) ...[
          _passwordField(
            label: '当前主密码',
            key: 'library-current-password',
            controller: _current,
            focusNode: _currentFocus,
            autofocus: widget.enabled,
            onSubmitted: (_) => _newFocus.requestFocus(),
          ),
          _passwordField(
            label: '新主密码',
            key: 'library-new-password',
            hint: '留空保留当前主密码',
            controller: _new,
            focusNode: _newFocus,
            onSubmitted: (_) => _confirmationFocus.requestFocus(),
            supporting: KStrengthMeter(empty: _new.text.isEmpty, score: _score),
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
                unawaited(_submit());
              }
            },
          ),
          ExcludeFocus(
            excluding: !_editable,
            child: IgnorePointer(
              ignoring: !_editable,
              child: KSelectRow<_LibraryKeyFilePolicy>(
                key: const Key('library-credentials-key-policy'),
                title: '保存后的密钥文件',
                options: {
                  _LibraryKeyFilePolicy.keep: '保留当前设置',
                  if (existing != null) _LibraryKeyFilePolicy.remove: '移除密钥文件',
                  _LibraryKeyFilePolicy.replace: existing == null
                      ? '选择密钥文件'
                      : '更换密钥文件',
                  _LibraryKeyFilePolicy.generate: '生成新密钥文件',
                },
                value: _policy,
                onChanged: _changePolicy,
              ),
            ),
          ),
          if (_needsKeyFile) ...[
            KFileButton(
              key: _generatingKeyFile
                  ? const Key('library-credentials-generate-key-file')
                  : const Key('library-credentials-key-file'),
              label: picked?.name ?? (_generatingKeyFile ? '生成密钥文件' : '选择密钥文件'),
              actionLabel: _generatingKeyFile
                  ? (picked == null ? '生成密钥文件' : '重新生成密钥文件 · ${picked.name}')
                  : (picked == null ? '选择密钥文件' : '更换密钥文件 · ${picked.name}'),
              art: EntryArt.keyFile,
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
                      ? '先选择位置并生成密钥文件，再保存凭据。请分开保管密钥文件和密码库。'
                      : '请保存凭据以使用此文件。放弃修改不会删除此文件。请分开保管密钥文件和密码库。',
                  style: ui.style(ui.type.caption, color: ui.colors.onTealC),
                ),
              ),
          ] else if (_policy == _LibraryKeyFilePolicy.keep && existing != null)
            Text(
              existing,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: ui.style(
                ui.type.caption,
                color: ui.colors.onSurfaceVariant,
              ),
            ),
        ],
        if ((_issue ?? (_verify ? '暂时无法确认保存结果' : null)) case final issue?)
          _librarySaveFeedback(ui, issue),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: KSpace.sm,
          runSpacing: KSpace.sm,
          children: [
            KButton(
              _verify ? '关闭' : '取消凭据修改',
              key: const Key('library-credentials-cancel'),
              kind: KButtonKind.neutral,
              onPressed: busy || !widget.enabled ? null : widget.onCancel,
            ),
            KButton(
              _verify ? '重新核对' : '保存凭据',
              key: const Key('library-credentials-save'),
              kind: KButtonKind.primary,
              busy: _saving,
              focusNode: _verifyFocus,
              autofocus: _verify && widget.enabled,
              onPressed: widget.enabled && !busy && (_verify || _canSubmit)
                  ? _submit
                  : null,
            ),
          ],
        ),
      ],
    );
  }
}
