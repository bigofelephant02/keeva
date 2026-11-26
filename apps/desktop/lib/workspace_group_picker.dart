import 'package:material_ui/material_ui.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import 'group_labels.dart';

typedef WorkspaceGroupChoice = ({String? group});

Widget workspaceGroupPicker({
  required String? initial,
  required List<Map<String, dynamic>> Function() groups,
  required bool Function() isCurrent,
  bool Function()? hasMore,
  Future<void> Function()? loadMore,
  String? restoreItem,
}) {
  String? destination = initial;
  bool hasSelection = restoreItem == null || initial != null;
  String? dialogError;
  return StatefulBuilder(
    builder: (dialog, update) => KAlertDialog(
      title: Text(restoreItem == null ? '选择分组' : '选择恢复位置'),
      content: SizedBox(
        width: 440,
        height: 360,
        child: Column(
          children: [
            if (restoreItem != null)
              Padding(
                padding: const EdgeInsets.only(bottom: KSpace.sm),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Text('「$restoreItem」的原分组不可用，请选择恢复位置。'),
                ),
              ),
            Expanded(
              child: ListView(
                children: [
                  KItem(
                    key: const Key('workspace-group-root'),
                    title: const Text('密码库根目录'),
                    leading: const Icon(Icons.folder_outlined),
                    selected: hasSelection && destination == null,
                    trailing: hasSelection && destination == null
                        ? const Icon(Icons.check)
                        : null,
                    onTap: () => update(() {
                      destination = null;
                      hasSelection = true;
                    }),
                  ),
                  for (final group in groups())
                    if (group['canReceiveEntries'] == true)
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
                          onTap: () => update(() {
                            destination = group['id'] as String;
                            hasSelection = true;
                          }),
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
          onPressed: !hasSelection || !isCurrent()
              ? null
              : () => Navigator.pop(dialog, (group: destination)),
          child: Text(restoreItem == null ? '选择' : '恢复'),
        ),
      ],
    ),
  );
}
