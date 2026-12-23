import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../src/rust/api/vault.dart';
import '../src/rust/api/workspace_save.dart';
import '../theme/theme.dart';
import '../ui/ui.dart';
import 'draft_save_feedback.dart';
import 'shared/settings_feedback.dart';
import 'workspace_library_credentials_views.dart';

class LibraryCredentialsForm extends StatefulWidget {
  const LibraryCredentialsForm({
    super.key,
    this.session,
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
    this.onValidate,
  });

  final String? session;
  final bool compact, enabled, verifying;
  final String? existingKeyFileName;
  final void Function({required bool busy, required String? issue})
  onStateChanged;
  final VoidCallback onSaved;
  final Future<LibraryKeyFile?> Function() onPickKeyFile, onGenerateKeyFile;
  final Future<void> Function(BigInt reference) onReleaseKeyFile;
  final LibraryCredentialValidator? onValidate;
  final LibraryCredentialSubmitter onSubmit;
  final Future<CredentialSaveResult> Function() onVerify;

  @override
  State<LibraryCredentialsForm> createState() => LibraryCredentialsFormState();
}

class LibraryCredentialsFormState extends State<LibraryCredentialsForm> {
  final _current = TextEditingController();
  final _new = TextEditingController();
  final _confirmation = TextEditingController();
  final _currentFocus = FocusNode();
  final _verifyFocus = FocusNode();
  final _newFocus = FocusNode();
  final _confirmationFocus = FocusNode();
  final _keyFileFocus = FocusNode();
  var _policy = LibraryKeyFilePolicy.keep;
  LibraryKeyFile? _picked;
  DraftSaveIssueView? _preflightIssue;
  DraftSaveIssueView? _submitIssueKind;
  String? _submitIssueMessage;
  bool _touchedCurrent = false;
  bool _touchedConfirmation = false;
  final _visible = <TextEditingController>{};
  int _score = 0;
  final _confirmationDialog = KConfirmationController();
  bool _confirming = false;
  bool _picking = false;
  bool _saving = false;

  bool get isBusy => _picking || _saving || _confirming;
  bool get hasUnsubmittedInput =>
      !widget.verifying &&
      (_current.text.isNotEmpty ||
          _new.text.isNotEmpty ||
          _confirmation.text.isNotEmpty ||
          _policy != LibraryKeyFilePolicy.keep);
  bool get _editable => widget.enabled && !isBusy && !widget.verifying;
  bool get _generatingKeyFile => _policy == LibraryKeyFilePolicy.generate;
  bool get _needsKeyFile =>
      _policy == LibraryKeyFilePolicy.replace || _generatingKeyFile;

  bool get _canSubmit =>
      _editable &&
      (!_needsKeyFile || _picked != null) &&
      _preflightIssue == null;

  String? get _panelIssue =>
      _submitIssueKind == DraftSaveIssueView.currentCredentialRejected
      ? null
      : _submitIssueMessage;

  String? get _currentError {
    if (_submitIssueKind == DraftSaveIssueView.currentCredentialRejected) {
      return draftSaveIssueText(DraftSaveIssueView.currentCredentialRejected);
    }
    if (_preflightIssue == DraftSaveIssueView.currentCredentialRequired &&
        (_touchedCurrent ||
            _new.text.isNotEmpty ||
            _confirmation.text.isNotEmpty ||
            _policy != LibraryKeyFilePolicy.keep)) {
      return draftSaveIssueText(DraftSaveIssueView.currentCredentialRequired);
    }
    if (_preflightIssue == DraftSaveIssueView.credentialTooLong &&
        _current.text.length >= _new.text.length &&
        _current.text.length >= _confirmation.text.length) {
      return draftSaveIssueText(DraftSaveIssueView.credentialTooLong);
    }
    return null;
  }

  String? get _newError {
    if (_preflightIssue == DraftSaveIssueView.credentialTooLong &&
        _currentError == null) {
      return draftSaveIssueText(DraftSaveIssueView.credentialTooLong);
    }
    return null;
  }

  String? get _confirmationError {
    if (_preflightIssue == DraftSaveIssueView.credentialConfirmationMismatch &&
        (_touchedConfirmation || _confirmation.text.isNotEmpty)) {
      return draftSaveIssueText(
        DraftSaveIssueView.credentialConfirmationMismatch,
      );
    }
    return null;
  }

