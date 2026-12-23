import 'package:material_ui/material_ui.dart';

import '../src/rust/api/workspace_draft.dart';
import '../theme/theme.dart';
import '../ui/glyphs.dart';
import '../ui/ui.dart';
import 'shared/attachment_labels.dart';
import 'shared/core_labels.dart';
import 'shared/entry_visuals.dart';

export 'workspace_draft_pickers.dart';

String orderedDraftFieldLabel(DraftView draft, String name) {
  final item = draft.orderedFields.where((f) => f.name == name).firstOrNull;
  if (item == null) return name;
  return item.templateFieldKind != null
      ? templateFieldLabel(item.templateFieldKind!)
      : entryFieldLabel(item.role, name);
}

KConfirmation buildDraftDiscardDialog({
  required VoidCallback onCancel,
  required VoidCallback onDiscard,
}) => KConfirmation(
  title: '放弃修改？',
  detail: '未保存的修改将丢失',
  cancel: '继续编辑',
  action: '放弃修改',
  danger: true,
  onCancel: onCancel,
  onAction: onDiscard,
);

KConfirmation buildAttachmentReplaceDialog(
  DraftAttachmentStatusView_ConfirmReplacement decision, {
  required VoidCallback onCancel,
  required VoidCallback onReplace,
}) => KConfirmation(
  title: '覆盖同名附件？',
  detail: '${decision.name}\n保存后将覆盖原附件',
  cancel: '取消',
  action: '覆盖',
  danger: true,
  onCancel: onCancel,
  onAction: onReplace,
);

KConfirmation buildTemplateConfirmDialog({
  required DraftView draft,
  required String templateLabel,
  required List<String> names,
  required VoidCallback onCancel,
  required VoidCallback onConfirm,
}) => KConfirmation(
  title: '更换条目类型？',
  detail:
      '更换为「$templateLabel」会移除已填字段：'
      '${names.map((n) => orderedDraftFieldLabel(draft, n)).join('、')}',
  cancel: '取消',
  action: '更换',
  danger: true,
  onCancel: onCancel,
  onAction: onConfirm,
);

KConfirmation buildRemovePasskeyDialog({
  required String rpId,
  required VoidCallback onCancel,
  required VoidCallback onRemove,
}) => KConfirmation(
  key: const Key('workspace-draft-remove-passkey-dialog'),
  title: '移除通行密钥？',
  detail: '保存后将从当前条目移除 $rpId 的通行密钥（旧版本仍可在历史版本中查看）',
  cancel: '取消',
  action: '移除',
  danger: true,
  onCancel: onCancel,
  onAction: onRemove,
);

KConfirmation buildRemoveTotpDialog({
  required VoidCallback onCancel,
  required VoidCallback onRemove,
}) => KConfirmation(
  key: const Key('workspace-draft-remove-totp-dialog'),
  title: '移除验证码？',
  detail: '保存后将从当前条目移除验证码配置',
  cancel: '取消',
  action: '移除',
  danger: true,
  onCancel: onCancel,
  onAction: onRemove,
);

KConfirmation buildRemoveAttachmentDialog({
  required String name,
  required VoidCallback onCancel,
  required VoidCallback onRemove,
}) => KConfirmation(
  key: const Key('workspace-draft-remove-attachment-dialog'),
  title: '移除附件？',
  detail: '保存后将从当前条目移除「$name」',
  cancel: '取消',
  action: '移除',
  danger: true,
  onCancel: onCancel,
  onAction: onRemove,
);

class DraftRemovedFieldRow extends StatelessWidget {
  const DraftRemovedFieldRow({
    super.key,
    required this.field,
    required this.busy,
    this.restoreFocus,
    required this.onRestore,
  });

  final DraftOrderedFieldView field;
  final bool busy;
  final FocusNode? restoreFocus;
  final VoidCallback onRestore;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final label = field.templateFieldKind != null
        ? templateFieldLabel(field.templateFieldKind!)
        : entryFieldLabel(field.role, field.name);
    return Padding(
      key: Key('draft-removed-${field.name}'),
      padding: EdgeInsets.symmetric(vertical: workspaceFieldRowInset(context)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: KSpace.sm,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: KSpace.xs),
            child: entryFieldBadge(ui, field.role),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: KSpace.xs,
              children: [
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: ui.style(
                    ui.type.fieldLabel,
                    color: ui.colors.onSurfaceVariant,
                  ),
                ),
                Text(
                  '已移除',
                  style: ui.style(
                    ui.type.caption,
                    color: ui.colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          KButton(
            '恢复',
            key: Key('draft-restore-${field.name}'),
            kind: KButtonKind.quiet,
            focusNode: restoreFocus,
            onPressed: busy ? null : onRestore,
          ),
        ],
      ),
    );
  }
}

