part of 'app_shell.dart';

class _LibrarySettingsPanel extends StatefulWidget {
  const _LibrarySettingsPanel({
    super.key,
    required this.session,
    required this.original,
    this.keyFileName,
    this.pendingCredential,
    required this.onCredentialReadback,
    required this.compact,
    required this.host,
    required this.onClose,
    required this.onSaved,
  });

  final String session;
  final LibrarySettingsView original;
  final String? keyFileName;
  final BigInt? pendingCredential;
  final ValueChanged<BigInt?> onCredentialReadback;
  final bool compact;
  final EffectHost host;
  final VoidCallback onClose, onSaved;

  @override
  State<_LibrarySettingsPanel> createState() => _LibrarySettingsPanelState();
}

class _LibrarySettingsPanelState extends State<_LibrarySettingsPanel> {
  late final _name = TextEditingController(text: widget.original.name ?? '');
  late final _count = TextEditingController(
    text: _limitText(widget.original.historyMaxItems),
  );
  late final _size = TextEditingController(
    text: _limitText(widget.original.historyMaxSize),
  );
  late bool _recycle = widget.original.recycleEnabled;
  LibrarySettingsPreviewView? _preview;
  DraftSaveIssueView? _issue;
  bool _saving = false;
  bool _verify = false;
  final _credentialsKey = GlobalKey<_LibraryCredentialsFormState>();
  late bool _credentialsOpen = widget.pendingCredential != null;
  late BigInt? _credentialReference = widget.pendingCredential;

  bool get _changed =>
      _name.text != (widget.original.name ?? '') ||
      _count.text != _limitText(widget.original.historyMaxItems) ||
      _size.text != _limitText(widget.original.historyMaxSize) ||
      _recycle != widget.original.recycleEnabled;

  String _limitText(PlatformInt64? value) =>
      value == null || value == PlatformInt64Util.from(-1)
      ? ''
      : value.toString();

  PlatformInt64? _limit(String text, PlatformInt64? original) {
    final trimmed = text.trim();
    if (trimmed == _limitText(original)) return null;
    final value = trimmed.isEmpty ? -1 : int.tryParse(trimmed, radix: 10);
    if (value == null) throw DraftSaveIssueView.invalidHistoryLimit;
    return PlatformInt64Util.from(value);
  }

  void _edit() => setState(() => _issue = null);

  void _review() {
    if (_saving) return;
    try {
      final original = widget.original;
      final preview = workspacePreviewLibrarySettings(
        session: widget.session,
        edit: LibrarySettingsEditView(
          name: _name.text == (original.name ?? '') ? null : _name.text,
          historyMaxItems: _limit(_count.text, original.historyMaxItems),
          historyMaxSize: _limit(_size.text, original.historyMaxSize),
          recycleEnabled: _recycle == original.recycleEnabled ? null : _recycle,
        ),
      );
      if (preview.removedVersions == BigInt.zero) {
        unawaited(_save(preview, confirmed: false));
      } else {
        FocusManager.instance.primaryFocus?.unfocus();
        setState(() => _preview = preview);
      }
    } on DraftSaveIssueView catch (issue) {
      setState(() => _issue = issue);
    }
  }

  void back() {
    if (_credentialsOpen) {
      _credentialsKey.currentState?.back();
      return;
    }
    if (_saving || _verify) return;
    final preview = _preview;
    if (preview == null) {
      widget.onClose();
      return;
    }
    try {
      workspaceCancelLibrarySettings(
        session: widget.session,
        reference: preview.reference,
      );
    } on DraftSaveIssueView catch (issue) {
      if (issue != DraftSaveIssueView.expired) {
        setState(() => _issue = issue);
        return;
      }
    }
    setState(() => _preview = null);
  }

