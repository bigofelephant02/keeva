part of 'app_shell.dart';

class _CredentialRecoveryRoute extends StatefulWidget {
  const _CredentialRecoveryRoute({
    super.key,
    required this.challenge,
    required this.vaultName,
    required this.host,
    this.onCancel,
  });

  final CredentialRecoveryChallengeView challenge;
  final String vaultName;
  final EffectHost host;
  final VoidCallback? onCancel;

  @override
  State<_CredentialRecoveryRoute> createState() =>
      _CredentialRecoveryRouteState();
}

class _CredentialRecoveryRouteState extends State<_CredentialRecoveryRoute> {
  CredentialKeyFileSelectionView? _selected;
  bool _cleared = false;
  bool _working = false;
  String? _keyError;
  String? _submitError;

  bool get _busy => _working || widget.challenge.busy;
  String? get _fileName =>
      _selected?.displayName ??
      (_cleared ? null : widget.challenge.originalKeyFileName);

  Future<void> _pick() async {
    if (_busy) return;
    setState(() {
      _working = true;
      _keyError = null;
    });
    try {
      final result = await widget.host.runCredentialKeyFile(
        pickRecoveryKeyFile(challenge: widget.challenge.reference),
      );
      if (!mounted) return;
      setState(() {
        if (result.selection case final selected?) _selected = selected;
        if (result.issue case final issue?) {
          _keyError = draftSaveIssueText(issue);
        }
      });
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _submit(String password) async {
    if (_busy) return;
    setState(() {
      _working = true;
      _submitError = null;
    });
    try {
      final selected = _selected;
      await widget.host.runDraftSave(
        submitCredentialRecovery(
          challenge: widget.challenge.reference,
          password: password,
          keyFile: selected != null
              ? RecoveryKeyFileView.selected
              : _fileName == null
              ? RecoveryKeyFileView.none
              : RecoveryKeyFileView.original,
          keyFileReference: selected?.reference,
        ),
      );
    } on DraftSaveIssueView catch (issue) {
      if (mounted) setState(() => _submitError = draftSaveIssueText(issue));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _cancel() async {
    if (_busy) return;
    final onCancel = widget.onCancel;
    try {
      await widget.host.run(
        cancelCredentialRecovery(challenge: widget.challenge.reference),
      );
      onCancel?.call();
    } on DraftSaveIssueView catch (issue) {
      if (mounted) setState(() => _submitError = draftSaveIssueText(issue));
    }
  }

  @override
  Widget build(BuildContext context) {
    final passwordError = switch (widget.challenge.issue) {
      RecoveryHoldView.candidateAuthentication => '新主密码或密钥文件不正确。',
      RecoveryHoldView.stageUnavailable => '无法读取上次保存的修改。',
      RecoveryHoldView.readbackUnavailable ||
      RecoveryHoldView.storage => '暂时无法确认保存结果。',
      _ => null,
    };
    return CandidateAuthentication(
      vaultName: widget.vaultName,
      busy: _busy,
      passwordError: _submitError ?? passwordError,
      keyFile: (
        name: _fileName,
        error: _keyError,
        onChoose: _busy ? null : () => unawaited(_pick()),
        onClear: _busy || _fileName == null
            ? null
            : () => setState(() {
                _selected = null;
                _cleared = true;
                _keyError = null;
              }),
      ),
      onSubmit: (password) => unawaited(_submit(password)),
      onCancel: _busy ? null : () => unawaited(_cancel()),
    );
  }
}
