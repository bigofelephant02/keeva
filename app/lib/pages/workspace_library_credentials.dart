part of 'app_shell.dart';

enum _LibraryKeyFilePolicy { keep, remove, replace }

typedef _LibraryKeyFile = ({BigInt reference, String name});
typedef _CredentialSaveResult = ({String? issue, bool verify});

class _LibraryCredentialsForm extends StatefulWidget {
  const _LibraryCredentialsForm({
    super.key,
    required this.compact,
    required this.existingKeyFileName,
    required this.onCancel,
    required this.onPickKeyFile,
    required this.onReleaseKeyFile,
    required this.onSubmit,
    required this.onVerify,
    this.verifying = false,
    this.onSaved,
  });

  final bool compact;
  final bool verifying;
  final String? existingKeyFileName;
  final VoidCallback onCancel;
  final VoidCallback? onSaved;
  final Future<_LibraryKeyFile?> Function() onPickKeyFile;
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

  bool get _busy => _picking || _saving;
  bool get _editable => !_busy && !_verify;
  bool get _canSubmit =>
      _editable &&
      _current.text.isNotEmpty &&
      _new.text.isNotEmpty &&
      _confirmation.text.isNotEmpty &&
      (_policy != _LibraryKeyFilePolicy.replace || _picked != null);

  Widget _passwordField({
    required String label,
    required String key,
    required TextEditingController controller,
    FocusNode? focusNode,
    bool autofocus = false,
    ValueChanged<String>? onSubmitted,
    Widget? supporting,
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
          onChanged: (value) => setState(() {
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
    setState(() {
      _policy = policy;
      _picked = null;
      _issue = null;
    });
    _release(previous);
  }

  Future<void> _pickKeyFile() async {
    if (!_editable) return;
    setState(() {
      _visible.clear();
      _picking = true;
    });
    final pick = widget.onPickKeyFile;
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
      if (mounted) setState(() => _issue = draftSaveIssueText(issue));
    } on Exception {
      if (mounted) setState(() => _issue = '无法读取密钥文件');
    } finally {
      if (mounted) {
        setState(() => _picking = false);
        _keyFileFocus.requestFocus();
      }
    }
  }

  Future<void> _submit() async {
    if (_busy || (!_verify && !_canSubmit)) return;
    setState(() {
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
    setState(() {
      _saving = false;
      _verify = result.verify;
      _issue = result.issue;
    });
    if (result.issue == null && !result.verify) {
      (widget.onSaved ?? widget.onCancel)();
    }
  }

  void _clearPasswords() {
    _current.clear();
    _new.clear();
    _confirmation.clear();
  }

  void back() {
    if (_busy) return;
    _clearPasswords();
    widget.onCancel();
  }

  @override
  void dispose() {
    if (!_saving) _release(_picked);
    _clearPasswords();
    _current.dispose();
    _new.dispose();
    _confirmation.dispose();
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
    return _DraftTaskPanel(
      title: '修改主密码',
      compact: widget.compact,
      onClose: _busy ? null : back,
      actions: [
        KButton(_verify ? '关闭' : '取消', onPressed: _busy ? null : back),
        KButton(
          _verify ? '重新核对' : '保存',
          key: const Key('library-credentials-save'),
          kind: KButtonKind.primary,
          busy: _saving,
          onPressed: !_busy && (_verify || _canSubmit) ? _submit : null,
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: KSpace.sm,
        children: [
          if (!_verify) ...[
            _passwordField(
              label: '当前主密码',
              key: 'library-current-password',
              controller: _current,
              autofocus: true,
              onSubmitted: (_) => _newFocus.requestFocus(),
            ),
            _passwordField(
              label: '新主密码',
              key: 'library-new-password',
              controller: _new,
              focusNode: _newFocus,
              onSubmitted: (_) => _confirmationFocus.requestFocus(),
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
                if (_policy == _LibraryKeyFilePolicy.replace &&
                    _picked == null) {
                  _keyFileFocus.requestFocus();
                } else {
                  unawaited(_submit());
                }
              },
            ),
            Text('密钥文件', style: ui.style(ui.type.fieldLabel)),
            ExcludeFocus(
              excluding: !_editable,
              child: IgnorePointer(
                ignoring: !_editable,
                child: KSegmentedChoice<_LibraryKeyFilePolicy>(
                  options: {
                    _LibraryKeyFilePolicy.keep: '保留',
                    if (existing != null) _LibraryKeyFilePolicy.remove: '移除',
                    _LibraryKeyFilePolicy.replace: existing == null
                        ? '选择'
                        : '更换',
                  },
                  selected: _policy,
                  onSelected: _changePolicy,
                ),
              ),
            ),
            if (_policy == _LibraryKeyFilePolicy.replace)
              KFileButton(
                key: const Key('library-credentials-key-file'),
                label: picked?.name ?? '选择密钥文件',
                actionLabel: picked == null
                    ? '选择密钥文件'
                    : '更换密钥文件 · ${picked.name}',
                art: EntryArt.keyFile,
                focusNode: _keyFileFocus,
                onPressed: _editable ? _pickKeyFile : null,
              )
            else if (_policy == _LibraryKeyFilePolicy.keep && existing != null)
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
            Semantics(
              liveRegion: true,
              child: Text(
                issue,
                style: ui.style(ui.type.caption, color: ui.colors.error),
              ),
            ),
        ],
      ),
    );
  }
}
