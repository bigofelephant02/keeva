import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import '../group_labels.dart';
import '../src/rust/api.dart' as core;
import 'mutation_save.dart';

List<core.BridgeMoveGroup> _moveGroups(Iterable<Map<String, dynamic>> groups) =>
    [
      for (final group in groups)
        core.BridgeMoveGroup(
          id: group['id'] as String,
          parent: group['parent'] as String?,
          recycled: group['recycled'] == true,
          recycleBin: group['recycle_bin'] == true,
        ),
    ];

Set<String> eligibleEntryMoveTargets(
  String? currentGroup,
  Iterable<Map<String, dynamic>> groups,
) => core
    .entryMoveTargets(currentGroup: currentGroup, groups: _moveGroups(groups))
    .toSet();

Set<String> eligibleGroupMoveTargets(
  String id,
  Iterable<Map<String, dynamic>> groups,
) => core.groupMoveTargets(id: id, groups: _moveGroups(groups)).toSet();

Widget moveMutationDialog({
  required String title,
  required List<Map<String, dynamic>> Function() groups,
  required bool Function(Map<String, dynamic>) allowed,
  required bool Function() isCurrent,
  required bool Function() isStaged,
  required bool Function() retryBlocked,
  required Future<MutationSaveResult> Function(String, bool Function()) confirm,
  required ValueChanged<String> onSaved,
  required VoidCallback onConflict,
  required ValueChanged<PlatformException> onStale,
  String? initialDestination,
  String? initialError,
  bool Function()? hasMore,
  Future<void> Function()? loadMore,
}) {
  var saving = false;
  String? destination = initialDestination, error = initialError;
  return StatefulBuilder(
    builder: (dialog, update) {
      bool current() => dialog.mounted && isCurrent();
      final candidates = groups();
      final staged = isStaged();
      void fail(String message) => update(() {
        saving = false;
        error = message;
      });
      return KAlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 440,
          height: 320,
          child: Column(
            children: [
              const Text('选择目标分组'),
              const SizedBox(height: 12),
              Expanded(
                child: ListView(
                  children: [
                    for (final candidate in candidates.where(allowed))
                      KItem(
                        key: ValueKey('move-target-${candidate['id']}'),
                        selected: destination == candidate['id'],
                        leading: const Icon(Icons.folder_outlined),
                        title: Text(
                          groupChoiceLabel(candidate, candidates),
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: destination == candidate['id']
                            ? const Icon(Icons.check)
                            : null,
                        onTap: saving || staged
                            ? null
                            : () => update(
                                () => destination = candidate['id'] as String,
                              ),
                      ),
                    if (loadMore != null && hasMore?.call() == true)
                      KTextAction(
                        onPressed: saving || staged
                            ? null
                            : () async {
                                await loadMore();
                                if (current()) update(() {});
                              },
                        child: const Text('更多分组'),
                      ),
                  ],
                ),
              ),
              if (error != null)
                Text(
                  error!,
                  style: TextStyle(color: Theme.of(dialog).colorScheme.error),
                ),
            ],
          ),
        ),
        actions: [
          KTextAction(
            onPressed: saving ? null : () => Navigator.pop(dialog, false),
            child: Text(staged ? '保留并关闭' : '取消'),
          ),
          KPrimaryAction(
            key: const Key('apply-move'),
            onPressed: saving || retryBlocked() || destination == null
                ? null
                : () async {
                    if (!current()) return;
                    final target = destination!;
                    update(() {
                      saving = true;
                      error = null;
                    });
                    try {
                      final result = await confirm(target, current);
                      if (!current()) return;
                      if (result == MutationSaveResult.saved) {
                        onSaved(target);
                        Navigator.pop(dialog, true);
                      } else {
                        fail(
                          retryBlocked()
                              ? '无法确认修改结果，请关闭后重新打开密码库核对'
                              : isStaged()
                              ? '移动已保留，尚未写入密码库，请重试保存'
                              : '无法确认移动结果，请重新打开密码库核对',
                        );
                      }
                    } on PlatformException catch (failure) {
                      if (!current()) return;
                      if (core.classifyMutationFailure(
                            accepted: isStaged(),
                            code: failure.code,
                          ) ==
                          core.BridgeMutationFailureKind.sourceConflict) {
                        onConflict();
                        Navigator.pop(dialog, false);
                        return;
                      }
                      if (failure.code == 'move_reselect') {
                        onStale(failure);
                        Navigator.pop(dialog, false);
                        return;
                      }
                      fail(
                        failure.code == 'core_1' || failure.code == 'core_11'
                            ? '目标分组不可用，请选择其他分组'
                            : isStaged()
                            ? '移动已保留，尚未写入密码库，请重试保存'
                            : '无法移动，请重试',
                      );
                    }
                  },
            child: Text(
              saving
                  ? '正在保存…'
                  : staged
                  ? '重试保存'
                  : '移动',
            ),
          ),
        ],
      );
    },
  );
}
