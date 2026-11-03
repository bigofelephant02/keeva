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
