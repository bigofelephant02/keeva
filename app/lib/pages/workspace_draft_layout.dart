import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';

import '../src/rust/api/workspace.dart';
import '../src/rust/api/workspace_draft.dart';
import '../src/rust/api/workspace_save.dart';
import '../theme/theme.dart';
import '../ui/glyphs.dart';
import '../ui/ui.dart';
import 'draft_editor_controller.dart';
import 'native_menu.dart';
import 'shared/entry_visuals.dart';
import 'workspace_draft_fields.dart';
import 'workspace_draft_identity.dart';
import 'workspace_draft_panels.dart';

export 'workspace_draft_identity.dart';

const draftTemplateLabels = {
  DraftTemplateView.login: '登录账号',
  DraftTemplateView.secureNote: '安全笔记',
  DraftTemplateView.bankCard: '银行卡',
  DraftTemplateView.identity: '身份信息',
  DraftTemplateView.server: '服务器 / SSH',
};

class WorkspaceDraftShell extends StatelessWidget {
  const WorkspaceDraftShell({
    super.key,
    required this.session,
    required this.controller,
    required this.focus,
    this.templateLabels = draftTemplateLabels,
    this.entry,
    required this.compact,
    required this.single,
    required this.saveBlock,
    required this.prompt,
    this.promptDismissible = false,
    required this.fieldCallbacks,
    required this.onClosePrompt,
    required this.onCancel,
    required this.onSave,
    required this.onDiscard,
    required this.onReloadLatest,
    required this.onApply,
    required this.onPickGroup,
    required this.onSelectTemplate,
    required this.onOpenCustomField,
    required this.onCloseCustomField,
    this.onCustomFieldDirtyChanged,
    required this.onSubmitCustomField,
    required this.onAddStandardField,
    required this.onRestoreField,
    required this.onPickTags,
    required this.onSetupTotp,
    this.onRemoveTotp,
    this.onRemovePasskey,
    required this.onPickAttachment,
    this.onRemoveAttachment,
  });

  final String session;
  final DraftEditorController controller;
  final DraftEditorFocus focus;
  final Map<DraftTemplateView, String> templateLabels;
  final BrowseEntryView? entry;
  final bool compact, single;
  final SaveBlockKindView? saveBlock;
  final Widget Function(VoidCallback)? prompt;
  final bool promptDismissible;
  final DraftFieldCallbacks fieldCallbacks;
  final VoidCallback onClosePrompt, onCancel, onSave, onDiscard, onReloadLatest;
  final VoidCallback onPickGroup, onOpenCustomField, onCloseCustomField;
  final ValueChanged<bool>? onCustomFieldDirtyChanged;
  final VoidCallback onPickTags, onSetupTotp, onPickAttachment;
  final VoidCallback? onRemoveTotp, onRemovePasskey;
  final ValueChanged<String>? onRemoveAttachment;
  final bool Function(DraftChangeView change) onApply;
  final ValueChanged<DraftTemplateView> onSelectTemplate;
  final String? Function(String name, bool protect) onSubmitCustomField;
  final ValueChanged<DraftStandardFieldView> onAddStandardField;
  final ValueChanged<String> onRestoreField;

  Widget _saveButton() => KButton(
    controller.retrySave ? '重试保存' : '保存',
    key: const Key('workspace-draft-save'),
    kind: KButtonKind.primary,
    capsule: true,
    layout: compact ? KButtonLayout.standard : KButtonLayout.editorFooter,
    reserveLabel: compact ? null : '重试保存',
    busy: controller.isSaving,
    onPressed: controller.canSave(saveBlock) ? onSave : null,
  );

  Widget _issueMessage(KUi ui, String message) => Padding(
    padding: EdgeInsets.symmetric(
      horizontal: ui.metrics.pageInset,
      vertical: KSpace.xs,
    ),
    child: Semantics(
      liveRegion: true,
      child: Text(
        message,
        style: ui.style(ui.type.caption, color: ui.colors.error),
      ),
    ),
  );

  Widget _buildFieldsSection() => WorkspaceDraftFieldsSection(
    controller: controller,
    addFieldFocus: focus.addField,
    restoreFocus: focus.restore,
    generatorFocus: focus.generator,
    fieldCallbacks: fieldCallbacks,
    onOpenCustomField: onOpenCustomField,
    onCloseCustomField: onCloseCustomField,
    onCustomFieldDirtyChanged: onCustomFieldDirtyChanged,
    onSubmitCustomField: onSubmitCustomField,
    onAddStandardField: onAddStandardField,
    onRestoreField: onRestoreField,
  );

