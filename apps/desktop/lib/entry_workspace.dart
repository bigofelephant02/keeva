import 'src/rust/api.dart' as core;

import 'package:flutter/material.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import 'application/draft_history.dart';
import 'application/draft_dialogs.dart';
import 'entry_theme.dart';
import 'entry_templates.dart';
import 'entry_presentation.dart';
import 'password_generator.dart';
import 'secure_input.dart';
import 'platform/contracts.dart' show TotpQrDropTarget, TotpQrImages;
import 'totp_setup_dialog.dart';
import 'vault_detail_field.dart'
    show entryFieldKind, entryFieldLabel, orderedEntryFields;

Future<void> configureDraftTotp({
  required BuildContext context,
  required DraftDialogs dialogs,
  required List<EntryDraftField> fields,
  required TotpQrImages Function() requireImages,
  TotpQrDropTarget? dropTarget,
  required bool Function() isCurrent,
  required void Function(VoidCallback) update,
  required VoidCallback onChanged,
}) async {
  final original = fields.where((field) => field.name == 'otp').firstOrNull;
  final wasRemoved = original?.removed;
  if (!isCurrent()) return;
  final uri = await dialogs.show<String>(
    context,
    (_) => TotpSetupDialog.forEditor(
      requireImages,
      dropTarget: dropTarget,
      replacing: wasRemoved == false,
    ),
    barrierDismissible: true,
  );
  if (uri == null ||
      !isCurrent() ||
      !identical(
        original,
        fields.where((field) => field.name == 'otp').firstOrNull,
      ) ||
      original?.removed != wasRemoved)
    return;
  update(() => _installDraftTotp(fields, uri));
  onChanged();
}

void _installDraftTotp(List<EntryDraftField> fields, String uri) {
  final index = fields.indexWhere((field) => field.name == 'otp');
  if (index < 0) {
    fields.add(EntryDraftField('otp', true, uri, isNew: true));
    return;
  }
  final retired = fields[index];
  fields[index] = EntryDraftField(
    'otp',
    true,
    uri,
    original: retired.original,
    originalProtected: retired.originalProtected,
    originalName: retired.originalName,
    isNew: retired.isNew,
  );
  WidgetsBinding.instance.addPostFrameCallback((_) => retired.dispose());
}

class EntryDraftField {
  EntryDraftField(
    this.name,
    this.protected,
    String value, {
    this.isNew = false,
    String? original,
    bool? originalProtected,
    String? originalName,
  }) : original = original ?? value,
       originalProtected = originalProtected ?? protected,
       originalName = originalName ?? name,
       controller = TextEditingController(text: value);

  DraftFieldState snapshot() => DraftFieldState(
    name: name,
    protected: protected,
    originalProtected: originalProtected,
    originalName: originalName,
    value: controller.text,
    original: original,
    removed: removed,
    isNew: isNew,
  );

  factory EntryDraftField.fromSnapshot(DraftFieldState field) =>
      EntryDraftField(
        field.name,
        field.protected,
        field.value,
        isNew: field.isNew,
        original: field.original,
        originalProtected: field.originalProtected,
        originalName: field.originalName,
      )..removed = field.removed;

  String name;
  final String originalName;
  bool protected;
  final bool originalProtected;
  final bool isNew;
  final String original;
  final TextEditingController controller;
  bool visible = false;
  bool removed = false;

  bool get changed => isNew
      ? !removed
      : removed ||
            controller.text != original ||
            protected != originalProtected ||
            name != originalName;

  void dispose() {
    controller.clear();
    controller.dispose();
  }
}

/// Replaces input controllers for an undo snapshot while ignoring events from
/// the widgets that are being retired in the same frame.
class EntryDraftReplay {
  Object? _operation;
  bool get active => _operation != null;

  void reset() => _operation = null;

