import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import 'application/draft_history.dart';
import 'application/draft_dialogs.dart';
import 'entry_theme.dart';
import 'entry_templates.dart';
import 'entry_presentation.dart';
import 'password_generator.dart';
import 'secure_input.dart';
import 'platform/contracts.dart' show TotpQrImages;
import 'totp_setup_dialog.dart';

Future<void> configureDraftTotp({
  required BuildContext context,
  required DraftDialogs dialogs,
  required List<EntryDraftField> fields,
  required TotpQrImages Function() requireImages,
  required bool Function() isCurrent,
  required void Function(VoidCallback) update,
  required VoidCallback onChanged,
}) async {
  bool canAdd() =>
      isCurrent() &&
      !fields.any((field) => field.name == 'otp' && !field.removed);
  if (!canAdd()) return;
  final uri = await dialogs.show<String>(
    context,
    (_) => TotpSetupDialog.forEditor(requireImages),
    barrierDismissible: true,
  );
  if (uri == null || !canAdd()) return;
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
  if (!retired.removed) return;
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

List<EntryDraftField> updateEntryDraftPresentation(
  List<EntryDraftField> fields,
  String name,
  String value,
) {
  final existing = fields.where((field) => field.name == name).firstOrNull;
  if (existing == null) {
    return [...fields, EntryDraftField(name, false, value, isNew: true)];
  }
  existing.controller.text = value;
  existing.protected = false;
  existing.removed = false;
  return fields;
}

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
    this.onPresentationChanged,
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
    required this.onMoveField,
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
  });

  final List<EntryDraftField> fields;
  final Widget? leading;
  final void Function(String, String)? onPresentationChanged;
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
  final void Function(int index, int delta) onMoveField;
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

  @override
  State<EntryWorkspace> createState() => _EntryWorkspaceState();
}

class _EntryWorkspaceState extends State<EntryWorkspace> {
  static const standard = {'Title', 'UserName', 'Password', 'URL', 'Notes'};
  final newFieldName = TextEditingController();
  bool generating = false;
  bool addingField = false, protectNewField = true;
  bool? extrasExpanded;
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
    if (name.isEmpty) {
      setState(() => addFieldError = '请输入字段名称');
      return;
    }
    if (utf8.encode(name).length > 4096 ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(name)) {
      setState(() => addFieldError = '字段名称过长');
      return;
    }
    if (widget.fields.any(
      (field) =>
          !identical(field, renamingField) &&
          (field.name == name || (!field.isNew && field.originalName == name)),
    )) {
      setState(() => addFieldError = '该字段名称已存在');
      return;
    }
    if (renamingField case final field?) {
      if (standard.contains(name) || name == 'otp') {
        setState(() => addFieldError = '请使用其他自定义字段名称');
        return;
      }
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

  String label(String name) =>
      const {
        'Title': '标题',
        'UserName': '用户名',
        'Password': '密码',
        'URL': '网址',
        'Notes': '备注',
      }[name] ??
      name;

  Future<void> editTags() async {
    final tags = List<String>.of(widget.tags);
    final controller = TextEditingController();
    String? error;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialog) => StatefulBuilder(
        builder: (dialog, update) => KAlertDialog(
          title: const Text('标签'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (tags.isEmpty)
                  const Text('此条目还没有标签。')
                else
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final tag in tags)
                        InputChip(
                          key: Key('workspace-tag-$tag'),
                          label: Text(tag),
                          onDeleted: () => update(() => tags.remove(tag)),
                        ),
                    ],
                  ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: KTextInput(
                        key: const Key('workspace-tag-input'),
                        controller: controller,
                        autofillHints: null,
                        enableIMEPersonalizedLearning: false,
                        enableSuggestions: false,
                        autocorrect: false,
                        decoration: const InputDecoration(
                          labelText: '添加标签',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    KIconButton(
                      key: const Key('workspace-add-tag'),
                      tooltip: '添加标签',
                      onPressed: () {
                        final tag = controller.text.trim();
                        update(() {
                          error = tag.isEmpty
                              ? '请输入标签'
                              : tag.length > 128
                              ? '标签过长'
                              : tag.contains(';')
                              ? '标签不能包含分号'
                              : tags.contains(tag)
                              ? '标签已存在'
                              : tags.length >= 64
                              ? '标签数量已达上限'
                              : null;
                        });
                        if (error != null) return;
                        update(() => tags.add(tag));
                        controller.clear();
                      },
                      icon: const Icon(Icons.add),
                    ),
                  ],
                ),
                if (error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      error!,
                      style: TextStyle(
                        color: Theme.of(dialog).colorScheme.error,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            KTextAction(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('取消'),
            ),
            KPrimaryAction(
              key: const Key('workspace-tags-apply'),
              onPressed: () {
                widget.onTagsChanged(tags);
                Navigator.pop(dialog);
              },
              child: const Text('完成'),
            ),
          ],
        ),
      ),
    );
    // The route's reverse transition still references the field for a frame.
    Future<void>.delayed(const Duration(milliseconds: 400), controller.dispose);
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

