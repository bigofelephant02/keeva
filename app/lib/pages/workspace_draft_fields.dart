import 'package:material_ui/material_ui.dart';

import '../src/rust/api/vault.dart';
import '../src/rust/api/workspace_draft.dart';
import '../theme/theme.dart';
import '../ui/glyphs.dart';
import '../ui/ui.dart';
import 'draft_editor_controller.dart';
import 'shared/core_labels.dart';
import 'shared/entry_visuals.dart';
import 'workspace_draft_panels.dart';

class DraftFieldCallbacks {
  const DraftFieldCallbacks({
    required this.onApply,
    required this.onLocalInput,
    required this.nextEditGroup,
    required this.onToggleReveal,
    required this.onRemove,
    this.renameErrorFor,
    this.onGeneratePassword,
  });

  final bool Function(DraftChangeView change) onApply;
  final void Function(Object identity, bool blocked) onLocalInput;
  final BigInt Function() nextEditGroup;
  final ValueChanged<String> onToggleReveal;
  final ValueChanged<String> onRemove;
  final String? Function(String name)? renameErrorFor;
  final VoidCallback? onGeneratePassword;
}

class DraftText extends StatefulWidget {
  const DraftText({
    super.key,
    required this.identity,
    required this.accepted,
    required this.label,
    required this.onInput,
    required this.unaccepted,
    required this.nextEditGroup,
    this.draftId,
    this.focus,
    this.sensitive = false,
    this.obscure = false,
    this.grow = false,
    this.readOnly = false,
    this.invalid = false,
    this.title = false,
    this.showHint = false,
    this.trailing,
  });

  final Object identity;
  final String? draftId;
  final String accepted, label;
  final bool sensitive, obscure, grow, readOnly, invalid, title, showHint;
  final bool Function(String, BigInt) onInput;
  final void Function(Object, bool) unaccepted;
  final BigInt Function() nextEditGroup;
  final FocusNode? focus;
  final Widget? trailing;

  @override
  State<DraftText> createState() => DraftTextState();
}

class DraftTextState extends State<DraftText> {
  late final _controller = TextEditingController(text: widget.accepted);
  late final _focus = widget.focus ?? FocusNode();
  late String _accepted = widget.accepted;
  late String _submitted = widget.accepted;
  BigInt? _group;
  bool _updating = false;
  bool _rejected = false;
  bool _reportedUnaccepted = false;
  bool _wasSensitive = false;

  @override
  void initState() {
    super.initState();
    _wasSensitive = widget.sensitive;
    _controller.addListener(_changed);
    _focus.addListener(_focusChanged);
  }

  void _focusChanged() {
    if (!_focus.hasFocus) _group = null;
  }

  void focusInput() {
    _focus.requestFocus();
    Scrollable.ensureVisible(
      context,
      alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
    );
  }