  Widget _buildDetailsPanel() => DraftDetailsPanel(
    draft: controller.draft,
    compact: compact,
    busy: controller.isBusy,
    addingAttachment: controller.isAddingAttachment,
    hasPendingAttachmentDecision: controller.attachmentDecision != null,
    tagFocus: focus.tag,
    totpFocus: focus.totp,
    attachmentFocus: focus.attachment,
    onPickTags: onPickTags,
    onSetupTotp: onSetupTotp,
    onRemoveTotp:
        onRemoveTotp ??
        () => onApply(
          const DraftChangeView(kind: DraftChangeKindView.removeTotp),
        ),
    onRemovePasskey: onRemovePasskey,
    onPickAttachment: onPickAttachment,
    onRemoveAttachment:
        onRemoveAttachment ??
        (name) => onApply(
          DraftChangeView(
            kind: DraftChangeKindView.removeAttachment,
            text: name,
          ),
        ),
  );

  Widget _buildScrollBody(BuildContext context, bool singleCompact) {
    return FocusScope(
      node: focus.form,
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: KLayout.editorMax),
          child: ListView(
            key: PageStorageKey('draft-${controller.draft.draftId}'),
            padding: workspaceEntryPadding(
              context,
              KUi.of(context),
              hasToolbar: singleCompact,
              hasBottomBar: !compact,
            ),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            children: [
              if (saveBlock case final kind?) ...[
                SaveBlockBanner(
                  kind: kind,
                  onReload: onReloadLatest,
                  onDiscard: onDiscard,
                  busy: controller.isBusy,
                ),
                const SizedBox(height: KSpace.lg),
              ],
              WorkspaceDraftIdentity(
                session: session,
                controller: controller,
                focus: focus,
                templateLabels: templateLabels,
                entry: entry,
                onApply: onApply,
                onPickGroup: onPickGroup,
                onSelectTemplate: onSelectTemplate,
              ),
              const SizedBox(height: KSpace.fieldGap),
              _buildFieldsSection(),
              const SizedBox(height: KSpace.lg),
              _buildDetailsPanel(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCompactToolbar() => WorkspaceEntryToolbar(
    children: [
      KIconAction(
        key: const Key('workspace-draft-cancel'),
        label: '返回',
        glyph: Glyph.back,
        style: KIconActionStyle.standard,
        onPressed: controller.isBusy ? null : onCancel,
      ),
      const Spacer(),
      _saveButton(),
    ],
  );

  String? _saveDisabledHint() {
    if (saveBlock != null || controller.isBusy || !controller.draft.dirty) {
      return null;
    }
    if (controller.customFieldDirty) return '请先添加或取消自定义字段';
    if (controller.customField) return '请先关闭自定义字段面板';
    if (controller.hasUnsubmittedInput) return '有未确认的输入，请先修正后再保存';
    return null;
  }

  Widget _buildDesktopFooter(BuildContext context, KUi ui) {
    final c = ui.colors;
    final hint = _saveDisabledHint();
    return Container(
      decoration: BoxDecoration(
        color: ui.liquid
            ? c.surface.withValues(alpha: ui.liquidTone.workspaceCard)
            : c.surface,
        border: Border(
          top: BorderSide(color: ui.liquid ? ui.workspaceRim : c.outline),
        ),
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: KLayout.editorMax),
          child: Padding(
            padding: EdgeInsetsDirectional.fromSTEB(
              workspaceEntryInset(context),
              KSpace.entryRowCompact,
              workspaceEntryInset(context) +
                  KWindowChrome.directionalPaddingOf(context).end,
              KSpace.entryRowCompact + KWindowChrome.paddingOf(context).bottom,
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              spacing: KSpace.sm,
              children: [
                if (hint != null)
                  Expanded(
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        hint,
                        style: ui.style(
                          ui.type.caption,
                          color: c.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                KButton(
                  '取消',
                  key: const Key('workspace-draft-cancel'),
                  capsule: true,
                  layout: KButtonLayout.editorFooter,
                  kind: KButtonKind.secondary,
                  onPressed: controller.isBusy ? null : onCancel,
                ),
                _saveButton(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _saveHintMessage(KUi ui, String message) => Padding(
    padding: EdgeInsets.symmetric(
      horizontal: ui.metrics.pageInset,
      vertical: KSpace.xs,
    ),
    child: Semantics(
      liveRegion: true,
      child: Text(
        message,
        style: ui.style(ui.type.caption, color: ui.colors.onSurfaceVariant),
      ),
    ),
  );

  Widget _buildMainBody(BuildContext context, KUi ui) {
    final singleCompact = single && compact;
    final issue = controller.issue;
    final hint = compact ? _saveDisabledHint() : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (singleCompact)
          Expanded(
            child: KScrollUnderBar(
              header: _buildCompactToolbar(),
              body: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (issue != null) _issueMessage(ui, issue),
                  if (hint != null) _saveHintMessage(ui, hint),
                  Expanded(child: _buildScrollBody(context, singleCompact)),
                ],
              ),
            ),
          )
        else ...[
          if (compact && issue != null) _issueMessage(ui, issue),
          if (compact && hint != null) _saveHintMessage(ui, hint),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (KWindowChrome.paddingOf(context).top > 0)
                  SizedBox(
                    height: KWindowChrome.paddingOf(context).top,
                    child: const KWindowDragArea(),
                  ),
                Expanded(child: _buildScrollBody(context, singleCompact)),
              ],
            ),
          ),
        ],
        if (!compact) ...[
          if (issue != null) _issueMessage(ui, issue),
          _buildDesktopFooter(context, ui),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final activePrompt = prompt;
    return Stack(
      fit: StackFit.expand,
      key: const Key('workspace-draft-editor'),
      children: [
        ExcludeFocus(
          excluding: activePrompt != null,
          child: ExcludeSemantics(
            excluding: activePrompt != null,
            child: CallbackShortcuts(
              bindings: {
                if (!NativeMenuHost.handlesShortcutsOf(context))
                  const SingleActivator(LogicalKeyboardKey.keyS, control: true):
                      onSave,
              },
              child: _buildMainBody(context, ui),
            ),
          ),
        ),
        if (activePrompt != null) ...[
          KModalScrim(
            dismissible: promptDismissible,
            onDismiss: promptDismissible ? onClosePrompt : null,
          ),
          CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.escape): onCancel,
            },
            child: FocusScope(child: activePrompt(onClosePrompt)),
          ),
        ],
      ],
    );
  }
}

Widget Function(VoidCallback) draftTemplateConfirmPrompt({
  required DraftEditorController controller,
  required DraftTemplateView choice,
  required List<String> names,
  required bool Function(DraftEditorController) isCurrent,
  required bool Function(DraftChangeView) onApply,
}) =>
    (close) => buildTemplateConfirmDialog(
      draft: controller.draft,
      templateLabel: draftTemplateLabels[choice]!,
      names: names,
      onCancel: close,
      onConfirm: () {
        if (isCurrent(controller) &&
            onApply(
              DraftChangeView(
                kind: DraftChangeKindView.setTemplate,
                template: choice,
                flag: true,
              ),
            )) {
          close();
        }
      },
    );

Widget Function(VoidCallback) draftGroupPickerPrompt({
  required String session,
  required DraftEditorController controller,
  required bool compact,
  required bool Function(DraftEditorController) isCurrent,
  required bool Function(DraftChangeView) onApply,
}) =>
    (close) => DraftGroupPicker(
      session: session,
      groupId: controller.draft.groupId,
      compact: compact,
      onClose: close,
      onSelect: (id, name) {
        if (isCurrent(controller) &&
            onApply(
              DraftChangeView(kind: DraftChangeKindView.setGroup, text: id),
            )) {
          controller.rememberGroupName(id, name);
          close();
        }
      },
    );

Widget Function(VoidCallback) draftTagPickerPrompt({
  required DraftEditorController controller,
  required List<String> available,
  required bool compact,
  required bool Function(DraftEditorController) isCurrent,
  required bool Function(DraftChangeView, {ValueChanged<String>? onIssue})
  onApply,
}) =>
    (close) => DraftTagPicker(
      initial: controller.draft.tags,
      available: available,
      compact: compact,
      onClose: close,
      onSelect: (tags) {
        if (!isCurrent(controller)) return (tags: null, error: null);
        String? error;
        final accepted = onApply(
          DraftChangeView(kind: DraftChangeKindView.setTags, tags: tags),
          onIssue: (message) => error = message,
        );
        return accepted
            ? (tags: controller.draft.tags, error: null)
            : (tags: null, error: error ?? '标签名称无效，请检查后重试');
      },
    );
