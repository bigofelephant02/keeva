import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import 'entry_templates.dart';
import 'entry_presentation.dart';
import 'password_generator.dart';
import 'secure_input.dart';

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

class EntryWorkspace extends StatefulWidget {
  const EntryWorkspace({
    super.key,
    required this.fields,
    this.iconIndex,
    this.onPresentationChanged,
    required this.creating,
    required this.saving,
    required this.staged,
    this.submissionBlocked = false,
    required this.error,
    required this.onSave,
    required this.onCancel,
    required this.onAddField,
    required this.template,
    required this.onTemplateSelected,
    required this.generatePassword,
    required this.groupName,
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
  final int? iconIndex;
  final void Function(String, String)? onPresentationChanged;
  final bool creating;
  final bool saving;
  final bool staged;
  final bool submissionBlocked;
  final String? error;
  final VoidCallback onSave;
  final VoidCallback onCancel;
  final void Function(String name, bool protected) onAddField;
  final EntryTemplate template;
  final Future<void> Function(EntryTemplate) onTemplateSelected;
  final Future<GeneratedPassword?> Function(Map<String, dynamic>)
  generatePassword;
  final String groupName;
  final VoidCallback onChooseGroup;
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
  final VoidCallback onAddAttachment;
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
  bool showNotes = false;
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
        builder: (dialog, update) => AlertDialog(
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
                      child: TextField(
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
                    IconButton(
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
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('取消'),
            ),
            FilledButton(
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
  Widget fieldRow(EntryDraftField field, bool wide) {
    final custom = !standard.contains(field.name);
    final canChange = !inputBlocked && !generating;
    if (field.removed) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Row(
          children: [
            Expanded(child: Text('${label(field.name)} · 已移除')),
            TextButton(
              key: Key('workspace-restore-${field.name}'),
              onPressed: canChange
                  ? () {
                      setState(() => field.removed = false);
                      widget.onDraftChanged();
                    }
                  : null,
              child: const Text('撤销'),
            ),
          ],
        ),
      );
    }
    final orderAction = Semantics(
      container: true,
      explicitChildNodes: true,
      child: PopupMenuButton<String>(
        key: Key('workspace-order-${field.name}'),
        tooltip: '${label(field.name)}操作',
        icon: Icon(
          Icons.adaptive.more,
          semanticLabel: '${label(field.name)}操作',
        ),
        enabled: canChange,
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
            const PopupMenuItem(value: 'rename', child: Text('重命名字段…')),
          if (custom && field.name != 'otp')
            PopupMenuItem(
              value: 'protection',
              child: Text(field.protected ? '取消字段保护' : '保护字段'),
            ),
          if (custom) ...[
            const PopupMenuItem(value: 'up', child: Text('上移')),
            const PopupMenuItem(value: 'down', child: Text('下移')),
          ],
          PopupMenuItem(
            key: Key('workspace-remove-${field.name}'),
            value: 'remove',
            child: const Text('移除字段'),
          ),
        ],
      ),
    );
    final sensitive = field.protected || field.name == 'otp';
    final hidden = sensitive && !field.visible;
    final generatorAction = field.name == 'Password'
        ? PasswordGenerator(
            generate: widget.generatePassword,
            enabled: !inputBlocked,
            onBusyChanged: (value) {
              if (mounted) setState(() => generating = value);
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
    final input = Semantics(
      label: sensitive ? null : label(field.name),
      container: sensitive,
      explicitChildNodes: sensitive,
      child: protectedTextField(
        TextField(
          key: Key('workspace-${field.name}'),
          style: KDesign.of(context).typography.body,
          textAlignVertical: TextAlignVertical.center,
          controller: field.controller,
          enabled: !inputBlocked && !generating,
          obscureText: hidden,
          maxLines: hidden
              ? 1
              : field.name == 'Notes'
              ? 5
              : 1,
          minLines: hidden
              ? 1
              : field.name == 'Notes'
              ? 3
              : 1,
          autofillHints: null,
          enableIMEPersonalizedLearning: false,
          enableSuggestions: false,
          autocorrect: false,
          smartDashesType: SmartDashesType.disabled,
          smartQuotesType: SmartQuotesType.disabled,
          spellCheckConfiguration: const SpellCheckConfiguration.disabled(),
          decoration: InputDecoration(
            suffixIcon: sensitive ? const SizedBox(width: 48) : null,
          ),
          onChanged: (_) {
            setState(() {});
            widget.onDraftChanged();
          },
        ),
        visibilityControl: sensitive
            ? Semantics(
                container: true,
                explicitChildNodes: true,
                child: IconButton(
                  tooltip: hidden
                      ? '显示${label(field.name)}'
                      : '隐藏${label(field.name)}',
                  onPressed: () =>
                      setState(() => field.visible = !field.visible),
                  icon: Icon(
                    hidden
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                    semanticLabel: hidden
                        ? '显示${label(field.name)}'
                        : '隐藏${label(field.name)}',
                  ),
                ),
              )
            : null,
        semanticLabel: label(field.name),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label(field.name),
                  style: KDesign.of(context).typography.caption
                      .copyWith(color: KDesign.of(context).accent),
                ),
              ),
              if (generatorAction != null) generatorAction,
              orderAction,
            ],
          ),
          const SizedBox(height: 6),
          input,
        ],
      ),
    );
  }

  String attachmentSize(Object? raw) {
    final bytes = raw is int ? raw : 0;
    if (bytes >= 1024 * 1024)
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    if (bytes >= 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '$bytes 字节';
  }

  Widget _presentationPicker(String name, String label) {
    String? current;
    for (final field in widget.fields) {
      if (field.name == name && !field.removed) current = field.controller.text;
    }
    final isIcon = name == entryIconField;
    final choices = isIcon
        ? {for (final item in entryIconChoices.entries) item.key.toString(): item.value}
        : entryTypeChoices;
    current ??= isIcon ? widget.iconIndex?.toString() : 'generic';
    if (!choices.containsKey(current)) current = null;
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Text(label, style: Theme.of(context).textTheme.bodySmall),
      const SizedBox(width: 12),
      DropdownButton<String>(
        value: current,
        hint: Text(isIcon ? '保留当前图标' : '通用条目'),
        underline: const SizedBox.shrink(),
        items: [for (final item in choices.entries)
          DropdownMenuItem(value: item.key, child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(item.value.$2, size: 18), const SizedBox(width: 8), Text(item.value.$1),
          ])),
        ],
        onChanged: widget.saving || widget.staged || widget.submissionBlocked ? null : (value) {
          if (value != null) widget.onPresentationChanged?.call(name, value);
        },
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide =
            constraints.maxWidth >= 640 &&
            MediaQuery.textScalerOf(context).scale(14) <= 20;
        final login = widget.fields.where(
          (f) => standard.contains(f.name) && f.name != 'Notes',
        );
        final notes = widget.fields.where((f) => f.name == 'Notes');
        final custom = widget.fields.where((f) => !standard.contains(f.name) && !isEntryPresentationField(f.name));
        final hasNotes = notes.any(
          (f) => f.controller.text.isNotEmpty || f.removed,
        );
        final hasExtras =
            custom.isNotEmpty ||
            hasNotes ||
            widget.attachments.isNotEmpty ||
            widget.addedAttachments.isNotEmpty;

        final primaryHeading = !widget.creating
            ? '登录信息'
            : switch (widget.template) {
                EntryTemplate.login || EntryTemplate.server => '登录信息',
                EntryTemplate.secureNote => '笔记信息',
                EntryTemplate.bankCard || EntryTemplate.identity => '基本信息',
              };
        final customHeading = !widget.creating
            ? '自定义字段'
            : switch (widget.template) {
                EntryTemplate.bankCard => '银行卡信息',
                EntryTemplate.identity => '身份信息',
                EntryTemplate.server => '服务器信息',
                _ => '自定义字段',
              };
        final groupButton = Tooltip(
          message: widget.groupName,
          child: OutlinedButton.icon(
            key: const Key('workspace-group'),
            onPressed: inputBlocked ? null : widget.onChooseGroup,
            icon: const Icon(Icons.folder_outlined),
            label: Text(widget.groupName, overflow: TextOverflow.ellipsis),
          ),
        );
        final tagsButton = OutlinedButton.icon(
          key: const Key('workspace-tags'),
          onPressed: inputBlocked ? null : editTags,
          icon: const Icon(Icons.label_outline),
          label: Text(widget.tags.isEmpty ? '标签' : '标签 ${widget.tags.length}'),
        );
        final templatePicker = DropdownButton<EntryTemplate>(
          key: const Key('workspace-template'),
          value: widget.template,
          onChanged: inputBlocked
              ? null
              : (choice) {
                  if (choice != null) widget.onTemplateSelected(choice);
                },
          items: [
            for (final choice in EntryTemplate.values)
              DropdownMenuItem(value: choice, child: Text(choice.label)),
          ],
        );
        final workspaceTitle = Text(
          widget.creating ? '新建条目' : '编辑条目',
          style: Theme.of(context).textTheme.titleLarge,
        );
        final workspaceActions = Wrap(
          alignment: WrapAlignment.end,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 4,
          runSpacing: 4,
          children: [
            IconButton(
              key: const Key('workspace-undo'),
              tooltip: '撤销草稿修改',
              onPressed: widget.canUndo && !inputBlocked ? widget.onUndo : null,
              icon: const Icon(Icons.undo, semanticLabel: '撤销草稿修改'),
            ),
            IconButton(
              key: const Key('workspace-redo'),
              tooltip: '重做草稿修改',
              onPressed: widget.canRedo && !inputBlocked ? widget.onRedo : null,
              icon: const Icon(Icons.redo, semanticLabel: '重做草稿修改'),
            ),
            TextButton(
              key: const Key('workspace-cancel'),
              onPressed: widget.saving ? null : widget.onCancel,
              child: Text(
                widget.submissionBlocked
                    ? '关闭'
                    : widget.staged
                    ? '保留修改并关闭'
                    : '取消',
              ),
            ),
            const SizedBox(width: 8),
            KButton(
              widget.staged ? '重试保存' : '保存',
              kind: KButtonKind.primary,
              busy: widget.saving,
              key: const Key('workspace-save'),
              onPressed: widget.saving || widget.submissionBlocked || generating
                  ? null
                  : widget.onSave,
              icon: Icons.check,
            ),
          ],
        );
        return ColoredBox(
          color: KDesign.of(context).surface,
          child: Align(
            alignment: Alignment.topLeft,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 20, 24, 12),
                    child: wide
                        ? Row(
                            children: [
                              Expanded(child: workspaceTitle),
                              workspaceActions,
                            ],
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              workspaceTitle,
                              const SizedBox(height: 8),
                              workspaceActions,
                            ],
                          ),
                  ),
                  if (widget.error != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Semantics(
                          liveRegion: true,
                          child: Text(
                            widget.error!,
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                        ),
                      ),
                    ),
                  const Divider(height: 1),
                  Expanded(
                    child: ListView(
                      key: const Key('workspace-scroll'),
                      padding: const EdgeInsets.all(24),
                      children: [
                        Wrap(spacing: 16, runSpacing: 12, children: [
                          _presentationPicker(entryIconField, '图标'),
                          _presentationPicker(entryTypeField, '类型'),
                        ]),
                        const SizedBox(height: 24),

                        if (wide)
                          Row(
                            children: [
                              const SizedBox(width: 112, child: Text('分组')),
                              Expanded(child: groupButton),
                              const SizedBox(width: 8),
                              tagsButton,
                              if (widget.creating) ...[
                                const SizedBox(width: 16),
                                const Text('模板'),
                                const SizedBox(width: 8),
                                templatePicker,
                              ],
                            ],
                          )
                        else ...[
                          const Text('分组'),
                          const SizedBox(height: 6),
                          groupButton,
                          const SizedBox(height: 8),
                          tagsButton,
                          if (widget.creating) ...[
                            const SizedBox(height: 16),
                            Row(
                              children: [
                                const Text('模板'),
                                const SizedBox(width: 24),
                                templatePicker,
                              ],
                            ),
                          ],
                        ],
                        const SizedBox(height: 24),
                        const Divider(),
                        const SizedBox(height: 24),
                        Text(
                          primaryHeading,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 16),
                        for (final field in login.where(
                          (f) => f.name == 'Title',
                        ))
                          fieldRow(field, wide),
                        if (login.any(
                          (f) => f.name == 'UserName' || f.name == 'Password',
                        ))
                          Container(
                            padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
                            decoration: ShapeDecoration(
                              color: KDesign.of(context).surface,
                              shape: RoundedSuperellipseBorder(
                                borderRadius: BorderRadius.circular(
                                  KRadius.notice,
                                ),
                                side: BorderSide(
                                  color: KDesign.of(context).separator,
                                ),
                              ),
                            ),
                            child: Column(
                              children: [
                                for (final field in login.where(
                                  (f) =>
                                      f.name == 'UserName' ||
                                      f.name == 'Password',
                                ))
                                  fieldRow(field, wide),
                              ],
                            ),
                          ),
                        const SizedBox(height: 16),
                        for (final field in login.where(
                          (f) =>
                              f.name != 'Title' &&
                              f.name != 'UserName' &&
                              f.name != 'Password',
                        ))
                          fieldRow(field, wide),
                        const SizedBox(height: 8),
                        const Divider(),
                        ExpansionTile(
                          key: const PageStorageKey('entry-extra-section'),
                          maintainState: true,
                          initiallyExpanded: hasExtras,
                          tilePadding: EdgeInsets.zero,
                          childrenPadding: const EdgeInsets.only(top: 12),
                          shape: const Border(),
                          collapsedShape: const Border(),
                          title: Text(
                            '补充信息',
                            style: KDesign.of(context).typography.section,
                          ),
                          children: [
                            Row(
                              children: [
                                if (custom.isNotEmpty || addingField)
                                  Expanded(
                                    child: Text(
                                      customHeading,
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleMedium,
                                    ),
                                  ),
                                if (!widget.fields.any(
                                  (field) =>
                                      field.name == 'otp' && !field.removed,
                                ))
                                  TextButton.icon(
                                    key: const Key('workspace-add-totp'),
                                    onPressed: inputBlocked
                                        ? null
                                        : widget.onAddTotp,
                                    icon: const Icon(Icons.timer_outlined),
                                    label: const Text('添加 TOTP'),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 16),
                            for (final field in custom) fieldRow(field, wide),
                            if (addingField) ...[
                              TextField(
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
                              CheckboxListTile(
                                contentPadding: EdgeInsets.zero,
                                title: const Text('保护此字段'),
                                value: protectNewField,
                                onChanged: inputBlocked
                                    ? null
                                    : (value) => setState(
                                        () => protectNewField = value ?? true,
                                      ),
                              ),
                              if (addFieldError != null)
                                Text(
                                  addFieldError!,
                                  style: TextStyle(
                                    color: Theme.of(context).colorScheme.error,
                                  ),
                                ),
                              Row(
                                children: [
                                  TextButton(
                                    onPressed: () => setState(() {
                                      newFieldName.clear();
                                      addingField = false;
                                      renamingField = null;
                                      addFieldError = null;
                                    }),
                                    child: Text(
                                      renamingField == null ? '取消添加' : '取消重命名',
                                    ),
                                  ),
                                  FilledButton(
                                    key: const Key('workspace-confirm-field'),
                                    onPressed: inputBlocked ? null : addField,
                                    child: Text(
                                      renamingField == null ? '添加字段' : '应用名称',
                                    ),
                                  ),
                                ],
                              ),
                            ] else
                              Align(
                                alignment: Alignment.centerLeft,
                                child: TextButton.icon(
                                  key: const Key('workspace-add-field'),
                                  onPressed: inputBlocked
                                      ? null
                                      : () =>
                                            setState(() => addingField = true),
                                  icon: const Icon(Icons.add),
                                  label: const Text('添加自定义字段'),
                                ),
                              ),
                            if (notes.isNotEmpty &&
                                (showNotes || hasNotes)) ...[
                              const SizedBox(height: 24),
                              for (final field in notes) fieldRow(field, wide),
                            ],
                            if (notes.isNotEmpty && !showNotes && !hasNotes)
                              Align(
                                alignment: Alignment.centerLeft,
                                child: TextButton.icon(
                                  onPressed: inputBlocked
                                      ? null
                                      : () => setState(() => showNotes = true),
                                  icon: const Icon(Icons.notes_outlined),
                                  label: const Text('添加备注'),
                                ),
                              ),
                            const SizedBox(height: 16),
                            if (widget.attachments.isNotEmpty ||
                                widget.addedAttachments.isNotEmpty ||
                                !widget.staged) ...[
                              if (widget.attachments.isNotEmpty ||
                                  widget.addedAttachments.isNotEmpty)
                                Text(
                                  '附件',
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleMedium,
                                ),
                              const SizedBox(height: 6),
                              Wrap(
                                spacing: 8,
                                runSpacing: 4,
                                children: [
                                  for (final attachment in widget.attachments)
                                    FilterChip(
                                      key: Key(
                                        'workspace-attachment-${attachment['name']}',
                                      ),
                                      label: Text(
                                        '${attachment['name']} · ${attachmentSize(attachment['bytes'])}',
                                      ),
                                      selected: widget.removedAttachments
                                          .contains(attachment['name']),
                                      onSelected: inputBlocked
                                          ? null
                                          : (_) => widget
                                                .onToggleAttachmentRemoval(
                                                  attachment['name'] as String,
                                                ),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              if (widget.attachments.length <
                                  widget.attachmentTotal)
                                TextButton(
                                  key: const Key(
                                    'workspace-load-more-attachments',
                                  ),
                                  onPressed:
                                      inputBlocked ||
                                          widget.loadingMoreAttachments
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
                                    for (final attachment
                                        in widget.addedAttachments)
                                      InputChip(
                                        key: Key(
                                          'workspace-added-${attachment['name']}',
                                        ),
                                        label: Text(
                                          '${attachment['name']} · ${attachmentSize(attachment['bytes'])}',
                                        ),
                                        onDeleted: inputBlocked
                                            ? null
                                            : () => widget
                                                  .onRemoveAddedAttachment(
                                                    attachment['token']
                                                        as String,
                                                  ),
                                      ),
                                  ],
                                ),
                              ],
                              const SizedBox(height: 6),
                              Align(
                                alignment: Alignment.centerLeft,
                                child: KButton(
                                  '添加附件',
                                  key: const Key('workspace-add-attachment'),
                                  onPressed: inputBlocked
                                      ? null
                                      : widget.onAddAttachment,
                                  icon: Icons.attach_file,
                                ),
                              ),
                              if (widget.removedAttachments.isNotEmpty)
                                Text(
                                  '选中的附件将在保存后移除。',
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              if ([
                                ...widget.attachments,
                                ...widget.addedAttachments,
                              ].any(
                                (item) =>
                                    (item['bytes'] as int? ?? 0) >=
                                        10 * 1024 * 1024 &&
                                    !widget.removedAttachments.contains(
                                      item['name'],
                                    ),
                              ))
                                Padding(
                                  padding: const EdgeInsets.only(top: 8),
                                  child: Text(
                                    '大附件可能增加打开、保存和备份时间，历史版本也可能保留附件。',
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall,
                                  ),
                                ),
                              const SizedBox(height: 16),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
