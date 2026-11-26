import 'dart:convert';

import 'src/rust/api.dart' as core;

import 'package:material_ui/material_ui.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import 'application/draft_dialogs.dart';
import 'bridge/vault_creation.dart' show VaultCreationOutcome;
import 'entry_theme.dart';
import 'secure_input.dart';

String? validateVaultCreation(
  String title,
  String password,
  String confirmation,
) {
  final titleError = switch (core.checkVaultNameInput(name: title)) {
    core.BridgeInputCheck.valid => null,
    core.BridgeInputCheck.missing => '请输入密码库名称',
    core.BridgeInputCheck.tooLong => '名称过长，请缩短后重试',
    _ => '密码库名称包含无效字符',
  };
  if (titleError != null) return titleError;
  return switch (core.checkMasterPasswordInput(
    bytes: utf8.encode(password).length,
    confirmationMatches: password == confirmation,
  )) {
    core.BridgeInputCheck.valid => null,
    core.BridgeInputCheck.missing => '请输入主密码',
    core.BridgeInputCheck.tooLong => '主密码过长，请缩短后重试',
    _ => '两次输入的密码不一致',
  };
}

class VaultCreationFields extends StatelessWidget {
  const VaultCreationFields({
    super.key,
    required this.title,
    required this.password,
    required this.confirmation,
    required this.enabled,
    required this.obscurePassword,
    required this.onTogglePassword,
  });

  final TextEditingController title, password, confirmation;
  final bool enabled, obscurePassword;
  final VoidCallback onTogglePassword;

  @override
  Widget build(BuildContext context) {
    final design = entryDesign(context);
    KTextInput input(
      String key,
      TextEditingController controller, {
      bool obscure = false,
      bool autofocus = false,
      InputDecoration decoration = const InputDecoration(),
    }) => KTextInput(
      key: Key(key),
      controller: controller,
      style: design.typography.body,
      textAlignVertical: TextAlignVertical.center,
      enabled: enabled,
      obscureText: obscure,
      autofocus: autofocus,
      autofillHints: null,
      enableIMEPersonalizedLearning: false,
      enableSuggestions: false,
      autocorrect: false,
      smartDashesType: SmartDashesType.disabled,
      smartQuotesType: SmartQuotesType.disabled,
      spellCheckConfiguration: const SpellCheckConfiguration.disabled(),
      decoration: decoration,
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '主密码无法找回，请妥善保管。',
          style: design.typography.body.copyWith(color: design.secondary),
        ),
        const SizedBox(height: 20),
        const EntryFieldLabel('密码库名称'),
        Semantics(
          label: '密码库名称',
          child: input('vault-name', title, autofocus: true),
        ),
        const SizedBox(height: 16),
        const EntryFieldLabel('主密码'),
        protectedTextField(
          input(
            'vault-password',
            password,
            obscure: obscurePassword,
            decoration: const InputDecoration(
              suffixIcon: SizedBox(width: 34),
              suffixIconConstraints: BoxConstraints.tightFor(
                width: 34,
                height: 20,
              ),
            ),
          ),
          semanticLabel: '主密码',
          visibilityControl: KIconButton(
            tooltip: obscurePassword ? '显示密码' : '隐藏密码',
            onPressed: enabled ? onTogglePassword : null,
            icon: Icon(
              obscurePassword
                  ? Icons.visibility_outlined
                  : Icons.visibility_off_outlined,
            ),
          ),
        ),
        const SizedBox(height: 16),
        const EntryFieldLabel('确认主密码'),
        Semantics(
          label: '确认主密码',
          child: protectedTextField(
            input('vault-confirmation', confirmation, obscure: true),
            semanticLabel: '确认主密码',
          ),
        ),
      ],
    );
  }
}

enum VaultCreationFormStep {
  create,
  retry,
  chooseAnother,
  open,
  checkDestination,
}

class VaultCreationFormResult {
  const VaultCreationFormResult({
    this.error,
    this.step = VaultCreationFormStep.create,
  });

  factory VaultCreationFormResult.fromOutcome(
    VaultCreationOutcome outcome, {
    String? error,
  }) => VaultCreationFormResult(
    error: error,
    step: switch (outcome) {
      VaultCreationOutcome.retry => VaultCreationFormStep.create,
      VaultCreationOutcome.retrySameDestination => VaultCreationFormStep.retry,
      VaultCreationOutcome.selectAnother => VaultCreationFormStep.chooseAnother,
      VaultCreationOutcome.openCreated => VaultCreationFormStep.open,
      VaultCreationOutcome.createdNeedsOpen ||
      VaultCreationOutcome.checkDestination =>
        VaultCreationFormStep.checkDestination,
      VaultCreationOutcome.opened => throw StateError(
        'Creation already completed',
      ),
    },
  );

  final String? error;
  final VaultCreationFormStep step;

  String get submitLabel => switch (step) {
    VaultCreationFormStep.create ||
    VaultCreationFormStep.checkDestination => '创建',
    VaultCreationFormStep.retry => '重试',
    VaultCreationFormStep.chooseAnother => '选择其他位置',
    VaultCreationFormStep.open => '打开密码库',
  };

  bool get fieldsEditable =>
      step == VaultCreationFormStep.create ||
      step == VaultCreationFormStep.chooseAnother;
  bool get destinationNeedsCheck =>
      step == VaultCreationFormStep.checkDestination;
}

typedef VaultCreationSubmission = ({
  VaultCreationOutcome outcome,
  String? error,
});

