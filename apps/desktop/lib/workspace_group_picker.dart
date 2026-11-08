import 'package:flutter/material.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import 'group_labels.dart';

typedef WorkspaceGroupChoice = ({String? group});

Widget workspaceGroupPicker({
  required String? initial,
  required List<Map<String, dynamic>> Function() groups,
  required bool Function() isCurrent,
  bool Function()? hasMore,
  Future<void> Function()? loadMore,
}) {
  String? destination = initial;
  String? dialogError;
  return StatefulBuilder(
    builder: (dialog, update) => KAlertDialog(
      title: const Text('选择分组'),
      content: SizedBox(
        width: 440,
        height: 360,
        child: Column(
          children: [
            Expanded(
              child: ListView(
                children: [
                  KItem(
                    key: const Key('workspace-group-root'),
                    title: const Text('密码库根目录'),
                    leading: const Icon(Icons.folder_outlined),
                    selected: destination == null,
                    trailing: destination == null
                        ? const Icon(Icons.check)
                        : null,
                    onTap: () => update(() => destination = null),
                  ),
                  for (final group in groups())
                    if (group['parent'] != null &&
                        group['recycled'] != true &&
                        group['recycle_bin'] != true)
                      KTooltip(
                        message: groupChoiceLabel(group, groups()),
                        child: KItem(
                          key: Key('workspace-group-${group['id']}'),
                          title: Text(
                            group['name'] as String,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            groupChoiceLabel(group, groups()),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          leading: const Icon(Icons.folder_outlined),
                          selected: destination == group['id'],
                          trailing: destination == group['id']
                              ? const Icon(Icons.check)
                              : null,
                          onTap: () =>
                              update(() => destination = group['id'] as String),
                        ),
                      ),
                  if (loadMore != null && hasMore?.call() == true)
                    KTextAction(
                      onPressed: () async {
                        final before = groups().length;
                        await loadMore();
                        if (dialog.mounted && isCurrent()) {
                          update(() {
                            if (groups().length == before) {
                              dialogError = '无法加载更多分组，请重试';
                            } else {
                              dialogError = null;
                            }
                          });
                        }
                      },
                      child: const Text('更多分组'),
                    ),
                ],
              ),
            ),
            if (dialogError != null)
              Text(
                dialogError!,
                style: TextStyle(color: Theme.of(dialog).colorScheme.error),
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
          key: const Key('workspace-group-apply'),
          onPressed: () => Navigator.pop(dialog, (group: destination)),
          child: const Text('选择'),
        ),
      ],
    ),
  );
}
