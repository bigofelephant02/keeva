import 'package:material_ui/material_ui.dart';

import '../src/rust/api/workspace_save.dart';
import '../theme/theme.dart';
import '../ui/ui.dart';
import 'draft_save_feedback.dart';
import 'shared/settings_feedback.dart';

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

  Widget _recovery(
    KUi ui,
    String text, {
    LibraryFeedbackTone tone = LibraryFeedbackTone.error,
    String? btn,
    String? key,
    bool busy = false,
    VoidCallback? onPressed,
  }) => librarySaveFeedback(
    ui,
    text,
    tone: tone,
    actions: [
      if (btn != null && key != null)
        KButton(
          btn,
          key: Key(key),
          kind: KButtonKind.tonal,
          layout: KButtonLayout.compact,
          busy: busy,
          onPressed: onPressed,
        ),
    ],
  );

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
      if (!writable && saveBlock == null)
        const KNotice(tone: KNoticeTone.warning, body: '当前密码库为只读模式，无法修改设置或密码'),
      if (saveBlock case final block?)
        _recovery(
          ui,
          switch (block) {
            SaveBlockKindView.externalModification =>
              '密码库已被其他应用修改，当前无法保存；请重新加载最新内容',
            SaveBlockKindView.conflict => '密码库版本冲突，当前无法保存；请重新加载最新内容',
            SaveBlockKindView.outcomeUncertain =>
              '无法确认上次保存是否成功，当前无法保存；请重新加载核对内容',
          },
          tone: LibraryFeedbackTone.warning,
          btn: '重新加载',
          key: 'library-settings-reload',
          busy: reloading,
          onPressed: busy ? null : onReload,
        ),
      if (!showCredentials && pendingCredentialsReadback != null)
        _recovery(
          ui,
          '上次修改的主密码与密钥文件尚未确认结果',
          tone: LibraryFeedbackTone.warning,
          btn: onOpenCredentials != null ? '前往检查' : null,
          key: 'library-settings-open-credentials-readback',
          onPressed: busy ? null : onOpenCredentials,
        ),
      if (pending != null || issue != null)
        _recovery(
          ui,
          pending != null
              ? draftSaveIssueText(DraftSaveIssueView.readbackUnavailable)
              : issue == DraftSaveIssueView.invalidHistoryLimit
              ? '请输入有效的历史版本上限（保留个数为正整数，大小上限为正数，留空表示不限）'
              : draftSaveIssueText(issue!),
          tone: pending != null
              ? LibraryFeedbackTone.warning
              : LibraryFeedbackTone.error,
          btn: pending != null
              ? '检查保存结果'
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
                (pendingCredentialsReadback != null ? '暂时无法确认是否保存成功' : null))
            case final msg?)
          librarySaveFeedback(
            ui,
            msg,
            tone: credentialIssue != null
                ? LibraryFeedbackTone.error
                : LibraryFeedbackTone.warning,
          ),
    ];
    return items.isEmpty
        ? const SizedBox.shrink()
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: KSpace.sm,
            children: items,
          );
  }
}

Widget _settingsRowShell(KUi ui, Widget child, {EdgeInsetsGeometry? padding}) =>
    ConstrainedBox(
      constraints: BoxConstraints(minHeight: ui.metrics.settingsRow),
      child: Padding(padding: padding ?? ui.settingsRowPadding, child: child),
    );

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
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: KSpace.xl),
                child: Text(
                  unit,
                  maxLines: 1,
                  softWrap: false,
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