typedef VaultCreationSubmit = Future<VaultCreationSubmission?> Function(
  String title,
  String password,
  bool Function() isCurrent,
);

/// Owns one creation form and retires its credentials with its route.
class VaultCreationDialogFlow {
  final _dialogs = DraftDialogs();
  List<TextEditingController> _controllers = const [];

  Future<void> show(BuildContext context, VaultCreationSubmit submit) async {
    if (_controllers.isNotEmpty) return;
    final title = TextEditingController(text: '我的密码库');
    final password = TextEditingController();
    final confirmation = TextEditingController();
    _controllers = [title, password, confirmation];
    try {
      await _dialogs.show<void>(
        context,
        (_) => _VaultCreationForm(
          title: title,
          password: password,
          confirmation: confirmation,
          submit: submit,
        ),
      );
    } finally {
      clear();
      for (final controller in _controllers) {
        controller.dispose();
      }
      _controllers = const [];
    }
  }

  void clear() {
    for (final controller in _controllers) {
      controller.clear();
    }
  }

  void close({bool afterFrame = false}) {
    if (!afterFrame) clear();
    _dialogs.close(afterFrame: afterFrame);
  }
}

/// Owns form interaction while the host performs the file transaction.
class _VaultCreationForm extends StatefulWidget {
  const _VaultCreationForm({
    required this.title,
    required this.password,
    required this.confirmation,
    required this.submit,
  });

  final TextEditingController title, password, confirmation;
  final VaultCreationSubmit submit;

  @override
  State<_VaultCreationForm> createState() => _VaultCreationFormState();
}

class _VaultCreationFormState extends State<_VaultCreationForm> {
  var _result = const VaultCreationFormResult();
  bool _saving = false, _hidden = true;
  String? _validation;

  Future<void> _submit() async {
    if (_saving || _result.destinationNeedsCheck) return;
    final title = widget.title.text;
    final password = widget.password.text;
    final validation = validateVaultCreation(
      title,
      password,
      widget.confirmation.text,
    );
    if (validation != null) {
      setState(() => _validation = validation);
      return;
    }
    setState(() {
      _saving = true;
      _validation = null;
    });
    final route = ModalRoute.of<void>(context);
    bool isCurrent() => mounted && route?.isActive == true;
    final ({VaultCreationOutcome outcome, String? error})? submission;
    try {
      submission = await widget.submit(title, password, isCurrent);
    } catch (_) {
      if (isCurrent()) setState(() => _saving = false);
      rethrow;
    }
    if (route == null || !isCurrent()) return;
    if (submission == null) {
      setState(() => _saving = false);
      return;
    }
    if (submission.outcome == VaultCreationOutcome.opened) {
      widget.title.clear();
      widget.password.clear();
      widget.confirmation.clear();
      route.navigator?.removeRoute(route);
      return;
    }
    final form = VaultCreationFormResult.fromOutcome(
      submission.outcome,
      error: submission.error,
    );
    if (form.destinationNeedsCheck) {
      widget.password.clear();
      widget.confirmation.clear();
    }
    setState(() {
      _result = form;
      _saving = false;
    });
  }

  @override
  Widget build(BuildContext context) => VaultCreationDialog(
    fields: VaultCreationFields(
      title: widget.title,
      password: widget.password,
      confirmation: widget.confirmation,
      enabled:
          !_saving && _result.fieldsEditable && !_result.destinationNeedsCheck,
      obscurePassword: _hidden,
      onTogglePassword: () => setState(() => _hidden = !_hidden),
    ),
    error: _saving ? null : _validation ?? _result.error,
    busy: _saving,
    closeLabel: _result.destinationNeedsCheck ? '关闭' : '取消',
    onClose: () {
      widget.title.clear();
      widget.password.clear();
      widget.confirmation.clear();
      Navigator.pop(context);
    },
    submitLabel: _result.submitLabel,
    onSubmit: _result.destinationNeedsCheck ? null : _submit,
  );
}

class VaultCreationDialog extends StatelessWidget {
  const VaultCreationDialog({
    super.key,
    required this.fields,
    required this.busy,
    required this.onClose,
    this.onSubmit,
    this.closeLabel = '取消',
    this.submitLabel = '创建',
    this.error,
  });

  final VaultCreationFields fields;
  final bool busy;
  final VoidCallback onClose;
  final VoidCallback? onSubmit;
  final String closeLabel, submitLabel;
  final String? error;

  @override
  Widget build(BuildContext context) => EntryTheme(
    child: PopScope(
      canPop: !busy,
      child: Builder(
        builder: (context) => KAlertDialog(
          shape: RoundedSuperellipseBorder(
            borderRadius: BorderRadius.circular(KRadius.dialog),
          ),
          constraints: const BoxConstraints(maxWidth: 420),
          title: const Text('新建密码库'),
          titlePadding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
          contentPadding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
          actionsPadding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
          buttonPadding: EdgeInsets.zero,
          actionsOverflowButtonSpacing: 8,
          actionsAlignment: MainAxisAlignment.end,
          content: SizedBox(
            width: 372,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  fields,
                  if (error case final message?)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(
                        message,
                        key: const Key('new-vault-error'),
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            KButton(closeLabel, onPressed: busy ? null : onClose),
            if (onSubmit != null)
              KButton(
                submitLabel,
                key: const Key('create-vault'),
                kind: KButtonKind.primary,
                busy: busy,
                onPressed: busy ? null : onSubmit,
              ),
          ],
        ),
      ),
    ),
  );
}