  void restore(
    WorkspaceDraft draft,
    List<EntryDraftField> retired,
    void Function(List<EntryDraftField> fields) replace,
  ) {
    final operation = Object();
    _operation = operation;
    final restored = [
      for (final field in draft.fields) EntryDraftField.fromSnapshot(field),
    ];
    replace(restored);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final field in retired) {
        field.dispose();
      }
      if (identical(_operation, operation)) reset();
    });
  }
}

List<EntryDraftField> newEntryDraftFields(EntryTemplate template) => [
  for (final field in template.fields)
    EntryDraftField(field.name, field.protected, ''),
  EntryDraftField(entryTypeField, false, template.name, isNew: true),
];

Widget discardEntryDraftDialog(BuildContext context) => KAlertDialog(
  title: const Text('放弃未保存的草稿？'),
  content: const Text('输入的修改尚未写入密码库。'),
  actions: [
    KTextAction(
      onPressed: () => Navigator.pop(context, false),
      child: const Text('继续编辑'),
    ),
    KPrimaryAction(
      onPressed: () => Navigator.pop(context, true),
      child: const Text('放弃草稿'),
    ),
  ],
);

/// Confirms only unsubmitted edits and rechecks the current draft afterwards.
Future<void> closeEntryDraft({
  required BuildContext context,
  required DraftDialogs dialogs,
  required bool Function() canClose,
  required bool Function() hasUnsubmittedChanges,
  required Future<void> Function() onClose,
}) async {
  if (dialogs.isOpen || !canClose()) return;
  if (hasUnsubmittedChanges()) {
    final discard = await dialogs.show<bool>(
      context,
      discardEntryDraftDialog,
      barrierDismissible: true,
    );
    if (discard != true || !canClose()) return;
  }
  await onClose();
}

class EntryWorkspace extends StatefulWidget {
  const EntryWorkspace({
    super.key,
    required this.fields,
    this.leading,
    required this.creating,
    required this.saving,
    required this.staged,
    this.submissionBlocked = false,
    required this.error,
    required this.onSave,
    required this.hasEdits,
    required this.onCancel,
    required this.onAddField,
    required this.generatePassword,
    this.copyGeneratedPassword,
    this.onGeneratingChanged,
    required this.groupName,
    this.locationSegments = const [],
    required this.onChooseGroup,
    required this.canUndo,
    required this.canRedo,
    required this.onUndo,
    required this.onRedo,
    required this.onDraftChanged,
    required this.onAddTotp,
    this.offerTotp = false,
    required this.attachments,
    this.attachmentTotal = 0,
    this.loadingMoreAttachments = false,
    this.onLoadMoreAttachments,
    required this.addedAttachments,
    required this.onAddAttachment,
    required this.onRemoveAddedAttachment,
    required this.removedAttachments,
    required this.onToggleAttachmentRemoval,
    required this.tags,
    required this.onTagsChanged,
    required this.loadTags,
    required this.dialogs,
    this.scrollIdentity,
  });

  final List<EntryDraftField> fields;
  final Widget? leading;
  final bool creating;
  final bool saving;
  final bool staged;
  final bool submissionBlocked;
  final String? error;
  final VoidCallback? onSave;
  final bool Function() hasEdits;
  final VoidCallback? onCancel;
  final void Function(String name, bool protected) onAddField;
  final Future<GeneratedPassword?> Function(Map<String, dynamic>)
  generatePassword;
  final Future<bool> Function(String, bool Function())? copyGeneratedPassword;
  final ValueChanged<bool>? onGeneratingChanged;
  final String groupName;
  final List<String> locationSegments;
  final VoidCallback? onChooseGroup;
  final bool canUndo;
  final bool canRedo;
  final VoidCallback onUndo;
  final VoidCallback onRedo;
  final VoidCallback onDraftChanged;
  final VoidCallback onAddTotp;
  final bool offerTotp;
  final List<Map<String, dynamic>> attachments;
  final int attachmentTotal;
  final bool loadingMoreAttachments;
  final VoidCallback? onLoadMoreAttachments;
  final List<Map<String, dynamic>> addedAttachments;
  final VoidCallback? onAddAttachment;
  final void Function(String token) onRemoveAddedAttachment;
  final Set<String> removedAttachments;
  final void Function(String name) onToggleAttachmentRemoval;
  final List<String> tags;
  final void Function(List<String> tags) onTagsChanged;
  final Future<List<String>> Function()? loadTags;
  final DraftDialogs dialogs;
  final Object? scrollIdentity;

