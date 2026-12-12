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
    required this.history,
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
    required this.onSubmitCustomField,
    required this.onAddStandardField,
    required this.onRestoreField,
    required this.onPickTags,
    required this.onSetupTotp,
    required this.onPickAttachment,
  });

  final String session;
  final DraftEditorController controller;
  final DraftEditorFocus focus;
  final Map<DraftTemplateView, String> templateLabels;
  final BrowseEntryView? entry;
  final bool compact, single;
  final SaveBlockKindView? saveBlock;
  final ({VoidCallback? undo, VoidCallback? redo}) history;
  final Widget Function(VoidCallback)? prompt;
  final bool promptDismissible;
  final DraftFieldCallbacks fieldCallbacks;
  final VoidCallback onClosePrompt, onCancel, onSave, onDiscard, onReloadLatest;
  final VoidCallback onPickGroup, onOpenCustomField, onCloseCustomField;
  final VoidCallback onPickTags, onSetupTotp, onPickAttachment;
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

  List<Widget> _historyButtons(KIconActionStyle style) => [
    KIconAction(
      key: const Key('workspace-draft-undo'),
      label: '撤销',
      glyph: Glyph.undo,
      style: style,
      onPressed: history.undo,
    ),
    KIconAction(
      key: const Key('workspace-draft-redo'),
      label: '重做',
      glyph: Glyph.redo,
      style: style,
      onPressed: history.redo,
    ),
  ];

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
    onRemoveTotp: () =>
        onApply(const DraftChangeView(kind: DraftChangeKindView.removeTotp)),
    onPickAttachment: onPickAttachment,
    onRemoveAttachment: (name) => onApply(
      DraftChangeView(kind: DraftChangeKindView.removeAttachment, text: name),
    ),
  );

  Widget _buildScrollBody(BuildContext context, bool singleCompact) {
    final bottom = compact ? KWindowChrome.paddingOf(context).bottom : 0.0;
    return Padding(
      padding: EdgeInsets.only(bottom: bottom),
      child: FocusScope(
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
                hasBottomBar: true,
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
      ),
    );
  }

  Widget _buildCompactToolbar(KUi ui) => WorkspaceEntryToolbar(
    children: [
      KIconAction(
        key: const Key('workspace-draft-cancel'),
        label: '返回',
        glyph: Glyph.back,
        style: KIconActionStyle.liquidToolbar,
        onPressed: controller.isBusy ? null : onCancel,
      ),
      Expanded(
        child: Row(
          mainAxisAlignment: MainAxisAlignment.end,
          spacing: KSpace.xs,
          children: [
            if (ui.touch) ..._historyButtons(KIconActionStyle.liquidToolbar),
            _saveButton(),
          ],
        ),
      ),
    ],
  );

  Widget _buildDesktopFooter(BuildContext context, KUi ui) {
    final c = ui.colors;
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
                if (ui.touch) ...[
                  ..._historyButtons(KIconActionStyle.standard),
                  const Spacer(),
                ],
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

  Widget _buildMainBody(BuildContext context, KUi ui) {
    final singleCompact = single && compact;
    final issue = controller.issue;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (singleCompact)
          Expanded(
            child: KScrollUnderBar(
              header: _buildCompactToolbar(ui),
              body: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (issue != null) _issueMessage(ui, issue),
                  Expanded(child: _buildScrollBody(context, singleCompact)),
                ],
              ),
            ),
          )
        else ...[
          if (compact && issue != null) _issueMessage(ui, issue),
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
  required bool Function(DraftChangeView) onApply,
}) =>
    (close) => DraftTagPicker(
      initial: controller.draft.tags,
      available: available,
      compact: compact,
      onClose: close,
      onSelect: (tags) =>
          isCurrent(controller) &&
              onApply(
                DraftChangeView(kind: DraftChangeKindView.setTags, tags: tags),
              )
          ? controller.draft.tags
          : null,
    );
