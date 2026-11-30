part of 'unlock_page.dart';

typedef CandidateKeyFileInput = ({
  String? name,
  String? error,
  VoidCallback? onChoose,
  VoidCallback? onClear,
});

/// 凭据变更中断后，由 Rust 请求再次验证新主密码。
class CandidateAuthentication extends StatefulWidget {
  const CandidateAuthentication({
    super.key,
    required this.vaultName,
    required this.onSubmit,
    required this.onCancel,
    this.keyFile,
    this.passwordError,
    this.busy = false,
  });

  final String vaultName;
  final ValueChanged<String> onSubmit;
  final VoidCallback? onCancel;
  final CandidateKeyFileInput? keyFile;
  final String? passwordError;
  final bool busy;

  @override
  State<CandidateAuthentication> createState() =>
      _CandidateAuthenticationState();
}

class _CandidateAuthenticationState extends State<CandidateAuthentication> {
  final _password = TextEditingController();
  final _passwordFocus = FocusNode();
  final _keyFileFocus = FocusNode();
  bool _editedAfterError = false;
  bool _revealPassword = false;

  @override
  void didUpdateWidget(CandidateAuthentication oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.passwordError != widget.passwordError ||
        (oldWidget.busy && !widget.busy)) {
      _editedAfterError = false;
      if (widget.passwordError != null) _passwordFocus.requestFocus();
    }
  }

  void _submit() {
    if (widget.busy) return;
    final password = _password.text;
    _password.clear();
    setState(() => _revealPassword = false);
    widget.onSubmit(password);
  }

  void _cancel() {
    final cancel = widget.onCancel;
    if (cancel == null) return;
    _password.clear();
    setState(() => _revealPassword = false);
    cancel();
  }

  @override
  void dispose() {
    _keyFileFocus.dispose();
    _passwordFocus.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final keyFile = widget.keyFile;
    final error = _editedAfterError ? null : widget.passwordError;
    return PopScope<Object?>(
      canPop: false,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _cancel();
      },
      child: CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.escape): _cancel},
        child: _AccessCard(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const _AccessHeading(title: '验证新主密码'),
              const SizedBox(height: KSpace.sm),
              Text(
                widget.vaultName,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: ui.style(
                  ui.type.body,
                  color: ui.colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: KSpace.xl),
              KField(
                label: '新主密码',
                fieldKey: const Key('candidate-password'),
                controller: _password,
                focusNode: _passwordFocus,
                obscure: !_revealPassword || widget.busy,
                autofocus: true,
                enabled: !widget.busy,
                error: error,
                trailing: KIconAction(
                  key: const Key('toggle-candidate-password-visibility'),
                  glyph: _revealPassword && !widget.busy
                      ? Glyph.eyeOff
                      : Glyph.eye,
                  label: _revealPassword && !widget.busy ? '隐藏新主密码' : '显示新主密码',
                  onPressed: widget.busy
                      ? null
                      : () =>
                            setState(() => _revealPassword = !_revealPassword),
                ),
                onChanged: (_) {
                  if (error != null) setState(() => _editedAfterError = true);
                },
                onSubmitted: (_) => _submit(),
              ),
              if (keyFile != null) ...[
                _AccessKeyFile(
                  name: keyFile.name,
                  focusNode: _keyFileFocus,
                  onChoose: widget.busy ? null : keyFile.onChoose,
                  showClear: keyFile.name != null,
                  onClear: widget.busy ? null : keyFile.onClear,
                  error: keyFile.error,
                  reserveError: true,
                ),
                const SizedBox(height: KSpace.sectionGap),
              ] else
                const SizedBox(height: KSpace.md),
              KButton(
                widget.busy ? '正在验证' : '继续保存',
                key: const Key('verify-candidate'),
                kind: KButtonKind.primary,
                form: true,
                busy: widget.busy,
                onPressed: widget.busy ? null : _submit,
              ),
              const SizedBox(height: KSpace.md),
              KButton(
                '取消',
                key: const Key('cancel-candidate-authentication'),
                kind: KButtonKind.quiet,
                onPressed: widget.onCancel == null ? null : _cancel,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