  Widget fieldOrderAction(EntryDraftField field) {
    final custom = !standard.contains(field.name);
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: KMenu<String>(
        key: Key('workspace-order-${field.name}'),
        tooltip: '${label(field.name)}操作',
        icon: Icon(
          Icons.adaptive.more,
          semanticLabel: '${label(field.name)}操作',
        ),
        enabled: !inputBlocked && !generating,
        padding: EdgeInsets.zero,
        onSelected: (value) {
          if (value == 'rename') {
            setState(() {
              renamingField = field;
              newFieldName.text = field.name;
              protectNewField = field.protected;
              addingField = true;
              addFieldError = null;
            });
            return;
          }
          if (value == 'protection') {
            setState(() {
              field.protected = !field.protected;
              field.visible = false;
            });
            widget.onDraftChanged();
            return;
          }
          if (value == 'remove') {
            setState(() => field.removed = true);
            widget.onDraftChanged();
            return;
          }
          final index = widget.fields.indexOf(field);
          if (index >= 0) widget.onMoveField(index, value == 'up' ? -1 : 1);
        },
        itemBuilder: (_) => [
          if (custom && field.name != 'otp')
            const KMenuItem(value: 'rename', child: Text('重命名字段…')),
          if (custom && field.name != 'otp')
            KMenuItem(
              value: 'protection',
              child: Text(field.protected ? '取消字段保护' : '保护字段'),
            ),
          if (custom) ...[
            const KMenuItem(value: 'up', child: Text('上移')),
            const KMenuItem(value: 'down', child: Text('下移')),
          ],
          KMenuItem(
            key: Key('workspace-remove-${field.name}'),
            value: 'remove',
            child: const Text('移除字段'),
          ),
        ],
      ),
    );
  }

  Widget fieldRow(
    BuildContext context,
    EntryDraftField field, {
    bool showLabel = true,
  }) {
    final design = KDesign.of(context);
    final heading = field.name == 'Title';
    final canChange = !inputBlocked && !generating;
    if (field.removed) {
      final restore = KTextAction(
        key: Key('workspace-restore-${field.name}'),
        onPressed: canChange
            ? () {
                setState(() => field.removed = false);
                widget.onDraftChanged();
              }
            : null,
        child: const Text('撤销'),
      );
      return heading
          ? Row(
              children: [
                const Expanded(child: Text('标题已移除')),
                restore,
              ],
            )
          : KDetailField(
              label: showLabel ? label(field.name) : null,
              value: const Text('已移除'),
              actions: [restore],
            );
    }
    final sensitive = field.protected || field.name == 'otp';
    final hidden = sensitive && !field.visible;
    final generatorAction = field.name == 'Password'
        ? PasswordGenerator(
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
          )
        : null;
    final actions = [
      if (sensitive)
        KIconButton(
          tooltip: hidden ? '显示${label(field.name)}' : '隐藏${label(field.name)}',
          padding: EdgeInsets.zero,
          onPressed: () => setState(() => field.visible = !field.visible),
          icon: Icon(
            hidden ? Icons.visibility_outlined : Icons.visibility_off_outlined,
          ),
        ),
      if (generatorAction != null) generatorAction,
      if (!heading) fieldOrderAction(field),
    ];
    final reserved = actions.isEmpty
        ? null
        : SizedBox(
            width:
                KEditorField.actionSize(context) * actions.length + KSpace.xs,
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
          textAlignVertical: TextAlignVertical.center,
          controller: field.controller,
          selectAllOnFocus: heading ? false : null,
          enabled: !inputBlocked && !generating,
          obscureText: hidden,
          maxLines: hidden
              ? 1
              : field.name == 'Notes'
              ? 5
              : 1,
          minLines: !hidden && field.name == 'Notes' ? 3 : 1,
          autofillHints: null,
          enableIMEPersonalizedLearning: false,
          enableSuggestions: false,
          autocorrect: false,
          smartDashesType: SmartDashesType.disabled,
          smartQuotesType: SmartQuotesType.disabled,
          spellCheckConfiguration: const SpellCheckConfiguration.disabled(),
          decoration:
              (heading && !sensitive
                      ? KDetailHeader.titleDecoration(context, hint: '标题')
                      : KEditorFields.decoration(context))
                  .copyWith(
                    suffixIcon: reserved,
                    suffixIconConstraints: const BoxConstraints(),
                  ),
          onChanged: (_) {
            setState(() {});
            widget.onDraftChanged();
          },
        ),
        semanticLabel: label(field.name),
      ),
    );
    return KEditorField(
      key: ObjectKey(field),
      label: !heading && showLabel ? label(field.name) : null,
      multiline: field.name == 'Notes' && !hidden,
      actions: actions,
      child: input,
    );
  }

  String attachmentSize(Object? raw) {
    final bytes = raw is int ? raw : 0;
    if (bytes >= 1024 * 1024)
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    if (bytes >= 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '$bytes 字节';
  }

  Widget _presentationPicker(BuildContext context, String name) {
    String? current;
    for (final field in widget.fields) {
      if (field.name == name && !field.removed) current = field.controller.text;
    }
    final choices = widget.creating
        ? {'login': entryTypeChoices['login']!}
        : entryTypeChoices;
    current ??= widget.creating ? 'login' : 'generic';
    if (!choices.containsKey(current))
      current = widget.creating ? 'login' : 'generic';
    final d = KDesign.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: d.input,
        border: Border.all(color: d.highContrast ? d.border : d.separator),
        borderRadius: BorderRadius.circular(KRadius.control),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: d.metrics.fieldHeight),
        child: Center(
          child: Semantics(
            label: '类型',
            child: KChoice<String>(
              key: ValueKey('workspace-presentation-$name'),
              value: current,
              isExpanded: true,
              isDense: true,
              padding: const EdgeInsets.symmetric(horizontal: KSpace.sm),
              icon: const Icon(Icons.keyboard_arrow_down, size: 18),
              items: [
                for (final item in choices.entries)
                  DropdownMenuItem(
                    value: item.key,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(item.value.$2, size: 18),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            item.value.$1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
              onChanged:
                  widget.creating ||
                      widget.saving ||
                      widget.staged ||
                      widget.submissionBlocked
                  ? null
                  : (value) {
                      if (value != null)
                        widget.onPresentationChanged?.call(name, value);
                    },
            ),
          ),
        ),
      ),
    );
  }

  Widget _metadataControl({
    required Key key,
    required IconData icon,
    required String value,
    required VoidCallback? onPressed,
  }) {
    final d = KDesign.of(context);
    return KTextAction(
      key: key,
      onPressed: onPressed,
      style: ButtonStyle(
        backgroundColor: WidgetStatePropertyAll(d.input),
        foregroundColor: WidgetStatePropertyAll(d.text),
        side: WidgetStatePropertyAll(
          BorderSide(color: d.highContrast ? d.border : d.separator),
        ),
        minimumSize: WidgetStatePropertyAll(Size(0, d.metrics.fieldHeight)),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: KSpace.sm),
        ),
      ),
      child: Row(
        children: [
          Icon(icon, size: 16),
          const SizedBox(width: KSpace.iconLabel),
          Expanded(
            child: Text(value, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          const Icon(Icons.keyboard_arrow_down, size: 18),
        ],
      ),
    );
  }

  Widget _metadata(BuildContext context) {
    final d = KDesign.of(context);
    final fields = [
      (
        '分组',
        KTooltip(
          message: widget.groupName,
          child: _metadataControl(
            key: const Key('workspace-group'),
            icon: Icons.folder_outlined,
            value: widget.groupName,
            onPressed: inputBlocked ? null : widget.onChooseGroup,
          ),
        ),
      ),
      (
        '标签',
        _metadataControl(
          key: const Key('workspace-tags'),
          icon: Icons.label_outline,
          value: widget.tags.isEmpty ? '无标签' : widget.tags.join('、'),
          onPressed: inputBlocked ? null : editTags,
        ),
      ),
      ('类型', _presentationPicker(context, entryTypeField)),
    ];
    return LayoutBuilder(
      builder: (context, bounds) {
        final inline =
            bounds.maxWidth > 420 &&
            MediaQuery.textScalerOf(context).scale(13) <= 17;
        final controls = [
          for (final (label, control) in fields)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(label, style: d.typography.workspaceFieldLabel),
                const SizedBox(height: KSpace.xs),
                control,
              ],
            ),
        ];
        final width = inline
            ? ((bounds.maxWidth - KSpace.sm * 2) / 3).floorToDouble()
            : bounds.maxWidth;
        return Wrap(
          spacing: KSpace.sm,
          runSpacing: KSpace.sm,
          children: [
            for (final control in controls)
              SizedBox(width: width, child: control),
          ],
        );
      },
    );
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
    final login = widget.fields.where(
      (field) =>
          standard.contains(field.name) &&
          field.name != 'Title' &&
          field.name != 'Notes',
    );
    final notes = widget.fields.where((field) => field.name == 'Notes');
    final hasPassword = login.any((field) => field.name == 'Password');
    final canAddPassword =
        !hasPassword && login.any((field) => field.name == 'UserName');
    final custom = widget.fields.where(
      (field) =>
          !standard.contains(field.name) &&
          !isEntryPresentationField(field.name),
    );
    final hasExtras =
        custom.isNotEmpty ||
        widget.attachments.isNotEmpty ||
        widget.addedAttachments.isNotEmpty;
    return KDetailPane(
      scrollKey: const Key('workspace-scroll'),
      children: [
        KDetailHeader(
          title: widget.creating ? '新建条目' : '编辑条目',
          leading: widget.leading,
          subtitle: widget.creating ? null : widget.groupName,
          locationSegments: widget.creating
              ? const []
              : widget.locationSegments,
          titleEditor: title == null ? null : fieldRow(context, title),
          actionsAboveTitle: true,
          actions: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (title != null && !title.removed) ...[
                fieldOrderAction(title),
                const SizedBox(width: KSpace.xs),
              ],
              DecoratedBox(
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
                      icon: const Icon(Icons.undo, semanticLabel: '撤销草稿修改'),
                    ),
                    KIconButton(
                      key: const Key('workspace-redo'),
                      tooltip: '重做草稿修改',
                      onPressed: widget.canRedo && !inputBlocked
                          ? widget.onRedo
                          : null,
                      icon: const Icon(Icons.redo, semanticLabel: '重做草稿修改'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: KSpace.xl),
        if (login.isNotEmpty) ...[
          for (final name in ['UserName', 'Password', 'URL']) ...[
            for (final field in login.where((field) => field.name == name))
              Padding(
                padding: const EdgeInsets.only(bottom: KSpace.sm),
                child: fieldRow(context, field),
              ),
            if (name == 'Password' && canAddPassword)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: KButton(
                  '添加密码',
                  kind: KButtonKind.quiet,
                  icon: Icons.add,
                  onPressed: inputBlocked || generating
                      ? null
                      : () => widget.onAddField('Password', true),
                ),
              ),
          ],
          const SizedBox(height: KSpace.sm),
        ],
        Text('备注', style: design.typography.workspaceFieldLabel),
        const SizedBox(height: KSpace.xs),
        for (final field in notes) fieldRow(context, field, showLabel: false),
        if (notes.isEmpty)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: KButton(
              '添加备注',
              kind: KButtonKind.quiet,
              icon: Icons.add,
              onPressed: inputBlocked || generating
                  ? null
                  : () => widget.onAddField('Notes', false),
            ),
          ),
        const SizedBox(height: KSpace.lg),
        _metadata(context),
        const SizedBox(height: KSpace.md),
        const Divider(height: 1),
        KDisclosure(
          key: const ValueKey('entry-extra-section'),
          maintainState: true,
          initiallyExpanded: extrasExpanded ?? hasExtras,
          onExpansionChanged: (expanded) => extrasExpanded = expanded,
          tilePadding: EdgeInsets.zero,
          childrenPadding: const EdgeInsets.only(top: 12),
          shape: const Border(),
          collapsedShape: const Border(),
          title: Text('补充信息', style: KDesign.of(context).typography.section),
          children: [
            Wrap(
              spacing: KSpace.sm,
              runSpacing: KSpace.sm,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (custom.isNotEmpty || addingField)
                  Text('自定义字段', style: design.typography.section),
                if (!widget.fields.any(
                  (field) => field.name == 'otp' && !field.removed,
                ))
                  KTextAction.icon(
                    key: const Key('workspace-add-totp'),
                    onPressed: inputBlocked ? null : widget.onAddTotp,
                    icon: const Icon(Icons.timer_outlined),
                    label: const Text('添加 TOTP'),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            for (final field in custom) fieldRow(context, field),
            if (addingField) ...[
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
                spellCheckConfiguration:
                    const SpellCheckConfiguration.disabled(),
                decoration: const InputDecoration(
                  labelText: '字段名称',
                  border: OutlineInputBorder(),
                ),
              ),
              KCheckRow(
                contentPadding: EdgeInsets.zero,
                title: const Text('保护此字段'),
                value: protectNewField,
                onChanged: inputBlocked
                    ? null
                    : (value) =>
                          setState(() => protectNewField = value ?? true),
              ),
              if (addFieldError != null)
                Text(
                  addFieldError!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              Row(
                children: [
                  KTextAction(
                    onPressed: () => setState(() {
                      newFieldName.clear();
                      addingField = false;
                      renamingField = null;
                      addFieldError = null;
                    }),
                    child: Text(renamingField == null ? '取消添加' : '取消重命名'),
                  ),
                  KPrimaryAction(
                    key: const Key('workspace-confirm-field'),
                    onPressed: inputBlocked ? null : addField,
                    child: Text(renamingField == null ? '添加字段' : '应用名称'),
                  ),
                ],
              ),
            ] else
              Align(
                alignment: Alignment.centerLeft,
                child: KTextAction.icon(
                  key: const Key('workspace-add-field'),
                  onPressed: inputBlocked
                      ? null
                      : () => setState(() => addingField = true),
                  icon: const Icon(Icons.add),
                  label: const Text('添加自定义字段'),
                ),
              ),
            const SizedBox(height: 16),
            if (widget.attachments.isNotEmpty ||
                widget.addedAttachments.isNotEmpty ||
                !widget.staged) ...[
              if (widget.attachments.isNotEmpty ||
                  widget.addedAttachments.isNotEmpty)
                Text('附件', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final attachment in widget.attachments)
                    attachmentTag(
                      attachment,
                      removed: widget.removedAttachments.contains(
                        attachment['name'],
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 4),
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
              if (widget.addedAttachments.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    for (final attachment in widget.addedAttachments)
                      attachmentTag(attachment, added: true),
                  ],
                ),
              ],
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerLeft,
                child: KButton(
                  '添加附件',
                  key: const Key('workspace-add-attachment'),
                  onPressed: inputBlocked ? null : widget.onAddAttachment,
                  icon: Icons.attach_file,
                ),
              ),
              if (widget.removedAttachments.isNotEmpty)
                Text(
                  '标记移除的附件将在保存后删除。',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              if ([...widget.attachments, ...widget.addedAttachments].any(
                (item) =>
                    (item['bytes'] as int? ?? 0) >= 10 * 1024 * 1024 &&
                    !widget.removedAttachments.contains(item['name']),
              ))
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    '大附件可能增加打开、保存和备份时间，历史版本也可能保留附件。',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              const SizedBox(height: 16),
            ],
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
                KButton(
                  widget.submissionBlocked
                      ? '关闭'
                      : widget.staged
                      ? '保留修改并关闭'
                      : '取消',
                  key: const Key('workspace-cancel'),
                  kind: KButtonKind.quiet,
                  disabledFill: design.navigation,
                  onPressed: widget.saving ? null : widget.onCancel,
                ),
                KButton(
                  widget.staged ? '重试保存' : '保存',
                  key: const Key('workspace-save'),
                  kind: KButtonKind.primary,
                  busy: widget.saving,
                  colors: (design.onNavigationSelection, design.surface),
                  disabledFill: design.navigation,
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
