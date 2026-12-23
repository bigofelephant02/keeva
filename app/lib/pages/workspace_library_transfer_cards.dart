import 'package:material_ui/material_ui.dart';

import '../src/rust/api/workspace_transfer.dart';
import '../theme/theme.dart';
import '../ui/glyphs.dart';
import '../ui/ui.dart';
import 'shared/core_labels.dart';

class TransferNeedsCredentialsCard extends StatelessWidget {
  const TransferNeedsCredentialsCard({
    super.key,
    required this.fileName,
    required this.hasKeyFile,
    required this.keyFileName,
    required this.editable,
    required this.unlocking,
    required this.canCancel,
    required this.passwordController,
    required this.passwordFocusNode,
    required this.revealPassword,
    required this.errorText,
    required this.isPasswordError,
    required this.onPasswordChanged,
    required this.onToggleRevealPassword,
    required this.onPickKeyFile,
    required this.onClearKeyFile,
    required this.onUnlock,
    required this.onCancel,
  });

  final String? fileName;
  final bool hasKeyFile;
  final String? keyFileName;
  final bool editable;
  final bool unlocking;
  final bool canCancel;
  final TextEditingController passwordController;
  final FocusNode passwordFocusNode;
  final bool revealPassword;
  final String? errorText;
  final bool isPasswordError;
  final VoidCallback onPasswordChanged;
  final VoidCallback onToggleRevealPassword;
  final VoidCallback onPickKeyFile;
  final VoidCallback onClearKeyFile;
  final VoidCallback onUnlock;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final displayFile = fallbackFileName(fileName);
    final keyLabel = hasKeyFile ? fallbackFileName(keyFileName) : '密钥文件（可选）';
    return Column(
      key: const Key('transfer-import-credentials'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: KSpace.settingsCredentialGap,
      children: [
        _FileHeaderRow(fileName: displayFile),
        KField(
          label: '主密码',
          fieldKey: const Key('transfer-import-password'),
          controller: passwordController,
          focusNode: passwordFocusNode,
          sensitive: true,
          obscure: !revealPassword || !editable,
          enabled: editable,
          reserveValidationSpace: false,
          error: isPasswordError ? errorText : null,
          trailing: KIconAction(
            key: const Key('transfer-import-password-toggle'),
            glyph: revealPassword && editable ? Glyph.eyeOff : Glyph.eye,
            label: revealPassword && editable ? '隐藏主密码' : '显示主密码',
            onPressed: editable ? onToggleRevealPassword : null,
          ),
          onChanged: (_) => onPasswordChanged(),
          onSubmitted: (_) {
            if (editable) onUnlock();
          },
        ),
        Row(
          children: [
            Flexible(
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: ui.metrics.target),
                child: KFileButton(
                  key: const Key('transfer-import-key-file'),
                  label: keyLabel,
                  actionLabel: hasKeyFile ? '更换密钥文件 · $keyLabel' : '选择密钥文件',
                  identityGlyph: IdentityGlyph.keyFile,
                  onPressed: editable ? onPickKeyFile : null,
                ),
              ),
            ),
            if (hasKeyFile) ...[
              const SizedBox(width: KSpace.xs),
              SizedBox.square(
                dimension: ui.metrics.target,
                child: KIconAction(
                  key: const Key('transfer-import-clear-key-file'),
                  label: '移除密钥文件',
                  glyph: Glyph.removeCircle,
                  onPressed: editable ? onClearKeyFile : null,
                ),
              ),
            ],
          ],
        ),
        if (!isPasswordError && errorText != null)
          Semantics(
            key: const Key('transfer-import-credentials-error'),
            liveRegion: true,
            child: Text(
              errorText!,
              style: ui.style(ui.type.caption, color: ui.colors.error),
            ),
          ),
        OverflowBar(
          alignment: MainAxisAlignment.end,
          spacing: KSpace.sm,
          overflowSpacing: KSpace.sm,
          children: [
            KButton(
              '取消',
              key: const Key('transfer-import-cancel'),
              kind: KButtonKind.neutral,
              capsule: true,
              onPressed: canCancel ? onCancel : null,
            ),
            KButton(
              '解锁文件',
              key: const Key('transfer-import-unlock'),
              kind: KButtonKind.primary,
              capsule: true,
              busy: unlocking,
              onPressed: editable ? onUnlock : null,
            ),
          ],
        ),
      ],
    );
  }
}

