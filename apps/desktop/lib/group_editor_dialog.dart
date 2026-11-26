import 'package:flutter/services.dart';

import 'application/mutation_save.dart';
import 'src/rust/api.dart'
    show
        BridgeGroupMutation,
        BridgeGroupMutationKind,
        BridgeGroupNameCheck,
        BridgeMutationFailureKind,
        checkGroupName,
        classifyMutationFailure;

import 'package:keeplune_ui/keeplune_ui.dart';
import 'package:material_ui/material_ui.dart';

/// Form presentation only. The host owns controllers and save/session lifetime.
class GroupEditorDialog extends StatelessWidget {
  const GroupEditorDialog({
    super.key,
    required this.creating,
    required this.name,
    required this.saving,
    required this.staged,
    required this.error,
    required this.onSave,
    required this.onCancel,
  });

  final bool creating, saving, staged;
  final TextEditingController name;
  final String? error;
  final VoidCallback? onSave, onCancel;

  @override
  Widget build(BuildContext context) {
    final design = KDesign.of(context);
    final focusColor = design.onNavigationSelection;
    return KAlertDialog(
      constraints: creating ? const BoxConstraints(maxWidth: 320) : null,
      insetPadding: creating ? const EdgeInsets.all(KSpace.lg) : null,
      scrollable: creating,
      title: Text(creating ? '新建分组' : '重命名分组'),
      titlePadding: creating ? const EdgeInsets.fromLTRB(20, 20, 20, 0) : null,
      titleTextStyle: creating
          ? design.typography.dialogTitle.copyWith(
              fontSize: 18,
              color: design.text,
            )
          : null,
      contentPadding: creating
          ? const EdgeInsets.fromLTRB(20, 14, 20, 0)
          : null,
      content: SizedBox(
        width: creating ? 280 : 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (creating) ...[
              ExcludeSemantics(
                child: Text(
                  '分组名称',
                  style: design.typography.caption.copyWith(
                    color: design.secondary,
                  ),
                ),
              ),
              const SizedBox(height: KSpace.labelField),
            ],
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
                spellCheckConfiguration:
                    const SpellCheckConfiguration.disabled(),
                cursorColor: creating ? focusColor : null,
                onSubmitted: creating && !saving && !staged
                    ? (value) {
                        if (value.trim().isNotEmpty) onSave?.call();
                      }
                    : null,
                decoration: creating
                    ? InputDecoration(
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(KRadius.control),
                          borderSide: BorderSide(
                            color: focusColor,
                            width: design.highContrast
                                ? KStroke.focus
                                : KStroke.border,
                          ),
                        ),
                      )
                    : const InputDecoration(
                        label: ExcludeSemantics(child: Text('分组名称')),
                        border: OutlineInputBorder(),
                      ),
              ),
            ),
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(top: KSpace.sm),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    error!,
                    key: const Key('create-error'),
                    style: design.typography.caption.copyWith(
                      color: design.danger,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
      actionsPadding: creating
          ? const EdgeInsets.fromLTRB(20, 16, 20, 20)
          : null,
      buttonPadding: creating ? EdgeInsets.zero : null,
      actionsOverflowButtonSpacing: creating ? KSpace.sm : null,
      actions: [
        KTextAction(
          onPressed: saving ? null : onCancel,
          child: Text(staged ? '保留修改并关闭' : '取消'),
        ),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: name,
          builder: (context, value, _) => KPrimaryAction(
            key: const Key('apply-create'),
            onPressed:
                saving || (creating && !staged && value.text.trim().isEmpty)
                ? null
                : onSave,
            style: creating
                ? ButtonStyle(
                    backgroundColor: WidgetStateProperty.resolveWith(
                      (states) => states.contains(WidgetState.disabled)
                          ? design.navigation
                          : design.navigationSelection,
                    ),
                    foregroundColor: WidgetStatePropertyAll(focusColor),
                  )
                : null,
            child: Text(
              saving
                  ? '正在保存…'
                  : staged
                  ? '重试保存'
                  : creating
                  ? '创建'
                  : '保存',
            ),
          ),
        ),
      ],
    );
  }
}

Widget groupEditorMutation({
  required String? id,
  required String? parent,
  required TextEditingController name,
  required bool Function() isCurrent,
  required bool Function() isStaged,
  required bool Function() retryBlocked,
  required Future<MutationSaveResult> Function(
    BridgeGroupMutation,
    bool Function(),
  )
  confirm,
  required VoidCallback onSaved,
  required VoidCallback onConflict,
  required VoidCallback onStale,
}) {
  var saving = false, stale = false;
  String? error;
  return StatefulBuilder(
    builder: (dialog, update) {
      bool current() => dialog.mounted && isCurrent();
      final staged = isStaged();
      const unconfirmed = '无法确认修改结果，请关闭后重新打开密码库核对';
      return GroupEditorDialog(
        creating: id == null,
        name: name,
        saving: saving,
        staged: staged,
        error: error,
        onCancel: () => Navigator.pop(dialog, false),
        onSave: retryBlocked() || stale
            ? null
            : () async {
                if (saving || stale || !current()) return;
                if (!staged) {
                  final message = switch (checkGroupName(name: name.text)) {
                    BridgeGroupNameCheck.valid => null,
                    BridgeGroupNameCheck.missing => '请输入分组名称',
                    BridgeGroupNameCheck.tooLong => '内容过长，请缩短后重试',
                    BridgeGroupNameCheck.invalid => '分组名称包含无效字符',
                  };
                  if (message != null) {
                    update(() => error = message);
                    return;
                  }
                }
                update(() {
                  saving = true;
                  error = null;
                });
                try {
                  final result = await confirm(
                    BridgeGroupMutation(
                      kind: id == null
                          ? BridgeGroupMutationKind.create
                          : BridgeGroupMutationKind.rename,
                      id: id,
                      parent: id == null ? parent : null,
                      name: name.text,
                    ),
                    current,
                  );
                  if (!current()) return;
                  switch (result) {
                    case MutationSaveResult.revoked:
                      return;
                    case MutationSaveResult.editUnconfirmed:
                      throw PlatformException(
                        code: 'mutation_unconfirmed',
                        message: unconfirmed,
                      );
                    case MutationSaveResult.saved:
                      onSaved();
                      Navigator.pop(dialog, true);
                  }
                } on PlatformException catch (failure) {
                  if (!current()) return;
                  if (isStaged() &&
                      classifyMutationFailure(
                            accepted: true,
                            code: failure.code,
                          ) ==
                          BridgeMutationFailureKind.sourceConflict) {
                    onConflict();
                    Navigator.pop(dialog, false);
                    return;
                  }
                  if (failure.code == 'group_edit_reopen') {
                    onStale();
                    update(() {
                      saving = false;
                      stale = true;
                      error = failure.message;
                    });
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
