import 'package:material_ui/material_ui.dart';

import '../src/rust/api/workspace_save.dart';
import '../theme/theme.dart';
import '../ui/glyphs.dart';
import '../ui/ui.dart';
import 'shared/core_labels.dart';
import 'shared/settings_feedback.dart';

/// Builds Core's [CredentialChangeView] from UI form inputs and policy.
CredentialChangeView buildCredentialChange({
  required String currentPassword,
  required String newPassword,
  required String confirmation,
  required LibraryKeyFilePolicy keyFilePolicy,
  required BigInt? pickedReference,
}) => CredentialChangeView(
  currentPassword: currentPassword,
  newPassword: newPassword,
  confirmation: confirmation,
  keyFile: switch (keyFilePolicy) {
    LibraryKeyFilePolicy.keep => CredentialKeyFileChangeView.keep,
    LibraryKeyFilePolicy.remove => CredentialKeyFileChangeView.remove,
    LibraryKeyFilePolicy.replace ||
    LibraryKeyFilePolicy.generate => CredentialKeyFileChangeView.replace,
  },
  pickedReference: pickedReference,
);

typedef LibraryCredentialValidator = String? Function({
  required String currentPassword,
  required String newPassword,
  required String confirmation,
  required LibraryKeyFilePolicy keyFilePolicy,
  required BigInt? pickedReference,
});

typedef LibraryCredentialSubmitter = Future<CredentialSaveResult> Function({
  required String currentPassword,
  required String newPassword,
  required String confirmation,
  required LibraryKeyFilePolicy keyFilePolicy,
  required BigInt? pickedReference,
});

/// Callbacks wired into [LibraryCredentialsForm] by [LibrarySettingsDetail].
class LibraryCredentialsCallbacks {
  const LibraryCredentialsCallbacks({
    required this.onStateChanged,
    required this.onSaved,
    required this.onPickKeyFile,
    required this.onGenerateKeyFile,
    required this.onReleaseKeyFile,
    required this.onSubmit,
    required this.onVerify,
    this.onValidate,
  });

  final void Function({required bool busy, required String? issue})
  onStateChanged;
  final VoidCallback onSaved;
  final Future<LibraryKeyFile?> Function() onPickKeyFile, onGenerateKeyFile;
  final Future<void> Function(BigInt reference) onReleaseKeyFile;
  final LibraryCredentialValidator? onValidate;
  final LibraryCredentialSubmitter onSubmit;
  final Future<CredentialSaveResult> Function() onVerify;
}

/// Adapts [CredentialChangeView] handlers into [LibraryCredentialsCallbacks].
LibraryCredentialsCallbacks buildLibraryCredentialsCallbacks({
  required void Function({required bool busy, required String? issue})
  onStateChanged,
  required VoidCallback onSaved,
  required Future<LibraryKeyFile?> Function() onPickKeyFile,
  required Future<LibraryKeyFile?> Function() onGenerateKeyFile,
  required Future<void> Function(BigInt reference) onReleaseKeyFile,
  required String? Function(CredentialChangeView change) validate,
  required Future<CredentialSaveResult> Function(CredentialChangeView change)
  submit,
  required Future<CredentialSaveResult> Function() verify,
}) => LibraryCredentialsCallbacks(
  onStateChanged: onStateChanged,
  onSaved: onSaved,
  onPickKeyFile: onPickKeyFile,
  onGenerateKeyFile: onGenerateKeyFile,
  onReleaseKeyFile: onReleaseKeyFile,
  onValidate:
      ({
        required currentPassword,
        required newPassword,
        required confirmation,
        required keyFilePolicy,
        required pickedReference,
      }) => validate(
        buildCredentialChange(
          currentPassword: currentPassword,
          newPassword: newPassword,
          confirmation: confirmation,
          keyFilePolicy: keyFilePolicy,
          pickedReference: pickedReference,
        ),
      ),
  onSubmit:
      ({
        required currentPassword,
        required newPassword,
        required confirmation,
        required keyFilePolicy,
        required pickedReference,
      }) => submit(
        buildCredentialChange(
          currentPassword: currentPassword,
          newPassword: newPassword,
          confirmation: confirmation,
          keyFilePolicy: keyFilePolicy,
          pickedReference: pickedReference,
        ),
      ),
  onVerify: verify,
);

/// Password field row with visibility toggle and optional supporting meter.
class LibraryCredentialPasswordField extends StatelessWidget {
  const LibraryCredentialPasswordField({
    super.key,
    required this.label,
    required this.fieldKey,
    required this.controller,
    required this.editable,
    required this.visible,
    required this.onToggleVisibility,
    required this.onChanged,
    this.focusNode,
    this.onSubmitted,
    this.supporting,
    this.supportingGap = true,
    this.hint,
  });

  final String label;
  final String fieldKey;
  final TextEditingController controller;
  final bool editable;
  final bool visible;
  final VoidCallback onToggleVisibility;
  final ValueChanged<String> onChanged;
  final FocusNode? focusNode;
  final ValueChanged<String>? onSubmitted;
  final Widget? supporting;
  final bool supportingGap;
  final String? hint;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          label,
          style: ui.style(
            ui.type.fieldLabel,
            color: ui.colors.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: KSpace.settingsCredentialFieldGap),
        KInputSurface(
          key: Key(fieldKey),
          semanticLabel: label,
          hint: hint,
          controller: controller,
          focusNode: focusNode,
          enabled: editable,
          sensitive: true,
          obscure: !visible,
          trailing: KIconAction(
            key: Key('toggle-$fieldKey-visibility'),
            glyph: visible ? Glyph.eyeOff : Glyph.eye,
            label: '${visible ? '隐藏' : '显示'}$label',
            onPressed: editable ? onToggleVisibility : null,
          ),
          onChanged: onChanged,
          onSubmitted: onSubmitted,
        ),
        if (supporting != null) ...[
          if (supportingGap)
            const SizedBox(height: KSpace.settingsCredentialFieldGap),
          supporting!,
        ],
      ],
    );
  }
}

