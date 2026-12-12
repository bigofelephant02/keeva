import 'package:material_ui/material_ui.dart';

import '../src/rust/api/workspace.dart';
import '../src/rust/api/workspace_draft.dart';
import '../theme/theme.dart';
import '../ui/glyphs.dart';
import '../ui/ui.dart';
import 'draft_editor_controller.dart';
import 'shared/core_labels.dart';
import 'shared/entry_visuals.dart';
import 'workspace_draft_fields.dart';

/// Focus nodes owned by [WorkspaceDraftEditorState] across sections.
class DraftEditorFocus {
  final title = FocusNode();
  final form = FocusScopeNode();
  final generator = FocusNode();
  final attachment = FocusNode();
  final addField = FocusNode();
  final restore = FocusNode();
  final group = FocusNode();
  final tag = FocusNode();
  final totp = FocusNode();
  final template = FocusNode();

  void dispose() {
    for (final node in [
      title,
      form,
      generator,
      attachment,
      addField,
      restore,
      group,
      tag,
      totp,
      template,
    ]) {
      node.dispose();
    }
  }
}

/// Entry badge, title field, group selector, and template switcher header.
class WorkspaceDraftIdentity extends StatelessWidget {
  const WorkspaceDraftIdentity({
    super.key,
    required this.session,
    required this.controller,
    required this.focus,
    required this.templateLabels,
    this.entry,
    required this.onApply,
    required this.onPickGroup,
    required this.onSelectTemplate,
  });

  final String session;
  final DraftEditorController controller;
  final DraftEditorFocus focus;
  final Map<DraftTemplateView, String> templateLabels;
  final BrowseEntryView? entry;
  final bool Function(DraftChangeView change) onApply;
  final VoidCallback onPickGroup;
  final ValueChanged<DraftTemplateView> onSelectTemplate;

  Widget _buildMetadata(KUi ui, DraftView draft) {
    final ink = ui.colors.onSurfaceVariant;
    final currentGroup = controller.currentGroupName(
      entryGroupId: entry?.groupId,
      entryGroupName: entry?.groupName,
    );
    return Wrap(
      spacing: KSpace.sm,
      runSpacing: KSpace.xs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        KListAction(
          key: const Key('workspace-draft-group'),
          label: '所属分组，$currentGroup',
          focusNode: focus.group,
          onPressed: controller.isBusy ? null : onPickGroup,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: KSpace.iconLabel,
            children: [
              GlyphIcon(Glyph.folder, color: ink, size: KIconSize.sm),
              Flexible(
                child: Text(
                  currentGroup,
                  style: ui.style(ui.type.caption, color: ink),
                ),
              ),
              GlyphIcon(Glyph.chevron, color: ink, size: KIconSize.sm),
            ],
          ),
        ),
        if (draft.template case final template? when draft.entryId == null)
          KOptionMenu<DraftTemplateView>(
            focusNode: focus.template,
            value: template,
            options: templateLabels,
            openOnArrow: !controller.isBusy,
            sheetTitle: '选择条目类型',
            onChanged: (choice) {
              if (!controller.isBusy) onSelectTemplate(choice);
            },
            builder: (_, menu, fieldFocus) => KButton(
              templateLabels[template]!,
              key: const Key('workspace-draft-template'),
              focusNode: fieldFocus,
              textRole: ui.type.caption,
              kind: KButtonKind.quiet,
              trailingGlyph: Glyph.chevron,
              onPressed: controller.isBusy
                  ? null
                  : () => menu.isOpen ? menu.close() : menu.open(),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final draft = controller.draft;
    final title = controller.titleField!;
    final titleText = title.value ?? '';
    final titleLabel = title.templateFieldKind != null
        ? templateFieldLabel(title.templateFieldKind!)
        : entryFieldLabel(title.role, title.name);
    return WorkspaceEntryIdentity(
      badge: EntryBadge(
        entry: entry,
        draft: draft,
        glyph: draft.glyph,
        toneSlot: draft.toneSlot,
        visibleTitle: title.isSecret ? null : titleText,
        session: session,
        large: true,
        compact: MediaQuery.sizeOf(context).width < KBreakpoint.medium,
      ),
      title: DraftText(
        key: const Key('workspace-draft-title'),
        identity: focus.title,
        draftId: draft.draftId,
        accepted: titleText,
        readOnly: controller.isBusy,
        label: titleLabel,
        showHint: true,
        focus: focus.title,
        sensitive: title.isSecret,
        obscure: title.isSecret,
        grow: !title.isSecret,
        invalid: controller.titleIssue != null,
        title: true,
        unaccepted: controller.setLocalInput,
        nextEditGroup: controller.nextEditGroup,
        onInput: (value, group) => onApply(
          DraftChangeView(
            kind: DraftChangeKindView.setValue,
            field: title.name,
            text: value,
            editGroup: group,
          ),
        ),
      ),
      issue: switch (controller.titleIssue) {
        final issue? => Semantics(
          liveRegion: true,
          child: Text(
            issue,
            style: ui.style(ui.type.caption, color: ui.colors.error),
          ),
        ),
        _ => null,
      },
      metadata: _buildMetadata(ui, draft),
    );
  }
}
