import 'dart:convert';

import 'package:flutter/services.dart';

import 'application/mutation_save.dart';

import 'package:keeplune_ui/keeplune_ui.dart';
import 'package:flutter/material.dart';

/// Form presentation only. The host owns controllers and save/session lifetime.
class GroupEditorDialog extends StatelessWidget {
  const GroupEditorDialog({
    super.key,
    required this.creating,
    required this.name,
    required this.tags,
    required this.saving,
    required this.staged,
    required this.error,
    required this.onSave,
    required this.onCancel,
  });

  final bool creating, saving, staged;
  final TextEditingController name, tags;
  final String? error;
  final VoidCallback? onSave, onCancel;

  @override
  Widget build(BuildContext context) => KAlertDialog(
    title: Text(creating ? '新建分组' : '重命名分组'),
    content: SizedBox(
      width: 440,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Semantics(
            label: '分组名称',
            child: KTextInput(
              key: const Key('new-name'),
              controller: name,
              enabled: !saving && !staged,
              autofocus: true,
              autofillHints: null,
              enableIMEPersonalizedLearning: false,
              enableSuggestions: false,
              autocorrect: false,
              smartDashesType: SmartDashesType.disabled,
              smartQuotesType: SmartQuotesType.disabled,
              spellCheckConfiguration: const SpellCheckConfiguration.disabled(),
              decoration: const InputDecoration(
                label: ExcludeSemantics(child: Text('分组名称')),
                border: OutlineInputBorder(),
              ),
            ),
          ),
          if (!creating) ...[
            const SizedBox(height: 12),
            KTextInput(
              key: const Key('group-tags'),
              controller: tags,
              enabled: !saving && !staged,
              autofillHints: null,
              enableIMEPersonalizedLearning: false,
              enableSuggestions: false,
              autocorrect: false,
              decoration: const InputDecoration(
                labelText: '分组标签（逗号分隔）',
                border: OutlineInputBorder(),
              ),
            ),
          ],
          if (error != null)
            Semantics(
              liveRegion: true,
              child: Text(
                error!,
                key: const Key('create-error'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
        ],
      ),
    ),
    actions: [
      KTextAction(
        onPressed: saving ? null : onCancel,
        child: Text(staged ? '保留修改并关闭' : '取消'),
      ),
      KPrimaryAction(
        key: const Key('apply-create'),
        onPressed: saving ? null : onSave,
        child: Text(
          saving
              ? '正在保存…'
              : staged
              ? '重试保存'
              : '保存',
        ),
      ),
    ],
  );
}

Widget groupEditorMutation({
  required String? id,
  required String? parent,
  required TextEditingController name,
  required TextEditingController tags,
  required bool Function() isCurrent,
  required bool Function() isStaged,
  required bool Function() retryBlocked,
  required Future<MutationSaveResult> Function(
    Map<String, dynamic>,
    bool Function(),
  )
  confirm,
  required VoidCallback onSaved,
  required VoidCallback onConflict,
  bool allowCloseWhileStaged = true,
}) {
  var saving = false;
  String? error;
  return StatefulBuilder(
    builder: (dialog, update) {
      bool current() => dialog.mounted && isCurrent();
      final staged = isStaged();
      const unconfirmed = '无法确认修改结果，请关闭后重新打开密码库核对';
      return GroupEditorDialog(
        creating: id == null,
        name: name,
        tags: tags,
        saving: saving,
        staged: staged,
        error: error,
        onCancel: staged && !allowCloseWhileStaged
            ? null
            : () => Navigator.pop(dialog, false),
        onSave: retryBlocked()
            ? null
            : () async {
                if (!current()) return;
                if (!staged && utf8.encode(name.text).length > 8192) {
                  update(() => error = '内容过长，请缩短后重试');
                  return;
                }
                if (!staged && name.text.trim().isEmpty) {
                  update(() => error = '请输入分组名称');
                  return;
                }
                update(() {
                  saving = true;
                  error = null;
                });
                try {
                  final result = await confirm({
                    'kind': id == null ? 'create_group' : 'rename_group',
                    if (id == null) 'parent': parent else 'id': id,
                    'name': name.text,
                    if (id != null)
                      'tags': tags.text
                          .split(RegExp(r'[,，]'))
                          .map((value) => value.trim())
                          .where((value) => value.isNotEmpty)
                          .toSet()
                          .toList(),
                  }, current);
                  if (!current()) return;
                  switch (result) {
                    case MutationSaveResult.revoked:
                      return;
                    case MutationSaveResult.editUnconfirmed:
                      throw PlatformException(
                        code: 'mutation_unconfirmed',
                        message: unconfirmed,
                      );
                    case MutationSaveResult.saveUnconfirmed:
                      throw PlatformException(
                        code: 'save_pending',
                        message: '尚未确认写入磁盘，请重试保存',
                      );
                    case MutationSaveResult.saved:
                      onSaved();
                      Navigator.pop(dialog, true);
                  }
                } on PlatformException catch (failure) {
                  if (!current()) return;
                  if (failure.code == 'core_10' && isStaged()) {
                    onConflict();
                    Navigator.pop(dialog, false);
                    return;
                  }
                  update(() {
                    saving = false;
                    error = retryBlocked()
                        ? unconfirmed
                        : isStaged()
                        ? '修改已保留，但尚未写入密码库。${failure.message ?? '请重试保存'}'
                        : failure.message ?? '无法保留修改，请重试';
                  });
                }
              },
      );
    },
  );
}