  Future<void> _save(
    LibrarySettingsPreviewView preview, {
    required bool confirmed,
  }) async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _issue = null;
    });
    try {
      final result = await widget.host.runSave(
        workspaceSaveLibrarySettings(
          session: widget.session,
          reference: preview.reference,
          confirmed: confirmed,
        ),
      );
      if (!mounted) return;
      if (_saveResult(result) is! SaveEventView_LibrarySettingsSaved) {
        throw _saveIssue(result);
      }
      widget.onSaved();
    } on DraftSaveIssueView catch (issue) {
      if (!mounted) return;
      setState(() {
        _issue = issue;
        _verify = issue == DraftSaveIssueView.readbackUnavailable;
        _preview = _verify ? preview : null;
      });
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<_LibraryKeyFile?> _pickCredentialKeyFile() async {
    final events = await widget.host.run(
      workspacePickCredentialKeyFile(session: widget.session),
    );
    return switch (_saveResult(events)) {
      SaveEventView_CredentialKeyFilePicked(:final selection) => (
        name: selection.displayName,
        reference: selection.reference,
      ),
      SaveEventView_CredentialKeyFileFailed(:final issue) => throw issue,
      _ => null,
    };
  }

  Future<void> _releaseCredentialKeyFile(BigInt reference) async {
    try {
      await widget.host.run(
        workspaceClearCredentialKeyFile(
          session: widget.session,
          reference: reference,
        ),
      );
    } on DraftSaveIssueView catch (issue) {
      if (mounted && issue != DraftSaveIssueView.expired) {
        showToast(context, draftSaveIssueText(issue));
      }
    }
  }

  void _setCredentialReference(BigInt? reference) {
    _credentialReference = reference;
    widget.onCredentialReadback(reference);
  }

  Future<_CredentialSaveResult> _saveCredential({
    required String currentPassword,
    required String newPassword,
    required String confirmation,
    required _LibraryKeyFilePolicy keyFilePolicy,
    required BigInt? pickedReference,
  }) async {
    try {
      final request = await workspaceChangeCredentials(
        session: widget.session,
        change: CredentialChangeView(
          currentPassword: currentPassword,
          newPassword: newPassword,
          confirmation: confirmation,
          keyFile: switch (keyFilePolicy) {
            _LibraryKeyFilePolicy.keep => CredentialKeyFileChangeView.keep,
            _LibraryKeyFilePolicy.remove => CredentialKeyFileChangeView.remove,
            _LibraryKeyFilePolicy.replace =>
              CredentialKeyFileChangeView.replace,
          },
          pickedReference: pickedReference,
        ),
      );
      _setCredentialReference(request.reference);
      return await _finishCredentialSave(Future.value(request.reply));
    } on DraftSaveIssueView catch (issue) {
      return (issue: draftSaveIssueText(issue), verify: false);
    }
  }

  Future<_CredentialSaveResult> _verifyCredential() {
    final reference = _credentialReference;
    return reference == null
        ? Future.value((issue: '暂时无法确认保存结果', verify: false))
        : _finishCredentialSave(
            workspaceRetryCredentialsReadback(
              session: widget.session,
              reference: reference,
            ),
          );
  }

  Future<_CredentialSaveResult> _finishCredentialSave(
    Future<ReplyView> request,
  ) async {
    DraftSaveIssueView? issue;
    try {
      final events = await widget.host.runSave(request);
      if (_saveResult(events) is! SaveEventView_CredentialsSaved) {
        issue = _saveIssue(events);
      }
    } on DraftSaveIssueView catch (failure) {
      issue = failure;
    }
    final uncertain = issue == DraftSaveIssueView.readbackUnavailable;
    if (!uncertain) _setCredentialReference(null);
    return (
      issue: issue == null ? null : draftSaveIssueText(issue),
      verify: uncertain,
    );
  }

  @override
  void dispose() {
    _name.dispose();
    _count.dispose();
    _size.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    if (_credentialsOpen) {
      return _LibraryCredentialsForm(
        key: _credentialsKey,
        compact: widget.compact,
        verifying: _credentialReference != null,
        existingKeyFileName: widget.keyFileName,
        onCancel: () => setState(() => _credentialsOpen = false),
        onSaved: () {
          widget.onClose();
          showToast(context, '已修改主密码');
        },
        onPickKeyFile: _pickCredentialKeyFile,
        onReleaseKeyFile: _releaseCredentialKeyFile,
        onSubmit: _saveCredential,
        onVerify: _verifyCredential,
      );
    }
    final preview = _preview;
    if (preview != null && !_saving && !_verify) {
      return KConfirmation(
        title: '缩减条目历史？',
        detail:
            '将永久删除 ${preview.affectedEntries} 个条目的 '
            '${preview.removedVersions} 个版本。',
        cancel: '取消',
        action: '删除并保存',
        danger: true,
        onCancel: back,
        onAction: () => unawaited(_save(preview, confirmed: true)),
      );
    }
    final enabled = !_saving && !_verify;
    Widget input(
      String label,
      TextEditingController controller, {
      Key? key,
      bool number = false,
    }) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: KSpace.labelField,
      children: [
        Text(label, style: ui.style(ui.type.fieldLabel)),
        KInputSurface(
          key: key,
          controller: controller,
          semanticLabel: label,
          enabled: enabled,
          hint: number ? '不限' : null,
          keyboardType: number ? TextInputType.number : null,
          onChanged: (_) => _edit(),
        ),
      ],
    );
    return _DraftTaskPanel(
      title: '当前库设置',
      compact: widget.compact,
      onClose: back,
      actions: [
        KButton('取消', onPressed: enabled ? back : null),
        KButton(
          _verify ? '重新核对' : '保存',
          key: const Key('library-settings-save'),
          kind: KButtonKind.primary,
          onPressed: _saving
              ? null
              : _verify && preview != null
              ? () => unawaited(_save(preview, confirmed: true))
              : _changed
              ? _review
              : null,
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: KSpace.sm,
        children: [
          input('库名', _name, key: const Key('library-settings-name')),
          input(
            '历史版本上限',
            _count,
            key: const Key('library-settings-history-count'),
            number: true,
          ),
          input('历史大小上限（字节）', _size, number: true),
          KSwitchRow(
            title: '启用回收站',
            value: _recycle,
            onChanged: enabled
                ? (value) => setState(() {
                    _recycle = value;
                    _issue = null;
                  })
                : null,
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: KButton(
              _credentialReference == null ? '修改主密码' : '核对主密码修改',
              key: const Key('library-credentials-open'),
              onPressed: enabled
                  ? () => setState(() => _credentialsOpen = true)
                  : null,
            ),
          ),
          if (_issue case final issue?)
            Text(
              draftSaveIssueText(issue),
              style: ui.style(ui.type.caption, color: ui.colors.error),
            ),
        ],
      ),
    );
  }
}