  @override
  State<EntryWorkspace> createState() => _EntryWorkspaceState();
}

class _EntryWorkspaceState extends State<EntryWorkspace> {
  ButtonStyle fieldActionStyle(BuildContext context) {
    final design = KDesign.of(context);
    return kTonalActionStyle(
      context,
      design.navigationSelection,
      design.onNavigationSelection,
    );
  }

  static const standard = ['Title', 'UserName', 'Password', 'URL', 'Notes'];
  static const _customField = 'custom';
  final customForm = GlobalKey();
  final newFieldName = TextEditingController();
  bool generating = false;
  bool addingField = false, protectNewField = true;
  String? addFieldError;
  EntryDraftField? renamingField;

  @override
  void dispose() {
    newFieldName.clear();
    newFieldName.dispose();
    super.dispose();
  }

  void addField() {
    final name = newFieldName.text.trim();
    if (renamingField != null && !widget.fields.contains(renamingField)) {
      setState(() => addFieldError = '字段已改变，请取消后重新选择');
      return;
    }
    final check = core.checkCustomFieldName(
      name: name,
      existing: [
        for (final field in widget.fields)
          if (!identical(field, renamingField)) ...[
            field.name,
            if (!field.isNew) field.originalName,
          ],
      ],
    );
    final message = switch (check) {
      core.BridgeInputCheck.valid => null,
      core.BridgeInputCheck.missing => '请输入字段名称',
      core.BridgeInputCheck.duplicate => '该字段名称已存在',
      core.BridgeInputCheck.reserved => '请使用其他自定义字段名称',
      _ => '字段名称过长或包含无效字符',
    };
    if (message != null) {
      setState(() => addFieldError = message);
      return;
    }
    if (renamingField case final field?) {
      setState(() {
        field.name = name;
        field.protected = protectNewField;
        field.visible = false;
      });
      widget.onDraftChanged();
    } else {
      widget.onAddField(name, protectNewField);
    }
    setState(() {
      renamingField = null;
      newFieldName.clear();
      protectNewField = true;
      addingField = false;
      addFieldError = null;
    });
  }

  String label(String name) => entryFieldLabel(name);

  Future<void> editTags() async {
    final tags = await widget.dialogs.show<List<String>>(
      context,
      (_) => _EntryTagPicker(tags: widget.tags, load: widget.loadTags),
      barrierDismissible: true,
    );
    if (mounted && tags != null && !inputBlocked) widget.onTagsChanged(tags);
  }

  bool get inputBlocked =>
      widget.saving || widget.staged || widget.submissionBlocked;

  Widget attachmentTag(
    Map<String, dynamic> attachment, {
    bool added = false,
    bool removed = false,
  }) {
    final name = attachment['name'] as String;
    return KTag(
      key: Key(added ? 'workspace-added-$name' : 'workspace-attachment-$name'),
      label: Text(
        '$name · ${attachmentSize(attachment['bytes'])}',
        style: removed
            ? const TextStyle(decoration: TextDecoration.lineThrough)
            : null,
      ),
      deleteIcon: removed ? const Icon(Icons.undo) : null,
      deleteButtonTooltipMessage: removed ? '撤销移除 $name' : '移除 $name',
      onDeleted: inputBlocked
          ? null
          : added
          ? () => widget.onRemoveAddedAttachment(attachment['token'] as String)
          : () => widget.onToggleAttachmentRemoval(name),
    );
  }

  void startCustomField([EntryDraftField? field]) {
    setState(() {
      renamingField = field;
      newFieldName.text = field?.name ?? '';
      protectNewField = field?.protected ?? true;
      addingField = true;
      addFieldError = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final context = customForm.currentContext;
      if (context != null) Scrollable.ensureVisible(context, alignment: .85);
    });
  }