class TransferReadyCard extends StatelessWidget {
  const TransferReadyCard({
    super.key,
    required this.ready,
    required this.formatSource,
    required this.saving,
    required this.canConfirm,
    required this.canCancel,
    required this.onCancel,
    required this.onConfirm,
  });

  final ImportPhaseView_Ready ready;
  final String formatSource;
  final bool saving;
  final bool canConfirm;
  final bool canCancel;
  final VoidCallback onCancel;
  final VoidCallback onConfirm;

  @override
  Widget build(BuildContext context) {
    final preview = ready.preview;
    return Column(
      key: const Key('transfer-import-ready'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: KSpace.settingsCredentialGap,
      children: [
        _FileHeaderRow(fileName: fallbackFileName(ready.fileName)),
        _SummaryRow(label: '文件格式', value: formatSource),
        _SummaryRow(label: '目标分组', value: ready.targetGroupName),
        _SummaryRow(label: '条目', value: '${preview.entryCount}'),
        _SummaryRow(label: '分组', value: '${preview.groupCount}'),
        _SummaryRow(label: '附件', value: '${preview.attachmentCount}'),
        if (preview.skippedRows > BigInt.zero)
          _SummaryRow(
            label: '已跳过（缺少必填项或无法解析）',
            value: '${preview.skippedRows}',
            expandValue: false,
          )
        else
          _SummaryRow(label: '已跳过', value: '${preview.skippedRows}'),
        OverflowBar(
          alignment: MainAxisAlignment.end,
          spacing: KSpace.sm,
          overflowSpacing: KSpace.sm,
          children: [
            KButton(
              '取消',
              key: const Key('transfer-import-cancel'),
              kind: KButtonKind.neutral,
              capsule: true,
              onPressed: canCancel ? onCancel : null,
            ),
            KButton(
              '确认导入',
              key: const Key('transfer-import-confirm'),
              kind: KButtonKind.primary,
              capsule: true,
              busy: saving,
              onPressed: canConfirm ? onConfirm : null,
            ),
          ],
        ),
      ],
    );
  }
}

class _FileHeaderRow extends StatelessWidget {
  const _FileHeaderRow({required this.fileName});

  final String fileName;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    return Row(
      spacing: KSpace.sm,
      children: [
        IdentityGlyphIcon(
          IdentityGlyph.folder,
          size: ui.metrics.icon,
          color: ui.colors.onSurfaceVariant,
        ),
        Expanded(
          child: KTooltip(
            message: fileName,
            excludeFromSemantics: true,
            child: KFileNameText(
              fileName,
              style: ui
                  .style(ui.settingsRowTitle)
                  .copyWith(fontWeight: KTypeTokens.medium),
            ),
          ),
        ),
      ],
    );
  }
}

class _SummaryRow extends StatelessWidget {
  const _SummaryRow({
    required this.label,
    required this.value,
    this.expandValue = true,
  });

  final String label;
  final String value;
  final bool expandValue;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final labelWidget = Text(
      label,
      style: ui.style(ui.type.caption, color: ui.colors.onSurfaceVariant),
    );
    final valueWidget = Text(
      value,
      textAlign: TextAlign.end,
      style: ui.style(ui.type.caption),
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: KSpace.md,
      children: expandValue
          ? [labelWidget, Expanded(child: valueWidget)]
          : [Expanded(child: labelWidget), valueWidget],
    );
  }
}