class DraftDetailsPanel extends StatelessWidget {
  const DraftDetailsPanel({
    super.key,
    required this.draft,
    required this.compact,
    required this.busy,
    required this.addingAttachment,
    required this.hasPendingAttachmentDecision,
    required this.tagFocus,
    required this.totpFocus,
    required this.attachmentFocus,
    required this.onPickTags,
    required this.onSetupTotp,
    required this.onRemoveTotp,
    this.onRemovePasskey,
    required this.onPickAttachment,
    required this.onRemoveAttachment,
  });

  final DraftView draft;
  final bool compact;
  final bool busy;
  final bool addingAttachment;
  final bool hasPendingAttachmentDecision;
  final FocusNode tagFocus;
  final FocusNode totpFocus;
  final FocusNode attachmentFocus;
  final VoidCallback onPickTags;
  final VoidCallback onSetupTotp;
  final VoidCallback onRemoveTotp;
  final VoidCallback? onRemovePasskey;
  final VoidCallback onPickAttachment;
  final ValueChanged<String> onRemoveAttachment;

  Widget _buildPasskeyRow(KColors c) {
    final passkey = draft.passkey!;
    final detail = passkey.username.isNotEmpty
        ? '${passkey.rpId} · ${passkey.username}'
        : passkey.rpId;
    return DraftRelatedRow(
      title: '通行密钥',
      icon: GlyphIcon(Glyph.fingerprint, size: KIconSize.md, color: c.onTealC),
      detail: detail,
      fill: c.tealC,
      ink: c.onTealC,
      trailing: [
        if (onRemovePasskey != null)
          KIconAction(
            key: const Key('workspace-draft-remove-passkey'),
            glyph: Glyph.removeItem,
            style: KIconActionStyle.round,
            label: '移除通行密钥',
            onPressed: busy ? null : onRemovePasskey,
          ),
      ],
    );
  }

  Widget _buildTotpRow(KColors c) => DraftRelatedRow(
    title: '验证码',
    icon: const IdentityGlyphIcon(IdentityGlyph.timer),
    detail: draft.hasTotp ? '已设置' : null,
    fill: c.tealC,
    ink: c.onTealC,
    trailing: [
      KButton(
        draft.hasTotp ? '更换' : '设置',
        key: const Key('workspace-draft-totp'),
        focusNode: totpFocus,
        kind: KButtonKind.tealTonal,
        layout: KButtonLayout.compact,
        onPressed: busy ? null : onSetupTotp,
      ),
      if (draft.hasTotp)
        KIconAction(
          glyph: Glyph.removeItem,
          style: KIconActionStyle.round,
          label: '移除验证码',
          onPressed: busy ? null : onRemoveTotp,
        ),
    ],
  );

  Widget _buildAttachmentHeadingRow(KColors c) => DraftRelatedRow(
    title: '附件',
    icon: const IdentityGlyphIcon(IdentityGlyph.paperclip),
    fill: c.orangeC,
    ink: c.onOrangeC,
    detail: draft.attachments.isEmpty
        ? null
        : '${draft.attachments.length} 个附件',
    trailing: [
      KButton(
        '添加附件',
        key: const Key('workspace-draft-add-attachment'),
        focusNode: attachmentFocus,
        kind: KButtonKind.orangeTonal,
        layout: KButtonLayout.compact,
        glyph: Glyph.plus,
        busy: addingAttachment && !hasPendingAttachmentDecision,
        onPressed: busy ? null : onPickAttachment,
      ),
    ],
  );

  Widget _buildAttachmentRow(KColors c, DraftAttachmentView file) {
    final sizeText = formatAttachmentSize(
      file.size,
      slowSaveWarning: file.slowSaveWarning,
    );
    return DraftRelatedRow(
      title: file.name,
      attachmentName: true,
      icon: const IdentityGlyphIcon(IdentityGlyph.note),
      fill: c.container,
      ink: c.onSurfaceVariant,
      detail: file.state == DraftAttachmentStateView.replacement
          ? '$sizeText · 待覆盖'
          : sizeText,
      trailing: [
        KIconAction(
          glyph: Glyph.removeItem,
          style: KIconActionStyle.round,
          label: '移除${file.name}',
          onPressed: busy ? null : () => onRemoveAttachment(file.name),
        ),
      ],
    );
  }

