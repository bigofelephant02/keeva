import 'package:material_ui/material_ui.dart';

import '../src/rust/api/workspace_save.dart';
import '../theme/theme.dart';
import '../ui/ui.dart';
import 'draft_save_feedback.dart';
import 'shared/settings_feedback.dart';

/// Persistent status, save-block, and recovery actions banner below settings.
class LibrarySettingsFeedbackPanel extends StatelessWidget {
  const LibrarySettingsFeedbackPanel({
    super.key,
    required this.saving,
    required this.reloading,
    required this.writable,
    required this.editable,
    required this.busy,
    required this.showCredentials,
    required this.hasRetryEdit,
    this.saveBlock,
    this.pendingSettingsReadback,
    this.pendingCredentialsReadback,
    this.issue,
    this.credentialIssue,
    this.onReload,
    this.onOpenCredentials,
    this.onRetryPendingReadback,
    this.onRetrySave,
  });

  final bool saving,
      reloading,
      writable,
      editable,
      busy,
      showCredentials,
      hasRetryEdit;
  final SaveBlockKindView? saveBlock;
  final BigInt? pendingSettingsReadback, pendingCredentialsReadback;
  final DraftSaveIssueView? issue;
  final String? credentialIssue;
  final VoidCallback? onReload,
      onOpenCredentials,
      onRetryPendingReadback,
      onRetrySave;

  List<Widget> _recovery(
    KUi ui,
    String text, {
    String? btn,
    String? key,
    bool busy = false,
    VoidCallback? onPressed,
  }) => [
    librarySaveFeedback(ui, text),
    if (btn != null && key != null)
      libraryRecoveryAction(
        KButton(btn, key: Key(key), busy: busy, onPressed: onPressed),
      ),
  ];

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final pending = pendingSettingsReadback;
    final items = <Widget>[
      if (saving)
        Padding(
          padding: const EdgeInsets.only(bottom: KSpace.sm),
          child: Row(
            spacing: KSpace.sm,
            children: [
              const KSpinner(
                key: Key('workspace-library-settings-saving-spinner'),
              ),
              Expanded(
                child: Text(
                  '正在保存…',
                  style: ui.style(
                    ui.type.caption,
                    color: ui.colors.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ),
      if (saveBlock case final block?)
        ..._recovery(
          ui,
          block == SaveBlockKindView.externalModification
              ? '密码库已被其他应用修改。'
              : '无法确认上次保存结果。',
          btn: '重新加载密码库',
          key: 'library-settings-reload',
          busy: reloading,
          onPressed: busy ? null : onReload,
        ),
      if (!showCredentials && pendingCredentialsReadback != null)
        ..._recovery(
          ui,
          '上次更新的解锁凭据仍待核对。',
          btn: onOpenCredentials != null ? '前往核对解锁凭据' : null,
          key: 'library-settings-open-credentials-readback',
          onPressed: busy ? null : onOpenCredentials,
        ),
      if (pending != null || issue != null)
        ..._recovery(
          ui,
          pending != null
              ? draftSaveIssueText(DraftSaveIssueView.readbackUnavailable)
              : draftSaveIssueText(issue!),
          btn: pending != null
              ? '重新核对'
              : (hasRetryEdit && editable ? '重试保存' : null),
          key: pending != null
              ? 'library-settings-retry'
              : 'library-settings-retry-save',
          busy: pending != null && saving,
          onPressed: pending != null
              ? (saving || !writable ? null : onRetryPendingReadback)
              : onRetrySave,
        ),
      if (showCredentials)
        if ((credentialIssue ??
                (pendingCredentialsReadback != null ? '暂时无法确认保存结果' : null))
            case final msg?)
          librarySaveFeedback(ui, msg),
    ];
    return items.isEmpty
        ? const SizedBox.shrink()
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: items,
          );
  }
}

Widget _settingsRowShell(KUi ui, Widget child, {EdgeInsetsGeometry? padding}) =>
    ConstrainedBox(
      constraints: BoxConstraints(minHeight: ui.metrics.settingsRow),
      child: Padding(padding: padding ?? ui.settingsRowPadding, child: child),
    );

/// Two-column or compact stacked label-value settings row.
class LibrarySettingsRow extends StatelessWidget {
  const LibrarySettingsRow({
    super.key,
    required this.compact,
    required this.label,
    required this.value,
    this.name = false,
  });

  final bool compact, name;
  final String label;
  final Widget value;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final stacked = name && compact;
    final caption = Text(label, style: ui.style(ui.settingsRowTitle));
    return _settingsRowShell(
      ui,
      stacked
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisAlignment: MainAxisAlignment.center,
              spacing: KSpace.xs,
              children: [caption, value],
            )
          : Row(
              spacing: KSpace.md,
              children: [
                Expanded(child: caption),
                Expanded(
                  flex: name ? 2 : 1,
                  child: Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: name
                        ? ConstrainedBox(
                            constraints: const BoxConstraints(
                              maxWidth: KLayout.settingsNameInputMax,
                            ),
                            child: value,
                          )
                        : value,
                  ),
                ),
              ],
            ),
      padding: stacked
          ? ui.settingsRowPadding.copyWith(top: KSpace.sm, bottom: KSpace.sm)
          : ui.settingsRowPadding,
    );
  }
}

/// Numeric limit row with trailing unit caption for entry history settings.
class LibraryHistoryLimitRow extends StatelessWidget {
  const LibraryHistoryLimitRow({
    super.key,
    required this.label,
    required this.unit,
    required this.fieldKey,
    required this.controller,
    required this.focusNode,
    required this.editable,
    required this.onSubmitted,
    required this.onChanged,
    this.decimal = false,
  });

  final String label, unit, fieldKey;
  final TextEditingController controller;
  final FocusNode focusNode;
  final bool editable, decimal;
  final VoidCallback onSubmitted, onChanged;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    return _settingsRowShell(
      ui,
      OverflowBar(
        alignment: MainAxisAlignment.spaceBetween,
        spacing: KSpace.md,
        overflowSpacing: KSpace.xs,
        children: [
          Text(label, style: ui.style(ui.settingsRowTitle)),
          Row(
            mainAxisSize: MainAxisSize.min,
            spacing: KSpace.historyUnitGap,
            children: [
              SizedBox(
                width: KControlShared.numberFieldWidth,
                child: KInputSurface(
                  key: Key('library-settings-$fieldKey'),
                  controller: controller,
                  focusNode: focusNode,
                  semanticLabel: '$label（$unit）',
                  enabled: editable,
                  hint: '不限',
                  textAlign: TextAlign.end,
                  keyboardType: TextInputType.numberWithOptions(
                    decimal: decimal,
                  ),
                  onSubmitted: (_) => onSubmitted(),
                  onChanged: (_) => onChanged(),
                ),
              ),
              Flexible(
                child: Text(
                  unit,
                  style: ui.style(
                    ui.type.caption,
                    color: ui.colors.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