  void setRemoved(EntryDraftField field, bool removed) {
    setState(() {
      field.removed = removed;
      field.visible = false;
      if (removed && identical(renamingField, field)) {
        addingField = false;
        renamingField = null;
        newFieldName.clear();
      }
    });
    widget.onDraftChanged();
  }

  void addStandardField(String name) {
    if (inputBlocked || generating) return;
    final field = widget.fields
        .where((field) => field.name == name)
        .firstOrNull;
    if (field == null) {
      widget.onAddField(name, name == 'Password');
    } else if (field.removed) {
      setRemoved(field, false);
    }
  }

  Widget fieldTools() {
    final enabled = !inputBlocked && !generating;
    final available = [
      for (final name in standard)
        if (name != 'Title' &&
            !widget.fields.any((field) => field.name == name && !field.removed))
          name,
    ];
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (available.isEmpty)
          KTextAction.icon(
            key: const Key('workspace-add-field'),
            style: fieldActionStyle(context),
            onPressed: enabled ? () => startCustomField() : null,
            icon: const Icon(Icons.add, size: 16),
            label: const Text('添加字段'),
          )
        else
          KMenu<String>(
            key: const Key('workspace-add-field'),
            style: fieldActionStyle(context),
            trailingWidth: 184,
            enabled: enabled,
            onSelected: (name) {
              if (!mounted || inputBlocked || generating) return;
              if (name == _customField) {
                startCustomField();
              } else {
                addStandardField(name);
              }
            },
            itemBuilder: (_) => [
              for (final name in available)
                KMenuItem(value: name, child: Text(label(name))),
              const KMenuItem(value: _customField, child: Text('自定义字段')),
            ],
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.add, size: 16),
                SizedBox(width: KSpace.xs),
                Text('添加字段'),
              ],
            ),
          ),
      ],
    );
  }

  Widget removeField(EntryDraftField field) => KIconButton(
    key: Key('workspace-remove-${field.name}'),
    onPressed: inputBlocked || generating
        ? null
        : () => setRemoved(field, true),
    tooltip: '移除${label(field.name)}',
    style: kFieldIconStyle(context, destructive: true),
    icon: const Icon(Icons.remove_circle_outline, size: 18),
  );

  Widget customFieldForm() => KDetailSection(
    '自定义字段',
    key: customForm,
    children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: KSpace.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            KTextInput(
              key: const Key('workspace-new-field-name'),
              controller: newFieldName,
              autofocus: true,
              enabled: !inputBlocked,
              autofillHints: null,
              enableIMEPersonalizedLearning: false,
              enableSuggestions: false,
              autocorrect: false,
              smartDashesType: SmartDashesType.disabled,
              smartQuotesType: SmartQuotesType.disabled,
              spellCheckConfiguration: const SpellCheckConfiguration.disabled(),
              decoration: const InputDecoration(labelText: '字段名称'),
              onSubmitted: inputBlocked ? null : (_) => addField(),
            ),
            KCheckRow(
              contentPadding: EdgeInsets.zero,
              title: const Text('保护此字段'),
              value: protectNewField,
              onChanged: inputBlocked
                  ? null
                  : (value) => setState(() => protectNewField = value ?? true),
            ),
            if (addFieldError case final error?)
              Text(
                error,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            Wrap(
              alignment: WrapAlignment.end,
              children: [
                KTextAction(
                  onPressed: () => setState(() {
                    newFieldName.clear();
                    addingField = false;
                    renamingField = null;
                    addFieldError = null;
                  }),
                  child: const Text('取消'),
                ),
                KTextAction(
                  key: const Key('workspace-confirm-field'),
                  style: fieldActionStyle(context),
                  onPressed: inputBlocked ? null : addField,
                  child: Text(renamingField == null ? '添加' : '完成'),
                ),
              ],
            ),
          ],
        ),
      ),
    ],
  );

  Widget fieldRow(BuildContext context, EntryDraftField field) {
    final design = KDesign.of(context);
    final heading = field.name == 'Title';
    final canChange = !inputBlocked && !generating;
    if (field.removed) {
      return KDetailField(
        label: label(field.name),
        kind: entryFieldKind(field.name),
        value: const Text('已移除'),
        actions: [
          KTextAction(
            key: Key('workspace-restore-${field.name}'),
            onPressed: canChange ? () => setRemoved(field, false) : null,
            child: const Text('撤销'),
          ),
        ],
      );
    }
    final sensitive = field.protected;
    final hidden = sensitive && !field.visible;
    final actions = <Widget>[
      if (!heading && !standard.contains(field.name))
        KTextAction(
          onPressed: canChange ? () => startCustomField(field) : null,
          child: const Text('编辑'),
        ),
      if (sensitive)
        KIconButton(
          tooltip: hidden ? '显示${label(field.name)}' : '隐藏${label(field.name)}',
          style: kFieldIconStyle(context),
          iconSize: 18,
          onPressed: canChange
              ? () => setState(() => field.visible = !field.visible)
              : null,
          icon: Icon(
            hidden ? Icons.visibility_outlined : Icons.visibility_off_outlined,
          ),
        ),
      if (field.name == 'Password')
        PasswordGenerator(
          generate: widget.generatePassword,
          copy: widget.copyGeneratedPassword,
          enabled: !inputBlocked,
          onBusyChanged: (value) {
            if (mounted) {
              setState(() => generating = value);
              widget.onGeneratingChanged?.call(value);
            }
          },
          onGenerated: (value) {
            setState(() {
              field.controller.text = value;
              field.visible = false;
            });
            widget.onDraftChanged();
          },
        ),
      if (!heading) removeField(field),
    ];
    final decoration = heading && !sensitive
        ? KDetailHeader.titleDecoration(context, hint: '标题')
        : InputDecoration(
            filled: true,
            fillColor: design.input,
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: KSpace.sm,
              vertical: KSpace.xs,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(KRadius.control),
              borderSide: BorderSide.none,
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(KRadius.control),
              borderSide: design.highContrast
                  ? BorderSide(color: design.border)
                  : BorderSide.none,
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(KRadius.control),
              borderSide: BorderSide(
                color: design.onNavigationSelection,
                width: KStroke.focus,
              ),
            ),
          );
    final input = Semantics(
      label: sensitive ? null : label(field.name),
      container: sensitive,
      explicitChildNodes: sensitive,
      child: protectedTextField(
        KTextInput(
          key: Key('workspace-${field.name}'),
          style: heading
              ? design.typography.workspaceEntryHeading
              : design.typography.body,
          controller: field.controller,
          selectAllOnFocus: heading ? false : null,
          enabled: canChange,
          obscureText: hidden,
          maxLines: !hidden && (heading || field.name == 'Notes') ? 5 : 1,
          minLines: 1,
          autofillHints: null,
          enableIMEPersonalizedLearning: false,
          enableSuggestions: false,
          autocorrect: false,
          smartDashesType: SmartDashesType.disabled,
          smartQuotesType: SmartQuotesType.disabled,
          spellCheckConfiguration: const SpellCheckConfiguration.disabled(),
          decoration: decoration,
          onChanged: (_) {
            setState(() {});
            widget.onDraftChanged();
          },
        ),
        semanticLabel: label(field.name),
      ),
    );
    return heading
        ? Row(
            key: ObjectKey(field),
            children: [
              Expanded(child: input),
              ...actions,
            ],
          )
        : KDetailField(
            key: ObjectKey(field),
            label: label(field.name),
            kind: entryFieldKind(field.name),
            input: input,
            actions: actions,
          );
  }

  String attachmentSize(Object? raw) {
    final bytes = raw is int ? raw : 0;
    if (bytes >= 1024 * 1024)
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    if (bytes >= 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '$bytes 字节';
  }

  @override
  Widget build(BuildContext context) => EntryTheme(
    colorway: KColorway.keelune,
    child: Builder(builder: buildEditor),
  );

  Widget buildEditor(BuildContext context) {
    final design = KDesign.of(context);
    final title = widget.fields
        .where((field) => field.name == 'Title')
        .firstOrNull;
    final otp = widget.fields
        .where((field) => field.name == 'otp' && !field.removed)
        .firstOrNull;
    final fields = orderedEntryFields(widget.fields, (field) => field.name);
    Widget sectionIcon(IconData icon, KColorRole fill, KColorRole ink) =>
        Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            color: design.palette[fill],
            shape: BoxShape.circle,
          ),
          child: Icon(icon, size: 16, color: design.palette[ink]),
        );
    return KDetailPane(
      scrollKey: const Key('workspace-scroll'),
      scrollIdentity: widget.scrollIdentity,
      children: [
        KDetailHeader(
          title: widget.creating ? '新建条目' : '无标题',
          leading: widget.leading,
          subtitle: widget.creating ? null : widget.groupName,
          locationSegments: widget.locationSegments,
          titleEditor: title != null && !title.removed
              ? fieldRow(context, title)
              : null,
          alignedActions: true,
          actions: DecoratedBox(
            decoration: BoxDecoration(
              color: design.palette[KColorRole.workspaceActionSurface],
              borderRadius: BorderRadius.circular(KRadius.control),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                KIconButton(
                  key: const Key('workspace-undo'),
                  tooltip: '撤销草稿修改',
                  onPressed: widget.canUndo && !inputBlocked
                      ? widget.onUndo
                      : null,
                  icon: const Icon(Icons.undo),
                ),
                KIconButton(
                  key: const Key('workspace-redo'),
                  tooltip: '重做草稿修改',
                  onPressed: widget.canRedo && !inputBlocked
                      ? widget.onRedo
                      : null,
                  icon: const Icon(Icons.redo),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: KSpace.md),
        KEntryFields(
          actions: fieldTools(),
          fields: [
            for (final field in fields) fieldRow(context, field),
            if (title != null && title.removed) fieldRow(context, title),
          ],
        ),
        if (addingField) customFieldForm(),
        KEntryMetadata(
          group: KEntryMetadataValue(
            widget.groupName,
            key: const Key('workspace-group'),
            icon: Icons.folder_outlined,
            onPressed: inputBlocked ? null : widget.onChooseGroup,
          ),
          tags: KEntryMetadataValue(
            widget.tags.isEmpty ? '无标签' : widget.tags.join('、'),
            key: const Key('workspace-tags'),
            icon: Icons.label_outline,
            onPressed: inputBlocked ? null : editTags,
          ),
        ),
        const SizedBox(height: KSpace.lg),
        if (widget.offerTotp || otp != null)
          KDetailSection(
            '一次性验证码',
            showTitle: false,
            children: [
              KDetailField(
                value: Row(
                  children: [
                    sectionIcon(
                      Icons.timer_outlined,
                      KColorRole.workspaceMint,
                      KColorRole.onWorkspaceMint,
                    ),
                    const SizedBox(width: KSpace.sm),
                    Flexible(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text('一次性验证码'),
                          if (otp != null)
                            Text('已设置', style: design.typography.caption),
                        ],
                      ),
                    ),
                  ],
                ),
                actions: [
                  KTextAction(
                    key: const Key('workspace-add-totp'),
                    style: kTonalActionStyle(
                      context,
                      design.palette[KColorRole.workspaceMint],
                      design.palette[KColorRole.onWorkspaceMint],
                    ),
                    onPressed: inputBlocked || generating
                        ? null
                        : widget.onAddTotp,
                    child: Text(otp == null ? '设置' : '更换'),
                  ),
                  if (otp != null) removeField(otp),
                ],
              ),
            ],
          ),
        KDetailSection(
          '附件',
          showTitle: false,
          children: [
            KDetailField(
              value: Row(
                children: [
                  sectionIcon(
                    Icons.attach_file,
                    KColorRole.workspaceAmber,
                    KColorRole.onWorkspaceAmber,
                  ),
                  const SizedBox(width: KSpace.sm),
                  const Flexible(child: Text('附件')),
                ],
              ),
              actions: [
                KTextAction.icon(
                  key: const Key('workspace-add-attachment'),
                  onPressed: inputBlocked ? null : widget.onAddAttachment,
                  style: kTonalActionStyle(
                    context,
                    design.palette[KColorRole.workspaceAmber],
                    design.palette[KColorRole.onWorkspaceAmber],
                  ),
                  icon: const Icon(Icons.add, size: 16),
                  label: const Text('添加附件'),
                ),
              ],
            ),
            if (widget.attachments.isNotEmpty ||
                widget.addedAttachments.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: KSpace.lg),
                child: Wrap(
                  spacing: KSpace.sm,
                  runSpacing: KSpace.xs,
                  children: [
                    for (final attachment in widget.attachments)
                      attachmentTag(
                        attachment,
                        removed: widget.removedAttachments.contains(
                          attachment['name'],
                        ),
                      ),
                    for (final attachment in widget.addedAttachments)
                      attachmentTag(attachment, added: true),
                  ],
                ),
              ),
            if (widget.attachments.length < widget.attachmentTotal)
              KTextAction(
                key: const Key('workspace-load-more-attachments'),
                onPressed: inputBlocked || widget.loadingMoreAttachments
                    ? null
                    : widget.onLoadMoreAttachments,
                child: Text(
                  widget.loadingMoreAttachments
                      ? '正在读取附件…'
                      : '加载更多附件（已显示 ${widget.attachments.length}/${widget.attachmentTotal}）',
                ),
              ),
            if ([...widget.attachments, ...widget.addedAttachments].any(
              (item) =>
                  (item['bytes'] as int? ?? 0) >= 10 * 1024 * 1024 &&
                  !widget.removedAttachments.contains(item['name']),
            ))
              const Padding(
                padding: EdgeInsets.all(KSpace.sm),
                child: Text('大附件可能增加打开、保存和备份时间，历史版本也可能保留附件。'),
              ),
          ],
        ),
      ],
      footer: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: KDetailPane.contentInset,
          vertical: KSpace.md,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.error case final message?) ...[
              Semantics(
                liveRegion: true,
                child: KNotice(message, kind: KNoticeKind.error),
              ),
              const SizedBox(height: KSpace.md),
            ],
            Wrap(
              alignment: WrapAlignment.end,
              spacing: KSpace.sm,
              runSpacing: KSpace.sm,
              children: [
                KTextAction(
                  key: const Key('workspace-cancel'),
                  style:
                      kTonalActionStyle(
                        context,
                        design.palette[KColorRole.workspaceCancel],
                        design.palette[KColorRole.onWorkspaceCancel],
                        border:
                            design.palette[KColorRole.workspaceCancelBorder],
                      ).copyWith(
                        minimumSize: WidgetStatePropertyAll(
                          Size(76, design.metrics.target),
                        ),
                      ),
                  onPressed: widget.saving ? null : widget.onCancel,
                  child: Text(
                    widget.submissionBlocked
                        ? '关闭'
                        : widget.staged
                        ? '保留修改并关闭'
                        : '取消',
                  ),
                ),
                KButton(
                  widget.staged ? '重试保存' : '保存',
                  key: const Key('workspace-save'),
                  kind: KButtonKind.primary,
                  busy: widget.saving,
                  colors: (
                    design.palette[KColorRole.onWorkspaceSky],
                    design.dark ? design.background : design.surface,
                  ),
                  disabledFill:
                      design.palette[KColorRole.workspaceSaveDisabled],
                  onPressed:
                      widget.saving ||
                          widget.submissionBlocked ||
                          generating ||
                          !(widget.creating ||
                              widget.staged ||
                              widget.hasEdits())
                      ? null
                      : widget.onSave,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _EntryTagPicker extends StatefulWidget {
  const _EntryTagPicker({required this.tags, this.load});

  final List<String> tags;
  final Future<List<String>> Function()? load;

  @override
  State<_EntryTagPicker> createState() => _EntryTagPickerState();
}

class _EntryTagPickerState extends State<_EntryTagPicker> {
  final search = TextEditingController();
  late final selected = widget.tags.toSet();
  late var catalog = widget.load?.call();
  String? error;

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  void selectTag(String tag, bool choose, {bool clearSearch = false}) {
    setState(() {
      error = null;
      final result = core.selectDraftTag(
        selected: selected.toList(),
        name: tag,
        choose: choose,
      );
      error = switch (result.check) {
        core.BridgeInputCheck.valid => null,
        core.BridgeInputCheck.missing => '请输入标签',
        core.BridgeInputCheck.tooLong => '标签过长',
        core.BridgeInputCheck.limit => '标签数量或总长度已达上限',
        _ => '标签不能包含分号或控制字符',
      };
      selected
        ..clear()
        ..addAll(result.tags);
      if (error == null && clearSearch) search.clear();
    });
  }

  void createTag() => selectTag(search.text.trim(), true, clearSearch: true);

  @override
  Widget build(BuildContext context) => KAlertDialog(
    title: const Text('选择标签'),
    scrollable: true,
    content: SizedBox(
      width: 380,
      child: FutureBuilder<List<String>>(
        future: catalog,
        builder: (context, snapshot) {
          final query = search.text.trim();
          final folded = query.toLowerCase();
          final known = {...?snapshot.data, ...selected};
          final filtered = known
              .where((tag) => tag.toLowerCase().contains(folded))
              .toList(growable: false);
          final loaded = snapshot.connectionState != ConnectionState.waiting;
          final canCreate =
              query.isNotEmpty &&
              !known.any((tag) => tag.toLowerCase() == folded);
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              KTextInput(
                key: const Key('workspace-tag-input'),
                controller: search,
                autofocus: true,
                enableIMEPersonalizedLearning: false,
                enableSuggestions: false,
                autocorrect: false,
                decoration: const InputDecoration(labelText: '搜索或新建标签'),
                onChanged: (_) => setState(() => error = null),
                onSubmitted: canCreate ? (_) => createTag() : null,
              ),
              if (selected.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: KSpace.sm),
                  child: Wrap(
                    spacing: KSpace.xs,
                    runSpacing: KSpace.xs,
                    children: [
                      for (final tag in selected)
                        KTag(
                          key: Key('workspace-tag-$tag'),
                          label: Text(tag),
                          onDeleted: () => selectTag(tag, false),
                        ),
                    ],
                  ),
                ),
              if (!loaded)
                const Center(child: CircularProgressIndicator())
              else if (snapshot.hasError)
                KTextAction(
                  onPressed: () =>
                      setState(() => catalog = widget.load?.call()),
                  child: const Text('无法读取已有标签，重试'),
                ),
              if (filtered.isNotEmpty)
                SizedBox(
                  height: filtered.length.clamp(1, 4) * 48.0,
                  child: ListView.builder(
                    primary: false,
                    padding: EdgeInsets.zero,
                    itemCount: filtered.length,
                    itemBuilder: (context, index) {
                      final tag = filtered[index];
                      return KCheckRow(
                        minTileHeight: 48,
                        title: Text(tag),
                        value: selected.contains(tag),
                        onChanged: (value) => selectTag(tag, value == true),
                      );
                    },
                  ),
                ),
              if (canCreate)
                KTextAction.icon(
                  key: const Key('workspace-add-tag'),
                  onPressed: createTag,
                  icon: const Icon(Icons.add),
                  label: Text(
                    '新建「$query」',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              if (error case final message?)
                Text(
                  message,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          );
        },
      ),
    ),
    actions: [
      KTextAction(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      KPrimaryAction(
        key: const Key('workspace-tags-apply'),
        onPressed: () => Navigator.pop(context, selected.toList()),
        child: const Text('完成'),
      ),
    ],
  );
}