  @override
  void didUpdateWidget(DraftText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.sensitive) _wasSensitive = true;
    final scopeChanged =
        oldWidget.identity != widget.identity ||
        oldWidget.draftId != widget.draftId;
    if (!scopeChanged && _accepted == widget.accepted) return;
    _submitted = _accepted = widget.accepted;
    _rejected = false;
    if (scopeChanged) {
      _group = null;
      _reportedUnaccepted = false;
    } else if (_reportedUnaccepted) {
      widget.unaccepted(widget.identity, false);
      _reportedUnaccepted = false;
    }
    if (scopeChanged || _controller.text != _accepted) {
      _updating = true;
      _controller.value = TextEditingValue(
        text: _accepted,
        selection: TextSelection.collapsed(offset: _accepted.length),
      );
      _updating = false;
    }
  }

  void _changed() {
    if (_updating) return;
    final value = _controller.value;
    if (!value.composing.isCollapsed) {
      _reportedUnaccepted = true;
      widget.unaccepted(widget.identity, true);
      return;
    }
    if (_submitted != value.text) {
      _submitted = value.text;
      final wasRejected = _rejected;
      _rejected =
          value.text != _accepted &&
          !widget.onInput(value.text, _group ??= widget.nextEditGroup());
      if (!_rejected) _accepted = value.text;
      if (wasRejected != _rejected) setState(() {});
    }
    _reportedUnaccepted = _rejected;
    widget.unaccepted(widget.identity, _rejected);
  }

  @override
  void dispose() {
    if (_reportedUnaccepted) {
      widget.unaccepted(widget.identity, false);
      _reportedUnaccepted = false;
    }
    _focus.removeListener(_focusChanged);
    if (widget.focus == null) _focus.dispose();
    _controller.removeListener(_changed);
    if (widget.sensitive || _wasSensitive) _controller.clear();
    _controller.dispose();
    super.dispose();
  }

  Widget _contextMenu(BuildContext context, EditableTextState field) {
    final history = field.widget.undoController;
    return KInputSurface.contextMenu(
      context,
      field,
      leading: [
        if (history?.value.canUndo == true)
          ContextMenuButtonItem(
            label: '撤销',
            onPressed: () {
              ContextMenuController.removeAny();
              history!.undo();
            },
          ),
        if (history?.value.canRedo == true)
          ContextMenuButtonItem(
            label: '重做',
            onPressed: () {
              ContextMenuController.removeAny();
              history!.redo();
            },
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => KInputSurface(
    controller: _controller,
    focusNode: _focus,
    sensitive: widget.sensitive,
    obscure: widget.obscure,
    readOnly: widget.readOnly,
    grow: widget.grow,
    inlineTextRole: widget.title ? workspaceTitleRole(KUi.of(context)) : null,
    semanticLabel: widget.label,
    hint: widget.showHint ? widget.label : null,
    error: _rejected || widget.invalid,
    trailing: widget.trailing,
    contextMenuBuilder: _contextMenu,
  );
}

class DraftFieldRow extends StatelessWidget {
  const DraftFieldRow({
    super.key,
    required this.field,
    required this.identity,
    required this.callbacks,
    this.draftId,
    this.generatorFocus,
    required this.revealed,
    required this.readOnly,
  });

  final DraftOrderedFieldView field;
  final GlobalKey identity;
  final DraftFieldCallbacks callbacks;
  final String? draftId;
  final FocusNode? generatorFocus;
  final bool revealed, readOnly;

  String _fieldLabel() => field.templateFieldKind != null
      ? templateFieldLabel(field.templateFieldKind!)
      : entryFieldLabel(field.role, field.name);

  Widget _buildFieldName(KUi ui, String label) {
    final name = field.name;
    if (field.fixedName) {
      return Text(
        label,
        style: ui.style(ui.type.fieldLabel, color: ui.colors.onSurfaceVariant),
      );
    }
    return DraftText(
      key: ValueKey((identity, 'name')),
      identity: (identity, true),
      draftId: draftId,
      label: '字段名称',
      showHint: true,
      accepted: name,
      readOnly: readOnly,
      invalid: callbacks.renameErrorFor?.call(name) != null,
      unaccepted: callbacks.onLocalInput,
      nextEditGroup: callbacks.nextEditGroup,
      onInput: (value, group) => callbacks.onApply(
        DraftChangeView(
          kind: DraftChangeKindView.renameField,
          field: name,
          text: value,
          editGroup: group,
        ),
      ),
    );
  }

  Widget _buildHeader(
    KUi ui,
    String label,
    bool compact,
    bool compactCustom,
    Widget fieldName,
  ) {
    final name = field.name;
    return Row(
      crossAxisAlignment: compact
          ? CrossAxisAlignment.center
          : CrossAxisAlignment.end,
      children: [
        Expanded(
          child: Row(
            spacing: KSpace.sm,
            children: [
              entryFieldBadge(ui, field.role),
              Expanded(
                child: compactCustom
                    ? Text(
                        '自定义字段',
                        style: ui.style(
                          ui.type.fieldLabel,
                          color: ui.colors.onSurfaceVariant,
                        ),
                      )
                    : fieldName,
              ),
            ],
          ),
        ),
        if (!field.fixedName && !compact) const SizedBox(width: KSpace.sm),
        if (field.fixedName && field.role != FieldRoleView.custom)
          KMenuAnchor(
            alignEnd: true,
            adaptiveSheet: true,
            sheetTitle: label,
            menuChildren: [
              KMenuRow(
                key: Key('draft-protect-$name'),
                label: field.isProtected ? '取消保护此字段' : '保护此字段',
                selected: field.isProtected,
                leading: GlyphIcon(field.isProtected ? Glyph.lock : Glyph.eye),
                onPressed: readOnly
                    ? null
                    : () => callbacks.onApply(
                        DraftChangeView(
                          kind: DraftChangeKindView.setProtection,
                          field: name,
                          flag: !field.isProtected,
                        ),
                      ),
              ),
              KMenuRow(
                key: Key('draft-remove-$name'),
                label: '移除$label',
                destructive: true,
                leading: const GlyphIcon(Glyph.removeItem),
                onPressed: readOnly ? null : () => callbacks.onRemove(name),
              ),
            ],
            builder: (_, menu) => KIconAction(
              key: Key('draft-field-menu-$name'),
              label: '$label更多操作',
              glyph: Glyph.more,
              style: KIconActionStyle.round,
              onPressed: readOnly ? null : menu.open,
            ),
          )
        else ...[
          KCompactSwitch(
            key: Key('draft-protect-$name'),
            value: field.isProtected,
            label: '保护此字段',
            semanticLabel: '保护$label（默认隐藏显示）',
            onChanged: readOnly
                ? null
                : (value) => callbacks.onApply(
                    DraftChangeView(
                      kind: DraftChangeKindView.setProtection,
                      field: name,
                      flag: value,
                    ),
                  ),
          ),
          KIconAction(
            key: Key('draft-remove-$name'),
            label: '移除$label',
            glyph: Glyph.removeItem,
            style: KIconActionStyle.round,
            onPressed: readOnly ? null : () => callbacks.onRemove(name),
          ),
        ],
      ],
    );
  }

  Widget? _buildTrailing(String label, bool secret, VoidCallback? onGenerate) {
    if (!secret && onGenerate == null) return null;
    final name = field.name;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (secret)
          KIconAction(
            key: Key('draft-reveal-$name'),
            label: '${revealed ? '隐藏' : '显示'}$label',
            style: KIconActionStyle.round,
            glyph: revealed ? Glyph.eyeOff : Glyph.eye,
            onPressed: readOnly ? null : () => callbacks.onToggleReveal(name),
          ),
        if (onGenerate != null)
          KIconAction(
            key: const Key('draft-generate-password'),
            label: '生成密码',
            glyph: Glyph.generateAction,
            style: KIconActionStyle.round,
            focusNode: generatorFocus,
            onPressed: readOnly ? null : onGenerate,
          ),
      ],
    );
  }

  Widget _buildInput(String label, bool secret, VoidCallback? onGenerate) {
    final name = field.name;
    return DraftText(
      key: GlobalObjectKey<DraftTextState>(identity),
      identity: (identity, false),
      draftId: draftId,
      label: label,
      accepted: field.value ?? '',
      readOnly: readOnly,
      sensitive: secret,
      obscure: secret && !revealed,
      grow: field.role == FieldRoleView.notes,
      unaccepted: callbacks.onLocalInput,
      nextEditGroup: callbacks.nextEditGroup,
      onInput: (value, group) => callbacks.onApply(
        DraftChangeView(
          kind: DraftChangeKindView.setValue,
          field: name,
          text: value,
          editGroup: group,
        ),
      ),
      trailing: _buildTrailing(label, secret, onGenerate),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final label = _fieldLabel();
    final secret = field.isSecret;
    final onGenerate = field.role == FieldRoleView.password
        ? callbacks.onGeneratePassword
        : null;
    final compact = MediaQuery.sizeOf(context).width < KBreakpoint.medium;
    final compactCustom = compact && !field.fixedName;
    final fieldName = _buildFieldName(ui, label);
    return Padding(
      // A custom name can change while its input has focus.
      key: field.fixedName ? null : identity,
      padding: EdgeInsets.symmetric(vertical: workspaceFieldRowInset(context)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: KSpace.xs,
        children: [
          _buildHeader(ui, label, compact, compactCustom, fieldName),
          if (compactCustom) fieldName,
          if (callbacks.renameErrorFor?.call(field.name) case final error?)
            Semantics(
              liveRegion: true,
              child: Text(
                error,
                style: ui.style(ui.type.caption, color: ui.colors.error),
              ),
            ),
          _buildInput(label, secret, onGenerate),
        ],
      ),
    );
  }
}

(String, TemplateFieldKindView) _standardFieldInfo(DraftStandardFieldView f) =>
    switch (f) {
      DraftStandardFieldView.username => (
        'UserName',
        TemplateFieldKindView.username,
      ),
      DraftStandardFieldView.password => (
        'Password',
        TemplateFieldKindView.password,
      ),
      DraftStandardFieldView.url => ('URL', TemplateFieldKindView.url),
      DraftStandardFieldView.notes => ('Notes', TemplateFieldKindView.notes),
    };

class WorkspaceDraftFieldsSection extends StatelessWidget {
  const WorkspaceDraftFieldsSection({
    super.key,
    required this.controller,
    required this.addFieldFocus,
    required this.restoreFocus,
    required this.generatorFocus,
    required this.fieldCallbacks,
    required this.onOpenCustomField,
    required this.onCloseCustomField,
    this.onCustomFieldDirtyChanged,
    required this.onSubmitCustomField,
    required this.onAddStandardField,
    required this.onRestoreField,
  });

  final DraftEditorController controller;
  final FocusNode addFieldFocus, restoreFocus, generatorFocus;
  final DraftFieldCallbacks fieldCallbacks;
  final VoidCallback onOpenCustomField, onCloseCustomField;
  final ValueChanged<bool>? onCustomFieldDirtyChanged;
  final String? Function(String name, bool protect) onSubmitCustomField;
  final ValueChanged<DraftStandardFieldView> onAddStandardField;
  final ValueChanged<String> onRestoreField;

  Widget _addFieldButton() {
    final draft = controller.draft;
    Widget button(VoidCallback action) => KButton(
      '添加字段',
      key: const Key('workspace-draft-add-field'),
      focusNode: addFieldFocus,
      kind: KButtonKind.tonal,
      layout: KButtonLayout.compact,
      glyph: Glyph.plus,
      onPressed: controller.isBusy || controller.customField ? null : action,
    );
    if (draft.availableStandardFields.isEmpty) return button(onOpenCustomField);
    return KMenuAnchor(
      childFocusNode: addFieldFocus,
      alignEnd: true,
      adaptiveSheet: true,
      sheetTitle: '添加字段',
      menuChildren: [
        for (final field in draft.availableStandardFields)
          (() {
            final (suffix, kind) = _standardFieldInfo(field);
            return KMenuRow(
              key: Key('draft-add-$suffix'),
              label: templateFieldLabel(kind),
              leading: const GlyphIcon(Glyph.plus),
              onPressed: () => onAddStandardField(field),
            );
          })(),
        KMenuRow(
          key: const Key('draft-add-custom'),
          label: '自定义字段',
          leading: const GlyphIcon(Glyph.plus),
          onPressed: onOpenCustomField,
        ),
      ],
      builder: (_, menu) => button(menu.open),
    );
  }

  Widget _buildRow(DraftOrderedFieldView field) => field.isRemoved
      ? DraftRemovedFieldRow(
          field: field,
          busy: controller.isBusy,
          restoreFocus: controller.lastRemovedField == field.name
              ? restoreFocus
              : null,
          onRestore: () => onRestoreField(field.name),
        )
      : DraftFieldRow(
          key: Key('draft-field-${field.name}'),
          field: field,
          identity: controller.identityForField(field.name),
          draftId: controller.draft.draftId,
          callbacks: fieldCallbacks,
          generatorFocus: field.role == FieldRoleView.password
              ? generatorFocus
              : null,
          revealed: controller.visibleField == field.name,
          readOnly: controller.isBusy,
        );

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final rows = [
      for (final field in controller.draft.orderedFields)
        if (field.role != FieldRoleView.title) _buildRow(field),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: KSpace.sm,
      children: [
        WorkspaceFieldsHeading(trailing: _addFieldButton()),
        if (rows.isNotEmpty)
          WorkspaceFieldCard(rows: rows)
        else if (!controller.customField)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: KSpace.xs),
            child: Text(
              '暂无字段，点击「添加字段」新增',
              style: ui.style(
                ui.type.caption,
                color: ui.colors.onSurfaceVariant,
              ),
            ),
          ),
        if (controller.customField)
          DraftCustomField(
            key: const Key('workspace-draft-custom-field'),
            onCancel: onCloseCustomField,
            onSubmit: onSubmitCustomField,
            onDirtyChanged: onCustomFieldDirtyChanged,
          ),
      ],
    );
  }
}