  DraftSaveIssueView? _evaluatePreflight() {
    if (!_editable || widget.verifying) return null;
    if (_needsKeyFile && _picked == null) {
      return DraftSaveIssueView.credentialKeyFileFailed;
    }
    return widget.onValidate?.call(
      currentPassword: _current.text,
      newPassword: _new.text,
      confirmation: _confirmation.text,
      keyFilePolicy: _policy,
      pickedReference: _picked?.reference,
    );
  }

  @override
  void initState() {
    super.initState();
    _preflightIssue = _evaluatePreflight();
  }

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
    widget.onStateChanged(busy: isBusy, issue: _panelIssue);
  }

  void _toggleVisible(TextEditingController controller) {
    setState(() {
      if (!_visible.remove(controller)) {
        _visible.add(controller);
      }
    });
  }

  void _onFieldChanged(TextEditingController controller, String value) =>
      _change(() {
        if (controller == _current) {
          _touchedCurrent = true;
        } else if (controller == _confirmation) {
          _touchedConfirmation = true;
        }
        _submitIssueKind = null;
        _submitIssueMessage = null;
        if (controller == _new) {
          _score = value.isEmpty ? 0 : passwordStrength(password: value).score;
        }
        _preflightIssue = _evaluatePreflight();
      });

  void _release(LibraryKeyFile? file) {
    if (file != null) unawaited(widget.onReleaseKeyFile(file.reference));
  }

  void _changePolicy(LibraryKeyFilePolicy policy) {
    if (!_editable) return;
    if (policy == LibraryKeyFilePolicy.keep ||
        policy == LibraryKeyFilePolicy.remove) {
      if (policy == _policy) return;
      final previous = _picked;
      _change(() {
        _policy = policy;
        _picked = null;
        _submitIssueKind = null;
        _submitIssueMessage = null;
        _preflightIssue = _evaluatePreflight();
      });
      _release(previous);
      return;
    }
    final previousPolicy = _policy;
    final previousPicked = _picked;
    _change(() {
      _policy = policy;
      _submitIssueKind = null;
      _submitIssueMessage = null;
      _preflightIssue = _evaluatePreflight();
    });
    unawaited(
      _pickKeyFile(
        revertPolicyOnCancel: previousPolicy,
        previousPickedOnCancel: previousPicked,
      ),
    );
  }

  Future<void> _pickKeyFile({
    LibraryKeyFilePolicy? revertPolicyOnCancel,
    LibraryKeyFile? previousPickedOnCancel,
  }) async {
    if (!_editable) return;
    final generate = _generatingKeyFile;
    const generationUncertain = '无法确认是否已生成，请检查目标位置';
    _change(() {
      _visible.clear();
      _picking = true;
      _submitIssueKind = null;
      _submitIssueMessage = null;
    });
    final session = widget.session;
    final pick = generate ? widget.onGenerateKeyFile : widget.onPickKeyFile;
    final release = widget.onReleaseKeyFile;
    try {
      final file = await pick();
      if (!mounted ||
          !widget.enabled ||
          widget.verifying ||
          widget.session != session) {
        if (file != null) await release(file.reference);
        return;
      }
      if (file != null) {
        final previous = previousPickedOnCancel ?? _picked;
        setState(() {
          _picked = file;
          _submitIssueKind = null;
          _submitIssueMessage = null;
        });
        if (previous != null && previous.reference != file.reference) {
          _release(previous);
        }
      } else if (revertPolicyOnCancel != null) {
        setState(() {
          _policy = revertPolicyOnCancel;
          _picked = previousPickedOnCancel;
        });
      }
    } on DraftSaveIssueView catch (issue) {
      if (mounted && widget.session == session) {
        setState(() {
          if (revertPolicyOnCancel != null) {
            _policy = revertPolicyOnCancel;
            _picked = previousPickedOnCancel;
          }
          _submitIssueKind = issue;
          _submitIssueMessage = switch (issue) {
            DraftSaveIssueView.outcomeUncertain when generate =>
              generationUncertain,
            _ => draftSaveIssueText(issue),
          };
        });
      }
    } on Exception {
      if (mounted && widget.session == session) {
        setState(() {
          if (revertPolicyOnCancel != null) {
            _policy = revertPolicyOnCancel;
            _picked = previousPickedOnCancel;
          }
          _submitIssueKind = null;
          _submitIssueMessage = generate
              ? generationUncertain
              : '无法读取密钥文件，请重新选择';
        });
      }
    } finally {
      if (mounted && widget.session == session) {
        _change(() {
          _picking = false;
          _preflightIssue = _evaluatePreflight();
        });
      }
    }
  }

  Future<void> _requestSubmit() async {
    final session = widget.session;
    if (!widget.verifying) {
      final issue = _evaluatePreflight();
      if (issue != null) {
        _change(() => _preflightIssue = issue);
        _focusForIssue(issue);
        return;
      }
      if (!_canSubmit) return;
      _change(() {
        _visible.clear();
        _confirming = true;
      });
      final bool confirmed;
      final confirmCopy = libraryCredentialConfirmCopy(
        changingPassword: _new.text.isNotEmpty,
        keyFilePolicy: _policy,
        hasExistingKeyFile: widget.existingKeyFileName != null,
      );
      try {
        confirmed = await _confirmationDialog.ask(
          context,
          title: confirmCopy.title,
          detail: confirmCopy.detail,
          action: '确认更新',
        );
      } finally {
        if (mounted && widget.session == session) {
          _change(() => _confirming = false);
        }
      }
      if (!mounted ||
          widget.session != session ||
          widget.verifying ||
          !_canSubmit) {
        return;
      }
      if (!confirmed) {
        _focusAfterLayout(_verifyFocus);
        return;
      }
    }
    await _submit();
  }

  void _focusForIssue(DraftSaveIssueView issue) {
    switch (issue) {
      case DraftSaveIssueView.currentCredentialRejected:
      case DraftSaveIssueView.currentCredentialRequired:
        _focusAfterLayout(_currentFocus);
      case DraftSaveIssueView.emptyCredential:
      case DraftSaveIssueView.credentialTooLong:
        _focusAfterLayout(_newFocus);
      case DraftSaveIssueView.credentialConfirmationMismatch:
        _focusAfterLayout(_confirmationFocus);
      case DraftSaveIssueView.credentialKeyFileFailed:
      case DraftSaveIssueView.credentialSameFile:
        _focusAfterLayout(_keyFileFocus);
      default:
        break;
    }
  }

  Future<void> _submit() async {
    if (!widget.enabled || isBusy || (!widget.verifying && !_canSubmit)) {
      return;
    }
    final session = widget.session;
    _change(() {
      _visible.clear();
      _saving = true;
    });
    final picked = _picked;
    final release = widget.onReleaseKeyFile;
    CredentialSaveResult result;
    DraftSaveIssueView? caughtIssue;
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
    } on DraftSaveIssueView catch (issue) {
      caughtIssue = issue;
      result = (issue: draftSaveIssueText(issue), verify: false);
    } on Exception {
      result = (issue: '暂时无法确认是否保存成功', verify: true);
    }
    if (!mounted || widget.session != session) {
      if (picked != null && result.issue != null && !result.verify) {
        await release(picked.reference);
      }
      return;
    }
    final isCurrentRejected =
        caughtIssue == DraftSaveIssueView.currentCredentialRejected ||
        result.issue ==
            draftSaveIssueText(DraftSaveIssueView.currentCredentialRejected);
    if (result.verify || result.issue == null) {
      _resetDraft();
    }
    _change(() {
      _saving = false;
      _submitIssueKind = isCurrentRejected
          ? DraftSaveIssueView.currentCredentialRejected
          : caughtIssue;
      _submitIssueMessage = result.issue;
      _preflightIssue = _evaluatePreflight();
    });
    if (isCurrentRejected) {
      _focusAfterLayout(_currentFocus);
    } else if (result.issue == null && !result.verify) {
      widget.onSaved();
      _focusAfterLayout(_currentFocus);
    }
  }

  @override
  void didUpdateWidget(LibraryCredentialsForm oldWidget) {
    super.didUpdateWidget(oldWidget);
    final sessionChanged = oldWidget.session != widget.session;
    if (sessionChanged) {
      _confirmationDialog.dispose();
      if (!_saving && _picked != null) {
        unawaited(oldWidget.onReleaseKeyFile(_picked!.reference));
      }
      _saving = false;
      _picking = false;
      _confirming = false;
      _resetDraft();
    }
    if (!widget.enabled) _visible.clear();
    if (_confirming && (!widget.enabled || widget.verifying)) {
      _confirmationDialog.dispose();
    }
    if (oldWidget.verifying != widget.verifying) {
      _submitIssueKind = null;
      _submitIssueMessage = null;
      if (widget.verifying && !_saving) {
        _release(_picked);
        _resetDraft();
      }
    }
    if (widget.existingKeyFileName == null &&
        _policy == LibraryKeyFilePolicy.remove) {
      _policy = LibraryKeyFilePolicy.keep;
    }
    if (sessionChanged ||
        oldWidget.enabled != widget.enabled ||
        oldWidget.verifying != widget.verifying ||
        oldWidget.existingKeyFileName != widget.existingKeyFileName ||
        oldWidget.onValidate != widget.onValidate) {
      _preflightIssue = _evaluatePreflight();
    }
  }

  void _resetDraft() {
    _clearPasswords();
    _picked = null;
    _visible.clear();
    _policy = LibraryKeyFilePolicy.keep;
    _score = 0;
    _touchedCurrent = false;
    _touchedConfirmation = false;
    _submitIssueKind = null;
    _submitIssueMessage = null;
    _preflightIssue = _evaluatePreflight();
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

  Widget _buildNewPasswordGroup(KUi ui) {
    return DecoratedBox(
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
            LibraryCredentialPasswordField(
              label: '新主密码',
              fieldKey: 'library-new-password',
              hint: '不修改可留空',
              controller: _new,
              focusNode: _newFocus,
              editable: _editable,
              visible: _editable && _visible.contains(_new),
              error: _newError,
              onToggleVisibility: () => _toggleVisible(_new),
              onChanged: (value) => _onFieldChanged(_new, value),
              onSubmitted: (_) => _confirmationFocus.requestFocus(),
              supportingGap: _new.text.isNotEmpty,
              supporting: KStrengthMeter(
                empty: _new.text.isEmpty,
                score: _score,
              ),
            ),
            LibraryCredentialPasswordField(
              label: '确认新主密码',
              fieldKey: 'library-confirm-password',
              controller: _confirmation,
              focusNode: _confirmationFocus,
              editable: _editable,
              visible: _editable && _visible.contains(_confirmation),
              error: _confirmationError,
              onToggleVisibility: () => _toggleVisible(_confirmation),
              onChanged: (value) => _onFieldChanged(_confirmation, value),
              onSubmitted: (_) {
                if (_canSubmit) {
                  unawaited(_requestSubmit());
                } else if (_preflightIssue case final issue?) {
                  _focusForIssue(issue);
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final existing = widget.existingKeyFileName;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: KSpace.settingsCredentialGap,
      children: [
        if (!widget.verifying) ...[
          LibraryCredentialPasswordField(
            label: '当前主密码',
            fieldKey: 'library-current-password',
            controller: _current,
            focusNode: _currentFocus,
            editable: _editable,
            visible: _editable && _visible.contains(_current),
            error: _currentError,
            onToggleVisibility: () => _toggleVisible(_current),
            onChanged: (value) => _onFieldChanged(_current, value),
            onSubmitted: (_) => _newFocus.requestFocus(),
          ),
          _buildNewPasswordGroup(ui),
          LibraryCredentialKeyPolicyField(
            compact: widget.compact,
            editable: _editable,
            policy: _policy,
            hasExistingKeyFile: existing != null,
            onChanged: _changePolicy,
          ),
          if (LibraryCredentialKeyFileField.showsContent(
            _policy,
            existing,
            _picked,
          ))
            LibraryCredentialKeyFileField(
              policy: _policy,
              editable: _editable,
              picked: _picked,
              existingKeyFileName: existing,
              focusNode: _keyFileFocus,
              onPickKeyFile: _pickKeyFile,
            ),
        ],
        LibraryCredentialSubmitButton(
          compact: widget.compact,
          verifying: widget.verifying,
          saving: _saving,
          focusNode: _verifyFocus,
          onPressed:
              widget.enabled && !isBusy && (widget.verifying || _canSubmit)
              ? _requestSubmit
              : null,
        ),
      ],
    );
  }
}