/// Key-file change policy dropdown row for vault credentials.
class LibraryCredentialKeyPolicyField extends StatelessWidget {
  const LibraryCredentialKeyPolicyField({
    super.key,
    required this.compact,
    required this.editable,
    required this.policy,
    required this.hasExistingKeyFile,
    required this.onChanged,
  });

  final bool compact;
  final bool editable;
  final LibraryKeyFilePolicy policy;
  final bool hasExistingKeyFile;
  final ValueChanged<LibraryKeyFilePolicy> onChanged;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final options = {
      LibraryKeyFilePolicy.keep: '保持不变',
      LibraryKeyFilePolicy.replace: '更换密钥文件',
      LibraryKeyFilePolicy.generate: '生成新密钥文件',
      if (hasExistingKeyFile) LibraryKeyFilePolicy.remove: '移除密钥文件',
    };
    final label = options[policy]!;
    return Column(
      key: const Key('library-credentials-key-policy'),
      crossAxisAlignment: compact
          ? CrossAxisAlignment.stretch
          : CrossAxisAlignment.start,
      spacing: KSpace.settingsCredentialFieldGap,
      children: [
        Text(
          '密钥文件',
          style: ui.style(
            ui.type.fieldLabel,
            color: ui.colors.onSurfaceVariant,
          ),
        ),
        KOptionMenu<LibraryKeyFilePolicy>(
          value: policy,
          options: options,
          onChanged: onChanged,
          openOnArrow: editable,
          sheetTitle: '密钥文件',
          builder: (context, menu, focus) => KSelectionTrigger(
            label: label,
            semanticLabel: '密钥文件，$label',
            style: KSelectionTriggerStyle.field,
            fullWidth: compact,
            open: menu.isOpen,
            muted: !editable,
            focusNode: focus,
            onPressed: editable ? (menu.isOpen ? menu.close : menu.open) : null,
          ),
        ),
      ],
    );
  }
}

/// Picked/existing key-file button and separation reminder banner.
class LibraryCredentialKeyFileField extends StatelessWidget {
  const LibraryCredentialKeyFileField({
    super.key,
    required this.policy,
    required this.editable,
    required this.picked,
    required this.existingKeyFileName,
    required this.focusNode,
    required this.onPickKeyFile,
  });

  final LibraryKeyFilePolicy policy;
  final bool editable;
  final LibraryKeyFile? picked;
  final String? existingKeyFileName;
  final FocusNode focusNode;
  final VoidCallback onPickKeyFile;

  static bool showsContent(
    LibraryKeyFilePolicy policy,
    String? existingKeyFileName,
  ) =>
      policy == LibraryKeyFilePolicy.replace ||
      policy == LibraryKeyFilePolicy.generate ||
      (policy == LibraryKeyFilePolicy.keep && existingKeyFileName != null);

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final generating = policy == LibraryKeyFilePolicy.generate;
    final needsKeyFile = policy == LibraryKeyFilePolicy.replace || generating;
    if (needsKeyFile) {
      final pickedLabel = picked == null
          ? null
          : fallbackFileName(picked!.name);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: KSpace.settingsCredentialGap,
        children: [
          KFileButton(
            key: generating
                ? const Key('library-credentials-generate-key-file')
                : const Key('library-credentials-key-file'),
            label: pickedLabel ?? (generating ? '生成密钥文件' : '选择密钥文件'),
            actionLabel: generating
                ? (pickedLabel == null ? '生成密钥文件' : '重新生成密钥文件 · $pickedLabel')
                : (pickedLabel == null ? '选择密钥文件' : '更换密钥文件 · $pickedLabel'),
            identityGlyph: IdentityGlyph.keyFile,
            focusNode: focusNode,
            onPressed: editable ? onPickKeyFile : null,
          ),
          if (generating)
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
        ],
      );
    }
    if (policy == LibraryKeyFilePolicy.keep && existingKeyFileName != null) {
      final existingLabel = fallbackFileName(existingKeyFileName);
      return KTooltip(
        message: existingLabel,
        excludeFromSemantics: true,
        child: KFileNameText(
          existingLabel,
          style: ui.style(ui.type.caption, color: ui.colors.onSurfaceVariant),
        ),
      );
    }
    return const SizedBox.shrink();
  }
}

/// Primary submit/verify button for library credential updates.
class LibraryCredentialSubmitButton extends StatelessWidget {
  const LibraryCredentialSubmitButton({
    super.key,
    required this.compact,
    required this.verifying,
    required this.saving,
    required this.focusNode,
    required this.onPressed,
  });

  final bool compact;
  final bool verifying;
  final bool saving;
  final FocusNode focusNode;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: AlignmentDirectional.centerEnd,
      child: SizedBox(
        width: compact ? double.infinity : null,
        child: KButton(
          verifying ? '重新核对' : '更新凭据',
          key: const Key('library-credentials-save'),
          kind: KButtonKind.primary,
          busy: saving,
          focusNode: focusNode,
          onPressed: onPressed,
        ),
      ),
    );
  }
}