  Widget _buildTagsCard(BuildContext context, KUi ui, String tags) {
    final c = ui.colors;
    return KGlassSurface.fieldCard(
      ui,
      compact: compact,
      child: KListAction(
        key: const Key('workspace-draft-tags'),
        label: '标签，$tags',
        focusNode: tagFocus,
        onPressed: busy ? null : onPickTags,
        child: Padding(
          padding: const EdgeInsets.all(KSpace.md),
          child: Row(
            spacing: KSpace.sm,
            children: [
              workspaceFieldBadge(
                context,
                const GlyphIcon(Glyph.tag),
                c.primaryContainer,
                c.onPrimaryContainer,
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('标签', style: ui.style(ui.type.rowTitle)),
                    Text(
                      tags,
                      style: ui.style(
                        ui.type.caption,
                        color: c.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              GlyphIcon(
                Glyph.chevron,
                color: c.onSurfaceVariant,
                size: KIconSize.sm,
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final tags = draft.tags.isEmpty ? '无标签' : draft.tags.join('、');
    final rows = <Widget>[
      if (draft.passkey != null) _buildPasskeyRow(c),
      if (draft.supportsTotp) _buildTotpRow(c),
      _buildAttachmentHeadingRow(c),
      for (final file in draft.attachments) _buildAttachmentRow(c, file),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: KSpace.lg,
      children: [
        _buildTagsCard(context, ui, tags),
        workspaceGlassRows(ui, rows),
      ],
    );
  }
}

class DraftCustomField extends StatefulWidget {
  const DraftCustomField({
    super.key,
    required this.onCancel,
    required this.onSubmit,
    this.onDirtyChanged,
  });

  final VoidCallback onCancel;
  final String? Function(String, bool) onSubmit;
  final ValueChanged<bool>? onDirtyChanged;

  @override
  State<DraftCustomField> createState() => _DraftCustomFieldState();
}

class _DraftCustomFieldState extends State<DraftCustomField> {
  final _name = TextEditingController();
  final _focus = FocusNode();
  bool _protected = true;
  String? _issue;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _focus.requestFocus();
      Scrollable.ensureVisible(context, alignment: .5);
    });
  }

  void _submit() {
    if (_name.text.trim().isEmpty) return;
    final issue = widget.onSubmit(_name.text, _protected);
    if (issue != null) setState(() => _issue = issue);
  }

  @override
  void dispose() {
    _name.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    return Container(
      decoration: BoxDecoration(
        color: ui.colors.surface,
        border: Border.all(color: ui.colors.outline),
        borderRadius: BorderRadius.circular(KRadius.control),
      ),
      padding: const EdgeInsets.all(KSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: KSpace.sm,
        children: [
          Text('自定义字段', style: ui.style(ui.type.rowTitle)),
          KField(
            label: '字段名称',
            reserveValidationSpace: false,
            fieldKey: const Key('draft-custom-name'),
            controller: _name,
            focusNode: _focus,
            error: _issue,
            onChanged: (value) {
              setState(() => _issue = null);
              widget.onDirtyChanged?.call(value.trim().isNotEmpty);
            },
            onSubmitted: (_) => _submit(),
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: KCheckChoice(
              label: '保护此字段',
              value: _protected,
              onChanged: (value) => setState(() => _protected = value),
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            spacing: KSpace.sm,
            children: [
              KButton('取消', onPressed: widget.onCancel),
              KButton(
                '添加',
                key: const Key('draft-custom-apply'),
                kind: KButtonKind.tonal,
                onPressed: _name.text.trim().isEmpty ? null : _submit,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class DraftRelatedRow extends StatelessWidget {
  const DraftRelatedRow({
    super.key,
    required this.title,
    required this.icon,
    required this.fill,
    required this.ink,
    required this.trailing,
    this.detail,
    this.attachmentName = false,
  });

  final String title;
  final bool attachmentName;
  final String? detail;
  final Widget icon;
  final Color fill, ink;
  final List<Widget> trailing;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    return Padding(
      padding: EdgeInsets.symmetric(vertical: workspaceFieldRowInset(context)),
      child: Row(
        spacing: KSpace.sm,
        children: [
          workspaceFieldBadge(context, icon, fill, ink),
          Expanded(
            child: attachmentName
                ? LayoutBuilder(
                    builder: (context, constraints) => Row(
                      spacing: KSpace.sm,
                      children: [
                        Expanded(child: AttachmentName(name: title)),
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: constraints.maxWidth / 2,
                          ),
                          child: Text(
                            detail ?? '',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: ui.style(
                              ui.type.caption,
                              color: ui.colors.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: ui.style(ui.type.rowTitle)),
                      if (detail case final text?)
                        Text(
                          text,
                          style: ui.style(
                            ui.type.caption,
                            color: ui.colors.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
          ),
          ...trailing,
        ],
      ),
    );
  }
}
